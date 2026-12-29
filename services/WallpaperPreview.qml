pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Shared Background-layer wallpaper preview state, backdrop blur lifecycle, and
// `wallpaper-theme` runner. Used by both WallpaperPicker and ColorschemePicker so
// opening either picker blurs the current wallpaper, browsing previews candidates at
// a fast blurred decode tier without invoking `wallpaper-theme`, and committing/canceling
// smoothly deblurs into the crisp `awww`-rendered wallpaper once settled.
Singleton {
    id: root

    property string previewPath: ""
    property string holdingPath: ""
    readonly property string activePath: holdingPath !== "" ? holdingPath : previewPath
    // Monotonic latest-wins request token incremented after every target change so
    // `previewWin` drops stale async decodes and never observes a torn (path, reqId) pair.
    property int requestId: 0
    // Active index reported by the foreground picker (-1 when unset/headless).
    property int activeIndex: -1
    // True while `previewWin` has an async decode in flight (used to defer neighbor preloading).
    property bool previewDecoding: false

    // Lifecycle phase for the Background-layer preview backdrop:
    // - "idle":       hidden (no preview or hold active)
    // - "open":       picker is open; backdrop blurs in and stays blurred while browsing
    // - "settling":   holding committed (or cancel-restored) wallpaper until `awww` settles
    //                 and `previewWin` reports the target image frame ready
    // - "deblurring": animating blur 1 -> 0 (dissolving into crisp `awww`) before hiding
    property string phase: "idle"
    // Single atomic blur target derived from `phase` so `previewWin` never observes a torn
    // intermediate state where `blurred` has flipped false before `deblurring` flips true.
    readonly property string blurState:
        (phase === "open" || (phase === "settling" && _blurOnSettle)) ? "in"
        : (phase === "deblurring" ? "out" : "none")
    readonly property bool blurred: blurState === "in"
    readonly property bool deblurring: blurState === "out"

    // Wallpaper path that was active when the picker opened, so cancel can crossfade back
    // to the original wallpaper while blurred before deblurring into `awww`.
    property string _originPath: ""
    // Whether the current `settling` phase originated from a blurred picker session.
    property bool _blurOnSettle: false
    // True once `awww` has confirmed + settled (or immediately on cancel).
    property bool _awwwSettled: false
    // Most recent wallpaper path reported ready (and faded in) by `previewWin`.
    property string _readyPath: ""
    // Theme snapshot captured before commit so a failed `wallpaper-theme` run can restore the old colors.
    property var _rollbackSnap: null
    // Counts superseded `applyProc` runs whose (sync or async) `onExited` should be ignored.
    property int _suppressedExits: 0

    // Lowered decode width (~720–960px, 480p–540p tier) for blurred live previews so rapid
    // stepping decodes ~5–7x fewer pixels on CPU while the final unblurred result comes
    // crisply from `awww-daemon`. Shared by `previewWin` and both pickers' neighbor preloaders
    // so `QQuickPixmapCache` keys match identically.
    readonly property int previewDecodeW: {
        let maxDim = 1920
        for (let i = 0; i < Quickshell.screens.length; i++) {
            const s = Quickshell.screens[i]
            if (s) maxDim = Math.max(maxDim, s.width, s.height)
        }
        return Math.min(960, Math.max(720, Math.round(maxDim * 0.45)))
    }
    readonly property int decodeW: previewDecodeW

    // Starts a blurred picker session showing `initialPath` (the current wallpaper) immediately.
    // IMPORTANT: set `previewPath` and `phase` BEFORE clearing `holdingPath` so `activePath`
    // never dips to "" when re-opening a picker mid-deblur or mid-settle.
    function beginSession(initialPath, index) {
        queryTimer.stop()
        holdSettleTimer.stop()
        holdFallbackTimer.stop()
        deblurFallbackTimer.stop()
        queryProc.running = false
        _rollbackSnap = null
        _awwwSettled = false
        _blurOnSettle = true
        _originPath = initialPath ?? ""
        activeIndex = (index !== undefined && index !== null) ? index : -1
        previewPath = _originPath
        phase = "open"
        holdingPath = ""
        requestId += 1
    }

    function show(path, index) {
        const next = path ?? ""
        if (_originPath === "" && next !== "")
            _originPath = next
        if (index !== undefined && index !== null)
            activeIndex = index
        previewPath = next
        if (phase === "idle" && next !== "") {
            _blurOnSettle = true
            phase = "open"
        }
        requestId += 1
    }

    function setPreviewDecoding(busy) {
        previewDecoding = !!busy
    }

    function clearPreview() {
        previewPath = ""
        activeIndex = -1
        if (holdingPath === "") {
            _readyPath = ""
            previewDecoding = false
            phase = "idle"
        }
        requestId += 1
    }

    // Cancels an open picker session: restores `_originPath` if the user browsed away,
    // then smoothly deblurs back into the crisp `awww` wallpaper underneath.
    function cancelSession() {
        queryTimer.stop()
        holdSettleTimer.stop()
        holdFallbackTimer.stop()
        queryProc.running = false
        activeIndex = -1
        if (activePath === "") {
            deblurFallbackTimer.stop()
            previewPath = ""
            holdingPath = ""
            _originPath = ""
            _blurOnSettle = false
            _awwwSettled = false
            _readyPath = ""
            previewDecoding = false
            phase = "idle"
            requestId += 1
            return
        }
        const restorePath = _originPath !== "" ? _originPath : activePath
        _blurOnSettle = true
        _awwwSettled = true
        holdingPath = restorePath
        previewPath = ""
        if (_readyPath === restorePath) {
            phase = "deblurring"
            deblurFallbackTimer.restart()
        } else {
            // Wait for `previewWin` to crossfade back to the cached original wallpaper while blurred.
            phase = "settling"
            deblurFallbackTimer.restart()
        }
        requestId += 1
    }

    // Called by `previewWin` once `path` is Image.Ready (and faded in) or failed to load.
    // Ignores stale completions whose `reqId` no longer matches the latest request.
    function notifyFrameReady(path, reqId) {
        if (!path || path === "")
            return
        if (reqId !== undefined && reqId !== requestId && path !== activePath)
            return
        _readyPath = path
        _maybeStartDeblur()
    }

    // Called by `previewWin` when its deblur animation reaches 0 (or by `deblurFallbackTimer`).
    function finishDeblur() {
        if (phase !== "deblurring")
            return
        deblurFallbackTimer.stop()
        holdingPath = ""
        _originPath = ""
        _blurOnSettle = false
        _awwwSettled = false
        _readyPath = ""
        activeIndex = -1
        previewDecoding = false
        phase = "idle"
        requestId += 1
    }

    function _maybeStartDeblur() {
        if (phase !== "settling" || !_awwwSettled)
            return
        if (!_blurOnSettle) {
            holdFallbackTimer.stop()
            deblurFallbackTimer.stop()
            holdingPath = ""
            _originPath = ""
            _awwwSettled = false
            _readyPath = ""
            activeIndex = -1
            previewDecoding = false
            phase = "idle"
            requestId += 1
            return
        }
        if (_readyPath === holdingPath || holdingPath === "") {
            holdFallbackTimer.stop()
            phase = "deblurring"
            deblurFallbackTimer.restart()
        }
    }

    function clearAll() {
        queryTimer.stop()
        holdSettleTimer.stop()
        holdFallbackTimer.stop()
        deblurFallbackTimer.stop()
        queryProc.running = false
        previewPath = ""
        holdingPath = ""
        _originPath = ""
        _blurOnSettle = false
        _awwwSettled = false
        _readyPath = ""
        _rollbackSnap = null
        activeIndex = -1
        previewDecoding = false
        phase = "idle"
        requestId += 1
    }

    // Holds `imgPath` on the Background layer while running `wallpaper-theme`.
    // IMPORTANT: set `holdingPath` BEFORE clearing `previewPath` so `activePath`
    // never dips to "" (which would unmap the preview window and flash the old wallpaper).
    // `rollbackSnap` (optional `Theme.snapshot()`) is restored if `wallpaper-theme` exits non-zero.
    function commit(imgPath, args, rollbackSnap) {
        queryTimer.stop()
        holdSettleTimer.stop()
        deblurFallbackTimer.stop()
        queryProc.running = false
        if (_rollbackSnap === null)
            _rollbackSnap = (rollbackSnap !== undefined && rollbackSnap !== null)
                ? rollbackSnap : Theme.snapshot()
        _blurOnSettle = (phase === "open" || phase === "deblurring" || (phase === "settling" && _blurOnSettle))
        _awwwSettled = false
        activeIndex = -1
        holdingPath = imgPath ?? ""
        previewPath = ""
        _originPath = ""
        phase = "settling"
        requestId += 1
        if (applyProc.running) {
            _suppressedExits += 1
            applyProc.running = false
        }
        applyProc.command = args
        applyProc.running = true
        holdFallbackTimer.restart()
    }

    Process {
        id: applyProc
        onExited: (code, status) => {
            if (root._suppressedExits > 0) {
                root._suppressedExits -= 1
                return
            }
            if (code !== 0 || (status !== undefined && status !== 0)) {
                queryTimer.stop()
                holdSettleTimer.stop()
                holdFallbackTimer.stop()
                queryProc.running = false
                if (root._rollbackSnap !== null) {
                    Theme.restore(root._rollbackSnap)
                    root._rollbackSnap = null
                }
                if (root._blurOnSettle && root.holdingPath !== "") {
                    root._awwwSettled = true
                    root.phase = "deblurring"
                    deblurFallbackTimer.restart()
                } else {
                    root.holdingPath = ""
                    root._blurOnSettle = false
                    root._awwwSettled = false
                    root._readyPath = ""
                    root.activeIndex = -1
                    root.previewDecoding = false
                    root.phase = "idle"
                    root.requestId += 1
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

    // Wait safely past awww-daemon's 0.2 s fade before starting deblur / hiding the held window.
    Timer {
        id: holdSettleTimer
        interval: 350
        onTriggered: {
            queryTimer.stop()
            root._awwwSettled = true
            root._maybeStartDeblur()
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
            if (root._blurOnSettle && root.holdingPath !== "") {
                root._awwwSettled = true
                root.phase = "deblurring"
                deblurFallbackTimer.restart()
            } else {
                root.holdingPath = ""
                root._blurOnSettle = false
                root._awwwSettled = false
                root._readyPath = ""
                root.activeIndex = -1
                root.previewDecoding = false
                root.phase = "idle"
                root.requestId += 1
            }
        }
    }

    // Safety cap so a deblur (or cancel crossfade) can never leave the backdrop stuck visible/blurred.
    Timer {
        id: deblurFallbackTimer
        interval: 1200
        onTriggered: {
            if (root.phase === "deblurring") {
                root.finishDeblur()
            } else if (root.phase === "settling" && root._awwwSettled) {
                root.clearAll()
            }
        }
    }
}
