pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../../services"

Singleton {
    id: root

    property bool launcherVisible: false
    property var recentIds: []
    // Per-session query -> desktop entry id map so repeated queries rank the last pick first.
    property var queryPicks: ({})
    // Pre-filled query applied the next time the launcher opens (e.g. "?" from Luma).
    property string initialQuery: ""

    // Emitted when a caller wants to switch an already-open launcher to a prefix.
    signal queryRequested(string text)

    readonly property string recentsPath:
        Quickshell.env("HOME") + "/.local/state/lumin/app-launcher-recents"

    // one JSON array of desktop-entry ids, most recent first
    FileView {
        id: recentsFile
        path: root.recentsPath
        atomicWrites: true
        onLoaded: {
            try {
                const v = JSON.parse(text())
                // valid JSON that isn't a list (a hand edit, another tool) would break recordLaunch
                root.recentIds = Array.isArray(v) ? v : []
            } catch (e) {
                root.recentIds = []
            }
        }
        onLoadFailed: root.recentIds = []
    }

    Component.onCompleted: {
        // FileView won't create the directory on write
        Quickshell.execDetached(["mkdir", "-p",
            Quickshell.env("HOME") + "/.local/state/lumin"])
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active)
                root.launcherVisible = false
        }
    }

    function toggle() {
        if (FocusMode.active) {
            launcherVisible = false
            return
        }
        launcherVisible = !launcherVisible
    }
    function show()   { if (!FocusMode.active) launcherVisible = true }
    function hide()   { launcherVisible = false }

    // Opens the launcher pre-filled with `q` (or updates the box if already open).
    function openWith(q) {
        if (FocusMode.active)
            return
        if (launcherVisible) {
            queryRequested(q)
        } else {
            initialQuery = q
            launcherVisible = true
        }
    }

    function recordLaunch(id, query) {
        var list = recentIds.slice()
        var idx  = list.indexOf(id)
        if (idx !== -1) list.splice(idx, 1)
        list.unshift(id)
        if (list.length > 12) list = list.slice(0, 12)
        recentIds = list
        recentsFile.setText(JSON.stringify(list))

        const q = (query ?? "").trim().toLowerCase()
        if (q !== "") {
            const next = Object.assign({}, queryPicks)
            next[q] = id
            queryPicks = next
        }
    }

    function clearRecents() {
        recentIds = []
        queryPicks = ({})
        recentsFile.setText("[]")
    }
}
