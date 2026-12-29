pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "OverviewCore.js" as OverviewCore

// Native Workspace & Window Overview state and Hyprland bridge.
// Replaces the external `hyprexpo` plugin while keeping the exact same `Overview.open`
// contract for Bar, ScreenBorder, FocusMode, and desktop widgets, plus `qs ipc call overview toggle`.
Singleton {
    id: root

    property bool open: false
    property int revision: 0

    // Normalized workspace cards, flat reading-order windows, and Umbriel letter hint map.
    property var workspaces: []
    property var flatWindows: []
    property var hintMap: ({})
    property var monitorInfo: ({
        id: 0,
        name: "",
        x: 0,
        y: 0,
        width: 1920,
        height: 1080,
        scale: 1,
        activeWsId: 1
    })

    // Live wallpaper path for Umbriel-style blurred backdrop & per-workspace desktop cards.
    property string wallpaperPath: ""

    // Deferred Hyprland dispatch so focus transfer lands right after exclusive keyboard grab drops.
    property string _pendingWindow: ""
    property string _pendingWorkspace: ""
    property bool _refreshPending: false

    FileView {
        path: Quickshell.env("HOME") + "/.local/state/lumin/wallpaper-current"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const p = text().trim()
            if (p !== "")
                root.wallpaperPath = p
        }
    }

    function toggle() {
        if (open) hide()
        else show()
    }

    function show() {
        if (FocusMode.active)
            return
        if (open) {
            refresh()
            return
        }
        if (!PillState.claim("overview"))
            return
        open = true
        refresh()
    }

    function hide() {
        if (!open)
            return
        open = false
    }

    function refresh() {
        if (typeof Hyprland !== "undefined" && Hyprland.refreshToplevels)
            Hyprland.refreshToplevels()
        if (snapshotProc.running) {
            _refreshPending = true
            return
        }
        snapshotProc.running = true
    }

    function activateWindow(hexAddr) {
        const clean = OverviewCore.cleanHex(hexAddr)
        if (!clean)
            return
        Sounds.play("launch")
        _pendingWorkspace = ""
        _pendingWindow = clean
        hide()
        dispatchDelay.restart()
    }

    function activateWorkspace(wsTarget) {
        const clean = OverviewCore.cleanWorkspace(wsTarget)
        if (!clean)
            return
        Sounds.play("launch")
        _pendingWindow = ""
        _pendingWorkspace = clean
        hide()
        dispatchDelay.restart()
    }

    function moveWindow(hexAddr, targetWs) {
        const lua = OverviewCore.buildMoveWindowLua(hexAddr, targetWs)
        if (!lua)
            return false
        Sounds.play("apply")
        Quickshell.execDetached(["hyprctl", "eval", lua])
        refreshDebounce.interval = 120
        refreshDebounce.restart()
        return true
    }

    function closeWindow(hexAddr) {
        const lua = OverviewCore.buildCloseWindowLua(hexAddr)
        if (!lua)
            return false
        Sounds.play("close")
        Quickshell.execDetached(["hyprctl", "eval", lua])
        refreshDebounce.interval = 140
        refreshDebounce.restart()
        return true
    }

    function _applyBatch(rawText) {
        const batch = OverviewCore.parseBatchJson(rawText)
        const mon = OverviewCore.resolveMonitor(batch.monitors, PillState.originName)
        const multiMon = batch.monitors.length > 1
        const model = OverviewCore.buildWorkspaceModel(batch.clients, batch.workspaces, mon, {
            multiMonitor: multiMon
        })
        monitorInfo = model.monitor
        workspaces = model.workspaces
        flatWindows = model.flatWindows
        hintMap = model.hintMap
        revision++
    }

    Process {
        id: snapshotProc
        command: ["hyprctl", "-j", "--batch", "monitors; workspaces; clients"]
        stdout: StdioCollector {
            onStreamFinished: root._applyBatch(text)
        }
        onExited: {
            if (root._refreshPending) {
                root._refreshPending = false
                snapshotProc.running = true
            }
        }
    }

    Timer {
        id: dispatchDelay
        interval: 45
        onTriggered: {
            if (root._pendingWindow !== "") {
                const cmd = OverviewCore.buildFocusWindowDispatch(root._pendingWindow)
                root._pendingWindow = ""
                if (cmd)
                    Hyprland.dispatch(cmd)
            } else if (root._pendingWorkspace !== "") {
                const cmd = OverviewCore.buildFocusWorkspaceDispatch(root._pendingWorkspace)
                root._pendingWorkspace = ""
                if (cmd)
                    Hyprland.dispatch(cmd)
            }
        }
    }

    Timer {
        id: refreshDebounce
        interval: 120
        onTriggered: {
            if (root.open)
                root.refresh()
        }
    }

    readonly property var _watchEvents: ({
        openwindow: true,
        closewindow: true,
        movewindow: true,
        movewindowv2: true,
        workspace: true,
        workspacev2: true,
        createworkspace: true,
        destroyworkspace: true,
        windowtitle: true,
        windowtitlev2: true,
        changefloatingmode: true,
        fullscreen: true,
        pin: true,
        activewindow: true,
        activewindowv2: true
    })

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (root.open && event && root._watchEvents[event.name]) {
                refreshDebounce.interval = 120
                refreshDebounce.restart()
            }
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "overview" && root.open)
                root.open = false
        }
        function onLockingChanged() {
            if (PillState.locking && root.open)
                root.open = false
        }
    }

    IpcHandler {
        target: "overview"
        function toggle(): void { root.toggle() }
        function show(): void { root.show() }
        function hide(): void { root.hide() }
    }
}
