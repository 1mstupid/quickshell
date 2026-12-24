import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import "../../services"
import "../../services/data"
import "../focus_notch"

// The control panel, shown by the control drawer (Drawer.qml). Tiles for the quick switches,
// sliders for display and sound, and the power profile. The profile only shows on hardware
// that has it, and every item can be turned off in config.toml.
// The Wi-Fi and Bluetooth tiles switch on a tap and open their list from the
// arrow; the VPN tile opens its list. A list replaces the switches until Back.
// The arrow on Sound opens the per-app volumes. The drawer sizes its card to this page:
// 340 wide, and as tall as the rows are.
Item {
    id: root

    readonly property int cardWidth: 340
    readonly property int pad: 18
    readonly property int bottomPad: 14
    readonly property int tileGap: 8
    readonly property int tileWidth: (cardWidth - 2 * pad - tileGap) / 2

    implicitWidth: cardWidth
    implicitHeight: col.implicitHeight + bottomPad
    width: implicitWidth
    height: implicitHeight

    readonly property bool showProfile: UserSettings.powerProfile && Power.hasProfiles

    // every link that is up, so a wired connection shows even while the Wi-Fi radio is off
    readonly property string netSummary: {
        const parts = []
        if (Net.wiredUp)
            parts.push("Ethernet")
        if (Net.hasWifi && Net.wifiOn && Net.wifiConn !== "")
            parts.push(Net.wifiConn)
        if (parts.length)
            return parts.join(" · ")
        return Net.hasWifi && !Net.wifiOn ? "Off" : "Not connected"
    }

    // the connected device with the least battery left, of those that report it
    readonly property var btLowest: Net.btDevices
        .filter(d => d.connected && d.batteryAvailable)
        .sort((a, b) => a.battery - b.battery)[0] ?? null

    // "" for the switches, or "wifi", "bluetooth", "vpn" or "focus" for a sub-panel in their place
    property string view: ""
    readonly property bool inView: view !== ""

    // Emitted when a nested input (like Wi-Fi password) finishes so the drawer's keyHost reclaims focus.
    signal reclaimFocus()

    // Escape from a list goes back to the switches; false when there is no list to leave,
    // and then the drawer closes
    function leaveView(): bool {
        if (!inView)
            return false
        if (view === "wifi" && subLoader.item && subLoader.item.pwFor !== "") {
            subLoader.item.pwFor = ""
            return true
        }
        view = ""
        return true
    }

    // Ordered focusable tiles in the 2-column grid, matching their visual Grid order.
    readonly property var visibleTiles: {
        const out = []
        if (UserSettings.wifi) out.push("wifi")
        if (UserSettings.bluetooth) out.push("bluetooth")
        if (UserSettings.vpn && Net.vpnCount > 0) out.push("vpn")
        out.push("focus")
        if (UserSettings.nightLight) out.push("nightLight")
        if (UserSettings.keepAwake) out.push("keepAwake")
        if (UserSettings.screenshot) out.push("screenshot")
        out.push("theme")
        return out
    }

    // Ordered focusable rows below the tile grid: sliders, open per-app mixer streams, and power profile.
    readonly property var visibleRows: {
        const out = []
        if (UserSettings.brightness) out.push("brightness")
        if (Volume.audio !== null) {
            out.push("sound")
            if (mixerOpen) {
                for (let i = 0; i < playback.length; i++)
                    out.push("stream:" + i)
            }
        }
        if (showProfile) out.push("profile")
        return out
    }

    readonly property var navItems: visibleTiles.concat(visibleRows)
    property int focusIdx: 0
    readonly property string focusedKey: navItems.length > 0
        ? navItems[Math.max(0, Math.min(focusIdx, navItems.length - 1))] : ""

    onNavItemsChanged: {
        if (focusIdx >= navItems.length)
            focusIdx = Math.max(0, navItems.length - 1)
    }

    // Executes the primary action for the currently focused control.
    function activateFocused() {
        const k = focusedKey
        if (k === "wifi") {
            Sounds.play("toggle")
            if (Net.hasWifi) Net.toggleWifi()
            else view = "wifi"
        } else if (k === "bluetooth") {
            if (Net.btPresent) { Sounds.play("toggle"); Net.toggleBluetooth() }
        } else if (k === "vpn") {
            Sounds.play("toggle")
            view = "vpn"
        } else if (k === "focus") {
            FocusMode.toggle()
        } else if (k === "nightLight") {
            Sounds.play("toggle")
            Power.setNightLight(!Power.nightLight)
        } else if (k === "keepAwake") {
            Sounds.play("toggle")
            Power.setCaffeine(!Power.caffeine)
        } else if (k === "screenshot") {
            Sounds.play("toggle")
            DrawerState.hide()
            shot.restart()
        } else if (k === "theme") {
            if (!FocusMode.active) {
                Sounds.play("toggle")
                Quickshell.execDetached(["quickshell", "-p", Quickshell.shellDir, "ipc", "call", "colorschemes", "toggleMode"])
            }
        } else if (k === "sound" && Volume.audio) {
            Sounds.play("toggle")
            Volume.audio.muted = !Volume.audio.muted
        } else if (k.startsWith("stream:")) {
            const idx = parseInt(k.slice(7))
            if (playback[idx]?.audio) {
                Sounds.play("toggle")
                playback[idx].audio.muted = !playback[idx].audio.muted
            }
        } else if (k === "profile") {
            const profiles = ["power-saver", "balanced", "performance"]
            const next = (profiles.indexOf(Power.profile) + 1) % profiles.length
            Sounds.play("toggle")
            Power.setProfile(profiles[next])
        }
    }

    // Opens the expandable sub-list/mixer for the focused control, if it has one.
    function expandFocused() {
        const k = focusedKey
        if (k === "wifi" && Net.hasWifi) { Sounds.play("page"); view = "wifi"; return true }
        if (k === "bluetooth" && Net.btPresent) { Sounds.play("page"); view = "bluetooth"; return true }
        if (k === "vpn") { Sounds.play("page"); view = "vpn"; return true }
        if (k === "focus") { Sounds.play("page"); view = "focus"; return true }
        if (k === "sound" && Volume.audio !== null) { Sounds.play("page"); mixerOpen = !mixerOpen; return true }
        return false
    }

    // Adjusts focused slider or steps power profile left/right.
    function adjustFocused(delta) {
        const k = focusedKey
        const step = 0.05 * delta
        if (k === "brightness") {
            Sounds.play("slide")
            // Respect DDC/CI's step size so keyboard steps aren't rounded back to the current value.
            const bStep = Math.max(5, Power.brightnessStep)
            const minB = Power.hasBacklight ? 1 : 0
            Power.setBrightness(Math.max(minB, Math.min(100, Power.brightness + delta * bStep)))
            return true
        }
        if (k === "sound" && Volume.audio) {
            Sounds.play("slide")
            Volume.audio.volume = Math.max(0, Math.min(1, Volume.audio.volume + step))
            if (Volume.audio.muted) Volume.audio.muted = false
            return true
        }
        if (k.startsWith("stream:")) {
            const idx = parseInt(k.slice(7))
            if (playback[idx]?.audio) {
                Sounds.play("slide")
                playback[idx].audio.volume = Math.max(0, Math.min(1, playback[idx].audio.volume + step))
                if (playback[idx].audio.muted) playback[idx].audio.muted = false
                return true
            }
        }
        if (k === "profile") {
            const profiles = ["power-saver", "balanced", "performance"]
            const cur = Math.max(0, profiles.indexOf(Power.profile))
            const next = Math.max(0, Math.min(profiles.length - 1, cur + delta))
            if (next !== cur) {
                Sounds.play("toggle")
                Power.setProfile(profiles[next])
            }
            return true
        }
        return false
    }

    // Full keyboard navigation for Control Center (hjkl / arrows, Enter/Space, e/o expand, m mute).
    function handleKey(event): bool {
        if (inView) {
            if (subLoader.item && subLoader.item.handleKey && subLoader.item.handleKey(event))
                return true
            if (event.key === Qt.Key_Backspace) {
                leaveView()
                return true
            }
            return false
        }

        const nTiles = visibleTiles.length
        const nAll = navItems.length
        if (nAll === 0)
            return false

        const k = event.key
        const inTiles = focusIdx < nTiles

        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (inTiles) {
                if (focusIdx + 2 < nTiles) focusIdx += 2
                else if (nTiles < nAll) focusIdx = nTiles
            } else if (focusIdx + 1 < nAll) {
                focusIdx += 1
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (inTiles) {
                if (focusIdx - 2 >= 0) focusIdx -= 2
            } else if (focusIdx > nTiles) {
                focusIdx -= 1
            } else if (nTiles > 0) {
                focusIdx = nTiles - 1
            }
            return true
        }
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            if (inTiles) {
                if (focusIdx > 0) focusIdx -= 1
                return true
            }
            return adjustFocused(-1)
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            if (inTiles) {
                if (focusIdx + 1 < nTiles) focusIdx += 1
                return true
            }
            return adjustFocused(1)
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
            activateFocused()
            return true
        }
        if (k === Qt.Key_E || k === Qt.Key_O) {
            return expandFocused()
        }
        if (k === Qt.Key_M && Volume.audio) {
            Sounds.play("toggle")
            Volume.audio.muted = !Volume.audio.muted
            return true
        }
        return false
    }

    // run once the drawer has closed, so it is not in the shot
    readonly property var screenshotCommand: ["quickshell", "-p", Quickshell.shellDir, "ipc", "call", "screenshot", "capture"]

    // the per-app volume list under the volume slider; a right click on its icon toggles it
    property bool mixerOpen: false


    // streams only report their volume and properties once bound, so bind them
    // while the list is shown
    PwObjectTracker {
        objects: root.mixerOpen ? Volume.streams : []
    }

    // apps playing sound, by PipeWire's media class rather than the sink flag,
    // which does not say playback from capture; empty until the streams are bound
    readonly property var playback: Volume.streams.filter(n => n.properties["media.class"] === "Stream/Output/Audio")

    // so the brightness and profile rows are known before the first opening
    Component.onCompleted: Power.refresh()

    // the network tiles are read on demand, so keep them fresh while the page is up
    Timer {
        interval: 5000
        repeat: true
        running: root.visible
        onTriggered: Net.refreshState()
    }

    Timer {
        id: shot
        interval: 450
        onTriggered: Quickshell.execDetached(root.screenshotCommand)
    }

    // the lists and rows are read when the page comes up, not at every change
    onVisibleChanged: {
        if (visible) {
            Power.refresh()
            Net.refreshState()
            view = ""
            mixerOpen = false
            focusIdx = 0
        }
    }

    // a switch: a round badge with the icon, then name and state. The badge is what fills
    // while the switch is on; the tile itself stays quiet.
    component Tile: Rectangle {
        id: tile

        property string glyph
        property string title
        property string subtitle
        property bool active: false
        property bool focused: false
        // 0 to 1 draws a ring round a smaller badge; below 0 there is none
        property real level: -1
        // with an arrow at the right that opens a list, apart from the tap
        property bool expandable: false
        property bool playsSound: true
        signal clicked()
        signal expand()

        height: 48
        // Soft skin swaps capsule pills for Needt-style squircle tiles with crisp 1px borders.
        radius: Theme.softSkin ? Theme.r(14) : Theme.full(height)
        color: Theme.softSkin
            ? (tileMouse.containsMouse || tile.focused ? Theme.surfaceHover : Theme.surfaceElevated)
            : Qt.alpha(Theme.fg, tileMouse.containsMouse || tile.focused ? 0.12 : 0.06)
        border.width: tile.focused ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
        border.color: tile.focused ? Theme.accent : (tile.active ? Qt.alpha(Theme.accent, 0.45) : Theme.surfaceBorder)
        Behavior on color { ColorAnimation { duration: 120 } }
        Behavior on border.color { ColorAnimation { duration: 120 } }

        // keyboard hint tools find a target by its role
        Accessible.role: Accessible.Button
        Accessible.name: tile.title

        // holds its width with or without the ring, so the names stay in line
        Item {
            id: badge
            anchors.left: parent.left
            anchors.leftMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            width: 32
            height: 32

            Ring {
                visible: tile.level >= 0
                size: parent.width
                fraction: Math.max(0, tile.level)
                tint: tile.level <= 0.2 ? Theme.alert : Theme.accent
            }

            Rectangle {
                anchors.centerIn: parent
                width: tile.level >= 0 ? 22 : 32
                height: width
                radius: Theme.full(width)
                color: tile.active ? Theme.accent : Qt.alpha(Theme.fg, 0.10)
                Behavior on color { ColorAnimation { duration: 120 } }

                Text {
                    anchors.centerIn: parent
                    text: tile.glyph
                    color: tile.active ? Theme.bg : Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(tile.level >= 0 ? 13 : 16)
                }
            }
        }

        Column {
            anchors.left: badge.right
            anchors.leftMargin: 8
            anchors.right: parent.right
            anchors.rightMargin: tile.expandable ? 26 : 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Text {
                width: parent.width
                text: tile.title
                elide: Text.ElideRight
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                font.bold: true
            }
            Text {
                width: parent.width
                visible: tile.subtitle !== ""
                text: tile.subtitle
                elide: Text.ElideRight
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
            }
        }

        MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (tile.playsSound)
                    Sounds.play("toggle")
                tile.clicked()
            }
        }

        Text {
            visible: tile.expandable
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 16
            horizontalAlignment: Text.AlignHCenter
            text: "›"
            color: Qt.alpha(Theme.fg, 0.6)
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(18)
        }

        // above the tile's own area, so the arrow does not switch
        MouseArea {
            visible: tile.expandable
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            width: 34
            cursorShape: Qt.PointingHandCursor
            onClicked: tile.expand()
        }
    }

    // a card with a name over a thick track, the icon inside it and the number at the
    // right; click or drag the track to set `value` (0 to 1). The icon is a button when
    // `iconActive` (mute); the arrow, when `expandable`, opens something under the card.
    component SliderRow: Rectangle {
        id: row

        property string title
        property string glyph
        property real value: 0
        property string readout
        // a muted look, for a muted output
        property bool dim: false
        property bool focused: false
        property bool iconActive: false
        property bool expandable: false
        property bool expanded: false
        signal moved(real v)
        signal glyphClicked()
        signal glyphRightClicked()
        signal expand()

        height: 62
        radius: Theme.r(16)
        color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.06)
        border.width: row.focused ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
        border.color: row.focused ? Theme.accent : Theme.surfaceBorder

        Text {
            id: rowTitle
            x: 12
            y: 8
            text: row.title
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(11)
            font.bold: true
        }

        Text {
            id: rowArrow
            visible: row.expandable
            anchors.right: parent.right
            anchors.rightMargin: 12
            y: 5
            width: 10
            horizontalAlignment: Text.AlignHCenter
            text: "›"
            rotation: row.expanded ? 90 : 0
            color: Qt.alpha(Theme.fg, 0.6)
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(16)
            Behavior on rotation { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            MouseArea {
                anchors.fill: parent
                anchors.margins: -6
                cursorShape: Qt.PointingHandCursor
                onClicked: row.expand()
            }
        }

        Text {
            anchors.right: row.expandable ? rowArrow.left : parent.right
            anchors.rightMargin: row.expandable ? 6 : 12
            y: 8
            text: row.readout
            color: Qt.alpha(Theme.fg, row.dim ? 0.4 : 0.6)
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(11)
            font.bold: true
        }

        Rectangle {
            id: track
            x: 8
            y: 28
            width: parent.width - 16
            height: 26
            radius: Theme.r(13)
            color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.10)
            clip: true

            Rectangle {
                id: fill
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * Math.max(0, Math.min(1, row.dim ? 0 : row.value))
                radius: parent.radius
                color: Theme.accent
            }

            Text {
                id: rowIcon
                x: 8
                width: 20
                height: parent.height
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: row.glyph
                // dark on the fill, light on the bare track
                color: fill.width > 28 ? Theme.bg : Qt.alpha(Theme.fg, row.dim ? 0.5 : 0.8)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconLg
            }
        }

        MouseArea {
            anchors.fill: track

            function set(x) {
                row.moved(Math.max(0, Math.min(1, x / width)))
            }
            onPressed: mouse => {
                Sounds.play("slide")
                set(mouse.x)
            }
            onPositionChanged: mouse => {
                if (pressed)
                    set(mouse.x)
            }
        }

        // over the track's, so the icon mutes and does not set the level
        MouseArea {
            enabled: row.iconActive
            x: track.x
            y: track.y
            width: 36
            height: track.height
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) {
                    row.glyphRightClicked()
                } else {
                    Sounds.play("toggle")
                    row.glyphClicked()
                }
            }
        }
    }

    // one app's volume: its name on the card; the icon mutes just that app
    component StreamRow: Column {
        id: stream

        required property var node
        property bool focused: false
        readonly property var audio: node.audio

        spacing: 0

        SliderRow {
            width: parent.width
            focused: stream.focused
            title: stream.node.properties["application.name"] || stream.node.description || stream.node.name
            glyph: stream.audio.muted ? "󰝟" : "󰕾"
            value: Math.min(1, stream.audio.volume)
            readout: stream.audio.muted ? "MU" : Math.min(100, Math.round(stream.audio.volume * 100)).toString()
            dim: stream.audio.muted
            iconActive: true
            onMoved: v => {
                stream.audio.volume = v
                if (stream.audio.muted)
                    stream.audio.muted = false
            }
            onGlyphClicked: stream.audio.muted = !stream.audio.muted
        }
    }

    Column {
        id: col
        x: root.pad
        width: root.cardWidth - 2 * root.pad
        spacing: 12

        Grid {
            columns: 2
            spacing: root.tileGap
            visible: !root.inView

            Tile {
                width: root.tileWidth
                visible: UserSettings.wifi
                focused: root.focusedKey === "wifi"
                // without a wireless device this shows the wired link and only opens the list
                expandable: Net.hasWifi
                glyph: "󰖩"
                title: Net.hasWifi ? "Wi-Fi" : "Network"
                // a wireless card that is idle while the cable is up reads "Ethernet", not "Not connected"
                subtitle: root.netSummary
                active: Net.wiredUp || (Net.hasWifi && Net.wifiOn)
                onClicked: {
                    if (Net.hasWifi)
                        Net.toggleWifi()
                    else
                        root.view = "wifi"
                }
                onExpand: root.view = "wifi"
            }
            Tile {
                width: root.tileWidth
                // shown even without an adapter, so its absence is visible; it is dimmed and inert then
                visible: UserSettings.bluetooth
                focused: root.focusedKey === "bluetooth"
                opacity: Net.btPresent ? 1 : 0.4
                expandable: Net.btPresent
                glyph: "󰂯"
                title: "Bluetooth"
                subtitle: !Net.btPresent ? "No adapter" : !Net.btOn ? "Off"
                    : root.btLowest ? root.btLowest.name : "On"
                active: Net.btOn
                level: root.btLowest ? root.btLowest.battery : -1
                onClicked: if (Net.btPresent) Net.toggleBluetooth()
                onExpand: root.view = "bluetooth"
            }
            // which profile to switch is a choice, so a tap opens the list
            Tile {
                width: root.tileWidth
                visible: UserSettings.vpn && Net.vpnCount > 0
                focused: root.focusedKey === "vpn"
                glyph: "󰦝"
                title: "VPN"
                subtitle: Net.vpnActive.length === 0 ? "Off"
                    : Net.vpnActive.length === 1 ? Net.vpnActive[0]
                    : Net.vpnActive.length + " active"
                active: Net.vpnActive.length > 0
                onClicked: root.view = "vpn"
            }

            Tile {
                width: root.tileWidth
                focused: root.focusedKey === "focus"
                expandable: true
                playsSound: false
                glyph: FocusMode.locked ? "󰌾" : (FocusMode.active ? "󰤄" : "󰂛")
                title: "Focus"
                subtitle: FocusMode.locked ? ("Locked · " + FocusMode.remainingLabel)
                    : FocusMode.active ? "Focus"
                    : Notifications.muted ? "Muted" : "Off"
                active: FocusMode.active || Notifications.muted
                onClicked: FocusMode.toggle()
                onExpand: root.view = "focus"
            }
            Tile {
                width: root.tileWidth
                visible: UserSettings.nightLight
                focused: root.focusedKey === "nightLight"
                glyph: "󰖔"
                title: "Night light"
                subtitle: Power.nightLight ? "On" : "Off"
                active: Power.nightLight
                onClicked: Power.setNightLight(!Power.nightLight)
            }
            Tile {
                width: root.tileWidth
                visible: UserSettings.keepAwake
                focused: root.focusedKey === "keepAwake"
                glyph: "󰅶"
                title: "Keep awake"
                subtitle: Power.caffeine ? "On" : "Off"
                active: Power.caffeine
                onClicked: Power.setCaffeine(!Power.caffeine)
            }
            Tile {
                width: root.tileWidth
                visible: UserSettings.screenshot
                focused: root.focusedKey === "screenshot"
                glyph: "󰄀"
                title: "Screenshot"
                onClicked: {
                    DrawerState.hide()
                    shot.restart()
                }
            }
            // Dark/Light mode toggle tile (blocked while Focus Mode locks out colorscheme changes)
            Tile {
                width: root.tileWidth
                focused: root.focusedKey === "theme"
                opacity: FocusMode.active ? 0.4 : 1
                playsSound: !FocusMode.active
                glyph: Theme.light ? "󰖨" : "󰔎"
                title: "Theme"
                subtitle: Theme.light ? "Light" : "Dark"
                active: Theme.light

                onClicked: if (!FocusMode.active) Quickshell.execDetached([
                    "quickshell", "-p", Quickshell.shellDir, "ipc", "call", "colorschemes", "toggleMode"
                ])
            }
        }

        Column {
            width: parent.width
            spacing: 8
            visible: !root.inView && (Volume.audio !== null || UserSettings.brightness)

            SliderRow {
                width: parent.width
                visible: UserSettings.brightness
                focused: root.focusedKey === "brightness"
                title: "Display"
                glyph: "󰃟"
                value: Power.brightness / 100
                readout: Power.brightness.toString()
                onMoved: v => Power.setBrightness(v * 100)
            }

            SliderRow {
                width: parent.width
                visible: Volume.audio !== null
                focused: root.focusedKey === "sound"
                title: "Sound"
                glyph: Volume.muted ? "󰝟" : "󰕾"
                value: Volume.audio ? Math.min(1, Volume.audio.volume) : 0
                readout: Volume.muted ? "MU" : Volume.volume.toString()
                dim: Volume.muted
                iconActive: true
                // the per-app volumes; a right click on the icon does the same
                expandable: true
                expanded: root.mixerOpen
                onMoved: v => {
                    Volume.audio.volume = v
                    if (Volume.audio.muted)
                        Volume.audio.muted = false
                }
                onGlyphClicked: Volume.audio.muted = !Volume.audio.muted
                onGlyphRightClicked: root.mixerOpen = !root.mixerOpen
                onExpand: root.mixerOpen = !root.mixerOpen
            }

            // per-app volumes; the panel eases taller to fit them
            Column {
                width: parent.width
                spacing: 8
                visible: root.mixerOpen && Volume.audio !== null

                Repeater {
                    model: root.playback

                    StreamRow {
                        required property var modelData
                        required property int index
                        node: modelData
                        focused: root.focusedKey === "stream:" + index
                        width: parent.width
                    }
                }

                Text {
                    visible: root.playback.length === 0
                    text: "No app is playing audio"
                    color: Qt.alpha(Theme.fg, 0.5)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                }
            }
        }

        // power profile: one of three, the current one filled (or bordered elevated pill in Soft skin)
        Rectangle {
            visible: !root.inView && root.showProfile
            width: col.width
            height: Theme.softSkin ? 32 : 28
            radius: Theme.full(height)
            color: Theme.softSkin ? Theme.surfaceRecessed : "transparent"
            border.width: root.focusedKey === "profile" ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
            border.color: root.focusedKey === "profile" ? Theme.accent : Theme.surfaceBorder

            Row {
                anchors.fill: parent
                anchors.margins: Theme.softSkin ? 2 : 0
                spacing: Theme.softSkin ? 2 : 4

                Repeater {
                    model: [
                        { label: "Quiet", key: "power-saver" },
                        { label: "Balanced", key: "balanced" },
                        { label: "Performance", key: "performance" }
                    ]

                    Rectangle {
                        id: seg
                        required property var modelData
                        readonly property bool current: Power.profile === modelData.key

                        width: (parent.width - 2 * parent.spacing) / 3
                        height: parent.height
                        radius: Theme.full(height)
                        color: Theme.softSkin
                            ? (current ? Theme.surfaceElevated : segMouse.containsMouse ? Qt.alpha(Theme.fg, 0.05) : "transparent")
                            : (current ? Theme.accent : Qt.alpha(Theme.fg, segMouse.containsMouse ? 0.10 : 0.06))
                        border.width: Theme.softSkin && current ? Theme.bw(1) : 0
                        border.color: Theme.surfaceBorderStrong
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: seg.modelData.label
                            color: Theme.softSkin
                                ? (seg.current ? Theme.fg : Qt.alpha(Theme.fg, 0.6))
                                : (seg.current ? Theme.bg : Theme.fg)
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                            font.bold: seg.current
                        }

                        MouseArea {
                            id: segMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: Power.setProfile(seg.modelData.key)
                        }
                    }
                }
            }
        }

        // a network list, in place of the switches
        Column {
            visible: root.inView
            width: parent.width
            spacing: 6

            Rectangle {
                width: backRow.implicitWidth + 20
                height: 24
                radius: Theme.full(height)
                color: Qt.alpha(Theme.fg, backMouse.containsMouse ? 0.14 : 0.08)

                Row {
                    id: backRow
                    anchors.centerIn: parent
                    spacing: 6

                    Text {
                        text: "‹"
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(13)
                    }
                    Text {
                        text: "Back"
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                    }
                }

                MouseArea {
                    id: backMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.view = ""
                }
            }

            Item {
                width: parent.width
                height: 230

                // the lists keep their own 10 px margins, so the loader reaches past
                // the padding to line them up with the switches
                Loader {
                    id: subLoader
                    x: -10
                    width: parent.width + 20
                    height: parent.height
                    active: root.inView
                    source: root.view === "wifi" ? "WifiPanel.qml"
                                            : root.view === "bluetooth" ? "BluetoothPanel.qml"
                                            : root.view === "vpn" ? "VpnPanel.qml"
                                            : root.view === "focus" ? "FocusPanel.qml"
                                            : ""
                }
                Connections {
                    target: subLoader.item
                    ignoreUnknownSignals: true
                    function onFocusBack() { root.reclaimFocus() }
                }
            }
        }
    }
}
