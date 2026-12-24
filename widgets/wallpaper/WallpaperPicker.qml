import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/WallpaperPalette.js" as Palette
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

            readonly property string targetUrl: WallpaperPreview.activePath !== ""
                ? ("file://" + WallpaperPreview.activePath) : ""

            onTargetUrlChanged: {
                if (targetUrl === "") {
                    fadeIn.stop()
                    prevImg.source = ""
                    nextImg.source = ""
                    nextImg.opacity = 0
                    return
                }
                if (String(nextImg.source) === targetUrl && nextImg.status === Image.Ready) {
                    nextImg.opacity = 1
                    prevImg.source = targetUrl
                    return
                }
                // Preserve the currently visible preview frame in `prevImg` before swapping `nextImg`.
                if (nextImg.status === Image.Ready && String(nextImg.source) !== "" && nextImg.opacity > 0.01)
                    prevImg.source = nextImg.source
                fadeIn.stop()
                nextImg.opacity = 0
                nextImg.source = targetUrl
            }

            Image {
                id: prevImg
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                smooth: true
                source: ""
            }

            Image {
                id: nextImg
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                smooth: true
                opacity: 0
                source: ""
                onStatusChanged: {
                    if (status === Image.Ready && previewWin.targetUrl !== "")
                        fadeIn.restart()
                }
                NumberAnimation {
                    id: fadeIn
                    target: nextImg
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: 160
                    easing.type: Easing.OutCubic
                    onFinished: {
                        if (previewWin.targetUrl !== "")
                            prevImg.source = nextImg.source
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

    // Switches to a vertical sidebar carousel when placed on the left or right edge.
    readonly property bool vertical: UserSettings.wallpaperPos === "left" || UserSettings.wallpaperPos === "right"
    property int pad: 14
    property int headerH: 22
    property int cardWidth: 240
    property int cardHeight: 140
    property int nameH: 18
    property int bandWidth: vertical ? (cardWidth + 2 * pad) : Math.min(1050, root.width - 48)
    property int bandHeight: vertical ? Math.min(720, root.height - 96) : 230
    property int carouselH: vertical ? Math.max(cardHeight, bandHeight - 2 * pad - headerH - 12 - 10 - nameH) : 140

    readonly property string dirPath: Quickshell.env("HOME") + "/Pictures/Wallpapers"

    // Carousel spacing: gap between neighbouring cards, and how fast they shrink.
    property real gap: 12
    property real minScale: 0.6
    property real scaleStep: 0.3

    // 0 = closed, 1 = open
    property real t: 0

    property var wallpapers: []
    // the search: typed straight away, there is no field to focus
    property string query: ""
    // the folder in view: the one the wallpaper in use is in ("wallpaper" is the top level).
    // Choosing a colorscheme picks a wallpaper from its folder, so this follows the scheme.
    // Active wallpaper pool, determined by the current theme mode and active scheme.
    readonly property string modeFolder: lightMode ? "light" : "dark"
    // Active colorscheme id from `schemeFile`; "system" opens the pool to every wallpaper.
    property string currentScheme: ""
    readonly property bool isSystemScheme: currentScheme === "system"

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

    readonly property string group: isSystemScheme ? ("all · " + modeFolder) : modeFolder
    readonly property bool inFolder: true

    // Under the System scheme, browse every wallpaper in the active mode (plus uncategorized
    // top-level images); otherwise stay inside the current scheme's folder.
    readonly property var browsed: wallpapers.filter(p =>
        isSystemScheme
            ? (isInMode(p) || !hasModeFolder(p))
            : (schemeOf(currentPath) === schemeOf(p) && isInMode(p))
    )

    readonly property var shown: query === ""
        ? browsed
        : Fuzzy.rank(browsed, query, nameOf)
    // what the carousel shows: the folder, or the matches of the query among all of them,
    // best first
    // an index into `shown`
    property int currentIndex: 0
    onQueryChanged: currentIndex = 0
    onCurrentIndexChanged: if (visible && !committed) previewTimer.restart()
    onShownChanged: if (visible && !committed) previewTimer.restart()

    // Live preview state: debounced ~120 ms while browsing; delegated to WallpaperPreview.
    property string _previewPath: ""
    property var themeSnap: null
    property bool committed: false
    property string _previewSamplePath: ""
    property var _derivedCache: ({})

    Timer {
        id: previewTimer
        interval: 120
        onTriggered: root.updatePreview()
    }

    function updatePreview() {
        if (!visible || committed)
            return
        const path = shown[currentIndex] ?? ""
        if (path === "")
            return
        // Avoid mapping the preview window before the user actually browses away from currentPath.
        if (path === currentPath && _previewPath === "")
            return
        _previewPath = path
        WallpaperPreview.show(path)
        previewColorsFor(path)
    }

    // Previews colors using the exact same scheme resolution logic as `finish()`.
    function previewColorsFor(path) {
        let targetScheme = isSystemScheme ? "system" : schemeOf(path)
        let result = null
        if (targetScheme !== "wallpaper") {
            const idx = Schemes.indexOfId(targetScheme)
            if (idx >= 0) {
                result = Schemes.variantFor(Schemes.SCHEMES[idx], lightMode)
            } else {
                targetScheme = "wallpaper"
            }
        }
        if (result) {
            _previewSamplePath = ""
            const isLight = lightMode && targetScheme !== "wallpaper"
            Theme.applyPreview(result.palette, isLight)
            return
        }
        const cached = _derivedCache[path]
        if (cached) {
            _previewSamplePath = ""
            Theme.applyPreview(cached.palette, false)
            return
        }
        _previewSamplePath = path
        previewCanvas.loadImage("file://" + path)
    }

    // the wallpaper in use. It is written to a file when one is applied, so that it
    // survives a reboot and the picker opens on it and not on the first of the list.
    property string currentPath: ""
    readonly property string stateFile: Quickshell.env("HOME") + "/.local/state/lumin/wallpaper-current"
    // the colorscheme in use; applying a wallpaper makes it "wallpaper" or the subfolder name
    readonly property string schemeFile: Quickshell.env("HOME") + "/.local/state/lumin/colorscheme-current"
    readonly property string modeFile: Quickshell.env("HOME") + "/.local/state/lumin/colorscheme-mode"
    property bool lightMode: false
    Connections {
        target: root

        function onLightModeChanged() {
            if (!root.visible)
                root.focusCurrent()
            else
                root.currentIndex = 0
        }
    }

    FileView {
        path: root.modeFile
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.lightMode = text().trim() === "light"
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
    property string applyingPath: ""
    property bool randomPending: false

    // scale of a card `u` slots away from the centre
    function scaleAt(u) {
        return Math.max(minScale, 1 - scaleStep * Math.abs(u))
    }

    // Centre-to-centre distance along the active carousel axis (horizontal or vertical).
    function pitch(k) {
        const span = vertical ? cardHeight : cardWidth
        return span * (scaleAt(k) + scaleAt(k + 1)) / 2 + gap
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
        return path.split("/").pop().replace(/\.[^.]+$/, "")
    }

    // Extracts the parent folder name as the scheme if it's nested under wallpapers/

    function schemeOf(path) {
      const rel = path.substring(root.dirPath.length + 1)
      const parts = rel.split("/")

      return parts.length >= 3 ? parts[0] : "wallpaper"
    }
    function browse(current) {
        if (isSystemScheme)
            return wallpapers.filter(p => isInMode(p) || !hasModeFolder(p))
        const scheme = schemeOf(current)
        return wallpapers.filter(p =>
            schemeOf(p) === scheme && isInMode(p)
        )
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
        previewTimer.stop()
        WallpaperPreview.clearAll()
        _previewPath = ""
        _previewSamplePath = ""
        themeSnap = Theme.snapshot()
        committed = false
        focusCurrent()
        if (!PillState.claim("wallpapers")) {
            themeSnap = null
            return
        }
        Sounds.play("open")
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function close() {
        if (!visible)
            return
        previewTimer.stop()
        _previewSamplePath = ""
        _previewPath = ""
        if (!committed) {
            if (themeSnap !== null)
                Theme.restore(themeSnap)
            WallpaperPreview.clearPreview()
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
        if (visible && PillState.owner === "wallpapers") {
            close()
        } else {
            openPicker()
        }
    }

    function apply(path) {
        if (FocusMode.active)
            return
        applyingPath = path
        if (!visible)
            openPicker()
        canvas.loadImage("file://" + path)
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
                if (PillState.owner === "wallpapers")
                    PillState.owner = ""
            } else {
                lister.running = true
            }
        }
    }

    property var _found: []
    Process {
        id: lister
        command: ["sh", "-c",
          "find -L \"" + root.dirPath + "\" -type f " +
          "\\( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \\) | sort"]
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
                    // inside the folder in view: another folder would change the scheme
                    const pool = root.browsed
                    if (pool.length > 0)
                        root.apply(pool[Math.floor(Math.random() * pool.length)])
                }
            }
        }
    }

    // A held key repeats at the keyboard's rate, faster than the carousel can be
    // followed. Repeats are held to one step per repeatGap ms; a fresh press always steps.
    readonly property int repeatGap: 80
    property double lastMove: 0

    function moveBy(delta, repeat) {
        const now = Date.now()
        if (repeat && now - lastMove < repeatGap)
            return
        const next = currentIndex + delta
        if (next < 0 || next > shown.length - 1)
            return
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
                    // back to the folder in view, still on the wallpaper that was picked
                    const keep = root.shown[root.currentIndex]
                    root.query = ""
                    root.currentIndex = Math.max(0, root.browsed.indexOf(keep))
                } else {
                    root.close()
                }
            } else if (ctrl && event.key === Qt.Key_R) {
                root.applyRandom()
            } else if (ctrl && (event.key === Qt.Key_P || event.key === Qt.Key_H || event.key === Qt.Key_K)) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if (ctrl && (event.key === Qt.Key_N || event.key === Qt.Key_L || event.key === Qt.Key_J)) {
                root.moveBy(1, event.isAutoRepeat)
            } else if (event.key === Qt.Key_Home && root.shown.length > 0) {
                root.currentIndex = 0
                Sounds.play("slide")
            } else if (event.key === Qt.Key_End && root.shown.length > 0) {
                root.currentIndex = root.shown.length - 1
                Sounds.play("slide")
            } else if (event.key === Qt.Key_Backspace) {
                root.query = ctrl
                    ? root.query.replace(/[\s\-_\/]+$/, "").replace(/[^\s\-_\/]+$/, "")
                    : root.query.slice(0, -1)
            } else if ((!root.vertical && event.key === Qt.Key_Left) || (root.vertical && event.key === Qt.Key_Up)) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if ((!root.vertical && event.key === Qt.Key_Right) || (root.vertical && event.key === Qt.Key_Down)) {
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
    }

    // Click outside the picker closes it.
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    PanelFrame {
        id: frame
        position: UserSettings.wallpaperPos
        contentW: root.bandWidth
        contentH: root.bandHeight
        progress: root.t

        // header: the magnifier, what is typed (or what to type), then the folder in view and shuffle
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
                anchors.right: actions.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: root.query !== "" ? root.query : "Search wallpapers…"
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

            Row {
                id: actions
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                // the folder in view: a colorscheme's, or all of them while searching
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.query !== "" ? "all" : root.inFolder ? root.group : ""
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                }
                Text {
                    text: "󰒝"
                    color: shuffleMa.containsMouse ? Theme.accent : Theme.fgMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconLg
                    Behavior on color { ColorAnimation { duration: 120 } }

                    MouseArea {
                        id: shuffleMa
                        anchors.fill: parent
                        anchors.margins: -6
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyRandom()
                    }
                }
            }
        }

        // a thin rule between the search and the carousel
        Rectangle {
            x: header.x
            y: header.y + root.headerH + 6
            width: header.width
            height: 1
            color: Qt.alpha(Theme.fg, 0.08)
        }

        // Carousel: horizontal on top/bottom/center, vertical sidebar strip on left/right.
        Item {
            id: carousel
            x: root.pad
            y: root.pad + root.headerH + 12
            width: Math.max(0, parent.width - 2 * root.pad)
            height: root.carouselH
            clip: true

            property real pos: root.currentIndex
            Behavior on pos {
                NumberAnimation {
                    duration: PillState.morphMs
                    easing.type: PillState.openEase
                    easing.period: PillState.easePeriod
                }
            }

            // Wheel scrolling moves along whichever axis is active.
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
                model: root.shown

                Item {
                    id: cell
                    required property int index
                    required property string modelData

                    readonly property real d: cell.index - carousel.pos
                    readonly property bool busy: root.applyingPath === modelData
                    readonly property bool current: root.currentIndex === cell.index
                    readonly property bool near: Math.abs(cell.index - root.currentIndex) <= 5

                    width: root.cardWidth
                    height: root.cardHeight
                    x: root.vertical ? (carousel.width - width) / 2
                        : carousel.width / 2 - width / 2 + root.offsetFor(d)
                    y: root.vertical ? carousel.height / 2 - height / 2 + root.offsetFor(d)
                        : (carousel.height - height) / 2
                    scale: root.scaleAt(d)
                    opacity: Math.abs(d) > 4.5 ? 0 : Math.max(0.5, 1 - 0.15 * Math.abs(d))
                    visible: opacity > 0

                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.r(10)
                        color: Qt.alpha(Theme.fg, 0.06)

                        Item {
                            id: thumbMask
                            anchors.fill: parent
                            visible: false
                            layer.enabled: true

                            Rectangle {
                                anchors.fill: parent
                                radius: Theme.r(10)
                                color: "white"
                            }
                        }

                        Image {
                            anchors.fill: parent
                            source: cell.near ? "file://" + cell.modelData : ""
                            sourceSize.width: root.cardWidth * 2
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            opacity: status === Image.Ready ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 160 } }
                            layer.enabled: true
                            layer.effect: MultiEffect {
                                maskEnabled: true
                                maskSource: thumbMask
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.r(10)
                            color: "transparent"
                            border.width: Theme.bw(cell.busy ? 3 : cell.current ? 2 : 0)
                            border.color: Theme.accent

                            SequentialAnimation on opacity {
                                running: cell.busy
                                loops: Animation.Infinite
                                alwaysRunToEnd: true
                                NumberAnimation { to: 0.4; duration: 120 }
                                NumberAnimation { to: 1.0; duration: 120 }
                            }
                        }

                        MouseArea {
                            id: mouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                root.currentIndex = cell.index
                                root.apply(cell.modelData)
                            }
                        }
                    }
                }
            }

            // Horizontal edge fades (dissolving into the panel surface colour).
            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * 0.25
                visible: !root.vertical && !Theme.transparent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0.95) }
                    GradientStop { position: 0.4; color: Qt.alpha(frame.fillColor, 0.55) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0) }
                }
            }
            Rectangle {
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * 0.25
                visible: !root.vertical && !Theme.transparent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0) }
                    GradientStop { position: 0.6; color: Qt.alpha(frame.fillColor, 0.55) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0.95) }
                }
            }

            // Vertical edge fades for left/right sidebar mode.
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: parent.height * 0.18
                visible: root.vertical && !Theme.transparent
                gradient: Gradient {
                    orientation: Gradient.Vertical
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0.95) }
                    GradientStop { position: 0.45; color: Qt.alpha(frame.fillColor, 0.55) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0) }
                }
            }
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height * 0.18
                visible: root.vertical && !Theme.transparent
                gradient: Gradient {
                    orientation: Gradient.Vertical
                    GradientStop { position: 0.0; color: Qt.alpha(frame.fillColor, 0) }
                    GradientStop { position: 0.55; color: Qt.alpha(frame.fillColor, 0.55) }
                    GradientStop { position: 1.0; color: Qt.alpha(frame.fillColor, 0.95) }
                }
            }
        }

        // under the carousel: the file name on the left, which of how many on the right
        Item {
            x: root.pad
            y: carousel.y + root.carouselH + 10
            width: Math.max(0, parent.width - 2 * root.pad)
            height: root.nameH

            Text {
                anchors.left: parent.left
                anchors.right: count.left
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                text: root.shown.length > 0 ? root.nameOf(root.shown[root.currentIndex])
                    : root.query !== "" ? "Nothing matches" : ""
                color: Qt.alpha(Theme.fg, 0.7)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }
            Text {
                id: count
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: (root.shown.length > 0 ? root.currentIndex + 1 : 0) + "/" + root.shown.length
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.features: ({ "tnum": 1 })
            }
        }
    }

    // Palette math lives in services/WallpaperPalette.js. This widget samples
    // the image, applies the result, and closes the picker.
    Canvas {
        id: canvas
        x: 0
        y: 0
        width: 100
        height: 50
        visible: false

        onImageLoaded: {
            const url = "file://" + root.applyingPath
            if (root.applyingPath !== "" && isImageError(url))
                root.applyingPath = ""
            else
                requestPaint()
        }

        onPaint: {
            if (root.applyingPath === "")
                return
            const url = "file://" + root.applyingPath
            if (!isImageLoaded(url))
                return
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.drawImage(url, 0, 0, width, height)
            const data = ctx.getImageData(0, 0, width, height).data
            unloadImage(url)
            root.finish(data)
        }
    }

    // Separate pixel sampler for live-previewing uncategorized wallpapers without interfering with apply().
    Canvas {
        id: previewCanvas
        x: 0
        y: 0
        width: 100
        height: 50
        visible: false

        onImageLoaded: {
            if (root._previewSamplePath === "")
                return
            const url = "file://" + root._previewSamplePath
            if (isImageError(url))
                root._previewSamplePath = ""
            else
                requestPaint()
        }

        onPaint: {
            if (root._previewSamplePath === "")
                return
            const path = root._previewSamplePath
            const url = "file://" + path
            if (!isImageLoaded(url))
                return
            const ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)
            ctx.drawImage(url, 0, 0, width, height)
            const data = ctx.getImageData(0, 0, width, height).data
            unloadImage(url)
            root._previewSamplePath = ""
            const derived = Palette.derive(data)
            if (!derived)
                return
            root._derivedCache[path] = derived
            if (root.visible && !root.committed && root._previewPath === path)
                Theme.applyPreview(derived.palette, false)
        }
    }

    function finish(d) {
        // Stay on "system" regardless of which scheme folder the chosen wallpaper lives in.
        let targetScheme = root.isSystemScheme ? "system" : root.schemeOf(root.applyingPath)
        let result = null

        if (targetScheme !== "wallpaper") {
            const idx = Schemes.indexOfId(targetScheme)

            if (idx >= 0) {
                result = Schemes.variantFor(
                    Schemes.SCHEMES[idx],
                    root.lightMode
                )
            } else {
                targetScheme = "wallpaper"
            }
        }

        if (!result) {
            result = Palette.derive(d)
            if (!result) {
                // nothing opaque to sample: end the card's pulse, which only a finished apply or a
                // load error otherwise clears. The picker stays open to pick another wallpaper.
                root.applyingPath = ""
                return
            }
        }

        const isLight = root.lightMode && targetScheme !== "wallpaper"
        const chosenPath = root.applyingPath

        // Commit preview state: apply colors immediately and hold the image on the Background
        // layer until `wallpaper-theme` exits and awww-daemon's fade finishes.
        previewTimer.stop()
        root.committed = true
        root.themeSnap = null
        Theme.applyPreview(result.palette, isLight)
        WallpaperPreview.commit(
            chosenPath,
            ["wallpaper-theme", isLight ? "--light" : "--dark", chosenPath]
                .concat(result.palette).concat(result.ansi)
        )

        Sounds.play("apply")
        // Remember current wallpaper for next boot
        root.currentPath = chosenPath
        Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$1\" >| \"$2\"",
                                   "sh", chosenPath, root.stateFile])

        // Write out the active scheme ID (e.g. "gruvbox", "nord", or "wallpaper")
        Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$1\" >| \"$2\"",
                                   "sh", targetScheme, root.schemeFile])

        root.applyingPath = ""
        root.close()
    }
    }
}
