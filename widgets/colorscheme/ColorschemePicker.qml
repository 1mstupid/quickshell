import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/PreviewLru.js" as PreviewLru
import "../common"
import "../wallpaper/Fuzzy.js" as Fuzzy
import "Colorschemes.js" as Schemes

// The colorscheme picker: standalone Overlay window positioned dynamically by
// `UserSettings.colorschemePos` (default: center). Type to search, arrows move,
// Enter applies, Escape clears search or closes.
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "colorschemes" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-colorschemes"

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    property int bandWidth: Math.min(440, screenW - 48)
    property int pad: 14
    property int headerH: 24
    property int headerGap: 14
    property int rowH: 54
    property int rowGap: 6
    property int selH: 94
    property int maxVisibleRows: 5
    property int emptyH: 56

    readonly property int chromeH: pad + headerH + headerGap + pad
    readonly property int maxListH: selH + (maxVisibleRows - 1) * (rowH + rowGap)
    readonly property int maxBandHeight: chromeH + maxListH
    readonly property real contentH: shown.length <= 0
        ? 0
        : (selH + Math.max(0, shown.length - 1) * (rowH + rowGap))
    readonly property real targetListH: shown.length === 0
        ? emptyH
        : Math.min(maxListH, contentH)

    property real bandHeight: chromeH + targetListH
    Behavior on bandHeight {
        enabled: root.visible
        NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
    }
    readonly property real listH: Math.max(0, bandHeight - chromeH)

    readonly property string dirPath: Quickshell.env("HOME") + "/Pictures/Wallpapers"

    // 0 = closed, 1 = open
    property real t: 0

    readonly property var schemes: Schemes.SCHEMES
    // the search: typed straight away, there is no field to focus
    property string query: ""
    // what the row shows: all of them, or the matches of the query, best first
    readonly property var shown: query === "" ? schemes : Fuzzy.rank(schemes, query, s => s.name)
    // an index into `shown`
    property int currentIndex: 0
    property bool _heldRepeat: false
    onQueryChanged: currentIndex = 0
    onCurrentIndexChanged: if (visible && !committed && !closing) applyPreviewNow()
    onShownChanged: if (visible && !committed && !closing) applyPreviewNow()

    // Live theme + wallpaper preview state: snapshot on open, restore on cancel, keep on apply.
    // Zero debounce on navigation (latest-wins + max-1 in-flight decode handled in `previewWin`),
    // plus fixed-capacity LRU neighbor preloading once stepping settles.
    property var themeSnap: null
    property bool modeSnap: false
    property bool committed: false
    property bool closing: false
    property string _wpPreviewShown: ""

    // Fixed-slot LRU cache for neighbor & opposite-mode background preview preloading
    // (never destroys/recreates Repeater delegates on stepping).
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

    function flushNeighborPreload() {
        if (!visible || committed || closing || shown.length === 0) {
            _neighborWarmPending = false
            return
        }
        // Never starve the single active preview decode or thrash during an active key hold.
        if (WallpaperPreview.previewDecoding || _heldRepeat)
            return
        _neighborWarmPending = false
        const paths = shown.map(s => imageFor(s.id))
        PreviewLru.warmNeighbors(_previewLru, paths, currentIndex, 2)
        const cur = shown[currentIndex]
        if (cur) {
            const opp = imageFor(cur.id, !lightMode)
            if (opp !== "")
                PreviewLru.touch(_previewLru, opp)
        }
        preloadSlots = PreviewLru.slotKeys(_previewLru)
    }

    readonly property var cardThumbPreloadPaths: {
        if (!visible)
            return []
        const out = []
        const pushUnique = p => { if (p && p !== "" && out.indexOf(p) < 0) out.push(p) }
        for (let i = 0; i < schemes.length; i++) {
            pushUnique(imageFor(schemes[i].id, lightMode))
            pushUnique(imageFor(schemes[i].id, !lightMode))
        }
        return out
    }

    function applyPreviewNow() {
        if (!root.visible || root.committed || root.closing)
            return
        const scheme = root.shown[root.currentIndex]
        if (!scheme)
            return
        scheduleNeighborPreload()
        const v = Schemes.variantFor(scheme, root.lightMode)
        if (v)
            Theme.applyPreview(v.palette, Schemes.isLightVariant(scheme, root.lightMode))
        const img = root.imageFor(scheme.id)
        if (img === "")
            return
        if (img === root.wallpaperPath && root._wpPreviewShown === "")
            return
        root._wpPreviewShown = img
        WallpaperPreview.show(img, root.currentIndex)
    }

    // the scheme in use, mode, and the wallpaper the script is given. Read from the
    // files the pickers write, at start, so the first opening is not the one that loads them.
    property string currentId: ""
    property string wallpaperPath: ""
    property bool lightMode: Theme.light
    readonly property string stateFile: Quickshell.env("HOME") + "/.local/state/lumin/colorscheme-current"
    readonly property string wallpaperFile: Quickshell.env("HOME") + "/.local/state/lumin/wallpaper-current"
    readonly property string modeFile: Quickshell.env("HOME") + "/.local/state/lumin/colorscheme-mode"

    readonly property string activeSchemeId: (currentId === "" || Schemes.indexOfId(currentId) < 0)
        ? "system" : currentId

    // the list's scroll: the chosen row centred, held inside the list's ends. Only the chosen
    // row is tall, so the rows above it are all rowH and its top is currentIndex * (rowH + rowGap).
    readonly property real scrollTarget: Math.max(0, Math.min(
        Math.max(0, contentH - targetListH),
        currentIndex * (rowH + rowGap) + selH / 2 - targetListH / 2
    ))
    property real scroll: scrollTarget
    Behavior on scroll {
        enabled: root.visible
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
    }

    // Focus the scheme currently in use (falling back to "system" when unset or removed).
    function focusCurrent() {
        query = ""
        const i = Schemes.indexOfId(activeSchemeId)
        currentIndex = i >= 0 ? i : 0
    }

    function imageFor(id, isLight) {
        const useLight = isLight !== undefined ? isLight : root.lightMode
        // System keeps the current wallpaper in use (falling back to any image matching the mode).
        if (id === "system") {
            if (root.wallpaperPath !== "")
                return root.wallpaperPath
            const suffix = "/" + (useLight ? "light" : "dark")
            for (const key in root.folderImages)
                if (key.endsWith(suffix))
                    return root.folderImages[key]
            return ""
        }
        const mode = useLight ? "light" : "dark"
        return root.folderImages[id + "/" + mode]
            || root.folderImages[id]
            || root.wallpaperPath
    }

    // wallpaper-theme takes the wallpaper path first; without one nothing can be applied
    FileView {
        path: root.wallpaperFile
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.wallpaperPath = text().trim()
    }

    // watches the global light/dark mode file written by the settings drawer
    FileView {
        path: root.modeFile
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const m = text().trim()
            if (m === "light" || m === "dark") {
                root.lightMode = m === "light"
                Theme.light = root.lightMode
            }
        }
        onLoadFailed: {
            root.lightMode = Theme.light
        }
    }

    // the wallpaper picker writes this file too, so a new wallpaper (whose colours are
    // derived) shows up here as the scheme in use
    FileView {
        path: root.stateFile
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            root.currentId = text().trim()
            if (!root.visible)
                root.focusCurrent()
        }
    }

    onVisibleChanged: {
        if (visible) {
            lister.running = true
            keyHost.forceActiveFocus()
        }
    }

    // Mutual exclusion: close when another overlay opens or the screen locks.
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "colorschemes" && root.visible)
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
        _wpPreviewShown = ""
        _heldRepeat = false
        themeSnap = Theme.snapshot()
        modeSnap = root.lightMode
        committed = false
        closing = false
        focusCurrent()
        if (!PillState.claim("colorschemes")) {
            themeSnap = null
            return
        }
        WallpaperPreview.beginSession(root.wallpaperPath !== ""
            ? root.wallpaperPath
            : root.imageFor(root.activeSchemeId), root.currentIndex)
        Sounds.play("open-colors")
        visible = true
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
        _wpPreviewShown = ""
        _heldRepeat = false
        if (!committed) {
            root.lightMode = modeSnap
            if (themeSnap !== null)
                Theme.restore(themeSnap)
            WallpaperPreview.cancelSession()
        }
        themeSnap = null
        committed = false
        Sounds.play("close-colors")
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
        if (visible && !closing && PillState.owner === "colorschemes") {
            close()
        } else {
            openPicker()
        }
    }

    // Toggles light/dark mode in-place for live preview while browsing the picker;
    // nothing is persisted or applied until Enter.
    function togglePreviewMode(): void {
        if (FocusMode.active)
            return
        root.lightMode = !root.lightMode
        Sounds.play("toggle")
        root.applyPreviewNow()
    }

    // Headless mode toggle (IPC / Control Drawer). When the picker is open, toggles
    // preview mode in place instead of committing the old scheme and closing.
    function toggleMode(): void {
        if (FocusMode.active)
            return
        if (root.visible && PillState.owner === "colorschemes") {
            root.togglePreviewMode()
            return
        }
        const nextLight = !root.lightMode
        const index = Schemes.indexOfId(root.activeSchemeId)
        if (index < 0)
            return
        const scheme = Schemes.SCHEMES[index]
        const imgPath = root.imageFor(scheme.id, nextLight)
        // Do not flip Theme.light or write colorscheme-mode if apply() cannot proceed.
        if (imgPath === "")
            return

        root.lightMode = nextLight
        root.apply(scheme)
    }

    // qs ipc call colorschemes toggle
    IpcHandler {
        target: "colorschemes"

        function toggle(): void {
            root.toggle()
        }

        function toggleMode(): void {
            root.toggleMode()
        }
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
                if (PillState.owner === "colorschemes")
                    PillState.owner = ""
            } else {
                root.scheduleNeighborPreload()
            }
        }
    }

    // One image per scheme folder (and mode subfolder), drawn when the picker opens.
    // It is the art behind the chosen row and the wallpaper that choosing the scheme sets,
    // so the row shows what it will apply. A scheme with no folder keeps the wallpaper in use.
    property var folderImages: ({})
    property var _found: []
    Component.onCompleted: lister.running = true
    Process {
        id: lister
        command: ["sh", "-c",
            "find -L \"" + root.dirPath + "\" -mindepth 2 -type f " +
            "\\( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.webp' \\)"]
        stdout: SplitParser {
            onRead: line => { if (line.trim() !== "") root._found.push(line.trim()) }
        }
        onRunningChanged: {
            if (running) {
                root._found = []
                return
            }
            const groups = {}
            for (const p of root._found) {
                const rel = p.substring(root.dirPath.length + 1)
                const parts = rel.split("/")
                // e.g. "gruvbox/dark" if nested in dark/light, otherwise just "gruvbox"
                const key = (parts.length >= 3 && (parts[1] === "dark" || parts[1] === "light"))
                    ? parts[0] + "/" + parts[1]
                    : parts[0]
                if (!groups[key]) groups[key] = []
                groups[key].push(p)
            }
            const prev = root.folderImages || {}
            const picked = {}
            let changed = false
            for (const key in groups) {
                const list = groups[key]
                // Keep the previously picked image sticky while it still exists so rescanning
                // on open never invalidates cached 640px card thumbnails mid-navigation.
                if (prev[key] && list.indexOf(prev[key]) >= 0) {
                    picked[key] = prev[key]
                } else {
                    picked[key] = list[Math.floor(Math.random() * list.length)]
                    changed = true
                }
            }
            if (!changed && Object.keys(prev).length !== Object.keys(picked).length)
                changed = true
            if (changed)
                root.folderImages = picked
        }
    }

    function apply(scheme) {
        if (!scheme)
            return
        const v = Schemes.variantFor(scheme, root.lightMode)
        if (!v)
            return
        const imgPath = root.imageFor(scheme.id)
        if (imgPath === "")
            return
        root.runWithWallpaper(scheme.id, v.palette, v.ansi, imgPath)
    }

    function writeStateAtomic(path, value) {
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$(dirname \"$2\")\" && tmp=\"$2.tmp.$$\" && printf '%s\\n' \"$1\" > \"$tmp\" && mv -f \"$tmp\" \"$2\" || rm -f \"$2.tmp.$$\"",
            "sh", value, path
        ])
    }

    function runWithWallpaper(id, palette, ansi, imgPath) {
        const at = Schemes.indexOfId(id)
        const scheme = at >= 0 ? Schemes.SCHEMES[at] : null
        const isLight = Schemes.isLightVariant(scheme, root.lightMode)
        const mode = isLight ? "--light" : "--dark"
        const modeName = isLight ? "light" : "dark"

        neighborWarmTimer.stop()
        _neighborWarmPending = false
        root.committed = true
        const prevSnap = root.themeSnap !== null ? root.themeSnap : Theme.snapshot()
        root.themeSnap = null
        root.lightMode = isLight
        Theme.applyPreview(palette, isLight)

        WallpaperPreview.commit(
            imgPath,
            ["wallpaper-theme", mode, imgPath].concat(palette).concat(ansi),
            prevSnap
        )
        Sounds.play("apply")

        root.currentId = id
        writeStateAtomic(root.modeFile, modeName)
        writeStateAtomic(root.stateFile, id)

        // Update current wallpaper file so everything stays in sync
        writeStateAtomic(root.wallpaperFile, imgPath)
        root.close()
    }

    // A held key repeats at the keyboard's rate, faster than the list can be
    // followed. Repeats are held to one step per repeatGap ms; a fresh press always steps.
    readonly property int repeatGap: 120
    property double lastMove: 0

    function moveBy(delta, repeat) {
        const now = Date.now()
        if (repeat && now - lastMove < repeatGap)
            return
        const next = currentIndex + delta
        if (next < 0 || next > shown.length - 1)
            return
        if (repeat)
            _heldRepeat = true
        lastMove = now
        currentIndex = next
        Sounds.play("slide")
    }

    // Keyboard: letters go into the search; the arrows move, Enter applies. Esc clears
    // the search, and closes when there is none.
    Item {
        id: keyHost
        anchors.fill: parent
        focus: true

        Keys.onPressed: event => {
            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
            const enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
            if (event.key === Qt.Key_Escape) {
                if (root.query !== "") {
                    // back to the whole list, still on the scheme that was chosen
                    const keep = root.shown[root.currentIndex]
                    root.query = ""
                    root.currentIndex = Math.max(0, root.schemes.indexOf(keep))
                } else {
                    root.close()
                }
            } else if (ctrl && (event.key === Qt.Key_M || event.key === Qt.Key_T)) {
                root.togglePreviewMode()
            } else if (ctrl && (event.key === Qt.Key_P || event.key === Qt.Key_K || event.key === Qt.Key_H)) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if (ctrl && (event.key === Qt.Key_N || event.key === Qt.Key_J || event.key === Qt.Key_L)) {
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
            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Left) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
                root.moveBy(1, event.isAutoRepeat)
            } else if (enter) {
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
            if (k === Qt.Key_Up || k === Qt.Key_Down || k === Qt.Key_Left || k === Qt.Key_Right
                    || k === Qt.Key_P || k === Qt.Key_N || k === Qt.Key_K || k === Qt.Key_J
                    || k === Qt.Key_H || k === Qt.Key_L || k === Qt.Key_Control) {
                root._heldRepeat = false
                root.scheduleNeighborPreload()
            }
        }
    }

    // Click outside closes the picker.
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    // Fixed-capacity LRU neighbor & opposite-mode preload slots (stable delegates, never
    // destroyed/recreated on stepping) sharing `WallpaperPreview.previewDecodeW`.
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

    // Pre-decode opposite-mode 640px card thumbnails so Ctrl+m toggles stay cache-hot.
    Repeater {
        model: root.cardThumbPreloadPaths
        Image {
            required property string modelData
            width: 1
            height: 1
            opacity: 0
            asynchronous: true
            cache: true
            sourceSize.width: 640
            source: modelData !== "" ? ("file://" + modelData) : ""
        }
    }

    PanelFrame {
        id: frame
        position: UserSettings.colorschemePos
        contentW: root.bandWidth
        contentH: root.bandHeight
        anchorH: root.maxBandHeight
        progress: root.t

        // search row: the magnifier, what is typed (or what to type), and which row of how many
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
                anchors.leftMargin: 12
                anchors.right: modeBadge.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: root.query !== "" ? root.query
                    : root.wallpaperPath === "" && Object.keys(root.folderImages).length === 0
                        ? "Pick a wallpaper first" : "Search themes…"
                elide: Text.ElideRight
                color: root.query !== "" ? Theme.fg : Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(13)
            }
            // the caret: after the text, or at the start of the placeholder
            Rectangle {
                x: typed.x + (root.query !== "" ? Math.min(typed.contentWidth, typed.width) + 1 : -1)
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 14
                color: Theme.accent
            }
            // Compact light/dark toggle pill.
            Rectangle {
                id: modeBadge
                anchors.right: count.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                width: modeBadgeText.implicitWidth + 12
                height: 18
                radius: Theme.r(6)
                color: modeBadgeMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                Accessible.role: Accessible.Button
                Accessible.name: root.lightMode ? "Switch to dark mode" : "Switch to light mode"

                Text {
                    id: modeBadgeText
                    anchors.centerIn: parent
                    text: root.lightMode ? "Light" : "Dark"
                    color: Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                }
                MouseArea {
                    id: modeBadgeMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.togglePreviewMode()
                }
            }
            Text {
                id: count
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: (root.shown.length > 0 ? root.currentIndex + 1 : 0) + "/" + root.shown.length
                color: Theme.fgFaint
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
                font.features: ({ "tnum": 1 })
            }
        }

        // a thin rule under the search
        Rectangle {
            x: header.x
            y: header.y + root.headerH + 6
            width: header.width
            height: 1
            color: Qt.alpha(Theme.fg, 0.08)
        }

        // the list, scrolled so the chosen row is centred
        Item {
            id: strip
            x: root.pad
            y: root.pad + root.headerH + root.headerGap
            width: Math.max(0, parent.width - 2 * root.pad)
            height: root.listH
            clip: true

            WheelHandler {
                property real sum: 0
                onWheel: event => {
                    sum += event.angleDelta.y
                    if (Math.abs(sum) < 120)
                        return
                    root.moveBy(sum < 0 ? 1 : -1, false)
                    sum = 0
                }
            }

            Text {
                visible: root.shown.length === 0
                anchors.centerIn: parent
                text: "Nothing matches"
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }

            // Single shared rounded-rect mask FBO kept warm while the picker is open so
            // row MultiEffects never hit an uninitialized mask texture provider (`Texture t1`).
            Item {
                id: stripArtMask
                width: strip.width
                height: root.selH
                visible: false
                layer.enabled: root.visible && width > 0 && height > 0

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.r(12)
                    color: "white"
                }
            }

            Column {
                y: -root.scroll
                width: parent.width
                spacing: root.rowGap

                Repeater {
                    model: root.shown

                    Rectangle {
                        id: cell
                        required property int index
                        required property var modelData

                        readonly property bool current: root.currentIndex === cell.index
                        readonly property bool inUse: modelData.id === root.activeSchemeId
                        readonly property var variant: Schemes.variantFor(modelData, root.lightMode)

                        readonly property color schemeBg: !variant ? Theme.bg : variant.palette[0]
                        readonly property color schemeFg: !variant ? Theme.fg : variant.palette[2]
                        readonly property color schemeAccent: !variant ? Theme.accent : variant.palette[4]
                        readonly property string art: root.imageFor(modelData.id)
                        readonly property int inset: 14
                        readonly property real grow: Math.max(0, Math.min(1,
                            (height - root.rowH) / (root.selH - root.rowH)))

                        width: strip.width
                        height: current ? root.selH : root.rowH
                        Behavior on height {
                            enabled: root.visible
                            NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                        }
                        radius: Theme.r(12)
                        color: rowMouse.containsMouse
                            ? Qt.alpha(Theme.fg, Theme.light ? 0.07 : 0.08)
                            : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, Theme.light ? 0.04 : 0.045))
                        Behavior on color { ColorAnimation { duration: 110 } }

                        // Solid rounded scheme background painted directly (never inside an FBO),
                        // so rapid height animations can never drop to a blank dark frame.
                        Rectangle {
                            anchors.fill: parent
                            radius: cell.radius
                            color: cell.schemeBg
                            opacity: cell.grow
                            visible: cell.grow > 0
                        }

                        // Fixed-size `selH` rounded artwork FBO sharing `stripArtMask` while the picker
                        // is open so Qt6 never reallocates GPU textures per frame while expanding
                        // or collapsing rows, and all 11 640px thumbnails stay permanently decoded.
                        Item {
                            id: artClip
                            anchors.fill: parent
                            clip: cell.grow < 0.99

                            Item {
                                id: artLayer
                                x: 0
                                y: 0
                                width: strip.width
                                height: root.selH
                                visible: root.visible && cell.art !== ""
                                opacity: cell.grow
                                layer.enabled: visible && stripArtMask.layer.enabled && width > 0 && height > 0
                                layer.effect: MultiEffect {
                                    maskEnabled: true
                                    maskSource: stripArtMask
                                }

                                Image {
                                    id: artImg
                                    property bool _wasLoading: false
                                    anchors.fill: parent
                                    source: cell.art !== "" ? ("file://" + cell.art) : ""
                                    sourceSize.width: 640
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: true
                                    smooth: true
                                    visible: status === Image.Ready
                                    onSourceChanged: _wasLoading = false
                                    onStatusChanged: {
                                        if (status === Image.Loading)
                                            _wasLoading = true
                                        else if (status === Image.Null)
                                            _wasLoading = false
                                    }
                                    opacity: status === Image.Ready ? 0.88 : 0
                                    Behavior on opacity {
                                        enabled: artImg._wasLoading && artImg.status === Image.Ready
                                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                    }
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    gradient: Gradient {
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0.0;  color: Qt.alpha(cell.schemeBg, 1.0) }
                                        GradientStop { position: 0.34; color: Qt.alpha(cell.schemeBg, 0.98) }
                                        GradientStop { position: 0.56; color: Qt.alpha(cell.schemeBg, 0.78) }
                                        GradientStop { position: 0.78; color: Qt.alpha(cell.schemeBg, 0.22) }
                                        GradientStop { position: 1.0;  color: Qt.alpha(cell.schemeBg, 0.06) }
                                    }
                                }
                            }
                        }

                        // Unified left-aligned title (+ active-scheme bullet) that scales cleanly in place.
                        Row {
                            id: titleRow
                            x: cell.inset
                            y: 11 + 15 * cell.grow
                            spacing: 7

                            Rectangle {
                                visible: cell.inUse
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.round(5 + 1.5 * cell.grow)
                                height: width
                                radius: Theme.full(width)
                                color: cell.schemeAccent
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: cell.modelData.name
                                color: cell.grow > 0.35 ? cell.schemeFg
                                    : (rowMouse.containsMouse ? Theme.fg : Theme.fgMuted)
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(Math.round(13 + 4 * cell.grow))
                                font.weight: cell.grow > 0.5 ? Font.DemiBold : Font.Medium
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                        }

                        // Stacked 6 ANSI swatch dots below the title (subtle when idle, vivid when selected).
                        Row {
                            x: cell.inset
                            y: 34 + 24 * cell.grow
                            spacing: 5 + 2 * cell.grow
                            opacity: 0.45 + 0.55 * cell.grow

                            Repeater {
                                model: !cell.variant ? [] : cell.variant.ansi.slice(1, 7)

                                Rectangle {
                                    required property string modelData
                                    readonly property real d: 7 + 2.5 * cell.grow
                                    width: d
                                    height: d
                                    radius: Theme.full(d)
                                    color: modelData
                                }
                            }
                        }

                        // Crisp outer rim painted above the artwork mask so light/dark cards separate cleanly.
                        Rectangle {
                            z: 3
                            anchors.fill: parent
                            radius: cell.radius
                            color: "transparent"
                            border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
                            border.color: cell.grow > 0.45
                                ? (Theme.outlined ? Theme.outlineColor : Qt.alpha(cell.schemeFg, 0.18))
                                : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder)
                            Behavior on border.color { ColorAnimation { duration: 140 } }
                        }

                        MouseArea {
                            id: rowMouse
                            z: 4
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
                            Accessible.name: cell.modelData.name
                        }
                    }
                }
            }
        }
    }
}
