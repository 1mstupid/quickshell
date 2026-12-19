import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/WallpaperPalette.js" as Palette
import "../../widgets/colorscheme/Colorschemes.js" as Schemes
import "../notch"
import "Fuzzy.js" as Fuzzy

// The wallpaper picker: a carousel of the images in ~/.local/share/wallpapers, in the
// band that grows out of the bar pill. Type to search the file names (fuzzy, in all the
// folders), Left and Right move, Enter applies, Escape clears the search, then closes. It
// opens on the wallpaper in use, which is remembered in ~/.local/state/lumin/wallpaper-current,
// and shows the folder that wallpaper is in: a colorscheme's folder (wallpapers/<scheme>/) after
// the scheme was chosen, since choosing one picks a wallpaper from it.
Item {
    id: root

    // a child of the origin bar's window (Bar.qml), so the card drops from the pill with no seam;
    // the bar's window takes keys and clicks for it
    visible: false
    anchors.fill: parent

    // the panel, and the layout inside it: pad, header, gap, carousel, gap, name, pad
    // wide enough for seven cards in full: the centre one and three each side, with the
    // next one each side cut by the carousel's clip. On a narrower screen more of the
    // outer ones are cut off.
    property int bandWidth: Math.min(1050, root.width - 48)
    property int bandHeight: 230
    property int pad: 14
    property int headerH: 22
    property int carouselH: 140
    property int cardWidth: 240
    property int cardHeight: 140
    property int nameH: 18

    readonly property string dirPath: Quickshell.env("HOME") + "/Pictures/Wallpapers"

    // carousel spacing: gap between neighbouring cards, and how fast they shrink. The
    // first step is steep and the rest are flat, so the centre card stands out and the
    // others pack close.
    property real gap: 12
    property real minScale: 0.6
    property real scaleStep: 0.3

    // where the card grows from: the pill, or the card of the panel that gave way to this one
    property real startW: PillState.pillWidth
    property real startH: PillState.pillHeight
    // 1 while the images show; they fade first when another panel takes the pill
    property real imagesOut: 1

    // 0 = the bar pill, 1 = the full band
    property real t: 0
    // a card closed back to the pill is hidden there: the elastic close reaches the pill early, and
    // a card left over it hid the bar's content until the morph finished
    onTChanged: if (morph.running && morph.to === 0 && t <= 0) visible = false

    property var wallpapers: []
    // the search: typed straight away, there is no field to focus
    property string query: ""
    // the folder in view: the one the wallpaper in use is in ("wallpaper" is the top level).
    // Choosing a colorscheme picks a wallpaper from its folder, so this follows the scheme.
    // Active wallpaper pool, determined by the current theme mode.
    readonly property string modeFolder: lightMode ? "light" : "dark"

    function isInMode(path) {
        const rel = path.substring(root.dirPath.length + 1)
        const parts = rel.split("/")
        return parts.length >= 3 && parts[1] === modeFolder
    }

    readonly property string group: modeFolder
    readonly property bool inFolder: true

    // Search only within the active mode.
    readonly property var browsed: wallpapers.filter(p =>
        schemeOf(currentPath) === schemeOf(p) && isInMode(p)
    )

    readonly property var shown: query === ""
        ? browsed
        : Fuzzy.rank(browsed, query, nameOf)
    // what the carousel shows: the folder, or the matches of the query among all of them,
    // best first
    // an index into `shown`
    property int currentIndex: 0
    onQueryChanged: currentIndex = 0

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
    property string applyingPath: ""
    property bool randomPending: false

    // scale of a card `u` slots away from the centre
    function scaleAt(u) {
        return Math.max(minScale, 1 - scaleStep * Math.abs(u))
    }

    // centre-to-centre distance from the card `k` slots out to the one `k+1` slots out
    function pitch(k) {
        return cardWidth * (scaleAt(k) + scaleAt(k + 1)) / 2 + gap
    }

    // horizontal offset of a card `u` slots from the centre; fractional u interpolates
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

    // another panel took the pill, so this one gives way
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "wallpapers" && root.visible) {
                // a panel took the pill: hand our card over, or shrink back when nothing did
                if (PillState.handsOver("wallpapers")) root.giveWay()
                else root.close()
            }
        }
    }

    // the lock is about to take the screen: the picker closes back into the pill first
    Connections {
        target: PillState
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                root.close()
        }
    }

    function openPicker() {
        focusCurrent()
        if (!PillState.claim("wallpapers"))
            return
        Sounds.play("open")
        const from = PillState.takeOver()
        startW = from.w
        startH = from.h
        imagesOut = 1
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    // another panel took the pill: hand this card over and step aside at once, so the next
    // panel grows from the card's current size instead of from the pill
    function giveWay() {
        PillState.takeoverW = card.width
        PillState.takeoverH = card.height
        morph.stop()
        visible = false
        t = 0
        imagesOut = 1
    }

    function close() {
        if (visible)
            Sounds.play("close")
        if (PillState.owner === "wallpapers")
            PillState.returning = true
        startW = PillState.pillWidth
        startH = PillState.pillHeight
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    function toggle() {
        if (visible && PillState.owner === "wallpapers") {
            close()
        } else {
            openPicker()
        }
    }

    function apply(path) {
        applyingPath = path
        if (!visible)
            openPicker()
        canvas.loadImage("file://" + path)
    }

    function applyRandom() {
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
        duration: PillState.morphMs
        easing.type: PillState.openEase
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
            } else if (event.key === Qt.Key_Backspace) {
                root.query = root.query.slice(0, -1)
            } else if (event.key === Qt.Key_Left) {
                root.moveBy(-1, event.isAutoRepeat)
            } else if (event.key === Qt.Key_Right) {
                root.moveBy(1, event.isAutoRepeat)
            } else if (enter) {
                if (root.shown.length > 0)
                    root.apply(root.shown[root.currentIndex])
            } else if (event.text.length > 0 && event.text.charCodeAt(0) >= 0x20) {
                root.query += event.text
            } else {
                return
            }
            event.accepted = true
        }
    }

    // the card: starts exactly over the bar pill, then widens into the band
    // the outline is a notch, drawn behind the card and sized to it
    Notch {
        glow: true
        highlight: true
        shadow: true
        id: outline
        bodyWidth: card.width
        bodyHeight: card.height
        x: card.x - bodyX
        y: card.y
    }

    // the side islands give way to the card's width
    Binding {
        target: PillState
        property: "cardWidth"
        value: card.width
        when: PillState.owner === "wallpapers"
    }

    // the card gives the layout its geometry; the notch above is what's drawn
    Rectangle {
        id: card

        readonly property real fromW: root.startW
        readonly property real fromH: root.startH

        width: fromW + (root.bandWidth - fromW) * Math.max(0, root.t)
        height: fromH + (root.bandHeight - fromH) * Math.max(0, root.t)
        x: (root.width - width) / 2
        y: PillState.cardY(height, root.height)
        color: "transparent"
    }

    // only the band takes clicks: the bar's window masks its input to this while the picker is open
    readonly property Item maskItem: outline

    // header: the magnifier, what is typed (or what to type), then the folder in view and
    // shuffle. Fades in during the second half of the morph, like the carousel.
    Item {
        id: header
        x: card.x + root.pad
        y: card.y + root.pad
        width: Math.max(0, card.width - 2 * root.pad)
        height: root.headerH
        opacity: Math.max(0, (root.t - 0.5) * 2)

        Text {
            id: glass
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍉"
            color: Qt.alpha(Theme.fg, 0.5)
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
            color: root.query !== "" ? Theme.fg : Qt.alpha(Theme.fg, 0.4)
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
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }
            Text {
                text: "󰒝"
                color: shuffleMa.containsMouse ? Theme.accent : Qt.alpha(Theme.fg, 0.6)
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
        opacity: header.opacity
    }

    // carousel: cards are placed from their scaled widths, so neighbours
    // take only the space they show. Fades in during the second half of the morph.
    Item {
        id: carousel
        x: card.x + root.pad
        y: card.y + root.pad + root.headerH + 12
        width: Math.max(0, card.width - 2 * root.pad)
        height: root.carouselH
        clip: true
        opacity: Math.min(root.imagesOut, Math.max(0, (root.t - 0.5) * 2))

        // animated centre position, so moving between cards glides; the panels' elastic ease and
        // bounce, so the carousel springs onto the card it lands on
        property real pos: root.currentIndex
        Behavior on pos {
            NumberAnimation {
                duration: PillState.morphMs
                easing.type: PillState.openEase
                easing.period: PillState.easePeriod
            }
        }

        Repeater {
            model: root.shown

            Item {
                id: cell
                required property int index
                required property string modelData

                // slots from the centre; fractional while the carousel is moving
                readonly property real d: cell.index - carousel.pos
                readonly property bool busy: root.applyingPath === modelData
                readonly property bool current: root.currentIndex === cell.index
                // only the cards near the centre load their image: a folder of large files
                // decoded all at once is what made the thumbnails slow to appear
                readonly property bool near: Math.abs(cell.index - root.currentIndex) <= 5

                width: root.cardWidth
                height: root.cardHeight
                x: carousel.width / 2 - width / 2 + root.offsetFor(d)
                y: (carousel.height - height) / 2
                scale: root.scaleAt(d)
                opacity: Math.abs(d) > 4.5 ? 0 : Math.max(0.5, 1 - 0.15 * Math.abs(d))
                // a card that cannot be seen is not drawn
                visible: opacity > 0

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.r(10)
                    color: Qt.alpha(Theme.fg, 0.06)

                    // hidden rounded shape, used only to mask the thumbnail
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
                        // fades in instead of popping in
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

        // the cards dissolve into the panel at both ends. The fade is the panel colour at a
        // rising alpha, and it is what shows how far the list goes on, so it is strong at
        // the very edge. It takes no clicks.
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * 0.25
            // under glass the blur would show these as a box; the cards just end at the edge
            visible: !UserSettings.liquidGlass
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.alpha(Theme.bg, 0.95) }
                GradientStop { position: 0.4; color: Qt.alpha(Theme.bg, 0.55) }
                GradientStop { position: 1.0; color: Qt.alpha(Theme.bg, 0) }
            }
        }
        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * 0.25
            // under glass the blur would show these as a box; the cards just end at the edge
            visible: !UserSettings.liquidGlass
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.alpha(Theme.bg, 0) }
                GradientStop { position: 0.6; color: Qt.alpha(Theme.bg, 0.55) }
                GradientStop { position: 1.0; color: Qt.alpha(Theme.bg, 0.95) }
            }
        }
    }

    // under the carousel: the file name on the left, which of how many on the right
    Item {
        x: card.x + root.pad
        y: carousel.y + root.carouselH + 10
        width: Math.max(0, card.width - 2 * root.pad)
        height: root.nameH
        opacity: Math.max(0, (root.t - 0.5) * 2)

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
            color: Qt.alpha(Theme.fg, 0.4)
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(11)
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

    function finish(d) {
        let targetScheme = root.schemeOf(root.applyingPath)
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
        Quickshell.execDetached(
            ["wallpaper-theme", isLight ? "--light" : "--dark", root.applyingPath]
                .concat(result.palette).concat(result.ansi))
        Sounds.play("apply")
        // Remember current wallpaper for next boot
        root.currentPath = root.applyingPath
        Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$1\" >| \"$2\"",
                                   "sh", root.applyingPath, root.stateFile])

        // Write out the active scheme ID (e.g. "gruvbox", "nord", or "wallpaper")
        Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$1\" >| \"$2\"",
                                   "sh", targetScheme, root.schemeFile])

        root.applyingPath = ""
        root.close()
    }
}
