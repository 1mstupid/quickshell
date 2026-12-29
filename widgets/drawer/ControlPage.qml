import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Services.Pipewire
import "../../services"
import "../../services/data"
import "../common"
import "../bar/media"

// The control panel, shown by the control drawer (Drawer.qml).
// Segmented into keyboard-addressable sections (1–5):
//   1. Stateful rows with sub-panels (Wi-Fi, Bluetooth, VPN, Focus)
//   2. Quick on/off toggle strip (Night, Awake, Shot, Theme)
//   3. Slim sliders (Display, Sound + expandable audio outputs & per-app mixer)
//   4. Power profile selector (Quiet, Balanced, Performance)
//   5. Compact MPRIS Now Playing controls (shown when media is active)
// The drawer sizes its card to this page: 340 wide, and as tall as the sections are.
Item {
    id: root

    readonly property int cardWidth: 340
    readonly property int pad: 14
    readonly property int bottomPad: 14
    readonly property int innerW: cardWidth - 2 * pad
    readonly property int stripGap: 8

    implicitWidth: cardWidth
    implicitHeight: col.implicitHeight + bottomPad
    width: implicitWidth
    height: implicitHeight

    readonly property bool showProfile: UserSettings.powerProfile && Power.hasProfiles
    readonly property bool showSliders: Volume.audio !== null || UserSettings.brightness

    // Shared quiet tonal palette matching the launcher & power menu grammar.
    readonly property color accentTint: Qt.alpha(Theme.primary, Theme.light ? 0.16 : 0.18)
    readonly property color focusWash: Qt.alpha(Theme.primary, Theme.light ? 0.14 : 0.16)
    readonly property color hoverWash: Theme.softSkin ? Theme.surfaceHover : Qt.alpha(Theme.fg, Theme.light ? 0.06 : 0.07)
    readonly property color recessedBg: Theme.softSkin
        ? Theme.surfaceRecessed
        : Qt.alpha(Theme.fg, Theme.light ? 0.10 : 0.13)
    readonly property color recessedHoverBg: Theme.mix(recessedBg, Theme.fg, Theme.light ? 0.07 : 0.12)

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

    // connected Bluetooth device with lowest reported battery, or any connected device
    readonly property var btLowest: Net.btDevices
        .filter(d => d.connected && d.batteryAvailable)
        .sort((a, b) => a.battery - b.battery)[0] ?? null
    readonly property var btConnected: btLowest ?? (Net.btDevices.find(d => d.connected) ?? null)
    readonly property string btSummary: {
        if (!Net.btPresent)
            return "No adapter"
        if (!Net.btOn)
            return "Off"
        if (btLowest)
            return btLowest.name + " · " + Math.round(btLowest.battery * 100) + "%"
        if (btConnected)
            return btConnected.name
        return "On"
    }

    // "" for the main view, or "wifi", "bluetooth", "vpn" or "focus" for a sub-panel
    property string view: ""
    readonly property bool inView: view !== ""

    // Emitted when a nested input (like Wi-Fi password) finishes so the drawer's keyHost reclaims focus.
    signal reclaimFocus()

    // Escape from a list goes back to the switches; false when there is no list to leave,
    // and then the drawer closes.
    function leaveView(): bool {
        if (!inView)
            return false
        if (view === "wifi" && subLoader.item && subLoader.item.pwFor !== "") {
            subLoader.item.pwFor = ""
            return true
        }
        Sounds.play("page")
        view = ""
        return true
    }

    // ── Four keyboard-navigable sections (1–4) ───────────────────────────────
    // Section 1: stateful rows with sub-panels (skip disabled Bluetooth row in keyboard nav)
    readonly property var sec1: {
        const out = []
        if (UserSettings.wifi) out.push("wifi")
        if (UserSettings.bluetooth && Net.btPresent) out.push("bluetooth")
        if (UserSettings.vpn && Net.vpnCount > 0) out.push("vpn")
        out.push("focus")
        return out
    }

    // Section 2: plain on/off quick toggle strip (skip Theme while disabled in FocusMode)
    readonly property var sec2: {
        const out = []
        if (UserSettings.nightLight) out.push("nightLight")
        if (UserSettings.keepAwake) out.push("keepAwake")
        if (UserSettings.screenshot) out.push("screenshot")
        if (!FocusMode.active) out.push("theme")
        return out
    }

    // Section 3: slim sliders (plus open output sinks & per-app mixer streams)
    readonly property var sec3: {
        const out = []
        if (UserSettings.brightness) out.push("brightness")
        if (Volume.audio !== null) {
            out.push("sound")
            if (mixerOpen) {
                for (let i = 0; i < sinks.length; i++)
                    out.push("sink:" + i)
                for (let i = 0; i < playback.length; i++)
                    out.push("stream:" + i)
            }
        }
        return out
    }

    // Section 4: power profile selector
    readonly property var sec4: showProfile ? ["profile"] : []

    // Section 5: compact MPRIS player (when any player is active)
    readonly property var sec5: media.present ? ["media"] : []

    readonly property var navItems: sec1.concat(sec2, sec3, sec4, sec5)
    property int focusIdx: 0
    // Start with visible keyboard focus on open so the first Enter/Space/Right acts immediately.
    property bool keyboardFocus: true
    // Remembers the last column used in Section 2 when moving vertically across the strip.
    property int lastStripCol: 0
    property string _trackedKey: ""
    readonly property string activeKey: navItems.length > 0
        ? navItems[Math.max(0, Math.min(focusIdx, navItems.length - 1))] : ""
    readonly property string focusedKey: keyboardFocus ? activeKey : ""

    onFocusIdxChanged: {
        if (focusIdx >= 0 && focusIdx < navItems.length)
            _trackedKey = navItems[focusIdx]
    }

    onNavItemsChanged: {
        if (_trackedKey !== "") {
            const idx = navItems.indexOf(_trackedKey)
            if (idx >= 0) {
                focusIdx = idx
                return
            }
        }
        if (focusIdx >= navItems.length)
            focusIdx = Math.max(0, navItems.length - 1)
    }

    function focusSection(sectionNum): bool {
        const s1 = sec1.length
        const s2 = sec2.length
        const s3 = sec3.length
        const s4 = sec4.length
        const s5 = sec5.length
        let target = -1
        if (sectionNum === 1 && s1 > 0) target = 0
        else if (sectionNum === 2 && s2 > 0) target = s1 + Math.min(lastStripCol, s2 - 1)
        else if (sectionNum === 3 && s3 > 0) target = s1 + s2
        else if (sectionNum === 4 && s4 > 0) target = s1 + s2 + s3
        else if (sectionNum === 5 && s5 > 0) target = s1 + s2 + s3 + s4
        if (target < 0)
            return false
        if (!keyboardFocus || focusIdx !== target) {
            keyboardFocus = true
            focusIdx = target
            Sounds.play("slide")
        }
        return true
    }

    // Executes the primary action for the currently focused control.
    function activateFocused() {
        const k = activeKey
        if (k === "wifi") {
            Sounds.play("toggle")
            if (Net.hasWifi) Net.toggleWifi()
            else view = "wifi"
        } else if (k === "bluetooth") {
            if (Net.btPresent) { Sounds.play("toggle"); Net.toggleBluetooth() }
        } else if (k === "vpn") {
            Sounds.play("page")
            view = "vpn"
        } else if (k === "focus") {
            Sounds.play("page")
            view = "focus"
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
        } else if (k.startsWith("sink:")) {
            const idx = parseInt(k.slice(5))
            if (sinks[idx]) {
                Sounds.play("toggle")
                Pipewire.preferredDefaultAudioSink = sinks[idx]
            }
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
        } else if (k === "media" && (media.player?.canTogglePlaying ?? false)) {
            Sounds.play("toggle")
            media.player.togglePlaying()
        }
    }

    // Opens the expandable sub-list/mixer for the focused control, if it has one.
    function expandFocused() {
        const k = activeKey
        if (k === "wifi" && Net.hasWifi) { Sounds.play("page"); view = "wifi"; return true }
        if (k === "bluetooth" && Net.btPresent) { Sounds.play("page"); view = "bluetooth"; return true }
        if (k === "vpn") { Sounds.play("page"); view = "vpn"; return true }
        if (k === "focus") { Sounds.play("page"); view = "focus"; return true }
        if (k === "sound" && Volume.audio !== null) { Sounds.play("page"); mixerOpen = !mixerOpen; return true }
        return false
    }

    // Adjusts focused slider or steps power profile left/right.
    function adjustFocused(delta) {
        const k = activeKey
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
        if (k === "media") {
            if (delta > 0 && (media.player?.canGoNext ?? false)) {
                Sounds.play("slide")
                media.player.next()
                return true
            }
            if (delta < 0 && (media.player?.canGoPrevious ?? false)) {
                Sounds.play("slide")
                media.player.previous()
                return true
            }
            return false
        }
        return false
    }

    // Full keyboard navigation for Control Center:
    // 1–4 jump to sections, hjkl/arrows navigate & adjust, →/l/e/o expand, Enter/Space activate, m mutes.
    function handleKey(event): bool {
        if (inView) {
            if (subLoader.item && subLoader.item.handleKey && subLoader.item.handleKey(event))
                return true
            const typingPw = view === "wifi" && subLoader.item && subLoader.item.pwFor !== ""
            if (!typingPw && (event.key === Qt.Key_Backspace || event.key === Qt.Key_Left || event.key === Qt.Key_H)) {
                if (event.key === Qt.Key_Backspace && event.isAutoRepeat)
                    return true
                leaveView()
                return true
            }
            return false
        }

        const s1End = sec1.length
        const s2End = s1End + sec2.length
        const s3End = s2End + sec3.length
        const nAll = navItems.length
        if (nAll === 0)
            return false

        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        // Direct section jumps (1–5)
        if (k === Qt.Key_1) return focusSection(1)
        if (k === Qt.Key_2) return focusSection(2)
        if (k === Qt.Key_3) return focusSection(3)
        if (k === Qt.Key_4) return focusSection(4)
        if (k === Qt.Key_5) return focusSection(5)

        // MPRIS seek shortcuts (Shift+. / Shift+,) when media is active
        if (media.present && (k === Qt.Key_Greater || (shift && k === Qt.Key_Period))) {
            if (media.seekBy(10))
                Sounds.play("slide")
            return true
        }
        if (media.present && (k === Qt.Key_Less || (shift && k === Qt.Key_Comma))) {
            if (media.seekBy(-10))
                Sounds.play("slide")
            return true
        }

        const inSec1 = focusIdx < s1End
        const inSec2 = focusIdx >= s1End && focusIdx < s2End
        const inSec3 = focusIdx >= s2End && focusIdx < s3End

        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (!keyboardFocus) {
                keyboardFocus = true
                focusIdx = 0
                Sounds.play("slide")
                return true
            }
            if (inSec1) {
                if (focusIdx + 1 < s1End) focusIdx += 1
                else if (sec2.length > 0) focusIdx = s1End + Math.min(lastStripCol, sec2.length - 1)
                else if (s2End < nAll) focusIdx = s2End
            } else if (inSec2) {
                if (s2End < nAll) focusIdx = s2End
            } else if (focusIdx + 1 < nAll) {
                focusIdx += 1
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (!keyboardFocus) {
                keyboardFocus = true
                focusIdx = nAll - 1
                Sounds.play("slide")
                return true
            }
            if (inSec1) {
                if (focusIdx > 0) focusIdx -= 1
            } else if (inSec2) {
                if (s1End > 0) focusIdx = s1End - 1
            } else if (inSec3 && focusIdx === s2End) {
                if (sec2.length > 0) focusIdx = s1End + Math.min(lastStripCol, sec2.length - 1)
                else if (s1End > 0) focusIdx = s1End - 1
            } else if (focusIdx === s3End) {
                if (sec3.length > 0) focusIdx = s3End - 1
                else if (sec2.length > 0) focusIdx = s1End + Math.min(lastStripCol, sec2.length - 1)
                else if (s1End > 0) focusIdx = s1End - 1
            } else if (focusIdx > 0) {
                focusIdx -= 1
            }
            return true
        }
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            if (!keyboardFocus) {
                keyboardFocus = true
                Sounds.play("slide")
                return true
            }
            if (inSec2) {
                if (focusIdx > s1End) {
                    focusIdx -= 1
                    lastStripCol = focusIdx - s1End
                }
                return true
            }
            if (!inSec1)
                return adjustFocused(-1)
            return true
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            if (!keyboardFocus) {
                keyboardFocus = true
                Sounds.play("slide")
                return true
            }
            if (inSec1)
                return expandFocused()
            if (inSec2) {
                if (focusIdx + 1 < s2End) {
                    focusIdx += 1
                    lastStripCol = focusIdx - s1End
                }
                return true
            }
            return adjustFocused(1)
        }
        if (k === Qt.Key_Tab) {
            if (!keyboardFocus) {
                keyboardFocus = true
                focusIdx = 0
                return true
            }
            focusIdx = (focusIdx + 1) % nAll
            if (focusIdx >= s1End && focusIdx < s2End)
                lastStripCol = focusIdx - s1End
            return true
        }
        if (k === Qt.Key_Backtab) {
            if (!keyboardFocus) {
                keyboardFocus = true
                focusIdx = nAll - 1
                return true
            }
            focusIdx = (focusIdx - 1 + nAll) % nAll
            if (focusIdx >= s1End && focusIdx < s2End)
                lastStripCol = focusIdx - s1End
            return true
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
            if (event.isAutoRepeat)
                return true
            if (!keyboardFocus) {
                keyboardFocus = true
                return true
            }
            activateFocused()
            return true
        }
        if (k === Qt.Key_E || k === Qt.Key_O) {
            if (event.isAutoRepeat)
                return true
            if (!keyboardFocus) {
                keyboardFocus = true
                return true
            }
            return expandFocused()
        }
        if (k === Qt.Key_M && Volume.audio) {
            if (event.isAutoRepeat)
                return true
            Sounds.play("toggle")
            Volume.audio.muted = !Volume.audio.muted
            return true
        }
        return false
    }

    // run once the drawer has closed, so it is not in the shot
    readonly property var screenshotCommand: ["quickshell", "-p", Quickshell.shellDir, "ipc", "call", "screenshot", "capture"]

    // the audio outputs & per-app volume list under the volume slider; right-click or expand toggles it
    property bool mixerOpen: false

    // Audio sinks & streams only report their metadata/volume once bound, so bind while open
    readonly property var sinks: Pipewire.nodes.values.filter(n => n.isSink && !n.isStream)

    PwObjectTracker {
        objects: root.mixerOpen ? root.sinks.concat(Volume.streams) : []
    }

    // apps playing sound, by PipeWire's media class rather than the sink flag,
    // which does not say playback from capture; empty until the streams are bound
    readonly property var playback: Volume.streams.filter(n => n.properties["media.class"] === "Stream/Output/Audio")

    // Live MPRIS state; polls track position only while the main drawer view is on screen
    MediaState { id: media; active: root.visible && !root.inView }

    // so the brightness and profile rows are known before the first opening
    Component.onCompleted: Power.refresh()

    // the network rows are read on demand, so keep them fresh while the page is up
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
            keyboardFocus = true
            lastStripCol = 0
        }
    }

    // ── Section 1 component: stateful action row with right-hand status + chevron ──
    component ControlRow: Rectangle {
        id: cRow

        property string glyph
        property string title
        property string statusText
        property bool active: false
        property bool focused: false
        property bool expandable: true
        property bool playsSound: true
        signal clicked()
        signal expand()

        width: parent.width
        height: 38
        radius: Theme.r(10)
        color: cRow.focused ? root.focusWash
            : (rowMouse.containsMouse || expandMouse.containsMouse) ? root.hoverWash
            : "transparent"
        Behavior on color { ColorAnimation { duration: 100 } }

        Accessible.role: Accessible.Button
        Accessible.name: cRow.title

        Item {
            id: rowIconBox
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 20
            height: 20

            Text {
                anchors.centerIn: parent
                text: cRow.glyph
                color: cRow.active ? Theme.primary : Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(15)
                Behavior on color { ColorAnimation { duration: 120 } }
            }
        }

        Text {
            id: rowLabel
            anchors.left: rowIconBox.right
            anchors.leftMargin: 10
            anchors.right: statusWrap.left
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: cRow.title
            elide: Text.ElideRight
            color: Theme.fg
            opacity: cRow.focused || cRow.active ? 1.0 : 0.85
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(13)
            font.weight: cRow.focused ? Font.Medium : Font.Normal
        }

        Row {
            id: statusWrap
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            Text {
                id: statusLabel
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, 140)
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                text: cRow.statusText
                color: expandMouse.containsMouse ? Theme.fg : (cRow.active ? Theme.fgMuted : Theme.fgFaint)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }

            Text {
                visible: cRow.expandable
                anchors.verticalCenter: parent.verticalCenter
                text: "›"
                color: expandMouse.containsMouse ? Theme.fg : Theme.fgFaint
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(15)
            }
        }

        MouseArea {
            id: rowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                if (cRow.playsSound)
                    Sounds.play("toggle")
                cRow.clicked()
            }
        }

        // Clicking the status readout or chevron opens the submenu instead of toggling.
        MouseArea {
            id: expandMouse
            visible: cRow.expandable
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            width: Math.max(44, statusWrap.width + 20)
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                Sounds.play("page")
                cRow.expand()
            }
        }
    }

    // ── Section 2 component: icon-only circular tactile toggle badge ─────────
    component StripTile: Rectangle {
        id: tile

        property string glyph
        property string title
        property bool active: false
        property bool focused: false
        property bool disabled: false
        property bool playsSound: true
        signal clicked()

        readonly property bool hovered: !tile.disabled && tileMouse.containsMouse

        height: 44
        radius: Theme.r(10)
        color: tile.focused ? root.focusWash : "transparent"
        Behavior on color { ColorAnimation { duration: 100 } }

        Accessible.role: Accessible.Button
        Accessible.name: tile.title

        Rectangle {
            id: badge
            anchors.centerIn: parent
            width: 36
            height: 36
            radius: Theme.full(height)
            color: tile.active
                ? (tile.hovered ? Theme.mix(Theme.accent, Theme.onAccent, 0.10) : Theme.accent)
                : (tile.hovered ? root.recessedHoverBg : root.recessedBg)
            border.width: tile.active
                ? (Theme.outlined ? Theme.outlineWidth : 0)
                : (Theme.outlined ? Theme.outlineWidth : Theme.bw(1))
            border.color: tile.active
                ? Theme.outlineColor
                : (tile.focused ? Qt.alpha(Theme.primary, 0.6)
                    : (Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder))
            scale: !tile.disabled && tileMouse.pressed ? 0.92 : 1.0
            Behavior on color { ColorAnimation { duration: 110 } }
            Behavior on border.color { ColorAnimation { duration: 110 } }
            Behavior on scale { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

            Text {
                anchors.centerIn: parent
                text: tile.glyph
                color: tile.active ? Theme.onAccent
                    : (tile.focused || tile.hovered ? Theme.fg : Theme.fgMuted)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(16)
                Behavior on color { ColorAnimation { duration: 110 } }
            }
        }

        MouseArea {
            id: tileMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: tile.disabled ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: {
                if (tile.disabled)
                    return
                if (tile.playsSound)
                    Sounds.play("toggle")
                tile.clicked()
            }
        }
    }

    // ── Section 3 component: macOS-style fat pill slider row ─────────────────
    component SliderRow: Item {
        id: sRow

        property string glyph
        property real value: 0
        property string readout
        // a muted look, for a muted output
        property bool dim: false
        property bool focused: false
        property bool iconActive: false
        property bool expandable: false
        property bool expanded: false
        property string accessibleLabel: ""
        signal moved(real v)
        signal glyphClicked()
        signal glyphRightClicked()
        signal expand()

        width: parent.width
        height: 28

        PillSlider {
            id: pillTrack
            anchors.left: parent.left
            anchors.right: sRow.expandable ? mixerBtn.left : parent.right
            anchors.rightMargin: sRow.expandable ? 8 : 0
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            value: sRow.value
            glyph: sRow.glyph
            readout: sRow.readout
            dim: sRow.dim
            focused: sRow.focused
            iconActive: sRow.iconActive
            accessibleLabel: sRow.accessibleLabel
            onMoved: v => sRow.moved(v)
            onGlyphClicked: sRow.glyphClicked()
            onGlyphRightClicked: sRow.glyphRightClicked()
        }

        // Circular per-app mixer toggle beside the volume pill (matching macOS Control Center).
        Rectangle {
            id: mixerBtn
            visible: sRow.expandable
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: sRow.height
            height: sRow.height
            radius: Theme.full(height)
            color: sRow.expanded ? Theme.accent
                : mixerMouse.containsMouse ? root.recessedHoverBg
                : root.recessedBg
            border.width: sRow.expanded ? 0 : (Theme.outlined ? Theme.outlineWidth : Theme.bw(1))
            border.color: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder
            Behavior on color { ColorAnimation { duration: 110 } }

            Accessible.role: Accessible.Button
            Accessible.name: sRow.expanded ? "Hide per-app volume mixer" : "Show per-app volume mixer"

            Text {
                anchors.centerIn: parent
                text: "󰘮"
                color: sRow.expanded ? Theme.onAccent
                    : (mixerMouse.containsMouse ? Theme.fg : Theme.fgMuted)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(14)
                Behavior on color { ColorAnimation { duration: 110 } }
            }

            MouseArea {
                id: mixerMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    Sounds.play("page")
                    sRow.expand()
                }
            }
        }
    }

    // One app's volume inside the expanded per-app mixer, matching the pill slider grammar.
    component StreamRow: Column {
        id: stream

        required property var node
        property bool focused: false
        readonly property var audio: node.audio
        readonly property string appName: stream.node.properties["application.name"]
            || stream.node.description || stream.node.name

        spacing: 4

        Text {
            x: 4
            width: parent.width - 8
            elide: Text.ElideRight
            text: stream.appName
            color: Theme.fgFaint
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(10)
        }

        SliderRow {
            width: parent.width
            height: 24
            focused: stream.focused
            glyph: (stream.audio.muted || stream.audio.volume <= 0) ? "󰝟"
                : stream.audio.volume < 0.34 ? "󰕿"
                : stream.audio.volume < 0.67 ? "󰖀" : "󰕾"
            value: Math.min(1, stream.audio.volume)
            readout: stream.audio.muted ? "MU" : Math.min(100, Math.round(stream.audio.volume * 100)) + "%"
            dim: stream.audio.muted
            iconActive: true
            accessibleLabel: stream.appName + " volume"
            onMoved: v => {
                stream.audio.volume = v
                if (stream.audio.muted && v > 0)
                    stream.audio.muted = false
            }
            onGlyphClicked: stream.audio.muted = !stream.audio.muted
        }
    }

    // ── Main layout ──────────────────────────────────────────────────────────
    Column {
        id: col
        x: root.pad
        width: root.innerW
        spacing: 10

        // ── Section 1: Connections & modes list ──────────────────────────────
        Column {
            width: parent.width
            spacing: 2
            visible: !root.inView && root.sec1.length > 0

            ControlRow {
                visible: UserSettings.wifi
                focused: root.focusedKey === "wifi"
                expandable: Net.hasWifi
                glyph: "󰖩"
                title: Net.hasWifi ? "Wi-Fi" : "Network"
                statusText: root.netSummary
                active: Net.wiredUp || (Net.hasWifi && Net.wifiOn)
                onClicked: {
                    if (Net.hasWifi)
                        Net.toggleWifi()
                    else
                        root.view = "wifi"
                }
                onExpand: root.view = "wifi"
            }

            ControlRow {
                visible: UserSettings.bluetooth
                focused: root.focusedKey === "bluetooth"
                opacity: Net.btPresent ? 1 : 0.4
                expandable: Net.btPresent
                playsSound: Net.btPresent
                glyph: "󰂯"
                title: "Bluetooth"
                statusText: root.btSummary
                active: Net.btOn
                onClicked: if (Net.btPresent) Net.toggleBluetooth()
                onExpand: root.view = "bluetooth"
            }

            ControlRow {
                visible: UserSettings.vpn && Net.vpnCount > 0
                focused: root.focusedKey === "vpn"
                expandable: true
                playsSound: false
                glyph: "󰦝"
                title: "VPN"
                statusText: Net.vpnActive.length === 0 ? "Off"
                    : Net.vpnActive.length === 1 ? Net.vpnActive[0]
                    : Net.vpnActive.length + " active"
                active: Net.vpnActive.length > 0
                onClicked: {
                    Sounds.play("page")
                    root.view = "vpn"
                }
                onExpand: root.view = "vpn"
            }

            ControlRow {
                focused: root.focusedKey === "focus"
                expandable: true
                playsSound: false
                glyph: (FocusMode.locked || FocusDns.locked) ? "󰌾"
                    : FocusMode.active ? "󰤄"
                    : FocusDns.paused ? "󰦞"
                    : "󰂛"
                title: "Focus"
                statusText: FocusMode.locked ? ("Locked · " + FocusMode.remainingLabel)
                    : FocusMode.active ? "Focus"
                    : FocusDns.paused ? ("DNS break · " + FocusDns.remainingLabel)
                    : FocusDns.locked ? ("DNS locked · " + FocusDns.remainingLabel)
                    : Notifications.muted ? "Muted" : "Off"
                active: FocusMode.active || Notifications.muted || FocusDns.locked || FocusDns.paused
                onClicked: {
                    Sounds.play("page")
                    root.view = "focus"
                }
                onExpand: root.view = "focus"
            }
        }

        // Hairline between stateful rows and quick toggle strip
        Rectangle {
            width: parent.width
            height: 1
            color: Theme.surfaceBorder
            visible: !root.inView && root.sec1.length > 0 && sec2Row.visibleTileCount > 0
        }

        // ── Section 2: Plain on/off toggle strip ─────────────────────────────
        Row {
            id: sec2Row
            width: parent.width
            spacing: root.stripGap
            readonly property int visibleTileCount: (UserSettings.nightLight ? 1 : 0)
                + (UserSettings.keepAwake ? 1 : 0)
                + (UserSettings.screenshot ? 1 : 0)
                + 1
            visible: !root.inView && visibleTileCount > 0

            readonly property real tileW: (width - Math.max(0, visibleTileCount - 1) * spacing) / Math.max(1, visibleTileCount)

            StripTile {
                width: parent.tileW
                visible: UserSettings.nightLight
                focused: root.focusedKey === "nightLight"
                glyph: "󰖔"
                title: "Night"
                active: Power.nightLight
                onClicked: Power.setNightLight(!Power.nightLight)
            }

            StripTile {
                width: parent.tileW
                visible: UserSettings.keepAwake
                focused: root.focusedKey === "keepAwake"
                glyph: "󰅶"
                title: "Awake"
                active: Power.caffeine
                onClicked: Power.setCaffeine(!Power.caffeine)
            }

            StripTile {
                width: parent.tileW
                visible: UserSettings.screenshot
                focused: root.focusedKey === "screenshot"
                glyph: "󰄀"
                title: "Shot"
                onClicked: {
                    DrawerState.hide()
                    shot.restart()
                }
            }

            StripTile {
                width: parent.tileW
                focused: root.focusedKey === "theme"
                disabled: FocusMode.active
                opacity: FocusMode.active ? 0.4 : 1
                playsSound: !FocusMode.active
                glyph: Theme.light ? "󰖨" : "󰔎"
                title: "Theme"
                active: Theme.light
                onClicked: if (!FocusMode.active) Quickshell.execDetached([
                    "quickshell", "-p", Quickshell.shellDir, "ipc", "call", "colorschemes", "toggleMode"
                ])
            }
        }

        // Hairline between toggles and sliders
        Rectangle {
            width: parent.width
            height: 1
            color: Theme.surfaceBorder
            visible: !root.inView && root.showSliders && (root.sec1.length > 0 || sec2Row.visibleTileCount > 0)
        }

        // ── Section 3: Pill sliders (+ expandable per-app mixer) ─────────────
        Column {
            width: parent.width
            spacing: 8
            visible: !root.inView && root.showSliders

            SliderRow {
                visible: UserSettings.brightness
                focused: root.focusedKey === "brightness"
                glyph: Power.brightness < 34 ? "󰃞" : Power.brightness < 67 ? "󰃟" : "󰃠"
                value: Power.brightness / 100
                readout: Math.round(Power.brightness) + "%"
                accessibleLabel: "Display brightness"
                onMoved: v => Power.setBrightness(v * 100)
            }

            SliderRow {
                visible: Volume.audio !== null
                focused: root.focusedKey === "sound"
                glyph: (Volume.muted || Volume.volume <= 0) ? "󰝟"
                    : Volume.volume < 34 ? "󰕿"
                    : Volume.volume < 67 ? "󰖀" : "󰕾"
                value: Volume.audio ? Math.min(1, Volume.audio.volume) : 0
                readout: Volume.muted ? "MU" : Volume.volume + "%"
                dim: Volume.muted
                iconActive: true
                accessibleLabel: "Master volume"
                // the per-app volumes; a right click on the icon does the same
                expandable: true
                expanded: root.mixerOpen
                onMoved: v => {
                    Volume.audio.volume = v
                    if (Volume.audio.muted && v > 0)
                        Volume.audio.muted = false
                }
                onGlyphClicked: Volume.audio.muted = !Volume.audio.muted
                onGlyphRightClicked: root.mixerOpen = !root.mixerOpen
                onExpand: root.mixerOpen = !root.mixerOpen
            }

            // Audio outputs + per-app volumes; the panel eases taller to fit them.
            Column {
                width: parent.width
                spacing: 6
                topPadding: 2
                visible: root.mixerOpen && Volume.audio !== null

                Text {
                    visible: root.sinks.length > 0
                    x: 10
                    text: "OUTPUT"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyAlt
                    font.pixelSize: Theme.fs(9)
                    font.letterSpacing: 1
                }

                Column {
                    visible: root.sinks.length > 0
                    width: parent.width
                    spacing: 2

                    Repeater {
                        model: root.sinks

                        Rectangle {
                            id: sinkRow
                            required property var modelData
                            required property int index
                            readonly property bool current: Pipewire.defaultAudioSink === modelData
                            readonly property bool focused: root.focusedKey === "sink:" + index

                            width: parent.width
                            height: 30
                            radius: Theme.r(8)
                            color: focused ? root.focusWash
                                : sinkMouse.containsMouse ? root.hoverWash : "transparent"
                            Behavior on color { ColorAnimation { duration: 100 } }
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.description || modelData.name

                            Text {
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                anchors.right: sinkCheck.left
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: sinkRow.modelData.description || sinkRow.modelData.name
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: sinkRow.current ? Theme.fg : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                                font.weight: sinkRow.current ? Font.DemiBold : Font.Normal
                            }
                            Text {
                                id: sinkCheck
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                text: sinkRow.current ? "✓" : ""
                                color: Theme.accent
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                            }

                            MouseArea {
                                id: sinkMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    Sounds.play("toggle")
                                    Pipewire.preferredDefaultAudioSink = sinkRow.modelData
                                }
                            }
                        }
                    }
                }

                Text {
                    visible: root.sinks.length > 0
                    x: 10
                    topPadding: 2
                    text: "APPS"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyAlt
                    font.pixelSize: Theme.fs(9)
                    font.letterSpacing: 1
                }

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
                    x: 10
                    visible: root.playback.length === 0
                    text: "No app is playing audio"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }
            }
        }

        // Hairline between sliders/toggles and power profile
        Rectangle {
            width: parent.width
            height: 1
            color: Theme.surfaceBorder
            visible: !root.inView && root.showProfile && (root.showSliders || root.sec1.length > 0 || root.sec2.length > 0)
        }

        // ── Section 4: Power profile selector ────────────────────────────────
        Rectangle {
            visible: !root.inView && root.showProfile
            width: parent.width
            height: 32
            radius: Theme.r(10)
            color: "transparent"
            border.width: root.focusedKey === "profile" ? Theme.bw(1.5) : 0
            border.color: Qt.alpha(Theme.primary, 0.75)

            Row {
                anchors.fill: parent
                anchors.margins: root.focusedKey === "profile" ? 2 : 0
                spacing: 4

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
                        radius: Theme.r(8)
                        color: current ? root.accentTint
                            : (segMouse.containsMouse ? root.hoverWash : "transparent")
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: seg.modelData.label
                            color: seg.current ? Theme.fg : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: seg.current ? Font.Medium : Font.Normal
                        }

                        MouseArea {
                            id: segMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Sounds.play("toggle")
                                Power.setProfile(seg.modelData.key)
                            }
                        }
                    }
                }
            }
        }

        // Hairline before Now Playing
        Rectangle {
            width: parent.width
            height: 1
            color: Theme.surfaceBorder
            visible: !root.inView && media.present
                && (root.showProfile || root.showSliders || root.sec1.length > 0 || root.sec2.length > 0)
        }

        // ── Section 5: Compact MPRIS Now Playing ─────────────────────────────
        Rectangle {
            id: mediaCard
            visible: !root.inView && media.present
            width: parent.width
            height: mediaCol.implicitHeight + 18
            radius: Theme.r(12)
            color: root.focusedKey === "media" ? root.focusWash
                : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, Theme.light ? 0.05 : 0.06))
            border.width: root.focusedKey === "media" ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
            border.color: root.focusedKey === "media" ? Qt.alpha(Theme.primary, 0.75) : Theme.surfaceBorder
            Behavior on color { ColorAnimation { duration: 100 } }

            Column {
                id: mediaCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 9
                spacing: 8

                Item {
                    width: parent.width
                    height: 40

                    Rectangle {
                        id: mediaArt
                        width: 40
                        height: 40
                        radius: Theme.r(8)
                        color: Qt.alpha(Theme.fg, 0.08)

                        Item {
                            id: mediaArtMask
                            anchors.fill: parent
                            visible: false
                            layer.enabled: true
                            Rectangle { anchors.fill: parent; radius: mediaArt.radius; color: "white" }
                        }
                        Image {
                            anchors.fill: parent
                            source: media.player?.trackArtUrl ?? ""
                            fillMode: Image.PreserveAspectCrop
                            visible: status === Image.Ready
                            layer.enabled: true
                            layer.effect: MultiEffect {
                                maskEnabled: true
                                maskSource: mediaArtMask
                            }
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: !(media.player?.trackArtUrl)
                            text: "󰝚"
                            color: Theme.fgFaint
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(16)
                        }
                    }

                    Column {
                        anchors.left: mediaArt.right
                        anchors.leftMargin: 10
                        anchors.right: mediaTransport.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            width: parent.width
                            text: media.player?.trackTitle ?? ""
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Theme.fg
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(12)
                            font.weight: Font.DemiBold
                        }
                        Text {
                            width: parent.width
                            text: media.artistText
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }
                    }

                    Row {
                        id: mediaTransport
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2

                        EqBars {
                            anchors.verticalCenter: parent.verticalCenter
                            playing: media.playing
                            visible: media.playing
                        }

                        Item { width: media.playing ? 4 : 0; height: 1 }

                        component MiniTransport: Item {
                            id: mt
                            property string glyph: ""
                            property bool allowed: true
                            property int sz: 15
                            signal tapped()

                            width: 24
                            height: 24

                            Text {
                                anchors.centerIn: parent
                                text: mt.glyph
                                color: !mt.allowed ? Qt.alpha(Theme.fg, 0.25)
                                    : mtMa.containsMouse ? Theme.accent : Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: mt.sz
                            }
                            MouseArea {
                                id: mtMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: mt.allowed ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: if (mt.allowed) mt.tapped()
                            }
                        }

                        MiniTransport {
                            glyph: "󰑟"
                            allowed: media.player?.canGoPrevious ?? false
                            onTapped: media.player.previous()
                        }
                        MiniTransport {
                            glyph: media.playing ? "󰏤" : "󰐊"
                            sz: 18
                            allowed: media.player?.canTogglePlaying ?? false
                            onTapped: media.player.togglePlaying()
                        }
                        MiniTransport {
                            glyph: "󰈑"
                            allowed: media.player?.canGoNext ?? false
                            onTapped: media.player.next()
                        }
                    }
                }

                // Scrubbable progress bar (shown when player reports track length)
                Item {
                    id: mediaProgress
                    visible: media.timed
                    width: parent.width
                    height: 12

                    property bool scrubbing: false
                    property real scrubFrac: 0
                    readonly property real shownPos: scrubbing ? scrubFrac * media.len : media.pos
                    readonly property real shownFrac: media.timed ? Math.min(1, shownPos / media.len) : 0

                    Text {
                        id: mediaElapsed
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: media.fmt(mediaProgress.shownPos)
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }
                    Text {
                        id: mediaRemaining
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: "-" + media.fmt(Math.max(0, media.len - mediaProgress.shownPos))
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }
                    Rectangle {
                        anchors.left: mediaElapsed.right
                        anchors.right: mediaRemaining.left
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        height: 4
                        radius: Theme.r(2)
                        color: Qt.alpha(Theme.fg, 0.14)

                        Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            radius: parent.radius
                            color: Theme.accent
                            width: parent.width * mediaProgress.shownFrac
                        }

                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -6
                            enabled: media.timed && (media.player?.canSeek ?? false)
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

                            function fracAt(mx) {
                                const x = mapToItem(parent, mx, 0).x
                                return Math.max(0, Math.min(1, x / parent.width))
                            }
                            onPressed: mouse => {
                                mediaProgress.scrubFrac = fracAt(mouse.x)
                                mediaProgress.scrubbing = true
                            }
                            onPositionChanged: mouse => {
                                if (mediaProgress.scrubbing)
                                    mediaProgress.scrubFrac = fracAt(mouse.x)
                            }
                            onReleased: {
                                media.seek(mediaProgress.scrubFrac)
                                mediaProgress.scrubbing = false
                            }
                            onCanceled: mediaProgress.scrubbing = false
                        }
                    }
                }
            }
        }

        // ── Sub-panel view (replaces sections while open) ────────────────────
        Column {
            id: subViewCol
            visible: root.inView
            width: parent.width
            spacing: 6

            // Wi-Fi, Bluetooth, and VPN exit via keyboard binds only (Esc / Backspace / ← / h);
            // Focus retains the clickable Back button because ←/h adjust its horizontal controls.
            readonly property bool showBackButton: root.view === "focus"

            Rectangle {
                visible: subViewCol.showBackButton
                width: backRow.implicitWidth + 20
                height: 26
                radius: Theme.r(8)
                color: backMouse.containsMouse ? root.hoverWash : Qt.alpha(Theme.fg, 0.06)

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
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                    }
                }

                MouseArea {
                    id: backMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.leaveView()
                }
            }

            Item {
                width: parent.width
                height: subLoader.item && subLoader.item.implicitHeight > 0
                    ? Math.max(230, subLoader.item.implicitHeight)
                    : 230

                // The lists keep their own 10 px margins, so the loader reaches past
                // the card padding horizontally (and at the top when no Back pill sits above)
                // to align cleanly with the drawer's outer padding.
                Loader {
                    id: subLoader
                    x: -10
                    y: subViewCol.showBackButton ? 0 : -10
                    width: parent.width + 20
                    height: parent.height + (subViewCol.showBackButton ? 0 : 10)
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
