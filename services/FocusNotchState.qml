pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// State of the focus notch, the utility panel that grows out of the bar's center pill
// (`Home`, `Usage`, `Share`, `Record`). Toggled via `qs ipc call focusnotch toggle` or
// clicking media/recording modules in the bar.
Singleton {
    id: root

    // asked open from outside (IPC / bar module click); the panel follows and resets it on close
    property bool openRequested: false

    // the page the open panel shows; kept across openings, reset on shell restart
    property string page: "home"
    // every page change goes through here (tabs and keyboard shortcuts)
    function setPage(key) {
        if (key !== page)
            Sounds.play("page")
        page = key
    }

    // the pages the settings leave on: a disabled page is omitted, and if none remain, the notch stays closed
    function pageOn(key) {
        switch (key) {
        case "home": return UserSettings.focusHome
        case "usage": return UserSettings.focusUsage
        case "share": return UserSettings.focusShare
        case "record": return UserSettings.focusRecord
        default: return false
        }
    }
    readonly property bool available: !FocusMode.active && UserSettings.focusNotch
        && (UserSettings.focusHome || UserSettings.focusUsage
            || UserSettings.focusShare || UserSettings.focusRecord)

    // the usage page, from `qs ipc call focusnotch usage`; opens it on its own
    function showUsage() {
        if (FocusMode.active)
            return
        page = "usage"
        show()
    }

    // the record page, from `qs ipc call focusnotch record`; opens it on its own
    function showRecord() {
        if (FocusMode.active)
            return
        page = "record"
        show()
    }

    function toggle() {
        if (FocusMode.active) {
            openRequested = false
            return
        }
        openRequested = !openRequested
    }

    // open on Home, where the notifications and player live; closes if already there
    function toggleHome() {
        if (FocusMode.active) {
            hide()
            return
        }
        if (openRequested && page === "home") {
            hide()
            return
        }
        page = "home"
        show()
    }
    function show() { if (!FocusMode.active) openRequested = true }
    function hide() { openRequested = false }

    IpcHandler {
        target: "focusnotch"
        function toggle(): void { root.toggle() }
        function show(): void { root.show() }
        function hide(): void { root.hide() }
        function usage(): void { root.showUsage() }
        function record(): void { root.showRecord() }
    }
}
