import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/PreviewLru.js" as PreviewLru
import "../../widgets/colorscheme/Colorschemes.js" as Schemes
import "../common"
import "Fuzzy.js" as Fuzzy

// The wallpaper picker: standalone Overlay window positioned dynamically by
// `UserSettings.wallpaperPos` (default: center), paired with a Background-layer
// live-preview window that shows the highlighted image ~120 ms after selection settles
// and holds the chosen image after Enter until `wallpaper-theme` finishes setting it.
Scope {
    id: wallpaperScope

    // ── Background-layer live wallpaper preview (stacks above wallpaper daemon, below widgets) ──
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: previewWin
            required property var modelData

            screen: modelData
            visible: WallpaperPreview.activePath !== ""
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            WlrLayershell.namespace: "qs-wallpaper-preview"
            mask: Region {}

            readonly property string targetPath: WallpaperPreview.activePath
            readonly property string targetUrl: targetPath !== ""
                ? ("file://" + targetPath) : ""
            readonly property int targetReqId: WallpaperPreview.requestId
            readonly property string targetBlurState: WallpaperPreview.blurState

            property real blurProgress: 0

            // Single-slot decode pipeline: at most 1 in-flight async decode on `nextImg` at a time.
            // Rapid stepping overwrites `_pending*` instead of reassigning `nextImg.source` while
            // decoding, eliminating QQuickPixmapReader backlog and stale post-input cycling.
            property bool _decoding: false
            property string _decodingPath: ""
            property string _decodingUrl: ""
            property int _decodingReqId: 0
            property string _pendingPath: ""
            property string _pendingUrl: ""
            property int _pendingReqId: 0

            NumberAnimation {
                id: blurAnim
                target: previewWin
                property: "blurProgress"
                duration: 250
                easing.type: Easing.OutCubic
                onFinished: {
                    if (previewWin.blurProgress <= 0.001 && WallpaperPreview.blurState === "out")
                        WallpaperPreview.finishDeblur()
                }
            }

            function syncBlur() {
                if (!visible) {
                    blurAnim.stop()
                    blurProgress = 0
                    return
                }
                if (targetBlurState === "in") {
                    if (blurProgress >= 0.999) {
                        blurAnim.stop()
                        blurProgress = 1
                        return
                    }
                    blurAnim.stop()
                    blurAnim.from = blurProgress
                    blurAnim.to = 1
                    blurAnim.duration = Math.max(80, Math.round(200 * (1 - blurProgress)))
                    blurAnim.start()
                } else if (targetBlurState === "out") {
                    if (blurProgress <= 0.001) {
                        blurAnim.stop()
                        blurProgress = 0
                        Qt.callLater(() => WallpaperPreview.finishDeblur())
                        return
                    }
                    blurAnim.stop()
                    blurAnim.from = blurProgress
                    blurAnim.to = 0
                    blurAnim.duration = Math.max(100, Math.round(260 * blurProgress))
                    blurAnim.start()
                } else {
                    blurAnim.stop()
                    blurProgress = 0
                }
            }

            function _startDecode(path, url, reqId) {
                _pendingPath = ""
                _pendingUrl = ""
                _pendingReqId = 0
                // Only promote `nextImg` into `prevImg` once it has mostly settled so rapid
                // stepping never snaps a half-faded intermediate frame to full opacity.
                if (nextImg.status === Image.Ready && String(nextImg.source) !== "" && nextImg.opacity >= 0.85)
                    prevImg.source = nextImg.source
                fadeIn.stop()
                nextImg.opacity = 0
                _decoding = true
                _decodingPath = path
                _decodingUrl = url
                _decodingReqId = reqId
                WallpaperPreview.setPreviewDecoding(true)
                nextImg.source = url
                // Synchronous QQuickPixmapCache hit: `status` stays Image.Ready without firing
                // `onStatusChanged`, so settle immediately.
                if (nextImg.status === Image.Ready)
                    _onDecodeSettled(true)
                else if (nextImg.status === Image.Error)
                    _onDecodeSettled(false)
            }

            function _onDecodeSettled(ok) {
                if (!_decoding)
                    return
                const donePath = _decodingPath
                const doneUrl = _decodingUrl
                const doneReqId = _decodingReqId
                _decoding = false
                _decodingPath = ""
                _decodingUrl = ""
                _decodingReqId = 0

                const hasPending = _pendingUrl !== ""
                const isStale = hasPending
                    || previewWin.targetUrl === ""
                    || doneUrl !== previewWin.targetUrl
                    || doneReqId !== previewWin.targetReqId

                if (isStale) {
                    // Drop stale decode (never crossfade or promote `prevImg`); kick off the
                    // single latest pending target if one is waiting.
                    if (hasPending && previewWin.targetUrl !== "") {
                        const pPath = _pendingPath
                        const pUrl = _pendingUrl
                        const pReqId = _pendingReqId
                        _startDecode(pPath, pUrl, pReqId)
                    } else {
                        WallpaperPreview.setPreviewDecoding(false)
                    }
                    return
                }

                WallpaperPreview.setPreviewDecoding(false)
                if (!ok) {
                    WallpaperPreview.notifyFrameReady(donePath, doneReqId)
                    return
                }
                fadeIn.restart()
            }

            function requestDisplay(path, url, reqId) {
                if (url === "") {
                    fadeIn.stop()
                    _decoding = false
                    _decodingPath = ""
                    _decodingUrl = ""
                    _decodingReqId = 0
                    _pendingPath = ""
                    _pendingUrl = ""
                    _pendingReqId = 0
                    prevImg.source = ""
                    nextImg.source = ""
                    nextImg.opacity = 0
                    WallpaperPreview.setPreviewDecoding(false)
                    return
                }
                if (!_decoding && String(nextImg.source) === url && nextImg.status === Image.Ready) {
                    _pendingPath = ""
                    _pendingUrl = ""
                    _pendingReqId = 0
                    nextImg.opacity = 1
                    prevImg.source = url
                    WallpaperPreview.notifyFrameReady(path, reqId)
                    return
                }
                if (_decoding && nextImg.status === Image.Loading) {
                    // Max 1 in-flight decode: overwrite the single pending slot without
                    // reassigning `nextImg.source` (unless the target is already decoding).
                    if (_decodingUrl === url) {
                        _decodingPath = path
                        _decodingReqId = reqId
                        _pendingPath = ""
                        _pendingUrl = ""
                        _pendingReqId = 0
                    } else {
                        _pendingPath = path
                        _pendingUrl = url
                        _pendingReqId = reqId
                    }
                    return
                }
                _startDecode(path, url, reqId)
            }

            onVisibleChanged: syncBlur()
            onTargetBlurStateChanged: syncBlur()
            onTargetReqIdChanged: requestDisplay(targetPath, targetUrl, targetReqId)
            Component.onCompleted: {
                syncBlur()
                if (targetUrl !== "")
                    requestDisplay(targetPath, targetUrl, targetReqId)
            }

            Item {
                id: backdrop
                anchors.fill: parent
                clip: true
                // During blurred/deblurring phases, ramp opacity over the lower blur range (0..0.35)
                // so the lower-res preview dissolves smoothly into the crisp `awww` wallpaper
                // underneath without a sharpness pop or sharp-under-blur ghosting.
                opacity: (previewWin.targetBlurState !== "none" || previewWin.blurProgress > 0.001)
                    ? Math.min(1, previewWin.blurProgress / 0.35)
                    : 1
                layer.enabled: previewWin.visible && width > 0 && height > 0 && previewWin.blurProgress > 0.001
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 48
                    blur: previewWin.blurProgress
                    autoPaddingEnabled: false
                    paddingRect: Qt.rect(0, 0, 0, 0)
                }

                Image {
                    id: prevImg
                    anchors.fill: parent
                    sourceSize.width: WallpaperPreview.previewDecodeW
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    smooth: true
                    source: ""
                }

                Image {
                    id: nextImg
                    anchors.fill: parent
                    sourceSize.width: WallpaperPreview.previewDecodeW
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    smooth: true
                    opacity: 0
                    source: ""
                    onStatusChanged: {
                        if (!previewWin._decoding)
                            return
                        if (status === Image.Ready)
                            previewWin._onDecodeSettled(true)
                        else if (status === Image.Error)
                            previewWin._onDecodeSettled(false)
                    }
                    NumberAnimation {
                        id: fadeIn
                        target: nextImg
                        property: "opacity"
                        from: 0
                        to: 1
                        duration: 90
                        easing.type: Easing.OutCubic
                        onFinished: {
                            if (previewWin.targetUrl !== ""
                                    && String(nextImg.source) === previewWin.targetUrl
                                    && !previewWin._decoding
                                    && previewWin._pendingUrl === "") {
                                prevImg.source = nextImg.source
                                WallpaperPreview.notifyFrameReady(previewWin.targetPath, previewWin.targetReqId)
                            }
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
        id: root

    screen: PillState.originScreen
    visible: false

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "wallpapers" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-wallpapers"

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    // Switches to a vertical sidebar layout when placed on the left or right edge.
    readonly property bool vertical: UserSettings.wallpaperPos === "left" || UserSettings.wallpaperPos === "right"
    // "carousel" (3-card coverflow) or "grid" (multi-column thumbnail grid).
    property string viewMode: "carousel"
    readonly property bool gridMode: viewMode === "grid"
    // Temporary toggle allowing all wallpapers in the active mode to be browsed under a specific scheme.
    property bool browseAllMode: false

    readonly property int pad: 14
    readonly property int headerH: 26
    readonly property int headerGap: 12
    readonly property int chromeTop: pad + headerH + headerGap
    readonly property int emptyH: 56

    // Coverflow carousel card geometry
    readonly property int cardWidth: vertical ? 232 : 280
    readonly property int cardHeight: vertical ? 136 : 168
    readonly property int thumbDecodeW: Math.round(cardWidth * 1.5)
    readonly property int captionH: vertical ? 22 : 24
    readonly property int carouselStageH: cardHeight + captionH + 24
    readonly property int carouselFullH: chromeTop + carouselStageH + pad

    // Grid view geometry
    readonly property int gridCols: vertical ? 2 : 3
    readonly property int gridActiveCols: Math.max(1, Math.min(gridCols, shown.length))
    readonly property int gridGap: 10
    readonly property int gridMaxRows: vertical ? 4 : 3
    readonly property int gridTileW: vertical ? 136 : 226
    readonly property int gridThumbDecodeW: Math.round(gridTileW * 1.5)
    readonly property int gridThumbH: vertical ? 84 : 132
    readonly property int gridCellH: gridThumbH + 24
    readonly property int gridRowCount: shown.length <= 0 ? 0 : Math.ceil(shown.length / gridActiveCols)
    readonly property int gridVisibleRows: Math.min(gridMaxRows, gridRowCount)
    readonly property int gridStageH: gridRowCount === 0
        ? emptyH
        : (gridVisibleRows * gridCellH + Math.max(0, gridVisibleRows - 1) * gridGap)
    readonly property int gridMaxBandH: Math.min(screenH - 96,
        chromeTop + gridMaxRows * gridCellH + (gridMaxRows - 1) * gridGap + pad)

    readonly property real targetBandWidth: {
        const cap = Math.max(260, screenW - 48)
        if (vertical)
            return Math.min(cap, gridMode
                ? (gridCols * gridTileW + (gridCols - 1) * gridGap + 2 * pad)
                : (cardWidth + 2 * pad + 12))
        if (gridMode) {
            if (shown.length <= 1)
                return Math.min(cap, 380)
            return Math.min(cap, Math.max(380,
                gridActiveCols * gridTileW + (gridActiveCols - 1) * gridGap + 2 * pad))
        }
        if (shown.length <= 1)
            return Math.min(cap, 380)
        if (shown.length === 2)
            return Math.min(cap, 556)
        return Math.min(cap, 748)
    }

    readonly property real targetBandHeight: {
        const cap = Math.max(120, screenH - 96)
        if (shown.length === 0)
            return chromeTop + emptyH + pad
        if (gridMode)
            return Math.min(cap, chromeTop + gridStageH + pad)
        if (vertical) {
            if (shown.length === 1)
                return Math.min(cap, chromeTop + cardHeight + captionH + 16 + pad)
            if (shown.length === 2)
                return Math.min(cap, chromeTop + 340 + pad)
            return Math.min(cap, 620)
        }
        return Math.min(cap, carouselFullH)
    }

    property real bandWidth: targetBandWidth
    Behavior on bandWidth {
        enabled: root.visible
        NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
    }
    property real bandHeight: targetBandHeight
    Behavior on bandHeight {
        enabled: root.visible
        NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
    }
    readonly property real stageH: Math.max(0, bandHeight - chromeTop - pad)

    readonly property string dirPath: Quickshell.env("HOME") + "/Pictures/Wallpapers"

    // 0 = closed, 1 = open
    property real t: 0

    property var wallpapers: []
    // the search: typed straight away, there is no field to focus
    property string query: ""
    // the folder in view: the one the wallpaper in use is in ("wallpaper" is the top level).
    // Choosing a colorscheme picks a wallpaper from its folder, so this follows the scheme.
    // Active wallpaper pool, determined by the current theme mode and active scheme.
    readonly property string modeFolder: lightMode ? "light" : "dark"
    // Active colorscheme id from `schemeFile`; "system" (or unset/removed) opens the pool to every wallpaper.
    property string currentScheme: ""
    readonly property bool isSystemScheme: currentScheme === "" || currentScheme === "system" || Schemes.indexOfId(currentScheme) < 0

    function hasModeFolder(path) {
        const rel = path.substring(root.dirPath.length + 1)
        const parts = rel.split("/")
        return parts.length >= 3 && (parts[1] === "dark" || parts[1] === "light")
    }

    function isInMode(path) {
        const rel = path.substring(root.dirPath.length + 1)
        const parts = rel.split("/")
        return parts.length >= 3 && parts[1] === modeFolder
    }

    readonly property bool canTogglePool: !isSystemScheme
    readonly property bool showingAllMode: isSystemScheme || browseAllMode
    readonly property string group: showingAllMode ? "All" : "Folder"
    readonly property bool inFolder: true

    // Under the System scheme, browse every wallpaper in the active mode (plus uncategorized
    // top-level images); otherwise stay inside the current scheme's folder, falling back to
    // active-mode or all wallpapers when `currentPath` is unset or the scheme folder is empty.
    readonly property var browsed: {
        const list = browse(currentPath)
        if (list.length > 0)
            return list
        const modePool = wallpapers.filter(p => isInMode(p) || !hasModeFolder(p))
        return modePool.length > 0 ? modePool : wallpapers
    }

    readonly property var shown: query === ""
        ? browsed
        : Fuzzy.rank(browsed, query, nameOf)
    // what the carousel shows: the folder, or the matches of the query among all of them,
    // best first
    // an index into `shown`
    property int currentIndex: 0
    property bool _heldRepeat: false
    property int _travelDir: 1
    property bool _warmAllThumbs: false
    onQueryChanged: {
        carousel.snapIndex(0)
    }
    onCurrentIndexChanged: {
        if (visible && !committed && !closing)
            updatePreview()
        if (gridMode && currentIndex >= 0 && currentIndex < shown.length)
            gridView.positionViewAtIndex(currentIndex, GridView.Contain)
    }
    onShownChanged: if (visible && !committed && !closing) updatePreview()

    // Live preview state: zero debounce on navigation (latest-wins + max-1 in-flight decode
    // handled in `previewWin`), plus fixed-capacity LRU neighbor preloading once stepping settles.
    property string _previewPath: ""
    property var themeSnap: null
    property bool modeSnap: false
    property bool committed: false
    property bool closing: false

    // Fixed-slot LRU cache for neighbor preloading (never destroys/recreates Repeater delegates).
    property var _previewLru: PreviewLru.create(PreviewLru.DEFAULT_CAPACITY)
    property var preloadSlots: PreviewLru.slotKeys(_previewLru)
    property bool _neighborWarmPending: false

    Timer {
        id: neighborWarmTimer
        interval: 120
        onTriggered: root.flushNeighborPreload()
    }

    Connections {
        target: WallpaperPreview
        function onPreviewDecodingChanged() {
            if (!WallpaperPreview.previewDecoding && root._neighborWarmPending)
                root.flushNeighborPreload()
        }
    }

    function scheduleNeighborPreload() {
        if (!visible || committed || closing || shown.length === 0)
            return
        _neighborWarmPending = true
        neighborWarmTimer.restart()
    }

    function warmNextInDirection() {
        if (!visible || committed || closing || shown.length === 0 || WallpaperPreview.previewDecoding)
            return
        const nextIdx = currentIndex + _travelDir
        if (nextIdx < 0 || nextIdx >= shown.length)
            return
        const nextPath = shown[nextIdx] ?? ""
        if (nextPath === "")
            return
        const res = PreviewLru.touch(_previewLru, nextPath)
        if (!res.hit && res.index >= 0)
            preloadSlots = PreviewLru.slotKeys(_previewLru)
    }

    function flushNeighborPreload() {
        if (!visible || committed || closing || shown.length === 0) {
            _neighborWarmPending = false
            return
        }
        // Never starve the single active preview decode.
        if (WallpaperPreview.previewDecoding)
            return
        _neighborWarmPending = false
        if (_heldRepeat) {
            // During fast scrolling, warm only the immediate next step in travel direction
            // once the current frame settles so preview decodes stay ahead without thrashing.
            warmNextInDirection()
            return
        }
        const res = PreviewLru.warmNeighbors(_previewLru, shown, currentIndex, 2)
        preloadSlots = res.slotKeys
    }

    function updatePreview() {
        if (!visible || committed || closing)
            return
        const path = shown[currentIndex] ?? ""
        if (path === "")
            return
        // Avoid overwriting theme before the user browses away from currentPath.
        if (path === currentPath && _previewPath === "" && lightMode === modeSnap) {
            scheduleNeighborPreload()
            return
        }
        _previewPath = path
        WallpaperPreview.show(path, currentIndex)
        previewColorsFor(path)
        if (_heldRepeat) {
            if (WallpaperPreview.previewDecoding)
                _neighborWarmPending = true
            else
                warmNextInDirection()
        } else {
            scheduleNeighborPreload()
        }
    }

    // Resolves the static scheme id for a wallpaper path (never falls back to pixel derivation).
    function resolveSchemeId(path) {
        if (isSystemScheme)
            return "system"
        const folder = schemeOf(path)
        if (folder !== "" && Schemes.indexOfId(folder) >= 0)
            return folder
        if (currentScheme !== "" && Schemes.indexOfId(currentScheme) >= 0)
            return currentScheme
        return "system"
    }

    // Previews colors using the exact same scheme resolution logic as `apply()`.
    function previewColorsFor(path) {
        const targetScheme = resolveSchemeId(path)
        const idx = Schemes.indexOfId(targetScheme)
        if (idx < 0)
            return
        const scheme = Schemes.SCHEMES[idx]
        const result = Schemes.variantFor(scheme, lightMode)
        if (result)
            Theme.applyPreview(result.palette, Schemes.isLightVariant(scheme, lightMode))
    }

    // the wallpaper in use. It is written to a file when one is applied, so that it
    // survives a reboot and the picker opens on it and not on the first of the list.
    property string currentPath: ""
    readonly property string stateFile: Quickshell.env("HOME") + "/.local/state/lumin/wallpaper-current"
    // the colorscheme in use; applying a wallpaper makes it "wallpaper" or the subfolder name
    readonly property string schemeFile: Quickshell.env("HOME") + "/.local/state/lumin/colorscheme-current"
    readonly property string modeFile: Quickshell.env("HOME") + "/.local/state/lumin/colorscheme-mode"
    property bool lightMode: Theme.light
    Connections {
        target: root

        function onLightModeChanged() {
            if (root.closing)
                return
            if (!root.visible)
                root.focusCurrent()
            else {
                const at = root.shown.indexOf(root.currentPath)
                carousel.snapIndex(at >= 0 ? at : 0)
            }
        }
    }

    FileView {
        path: root.modeFile
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const m = text().trim()
            if (m === "light" || m === "dark")
                root.lightMode = m === "light"
        }
    }

    // Watches the active scheme id so System keeps its full wallpaper pool and is not
    // overwritten by a wallpaper's parent scheme folder when applying a new image.
    FileView {
        path: root.schemeFile
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            root.currentScheme = text().trim()
            if (!root.visible)
                root.focusCurrent()
        }
    }
    property bool randomPending: false

    // Coverflow scale curve: 1.0 (hero) -> 0.84 (±1 flank) -> 0.70 (±2 peek) -> 0.58 (outer).
    function scaleAt(u) {
        const a = Math.abs(u)
        if (a <= 1)
            return 1.0 - 0.16 * a
        if (a <= 2)
            return 0.84 - 0.14 * (a - 1)
        return Math.max(0.58, 0.70 - 0.12 * (a - 2))
    }

    // Centre-to-centre coverflow pitch: horizontal flanks tuck subtly behind the hero card,
    // while vertical flanks preserve caption legibility below each card.
    function pitch(k) {
        if (vertical) {
            const cellSpan = cardHeight + captionH
            if (k === 0) return cellSpan * 0.95
            if (k === 1) return cellSpan * 0.82
            return cellSpan * 0.72
        }
        if (k === 0) return cardWidth * 0.83
        if (k === 1) return cardWidth * 0.70
        return cardWidth * 0.62
    }

    // Offset along the active axis for a card `u` slots from centre; fractional u interpolates.
    function offsetFor(u) {
        const a = Math.abs(u)
        const whole = Math.floor(a)
        let total = 0
        for (let j = 0; j < whole; j++)
            total += pitch(j)
        return Math.sign(u) * (total + (a - whole) * pitch(whole))
    }

    // "/x/y/name.png" -> "name"
    function nameOf(path) {
        if (!path || typeof path !== "string")
            return ""
        return path.split("/").pop().replace(/\.[^.]+$/, "")
    }

    // Extracts the parent folder name as the scheme if it's nested under wallpapers/
    function schemeOf(path) {
        if (!path || typeof path !== "string")
            return ""
        const rel = path.substring(root.dirPath.length + 1)
        const parts = rel.split("/")

        return parts.length >= 3 ? parts[0] : ""
    }
    function browse(current) {
        if (showingAllMode || !current)
            return wallpapers.filter(p => isInMode(p) || !hasModeFolder(p))
        const scheme = schemeOf(current)
        return wallpapers.filter(p =>
            schemeOf(p) === scheme && isInMode(p)
        )
    }

    function togglePreviewMode() {
        if (FocusMode.active)
            return
        root.lightMode = !root.lightMode
        const at = root.shown.indexOf(root.currentPath)
        const targetIdx = at >= 0 ? at : 0
        carousel.snapIndex(targetIdx)
        if (gridMode && root.shown.length > 0)
            Qt.callLater(() => gridView.positionViewAtIndex(targetIdx, GridView.Contain))
        Sounds.play("toggle")
        updatePreview()
    }

    function togglePool() {
        if (!canTogglePool)
            return
        const keep = shown[currentIndex]
        browseAllMode = !browseAllMode
        const at = shown.indexOf(keep)
        const targetIdx = at >= 0 ? at : 0
        carousel.snapIndex(targetIdx)
        scheduleNeighborPreload()
        Sounds.play("toggle")
    }

    function toggleViewMode() {
        viewMode = gridMode ? "carousel" : "grid"
        Sounds.play("toggle")
        if (gridMode && currentIndex >= 0 && currentIndex < shown.length)
            Qt.callLater(() => gridView.positionViewAtIndex(currentIndex, GridView.Contain))
        else if (!gridMode)
            carousel.snapIndex(currentIndex)
    }

    // the whole list, on the wallpaper in use
    function focusCurrent() {
        query = ""
        const list = browse(currentPath)
        const i = list.indexOf(currentPath)
        currentIndex = i >= 0 ? i : Math.min(currentIndex, Math.max(0, list.length - 1))
    }

    // the list and the wallpaper in use are read at start, so the first opening is not
    // the one that has to load them
    Component.onCompleted: lister.running = true

    FileView {
        path: root.stateFile
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            root.currentPath = text().trim()
            if (!root.visible)
                root.focusCurrent()
        }
    }

    // the folder is rescanned once the card has grown, not while it grows: starting the
    // scan during the morph made the opening stutter
    onVisibleChanged: {
        if (visible)
            keyHost.forceActiveFocus()
    }

    // Mutual exclusion: close when another overlay opens or the screen locks.
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "wallpapers" && root.visible)
                root.close()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                root.close()
        }
    }

    function openPicker() {
        if (FocusMode.active)
            return
        neighborWarmTimer.stop()
        _neighborWarmPending = false
        _previewPath = ""
        _heldRepeat = false
        _travelDir = 1
        _warmAllThumbs = false
        lastMove = 0
        themeSnap = Theme.snapshot()
        modeSnap = root.lightMode
        committed = false
        closing = false
        browseAllMode = false
        focusCurrent()
        if (!PillState.claim("wallpapers")) {
            themeSnap = null
            return
        }
        WallpaperPreview.beginSession(root.currentPath !== ""
            ? root.currentPath
            : (root.shown[root.currentIndex] ?? ""), root.currentIndex)
        Sounds.play("open")
        visible = true
        scheduleNeighborPreload()
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function close() {
        if (!visible || closing)
            return
        closing = true
        neighborWarmTimer.stop()
        _neighborWarmPending = false
        _previewPath = ""
        _heldRepeat = false
        _travelDir = 1
        _warmAllThumbs = false
        lastMove = 0
        if (!committed) {
            root.lightMode = modeSnap
            if (themeSnap !== null)
                Theme.restore(themeSnap)
            WallpaperPreview.cancelSession()
        }
        themeSnap = null
        committed = false
        Sounds.play("close")
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    function toggle() {
        if (FocusMode.active) {
            close()
            return
        }
        if (visible && !closing && PillState.owner === "wallpapers") {
            close()
        } else {
            openPicker()
        }
    }

    function writeStateAtomic(path, value) {
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$(dirname \"$2\")\" && tmp=\"$2.tmp.$$\" && printf '%s\\n' \"$1\" > \"$tmp\" && mv -f \"$tmp\" \"$2\" || rm -f \"$2.tmp.$$\"",
            "sh", value, path
        ])
    }

    // Applies `path` with the resolved static scheme (works silently for headless IPC too).
    function apply(path) {
        if (FocusMode.active || !path)
            return
        const targetScheme = resolveSchemeId(path)
        const idx = Schemes.indexOfId(targetScheme)
        if (idx < 0)
            return
        const scheme = Schemes.SCHEMES[idx]
        const result = Schemes.variantFor(scheme, root.lightMode)
        if (!result)
            return

        const isLight = Schemes.isLightVariant(scheme, root.lightMode)
        const modeName = isLight ? "light" : "dark"
        neighborWarmTimer.stop()
        _neighborWarmPending = false
        root.committed = true
        const prevSnap = root.themeSnap !== null ? root.themeSnap : Theme.snapshot()
        root.themeSnap = null
        root.lightMode = isLight
        Theme.applyPreview(result.palette, isLight)
        WallpaperPreview.commit(
            path,
            ["wallpaper-theme", isLight ? "--light" : "--dark", path]
                .concat(result.palette).concat(result.ansi),
            prevSnap
        )

        Sounds.play("apply")
        root.currentPath = path
        writeStateAtomic(root.modeFile, modeName)
        writeStateAtomic(root.stateFile, path)
        writeStateAtomic(root.schemeFile, targetScheme)
        root.close()
    }

    function applyRandom() {
        if (FocusMode.active)
            return
        randomPending = true
        lister.running = true
    }

    // Quickshell IPC Handler
    IpcHandler {
        target: "wallpapers"
        function toggle(): void { root.toggle() }
        function random(): void { root.applyRandom() }
        function set(path: string): void { root.apply(path) }
    }

    // grows the card from the pill (t=0) into the band (t=1); on the way back
    // it hides the window and releases the pill
    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
        easing.type: to > 0.5 ? (frame.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                root.closing = false
                if (PillState.owner === "wallpapers")
                    PillState.owner = ""
                root.browseAllMode = false
                root.focusCurrent()
            } else {
                root._warmAllThumbs = true
                root.scheduleNeighborPreload()
                lister.running = true
            }
        }
    }

    property var _found: []
    Process {
        id: lister
        command: ["sh", "-c",
          "find -L \"" + root.dirPath + "\" -type f " +
          "\\( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \\) | sort"]
        stdout: SplitParser {
            onRead: line => { if (line.trim() !== "") root._found.push(line.trim()) }
        }
        onRunningChanged: {
            if (running) {
                root._found = []
            } else {
                // a new array rebuilds every card and reloads every thumbnail, so the list
                // is only replaced when the folder changed, and the selection stays on its file
                if (root._found.join("\n") !== root.wallpapers.join("\n")) {
                    const keep = root.shown[root.currentIndex]
                    root.wallpapers = root._found
                    const at = root.shown.indexOf(keep)
                    root.currentIndex = at >= 0 ? at : 0
                }
                root.currentIndex = Math.min(root.currentIndex, Math.max(0, root.shown.length - 1))
                if (!root.visible)
                    root.focusCurrent()
                if (root.randomPending) {
                    root.randomPending = false
                    // inside the folder in view: exclude currentPath when alternatives exist
                    const all = root.browsed
                    const pool = all.length > 1 ? all.filter(p => p !== root.currentPath) : all
                    if (pool.length > 0)
                        root.apply(pool[Math.floor(Math.random() * pool.length)])
                }
            }
        }
    }

    // Input cooldown (zero debounce): held repeats pace to one step per `repeatGap` ms
    // (~7.7 steps/sec) so async preview/thumbnail decoding stays in lockstep, while manual
    // taps apply a tiny `tapCooldown` so rapid mashing doesn't flood decodes (fresh presses
    // after >= tapCooldown always step immediately).
    readonly property int repeatGap: 130
    readonly property int tapCooldown: 65
    property double lastMove: 0

    function moveBy(delta, repeat) {
        const now = Date.now()
        if (now - lastMove < (repeat ? repeatGap : tapCooldown))
            return
        const next = currentIndex + delta
        if (next < 0 || next > shown.length - 1)
            return
        if (delta !== 0)
            _travelDir = delta > 0 ? 1 : -1
        if (repeat)
            _heldRepeat = true
        lastMove = now
        currentIndex = next
        Sounds.play("slide")
    }

    // 2D vertical stepping in Grid mode (clamps onto a partial final row instead of stalling).
    function moveRow(deltaRows, repeat) {
        const now = Date.now()
        if (now - lastMove < (repeat ? repeatGap : tapCooldown))
            return
        if (shown.length === 0)
            return
        const cols = gridActiveCols
        const lastRow = Math.floor((shown.length - 1) / cols)
        const curRow = Math.floor(currentIndex / cols)
        let next
        if (deltaRows > 0) {
            if (curRow >= lastRow)
                return
            next = Math.min(shown.length - 1, currentIndex + cols)
        } else {
            if (curRow <= 0)
                return
            next = Math.max(0, currentIndex - cols)
        }
        if (next === currentIndex)
            return
        if (deltaRows !== 0)
            _travelDir = deltaRows > 0 ? 1 : -1
        if (repeat)
            _heldRepeat = true
        lastMove = now
        currentIndex = next
        Sounds.play("slide")
    }

    // Keyboard: letters go into the search; arrows/Ctrl+hjkl move, Tab/Ctrl+g toggles Carousel/Grid,
    // Ctrl+a toggles folder/all-mode pool, Enter applies, Esc clears search then closes.
    Item {
        id: keyHost
        anchors.fill: parent
        focus: true

        Keys.onPressed: event => {
            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
            const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
            const shift = (event.modifiers & Qt.ShiftModifier) !== 0
            if (event.key === Qt.Key_Escape) {
                if (root.query !== "") {
                    // back to the pool in view, still on the wallpaper that was picked
                    const keep = root.shown[root.currentIndex]
                    root.query = ""
                    carousel.snapIndex(Math.max(0, root.browsed.indexOf(keep)))
                } else {
                    root.close()
                }
            } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab || (ctrl && event.key === Qt.Key_G)) {
                root.toggleViewMode()
            } else if (ctrl && (event.key === Qt.Key_M || event.key === Qt.Key_T)) {
                root.togglePreviewMode()
            } else if (ctrl && event.key === Qt.Key_A) {
                root.togglePool()
            } else if (ctrl && event.key === Qt.Key_Y && root.shown.length > 0) {
                const path = root.shown[root.currentIndex]
                if (path) {
                    if (shift) TrayService.copyPaths([path])
                    else TrayService.copyFiles([path])
                    root.close()
                }
            } else if (ctrl && event.key === Qt.Key_R) {
                root.applyRandom()
            } else if (root.gridMode && (event.key === Qt.Key_Up || (ctrl && event.key === Qt.Key_K))) {
                root.moveRow(-1, event.isAutoRepeat)
            } else if (root.gridMode && (event.key === Qt.Key_Down || (ctrl && event.key === Qt.Key_J))) {
                root.moveRow(1, event.isAutoRepeat)
            } else if (root.gridMode && (event.key === Qt.Key_Left || (ctrl && (event.key === Qt.Key_H || event.key === Qt.Key_P)))) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if (root.gridMode && (event.key === Qt.Key_Right || (ctrl && (event.key === Qt.Key_L || event.key === Qt.Key_N)))) {
                root.moveBy(1, event.isAutoRepeat)
            } else if (!root.gridMode && ctrl && (event.key === Qt.Key_P || event.key === Qt.Key_H || event.key === Qt.Key_K)) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if (!root.gridMode && ctrl && (event.key === Qt.Key_N || event.key === Qt.Key_L || event.key === Qt.Key_J)) {
                root.moveBy(1, event.isAutoRepeat)
            } else if (event.key === Qt.Key_Home && root.shown.length > 0) {
                if (root.currentIndex !== 0) {
                    root.currentIndex = 0
                    Sounds.play("slide")
                }
            } else if (event.key === Qt.Key_End && root.shown.length > 0) {
                if (root.currentIndex !== root.shown.length - 1) {
                    root.currentIndex = root.shown.length - 1
                    Sounds.play("slide")
                }
            } else if (event.key === Qt.Key_Backspace) {
                root.query = ctrl
                    ? root.query.replace(/[\s\-_\/]+$/, "").replace(/[^\s\-_\/]+$/, "")
                    : root.query.slice(0, -1)
            } else if (!root.gridMode && ((!root.vertical && event.key === Qt.Key_Left) || (root.vertical && event.key === Qt.Key_Up))) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if (!root.gridMode && ((!root.vertical && event.key === Qt.Key_Right) || (root.vertical && event.key === Qt.Key_Down))) {
                root.moveBy(1, event.isAutoRepeat)
            } else if (enter) {
                if (root.shown.length > 0)
                    root.apply(root.shown[root.currentIndex])
            } else if (!ctrl && event.text.length > 0 && event.text.charCodeAt(0) >= 0x20) {
                root.query += event.text
            } else {
                return
            }
            event.accepted = true
        }

        Keys.onReleased: event => {
            if (event.isAutoRepeat || !root._heldRepeat)
                return
            const k = event.key
            if (k === Qt.Key_Left || k === Qt.Key_Right || k === Qt.Key_Up || k === Qt.Key_Down
                    || k === Qt.Key_H || k === Qt.Key_J || k === Qt.Key_K || k === Qt.Key_L
                    || k === Qt.Key_P || k === Qt.Key_N || k === Qt.Key_Control) {
                root._heldRepeat = false
                root.scheduleNeighborPreload()
            }
        }
    }

    // Click outside the picker closes it.
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    // Fixed-capacity LRU neighbor preload slots (stable delegates, never destroyed/recreated
    // on stepping) sharing `WallpaperPreview.previewDecodeW` for instant QQuickPixmapCache hits.
    Repeater {
        model: PreviewLru.DEFAULT_CAPACITY
        Image {
            required property int index
            readonly property string slotPath: root.preloadSlots[index] ?? ""
            width: 1
            height: 1
            opacity: 0
            asynchronous: true
            cache: true
            sourceSize.width: WallpaperPreview.previewDecodeW
            source: root.visible && !root.committed && !root.closing && slotPath !== ""
                ? ("file://" + slotPath) : ""
        }
    }

    PanelFrame {
        id: frame
        position: UserSettings.wallpaperPos
        contentW: root.bandWidth
        contentH: root.bandHeight
        anchorH: root.vertical ? 0 : (root.gridMode ? root.gridMaxBandH : root.carouselFullH)
        progress: root.t

        // Header: search prompt + caret on the left; counter, scope toggle, shuffle & view switcher on the right.
        Item {
            id: header
            x: root.pad
            y: root.pad
            width: Math.max(0, parent.width - 2 * root.pad)
            height: root.headerH

            Text {
                id: glass
                anchors.verticalCenter: parent.verticalCenter
                text: "󰍉"
                color: Theme.fgFaint
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconLg
            }
            Text {
                id: typed
                anchors.left: glass.right
                anchors.leftMargin: 10
                anchors.right: actions.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: root.query !== "" ? root.query : "Search wallpapers…"
                elide: Text.ElideRight
                color: root.query !== "" ? Theme.fg : Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(13)
            }
            // The caret: after the query text, or at the start of the placeholder.
            Rectangle {
                x: typed.x + (root.query !== "" ? Math.min(typed.contentWidth, typed.width) + 1 : -1)
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 14
                color: Theme.accent
            }

            Row {
                id: actions
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: root.vertical && !root.gridMode ? 5 : 6

                // Tabular match counter (moved into header now that every card carries its own caption).
                Text {
                    id: count
                    anchors.verticalCenter: parent.verticalCenter
                    text: (root.shown.length > 0 ? root.currentIndex + 1 : 0) + "/" + root.shown.length
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(11)
                    font.features: ({ "tnum": 1 })
                }

                // Light/Dark live-preview mode pill (Ctrl+m / Ctrl+t).
                Rectangle {
                    id: modePill
                    readonly property bool compactIcon: root.vertical && !root.gridMode
                    anchors.verticalCenter: parent.verticalCenter
                    width: compactIcon ? 24 : (modePillLabel.implicitWidth + 14)
                    height: 22
                    radius: Theme.r(7)
                    color: modePillMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.07)
                    Behavior on color { ColorAnimation { duration: 110 } }

                    Text {
                        id: modePillLabel
                        anchors.centerIn: parent
                        text: modePill.compactIcon
                            ? (root.lightMode ? "󰖨" : "󰖔")
                            : (root.lightMode ? "Light" : "Dark")
                        color: modePillMa.containsMouse ? Theme.fg : Theme.fgMuted
                        font.family: modePill.compactIcon ? Theme.fontFamily : Theme.fontFamilySans
                        font.pixelSize: modePill.compactIcon ? Theme.fs(12) : Theme.fs(10)
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    MouseArea {
                        id: modePillMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePreviewMode()
                        Accessible.role: Accessible.Button
                        Accessible.name: root.lightMode ? "Switch to dark mode" : "Switch to light mode"
                    }
                }

                // Scope / pool pill: toggles between active scheme folder and all wallpapers in current mode.
                Rectangle {
                    id: poolPill
                    visible: root.canTogglePool
                    readonly property bool compactIcon: root.vertical && !root.gridMode
                    anchors.verticalCenter: parent.verticalCenter
                    width: compactIcon ? 24 : (poolLabel.implicitWidth + 14)
                    height: 22
                    radius: Theme.r(7)
                    color: root.browseAllMode
                        ? Qt.alpha(Theme.accent, poolMa.containsMouse ? 0.28 : 0.20)
                        : (poolMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.07))
                    Behavior on color { ColorAnimation { duration: 110 } }

                    Text {
                        id: poolLabel
                        anchors.centerIn: parent
                        text: poolPill.compactIcon ? "󰉋" : root.group
                        color: root.browseAllMode ? Theme.accent
                            : (poolMa.containsMouse ? Theme.fg : Theme.fgMuted)
                        font.family: poolPill.compactIcon ? Theme.fontFamily : Theme.fontFamilySans
                        font.pixelSize: poolPill.compactIcon ? Theme.fs(12) : Theme.fs(10)
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    MouseArea {
                        id: poolMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.togglePool()
                        Accessible.role: Accessible.Button
                        Accessible.name: root.browseAllMode ? "Browse scheme wallpaper folder" : "Browse all wallpapers in current mode"
                    }
                }

                // Shuffle button inside a matching tonal pill.
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 24
                    height: 22
                    radius: Theme.r(7)
                    color: shuffleMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.07)
                    Behavior on color { ColorAnimation { duration: 110 } }

                    Text {
                        anchors.centerIn: parent
                        text: "󰒝"
                        color: shuffleMa.containsMouse ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    MouseArea {
                        id: shuffleMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyRandom()
                        Accessible.role: Accessible.Button
                        Accessible.name: "Random wallpaper"
                    }
                }

                // Segmented Carousel / Grid switcher (matching MusicPanel's view toggle grammar).
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 48
                    height: 22
                    radius: Theme.r(7)
                    color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)

                    Row {
                        anchors.fill: parent
                        anchors.margins: 2
                        spacing: 2

                        // Carousel view button (geometric 3-card coverflow glyph)
                        Rectangle {
                            width: 21
                            height: parent.height
                            radius: Theme.r(5)
                            color: !root.gridMode ? Theme.accent
                                : (carBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.10) : "transparent")
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Row {
                                anchors.centerIn: parent
                                spacing: 1.5
                                readonly property color glyphCol: !root.gridMode ? Theme.onAccent
                                    : (carBtnMa.containsMouse ? Theme.fg : Theme.fgMuted)

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 2
                                    height: 6
                                    radius: 1
                                    color: parent.glyphCol
                                    opacity: 0.7
                                }
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 5
                                    height: 9
                                    radius: 1.5
                                    color: parent.glyphCol
                                }
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 2
                                    height: 6
                                    radius: 1
                                    color: parent.glyphCol
                                    opacity: 0.7
                                }
                            }

                            MouseArea {
                                id: carBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: if (root.gridMode) root.toggleViewMode()
                                Accessible.role: Accessible.Button
                                Accessible.name: "Carousel view"
                            }
                        }

                        // Grid view button
                        Rectangle {
                            width: 21
                            height: parent.height
                            radius: Theme.r(5)
                            color: root.gridMode ? Theme.accent
                                : (gridBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.10) : "transparent")
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Text {
                                anchors.centerIn: parent
                                text: "󰕰"
                                color: root.gridMode ? Theme.onAccent
                                    : (gridBtnMa.containsMouse ? Theme.fg : Theme.fgMuted)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                            }

                            MouseArea {
                                id: gridBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: if (!root.gridMode) root.toggleViewMode()
                                Accessible.role: Accessible.Button
                                Accessible.name: "Grid view"
                            }
                        }
                    }
                }
            }
        }

        // Thin rule separating header from the carousel / grid stage.
        Rectangle {
            x: header.x
            y: header.y + root.headerH + 6
            width: header.width
            height: 1
            color: Qt.alpha(Theme.fg, 0.08)
        }

        // Empty search state (shared across Carousel and Grid modes).
        Item {
            visible: root.shown.length === 0
            x: root.pad
            y: root.chromeTop
            width: Math.max(0, parent.width - 2 * root.pad)
            height: root.stageH

            Text {
                anchors.centerIn: parent
                text: root.query !== "" ? "Nothing matches" : "No wallpapers found"
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }
        }

        // ── Coverflow Carousel (horizontal on top/bottom/center, vertical sidebar on left/right) ──
        Item {
            id: carousel
            visible: !root.gridMode && root.shown.length > 0
            x: root.pad
            y: root.chromeTop
            width: Math.max(0, parent.width - 2 * root.pad)
            height: root.stageH
            clip: true

            property bool animatePos: true
            property real pos: root.currentIndex
            Behavior on pos {
                enabled: root.visible && carousel.animatePos
                NumberAnimation {
                    id: posAnim
                    duration: 170
                    easing.type: Easing.OutCubic
                }
            }

            // Single shared rounded-rect mask & shadow source kept warm while the carousel is open
            // so per-card MultiEffects never bind an uninitialized mask texture provider (`Texture t1`).
            Item {
                id: carouselThumbMask
                width: root.cardWidth
                height: root.cardHeight
                visible: false
                layer.enabled: root.visible && !root.gridMode && width > 0 && height > 0

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.r(14)
                    color: "white"
                }
            }

            Rectangle {
                id: carouselHeroShadowSource
                width: root.cardWidth
                height: root.cardHeight
                radius: Theme.r(14)
                color: Theme.bg
                visible: false
                layer.enabled: Theme.shadow && root.visible && !root.gridMode && width > 0 && height > 0
            }

            // Jumps `pos` directly (preserving its declarative binding) when switching
            // search results, pools, or view modes so the match never flies in from offscreen.
            function snapIndex(idx) {
                posAnim.stop()
                animatePos = false
                root.currentIndex = idx
                pos = Qt.binding(() => root.currentIndex)
                animatePos = true
            }

            // Smooth focal center shift when filtered to exactly 2 matches so both cards stay
            // symmetrically framed inside the narrowed 2-card stage without clipping.
            readonly property real twoCardShift: root.shown.length === 2
                ? (pos - 0.5) * 2 * (root.vertical ? 69 : 105)
                : 0

            WheelHandler {
                property real sum: 0
                onWheel: event => {
                    const delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x
                    sum += delta
                    if (Math.abs(sum) < 120)
                        return
                    root.moveBy(sum < 0 ? 1 : -1, false)
                    sum = 0
                }
            }

            Repeater {
                model: !root.gridMode ? root.shown : []

                Item {
                    id: cell
                    required property int index
                    required property string modelData

                    readonly property real d: cell.index - carousel.pos
                    readonly property real absD: Math.abs(d)
                    readonly property bool current: root.currentIndex === cell.index
                    readonly property real heroFactor: Math.max(0, 1 - absD * 1.4)
                    readonly property int _ahead: (cell.index - root.currentIndex) * root._travelDir
                    // Pre-warm the initial visible coverflow window (±2) while closed so opening
                    // shows crisp thumbnails immediately. During rapid key holds, bias lookahead
                    // in the direction of travel (+10 ahead / -4 behind) so the centered card never
                    // hits a cold placeholder without triggering a full-folder decode storm.
                    readonly property bool thumbActive: root.visible
                        ? (root._heldRepeat
                            ? ((_ahead >= -4 && _ahead <= 10) || Math.abs(cell.index - carousel.pos) <= 3)
                            : ((root._warmAllThumbs && !WallpaperPreview.previewDecoding && root.shown.length <= 64)
                                || Math.abs(cell.index - root.currentIndex) <= 8
                                || Math.abs(cell.index - carousel.pos) <= 8))
                        : (!root.closing && !root.gridMode && root.shown.length > 0
                            && Math.abs(cell.index - root.currentIndex) <= 2)
                    // Subtle podium lift in horizontal mode: hero rises gently above tucked flanks.
                    readonly property real liftY: root.vertical ? 0 : (-5 + Math.min(1, absD) * 10)
                    readonly property real baseOpacity: absD > 2.5 ? 0
                        : absD <= 1 ? (1.0 - 0.48 * absD)
                        : absD <= 2 ? (0.52 - 0.34 * (absD - 1))
                        : Math.max(0, 0.18 * (1 - (absD - 2) / 0.5))
                    property real hoverBoost: !current && mouse.containsMouse ? 0.18 : 0
                    Behavior on hoverBoost { NumberAnimation { duration: 110 } }

                    width: root.cardWidth
                    height: root.cardHeight + root.captionH
                    z: 100 - absD * 30
                    x: root.vertical
                        ? (carousel.width - width) / 2
                        : (carousel.width / 2 - width / 2 + root.offsetFor(d) + carousel.twoCardShift)
                    y: root.vertical
                        ? (carousel.height / 2 - height / 2 + root.offsetFor(d) + carousel.twoCardShift)
                        : ((carousel.height - height) / 2 + liftY)
                    scale: root.scaleAt(d)
                    opacity: baseOpacity > 0 ? Math.min(1, baseOpacity + hoverBoost) : 0
                    visible: opacity > 0.01

                    MultiEffect {
                        readonly property bool active: Theme.shadow && cell.visible && cell.heroFactor > 0.01
                            && thumbImg.status === Image.Ready && carouselHeroShadowSource.layer.enabled
                            && cell.width > 0 && cell.height > 0
                        visible: active
                        opacity: cell.heroFactor * thumbImg.opacity
                        source: active ? carouselHeroShadowSource : null
                        x: 0
                        y: 0
                        width: root.cardWidth
                        height: root.cardHeight
                        autoPaddingEnabled: true
                        shadowEnabled: true
                        shadowColor: "#000000"
                        shadowOpacity: Theme.light ? 0.24 : 0.52
                        shadowBlur: 0.72
                        blurMax: 24
                        shadowVerticalOffset: 6
                    }

                    Rectangle {
                        id: thumbBox
                        x: 0
                        y: 0
                        width: root.cardWidth
                        height: root.cardHeight
                        radius: Theme.r(14)
                        color: Theme.softSkin ? Theme.surfaceElevated : Theme.mix(Theme.bg, Theme.fg, 0.08)

                        // Calm tonal fallback while a cold thumbnail decodes from disk.
                        Text {
                            anchors.centerIn: parent
                            visible: thumbImg.status !== Image.Ready
                            text: "󰋩"
                            color: Theme.fgFaint
                            opacity: 0.32
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(24)
                        }

                        Image {
                            id: thumbImg
                            property bool _wasLoading: false
                            anchors.fill: parent
                            source: cell.thumbActive ? ("file://" + cell.modelData) : ""
                            sourceSize.width: root.thumbDecodeW
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            smooth: true
                            mipmap: true
                            visible: status === Image.Ready
                            onSourceChanged: _wasLoading = false
                            onStatusChanged: {
                                if (status === Image.Loading)
                                    _wasLoading = true
                                else if (status === Image.Null)
                                    _wasLoading = false
                            }
                            opacity: status === Image.Ready ? 1 : 0
                            Behavior on opacity {
                                enabled: thumbImg._wasLoading && thumbImg.status === Image.Ready
                                NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                            }
                            layer.enabled: cell.visible && status === Image.Ready
                                && carouselThumbMask.layer.enabled && width > 0 && height > 0
                            layer.effect: MultiEffect {
                                maskEnabled: true
                                maskSource: carouselThumbMask
                            }
                        }

                        // Subtle contrast rim (replaces heavy colored box cutting into artwork).
                        Rectangle {
                            anchors.fill: parent
                            radius: thumbBox.radius
                            color: "transparent"
                            border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
                            border.color: Theme.outlined ? Theme.outlineColor
                                : Qt.alpha(Theme.fg, cell.current ? 0.20 : 0.08)
                        }

                        MouseArea {
                            id: mouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (root.currentIndex !== cell.index) {
                                    root.currentIndex = cell.index
                                    Sounds.play("slide")
                                } else {
                                    root.apply(cell.modelData)
                                }
                            }
                            Accessible.role: Accessible.Button
                            Accessible.name: root.nameOf(cell.modelData)
                        }
                    }

                    // Per-card centered filename directly below each thumbnail.
                    Text {
                        x: 6
                        y: root.cardHeight + 6
                        width: root.cardWidth - 12
                        height: root.captionH - 6
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: root.nameOf(cell.modelData)
                        color: cell.absD < 0.45 ? Theme.fg : Theme.fgFaint
                        opacity: cell.absD > 1.5 ? 0 : Math.max(0, 1 - Math.max(0, cell.absD - 0.5) * 0.8)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: cell.absD < 0.45 ? Font.Medium : Font.Normal
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                }
            }

            // Light edge vignettes (subtle enough that flanking cards remain crisp and legible).
            Rectangle {
                z: 200
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * 0.11
                visible: !root.vertical && !Theme.transparent && root.shown.length >= 3
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0.92) }
                    GradientStop { position: 0.5; color: Qt.alpha(frame.fillColor, 0.40) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0) }
                }
            }
            Rectangle {
                z: 200
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * 0.11
                visible: !root.vertical && !Theme.transparent && root.shown.length >= 3
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0) }
                    GradientStop { position: 0.5; color: Qt.alpha(frame.fillColor, 0.40) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0.92) }
                }
            }

            Rectangle {
                z: 200
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: parent.height * 0.12
                visible: root.vertical && !Theme.transparent && root.shown.length >= 3
                gradient: Gradient {
                    orientation: Gradient.Vertical
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0.92) }
                    GradientStop { position: 0.5; color: Qt.alpha(frame.fillColor, 0.40) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0) }
                }
            }
            Rectangle {
                z: 200
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height * 0.12
                visible: root.vertical && !Theme.transparent && root.shown.length >= 3
                gradient: Gradient {
                    orientation: Gradient.Vertical
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0) }
                    GradientStop { position: 0.5; color: Qt.alpha(frame.fillColor, 0.40) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0.92) }
                }
            }
        }

        // ── Multi-Column Grid View (toggled via Tab / Ctrl+g or header switch) ──
        Item {
            visible: root.gridMode && root.shown.length > 0
            x: 0
            y: root.chromeTop
            width: parent.width
            height: root.stageH
            clip: true

            // Shared rounded-rect mask FBO for all grid tiles.
            Item {
                id: gridThumbMask
                width: root.gridTileW
                height: root.gridThumbH
                visible: false
                layer.enabled: root.visible && root.gridMode && width > 0 && height > 0

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.r(10)
                    color: "white"
                }
            }

            GridView {
                id: gridView
                readonly property int cw: root.gridTileW + root.gridGap
                readonly property int ch: root.gridCellH + root.gridGap
                width: root.gridActiveCols * cw
                height: parent.height
                x: Math.round((parent.width - width) / 2)
                cellWidth: cw
                cellHeight: ch
                cacheBuffer: ch * 4
                boundsBehavior: Flickable.StopAtBounds
                clip: true
                model: root.gridMode ? root.shown : []

                delegate: Item {
                    id: gCell
                    required property int index
                    required property string modelData
                    readonly property bool current: root.currentIndex === gCell.index

                    width: gridView.cellWidth
                    height: gridView.cellHeight

                    Rectangle {
                        id: gThumb
                        x: Math.round(root.gridGap / 2)
                        y: 0
                        width: root.gridTileW
                        height: root.gridThumbH
                        radius: Theme.r(10)
                        color: Theme.softSkin ? Theme.surfaceElevated : Theme.mix(Theme.bg, Theme.fg, 0.08)

                        Text {
                            anchors.centerIn: parent
                            visible: gImg.status !== Image.Ready
                            text: "󰋩"
                            color: Theme.fgFaint
                            opacity: 0.32
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(20)
                        }

                        Image {
                            id: gImg
                            property bool _wasLoading: false
                            anchors.fill: parent
                            source: root.gridMode ? ("file://" + gCell.modelData) : ""
                            sourceSize.width: root.gridThumbDecodeW
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            smooth: true
                            mipmap: true
                            visible: status === Image.Ready
                            onSourceChanged: _wasLoading = false
                            onStatusChanged: {
                                if (status === Image.Loading)
                                    _wasLoading = true
                                else if (status === Image.Null)
                                    _wasLoading = false
                            }
                            opacity: status === Image.Ready ? 1 : 0
                            Behavior on opacity {
                                enabled: gImg._wasLoading && gImg.status === Image.Ready
                                NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                            }
                            layer.enabled: root.gridMode && status === Image.Ready
                                && gridThumbMask.layer.enabled && width > 0 && height > 0
                            layer.effect: MultiEffect {
                                maskEnabled: true
                                maskSource: gridThumbMask
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: gThumb.radius
                            color: "transparent"
                            border.width: gCell.current ? Theme.bw(2)
                                : (Theme.outlined ? Theme.outlineWidth : Theme.bw(1))
                            border.color: gCell.current ? Theme.accent
                                : (gMouse.containsMouse ? Qt.alpha(Theme.fg, 0.24)
                                    : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder))
                            Behavior on border.color { ColorAnimation { duration: 110 } }
                        }
                    }

                    Text {
                        x: Math.round(root.gridGap / 2) + 4
                        y: root.gridThumbH + 4
                        width: root.gridTileW - 8
                        height: root.gridCellH - root.gridThumbH - 4
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: root.nameOf(gCell.modelData)
                        color: gCell.current ? Theme.fg : Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        font.weight: gCell.current ? Font.Medium : Font.Normal
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    MouseArea {
                        id: gMouse
                        x: Math.round(root.gridGap / 2)
                        y: 0
                        width: root.gridTileW
                        height: root.gridCellH
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.currentIndex !== gCell.index) {
                                root.currentIndex = gCell.index
                                Sounds.play("slide")
                            } else {
                                root.apply(gCell.modelData)
                            }
                        }
                        Accessible.role: Accessible.Button
                        Accessible.name: root.nameOf(gCell.modelData)
                    }
                }
            }
        }
    }
    }
}
