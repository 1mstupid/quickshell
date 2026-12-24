pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."

// The journal: a day's note or a loose note, as plain markdown files in the vault folder.
// The desktop card's editor writes them, and nvim can open the same file, so the file is the
// only state. The editor saves a moment after typing stops. A change on disk while there
// are unsaved edits waits for a choice (overwrite the file, or cancel the edits) rather than
// being written over.
Singleton {
    id: root

    // the vault folder: [journal] dir in config.toml, with "~" expanded
    readonly property string dir: {
        const d = Config.data.journal?.dir
        const s = typeof d === "string" && d !== "" ? d : "~/Documents/Vaults/personal"
        return s.startsWith("~/") ? Quickshell.env("HOME") + s.slice(1) : s
    }

    // the note open in the editor; "" on the start stage
    property string path: ""
    // the editor's text, and the text the file holds as far as the shell knows
    property string body: ""
    property string saved: ""
    readonly property bool dirty: body !== saved
    // false until the open note has been read, or found missing
    property bool loaded: false
    // the file changed on disk while there were unsaved edits; `disk` holds its new text
    property bool conflict: false
    property string disk: ""

    function pad(n) { return String(n).padStart(2, "0") }

    // daily_DD_MM_YYYY.md, the day's note
    function dailyPath() {
        const t = new Date()
        return root.dir + "/daily_" + pad(t.getDate()) + "_" + pad(t.getMonth() + 1) + "_" + t.getFullYear() + ".md"
    }
    // note_DD_MM_YYYY_HHMM.md, a loose note; it can be renamed in nvim
    function newNotePath() {
        const t = new Date()
        return root.dir + "/note_" + pad(t.getDate()) + "_" + pad(t.getMonth() + 1) + "_" + t.getFullYear()
            + "_" + pad(t.getHours()) + pad(t.getMinutes()) + ".md"
    }

    function open(p) {
        path = p
        body = ""
        saved = ""
        loaded = false
        conflict = false
    }
    function openDaily() { open(dailyPath()) }
    function openNew() { open(newNotePath()) }

    // writes the body when it differs from the file, and never over a conflict
    function save() {
        if (path === "" || !loaded || conflict || !dirty)
            return
        file.setText(body)
        saved = body
    }

    // a pause in typing saves, so a note needs no save key
    Timer {
        id: autosave
        interval: 1000
        onTriggered: root.save()
    }
    onBodyChanged: if (loaded && !conflict) autosave.restart()

    // Flushes pending clean edits without closing the note or discarding an active conflict.
    function flush() {
        autosave.stop()
        save()
    }

    // Leaving saves clean edits and returns to the start stage; refuses while a conflict
    // is unresolved so unsaved edits are never silently discarded.
    function leave() {
        if (conflict)
            return
        autosave.stop()
        save()
        path = ""
        body = ""
        saved = ""
        loaded = false
        conflict = false
        disk = ""
    }

    // the choice after a conflict: "overwrite" writes the editor's text over the file,
    // "cancel" drops the unsaved edits and shows the file as it is on disk
    function overwrite() {
        conflict = false
        disk = ""
        file.setText(body)
        saved = body
    }
    function cancel() {
        conflict = false
        body = disk
        saved = disk
        disk = ""
    }

    // nvim reads the file, so the editor's text is saved first
    function openInNvim() {
        save()
        if (path !== "")
            Quickshell.execDetached(["alacritty", "-e", "nvim", path])
    }

    // a read of the open note: its text, or "" when the file does not exist yet
    function received(content) {
        if (path === "")
            return
        loaded = true
        // our own write coming back, or nothing changed
        if (content === saved)
            return
        if (!dirty && !conflict) {
            body = content
            saved = content
            return
        }
        disk = content
        conflict = true
    }

    FileView {
        id: file
        path: root.path
        atomicWrites: true
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.received(text())
        onLoadFailed: root.received("")
    }
}
