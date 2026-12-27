pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Shared Background-layer wallpaper preview state and `wallpaper-theme` runner.
// Used by both WallpaperPicker and ColorschemePicker so browsing previews the
// target wallpaper behind desktop widgets without invoking `wallpaper-theme`,
// and committing holds the image until `awww-daemon` confirms it is displaying
// the new wallpaper and its fade has settled.
Singleton {
    id: root

    property string previewPath: ""
    property string holdingPath: ""
    readonly property string activePath: holdingPath !== "" ? holdingPath : previewPath
    // Theme snapshot captured before commit so a failed `wallpaper-theme` run can restore the old colors.
    property var _rollbackSnap: null
    // Guards against a superseded `applyProc` exit triggering rollback when a new commit starts.
    property bool _replacingProc: false

    // Shared screen-scaled decode width so preview windows and picker neighbor preloaders
    // share the exact same QQuickPixmapCache key (avoids decoding full 4K/8K images on CPU).
    readonly property int decodeW: {
        let maxDim = 1920
        for (let i = 0; i < Quickshell.screens.length; i++) {
            const s = Quickshell.screens[i]
            if (s) maxDim = Math.max(maxDim, s.width, s.height)
        }
        return Math.round(maxDim * 1.2)
    }

    function show(path) {
        previewPath = path ?? ""
    }

    function clearPreview() {
        previewPath = ""
    }

    function clearAll() {
        queryTimer.stop()
        holdSettleTimer.stop()
        holdFallbackTimer.stop()
        queryProc.running = false
        previewPath = ""
        holdingPath = ""
        _rollbackSnap = null
    }

    // Holds `imgPath` on the Background layer while running `wallpaper-theme`.
    // IMPORTANT: set `holdingPath` BEFORE clearing `previewPath` so `activePath`
    // never dips to "" (which would unmap the preview window and flash the old wallpaper).
    // `rollbackSnap` (optional `Theme.snapshot()`) is restored if `wallpaper-theme` exits non-zero.
    function commit(imgPath, args, rollbackSnap) {
        queryTimer.stop()
        holdSettleTimer.stop()
        queryProc.running = false
        if (_rollbackSnap === null)
            _rollbackSnap = (rollbackSnap !== undefined && rollbackSnap !== null)
                ? rollbackSnap : Theme.snapshot()
        holdingPath = imgPath ?? ""
        previewPath = ""
        _replacingProc = true
        applyProc.running = false
        _replacingProc = false
        applyProc.command = args
        applyProc.running = true
        holdFallbackTimer.restart()
    }

    Process {
        id: applyProc
        onExited: (code, status) => {
            if (root._replacingProc)
                return
            if (code !== 0 || (status !== undefined && status !== 0)) {
                queryTimer.stop()
                holdSettleTimer.stop()
                holdFallbackTimer.stop()
                queryProc.running = false
                root.holdingPath = ""
                if (root._rollbackSnap !== null) {
                    Theme.restore(root._rollbackSnap)
                    root._rollbackSnap = null
                }
                return
            }
            root._rollbackSnap = null
            if (root.holdingPath !== "")
                queryTimer.restart()
        }
    }

    // Polls `awww query` until every output reports `holdingPath` as currently displayed.
    Timer {
        id: queryTimer
        interval: 80
        onTriggered: {
            if (root.holdingPath === "")
                return
            if (!queryProc.running)
                queryProc.running = true
        }
    }

    Process {
        id: queryProc
        command: ["awww", "query"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.holdingPath === "")
                    return
                const lines = text.split("\n").map(l => l.trim()).filter(l => l !== "")
                const marker = "image: " + root.holdingPath
                const allSet = lines.length > 0 && lines.every(l => l.includes(marker))
                if (allSet)
                    holdSettleTimer.restart()
                else
                    queryTimer.restart()
            }
        }
        onExited: (code) => {
            // If `awww` isn't available or errored, fall back to a short settle timer.
            if (code !== 0 && root.holdingPath !== "")
                holdSettleTimer.restart()
        }
    }

    // Wait safely past awww-daemon's 0.2 s fade before hiding the held preview window.
    Timer {
        id: holdSettleTimer
        interval: 350
        onTriggered: {
            queryTimer.stop()
            holdFallbackTimer.stop()
            root.holdingPath = ""
        }
    }

    // Safety cap so the preview window never stays stuck if `wallpaper-theme` or `awww` hangs.
    Timer {
        id: holdFallbackTimer
        interval: 5000
        onTriggered: {
            queryTimer.stop()
            holdSettleTimer.stop()
            queryProc.running = false
            root.holdingPath = ""
        }
    }
}
