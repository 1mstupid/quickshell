pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// State of the focus notch, the panel that grows out of the bar's center pill.
// The bar reports whether the pointer is on the pill; the panel decides what to
// do with it. `qs ipc call focusnotch toggle` opens it without the pointer.
Singleton {
    id: root

    // the pointer is on the bar pill of the origin screen
    property bool pillHovered: false

    // asked open from outside (IPC); the panel follows and resets it when it closes
    property bool openRequested: false

    // the page the open panel shows; kept across openings, reset on shell restart
    property string page: "home"
    // every page change goes through here (tabs, the strip, the wheel and the arrow keys)
    function setPage(key) {
        if (key !== page)
            Sounds.play("page")
        page = key
    }

    // the pages the settings leave on: a page that is off is left out of the strip and the
    // wheel, and with the notch off or no page left, the notch does not open
    function pageOn(key) {
        switch (key) {
        case "home": return UserSettings.focusHome
        case "work": case "day": case "week": case "focus": return UserSettings.focusWork
        case "ports": return UserSettings.focusPorts
        case "usage": return UserSettings.focusUsage
        case "share": return UserSettings.focusShare
        case "buds": return UserSettings.focusBuds
        case "tray": return UserSettings.focusTray
        case "record": return UserSettings.focusRecord
        default: return true
        }
    }
    readonly property bool available: !FocusMode.active && UserSettings.focusNotch
        && (UserSettings.focusHome || UserSettings.focusWork || UserSettings.focusPorts
            || UserSettings.focusUsage || UserSettings.focusShare || UserSettings.focusBuds
            || UserSettings.focusTray || UserSettings.focusRecord)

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
    // open on Home, where the notifications are; closes if already there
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
