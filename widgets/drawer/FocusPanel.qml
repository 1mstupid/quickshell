import QtQuick
import "../../services"
import "../../services/FocusLogic.js" as FocusLogic

// Focus sub-panel inside Control Center (ControlPage.qml):
// separates full distraction-free Focus Mode, hybrid self-binding DNS shield,
// plain Notification Mute (DND), and the solid backdrop color used in Focus Mode.
Item {
    id: panel

    anchors.fill: parent
    implicitHeight: contentCol.implicitHeight + 20

    // Focusable rows: 0 = Focus mode, 1 = DNS shield (skipped when unavailable), 2 = Mute notifications, 3 = Backdrop
    property int selectedIndex: 0
    // Sub-action on DNS shield when active: 0 = Break (default), 1 = Lock
    property int dnsActionIdx: 0
    // Two-tap arm state before starting the non-cancelable 29-minute Focus Mode lock.
    property bool focusArmed: false
    // Two-tap arm state before starting the non-cancelable DNS shield lock.
    property bool dnsLockArmed: false
    signal focusBack()

    readonly property bool dnsCanChoose: FocusDns.available && !FocusDns.locked && !FocusDns.paused
    readonly property var focusableRows: FocusDns.available ? [0, 1, 2, 3] : [0, 2, 3]

    Timer {
        id: focusArmTimer
        interval: 3000
        onTriggered: panel.focusArmed = false
    }

    Timer {
        id: dnsLockArmTimer
        interval: 3000
        onTriggered: panel.dnsLockArmed = false
    }

    function disarmFocus() {
        focusArmed = false
        focusArmTimer.stop()
    }

    function disarmDnsLock() {
        dnsLockArmed = false
        dnsLockArmTimer.stop()
    }

    function requestFocusToggle() {
        if (FocusMode.active) {
            disarmFocus()
            FocusMode.toggle()
            return
        }
        if (focusArmed) {
            disarmFocus()
            FocusMode.toggle()
        } else {
            focusArmed = true
            focusArmTimer.restart()
            Sounds.play("slide")
        }
    }

    // Two-tap confirmation for DNS shield lock, matching Focus Mode's arm-then-confirm guard.
    function requestDnsLock() {
        if (!FocusDns.available || FocusDns.busy || FocusDns.locked || FocusDns.paused) {
            disarmDnsLock()
            return
        }
        if (dnsLockArmed) {
            disarmDnsLock()
            FocusDns.lock()
        } else {
            dnsLockArmed = true
            dnsLockArmTimer.restart()
            Sounds.play("slide")
        }
    }

    onSelectedIndexChanged: {
        if (selectedIndex !== 0)
            disarmFocus()
        if (selectedIndex !== 1)
            disarmDnsLock()
        else if (FocusDns.breaksLeft <= 0)
            dnsActionIdx = 1
    }
    onDnsActionIdxChanged: if (dnsActionIdx !== 1) disarmDnsLock()
    onDnsCanChooseChanged: if (!dnsCanChoose) disarmDnsLock()

    Component.onCompleted: FocusDns.refresh()

    function stepRow(delta) {
        const rows = focusableRows
        const cur = rows.indexOf(selectedIndex)
        const idx = cur >= 0 ? cur : 0
        const next = Math.max(0, Math.min(rows.length - 1, idx + delta))
        if (rows[next] !== selectedIndex) {
            selectedIndex = rows[next]
            Sounds.play("slide")
        }
    }

    function handleKey(event): bool {
        const k = event.key
        if (k === Qt.Key_Backspace || k === Qt.Key_Escape) {
            if (event.isAutoRepeat)
                return true
            if (focusArmed || dnsLockArmed) {
                disarmFocus()
                disarmDnsLock()
                return true
            }
            return false
        }
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            stepRow(1)
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            stepRow(-1)
            return true
        }
        // Keep Left/h / Right/l strictly for horizontal row controls so `h` never abruptly exits FocusPanel.
        if (k === Qt.Key_Left || k === Qt.Key_H || k === Qt.Key_Right || k === Qt.Key_L) {
            const left = (k === Qt.Key_Left || k === Qt.Key_H)
            if (selectedIndex === 1 && dnsCanChoose) {
                const next = left ? 0 : 1
                if (dnsActionIdx !== next) {
                    dnsActionIdx = next
                    Sounds.play("slide")
                }
            } else if (selectedIndex === 3) {
                const list = FocusMode.colorPresets
                const cur = Math.max(0, list.findIndex(p => p.id === FocusMode.colorPreset))
                const next = (cur + (left ? -1 : 1) + list.length) % list.length
                Sounds.play("slide")
                FocusMode.setColorPreset(list[next].id)
            }
            return true
        }
        if (selectedIndex === 1 && FocusDns.available) {
            if (k === Qt.Key_B && dnsCanChoose) {
                if (event.isAutoRepeat)
                    return true
                disarmDnsLock()
                FocusDns.pause()
                return true
            }
            if (k === Qt.Key_R && FocusDns.paused) {
                if (event.isAutoRepeat)
                    return true
                FocusDns.resume()
                return true
            }
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
            // Ignore key auto-repeat so holding Enter/Space cannot arm and confirm in one press.
            if (event.isAutoRepeat)
                return true
            if (selectedIndex === 0) {
                requestFocusToggle()
            } else if (selectedIndex === 1) {
                if (!FocusDns.available || FocusDns.busy)
                    return true
                if (FocusDns.paused)
                    FocusDns.resume()
                else if (FocusDns.locked)
                    Sounds.play("slide")
                else if (dnsActionIdx === 0) {
                    disarmDnsLock()
                    FocusDns.pause()
                } else {
                    requestDnsLock()
                }
            } else if (selectedIndex === 2) {
                Sounds.play("toggle")
                Notifications.muted = !Notifications.muted
            } else if (selectedIndex === 3) {
                const list = FocusMode.colorPresets
                const cur = Math.max(0, list.findIndex(p => p.id === FocusMode.colorPreset))
                Sounds.play("slide")
                FocusMode.setColorPreset(list[(cur + 1) % list.length].id)
            }
            return true
        }
        return false
    }

    component ToggleRow: Rectangle {
        id: row
        property string glyph
        property string title
        property string subtitle
        property bool on: false
        property bool locked: false
        property bool selected: false
        property bool armed: false
        signal toggled()

        width: parent.width
        height: Math.max(46, rowTextCol.implicitHeight + 16)
        radius: Theme.r(10)
        color: row.armed
            ? Qt.alpha(Theme.alert, 0.16)
            : (row.selected || rowMa.containsMouse
                ? Qt.alpha(Theme.fg, 0.08)
                : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04)))
        border.width: row.armed || row.selected ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
        border.color: row.armed ? Theme.alert : (row.selected ? Theme.accent : Theme.surfaceBorder)
        Behavior on color { ColorAnimation { duration: 120 } }
        Accessible.role: Accessible.Button
        Accessible.name: row.title

        Text {
            id: rowIcon
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: row.glyph
            color: row.armed ? Theme.alert : (row.on ? Theme.accent : Qt.alpha(Theme.fg, 0.7))
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(16)
        }

        Column {
            id: rowTextCol
            anchors.left: rowIcon.right
            anchors.leftMargin: 10
            anchors.right: pillSwitch.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            spacing: 1

            Text {
                width: parent.width
                text: row.title
                elide: Text.ElideRight
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
                font.bold: true
            }
            Text {
                width: parent.width
                text: row.subtitle
                wrapMode: row.armed ? Text.WordWrap : Text.NoWrap
                maximumLineCount: row.armed ? 2 : 1
                elide: Text.ElideRight
                color: row.armed ? Theme.fg : Theme.fgFaint
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
                font.features: ({ "tnum": 1 })
            }
        }

        Rectangle {
            id: pillSwitch
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 34
            height: 18
            radius: Theme.full(height)
            opacity: row.locked ? 0.55 : 1
            color: row.on ? Theme.accent : Qt.alpha(Theme.fg, 0.15)
            Behavior on color { ColorAnimation { duration: 150 } }

            Rectangle {
                x: row.on ? parent.width - width - 2 : 2
                anchors.verticalCenter: parent.verticalCenter
                width: 14
                height: 14
                radius: Theme.full(width)
                color: row.on ? Theme.bg : Qt.alpha(Theme.fg, 0.7)
                Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            }
        }

        MouseArea {
            id: rowMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: row.locked ? Qt.ForbiddenCursor : Qt.PointingHandCursor
            onClicked: row.toggled()
        }
    }

    component ActionPill: Rectangle {
        id: pill
        property string label
        property bool accent: false
        property bool highlighted: false
        property bool armed: false
        property bool disabled: false
        signal triggered()

        width: pillLabel.implicitWidth + 14
        height: 24
        radius: Theme.r(7)
        opacity: disabled ? 0.45 : 1
        color: {
            if (armed)
                return Qt.alpha(Theme.alert, pillMa.containsMouse || highlighted ? 0.34 : 0.24)
            if (accent)
                return Qt.alpha(Theme.primary, pillMa.containsMouse || highlighted ? 0.28 : 0.18)
            return Qt.alpha(Theme.fg, pillMa.containsMouse || highlighted ? 0.14 : 0.08)
        }
        border.width: (armed || highlighted) ? Theme.bw(1) : 0
        border.color: armed ? Theme.alert : (accent ? Theme.accent : Qt.alpha(Theme.fg, 0.35))
        Behavior on color { ColorAnimation { duration: 110 } }

        Text {
            id: pillLabel
            anchors.centerIn: parent
            text: pill.label
            color: pill.accent ? Theme.fg : Theme.fgMuted
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(10)
            font.weight: pill.accent ? Font.Medium : Font.Normal
        }

        MouseArea {
            id: pillMa
            anchors.fill: parent
            hoverEnabled: true
            enabled: !pill.disabled
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.triggered()
        }
        Accessible.role: Accessible.Button
        Accessible.name: pill.label
    }

    Column {
        id: contentCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 10
        spacing: 7

        Text {
            text: "Focus"
            color: Theme.accent
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(12)
            font.bold: true
        }

        ToggleRow {
            glyph: FocusMode.locked ? "󰌾" : "󰤄"
            title: panel.focusArmed ? "Start 29m focus lock?" : "Focus mode"
            subtitle: FocusMode.locked
                ? ("Locked for " + FocusMode.remainingLabel + " before exit")
                : panel.focusArmed
                    ? FocusLogic.buildArmSubtitle(
                        Math.ceil(FocusMode.cooldownSeconds / 60),
                        AppUsage.focusApps,
                        AppUsage.focusRestartApps,
                        FocusMode.desktopNameMap())
                    : "Hide shell · solid backdrop · 29m lock"
            on: FocusMode.active
            locked: FocusMode.locked
            armed: panel.focusArmed
            selected: panel.selectedIndex === 0
            onToggled: panel.requestFocusToggle()
        }

        // Hybrid self-binding DNS blocklist: default ON, timed breaks auto-resume,
        // and timed locks disable breaks at the root service level.
        Rectangle {
            id: dnsRow
            width: parent.width
            height: 46
            radius: Theme.r(10)
            opacity: (FocusDns.available || FocusDns.lockFailed) ? 1 : 0.6
            color: (panel.dnsLockArmed || FocusDns.lockFailed)
                ? Qt.alpha(Theme.alert, 0.16)
                : panel.selectedIndex === 1
                    ? Qt.alpha(Theme.fg, 0.08)
                    : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04))
            border.width: (panel.dnsLockArmed || FocusDns.lockFailed || panel.selectedIndex === 1) ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
            border.color: (panel.dnsLockArmed || FocusDns.lockFailed) ? Theme.alert : (panel.selectedIndex === 1 ? Theme.accent : Theme.surfaceBorder)
            Behavior on color { ColorAnimation { duration: 120 } }

            Text {
                id: dnsIcon
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: (FocusDns.locked || panel.dnsLockArmed) ? "󰌾" : (FocusDns.paused ? "󰦞" : "󰒃")
                color: FocusDns.lockFailed ? Theme.alert
                    : !FocusDns.available ? Theme.fgFaint
                    : (panel.dnsLockArmed || FocusDns.paused) ? Theme.alert
                    : FocusDns.locked ? Theme.accent
                    : Qt.alpha(Theme.fg, 0.8)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(16)
            }

            Column {
                anchors.left: dnsIcon.right
                anchors.leftMargin: 10
                anchors.right: dnsActions.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    width: parent.width
                    text: panel.dnsLockArmed
                        ? ("Lock DNS for " + FocusDns.formatMinutes(UserSettings.dnsLockMinutes) + "?")
                        : "DNS shield"
                    elide: Text.ElideRight
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    font.bold: true
                }
                Text {
                    width: parent.width
                    text: {
                        if (FocusDns.lockFailed)
                            return "DNS not locked"
                        if (FocusDns.lastError !== "")
                            return FocusDns.lastError
                        if (!FocusDns.available)
                            return "Rebuild NixOS to enable"
                        if (FocusDns.locked)
                            return "Locked · " + FocusDns.remainingLabel + " left"
                        if (FocusDns.paused)
                            return "Break · resumes in " + FocusDns.remainingLabel
                        if (panel.dnsLockArmed)
                            return "Press again to lock (blocks breaks)"
                        return "Active · " + FocusLogic.formatBreaksLeft(FocusDns.breaksLeft)
                    }
                    elide: Text.ElideRight
                    color: (FocusDns.lockFailed || FocusDns.lastError !== "" || FocusDns.paused || panel.dnsLockArmed) ? Theme.alert : Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.features: ({ "tnum": 1 })
                }
            }

            Row {
                id: dnsActions
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5

                ActionPill {
                    visible: panel.dnsCanChoose
                    label: "Break"
                    accent: false
                    highlighted: panel.selectedIndex === 1 && panel.dnsActionIdx === 0
                    disabled: FocusDns.busy || FocusDns.breaksLeft <= 0
                    onTriggered: {
                        panel.disarmDnsLock()
                        FocusDns.pause()
                    }
                }

                ActionPill {
                    visible: panel.dnsCanChoose
                    label: panel.dnsLockArmed ? "Confirm" : "Lock"
                    accent: true
                    armed: panel.dnsLockArmed
                    highlighted: panel.selectedIndex === 1 && panel.dnsActionIdx === 1
                    disabled: FocusDns.busy
                    onTriggered: panel.requestDnsLock()
                }

                ActionPill {
                    visible: FocusDns.paused
                    label: "Resume"
                    accent: true
                    highlighted: panel.selectedIndex === 1
                    disabled: FocusDns.busy
                    onTriggered: FocusDns.resume()
                }

                Rectangle {
                    visible: FocusDns.locked
                    width: lockBadgeText.implicitWidth + 14
                    height: 24
                    radius: Theme.r(7)
                    color: Qt.alpha(Theme.primary, 0.14)
                    opacity: 0.8

                    Text {
                        id: lockBadgeText
                        anchors.centerIn: parent
                        text: "󰌾 " + FocusDns.remainingLabel
                        color: Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }
                }
            }
        }

        ToggleRow {
            glyph: "󰂛"
            title: "Mute notifications"
            subtitle: "Silence toasts (keep shell & wallpaper)"
            on: Notifications.muted
            selected: panel.selectedIndex === 2
            onToggled: {
                Sounds.play("toggle")
                Notifications.muted = !Notifications.muted
            }
        }

        // Compact single-row solid backdrop color selector for Focus Mode
        Rectangle {
            width: parent.width
            height: 38
            radius: Theme.r(10)
            color: panel.selectedIndex === 3
                ? Qt.alpha(Theme.fg, 0.08)
                : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04))
            border.width: panel.selectedIndex === 3 ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
            border.color: panel.selectedIndex === 3 ? Theme.accent : Theme.surfaceBorder

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5

                Text {
                    text: "Backdrop"
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.bold: true
                }
                Text {
                    readonly property var curPreset: FocusMode.colorPresets.find(p => p.id === FocusMode.colorPreset)
                    text: curPreset ? ("· " + curPreset.label) : ""
                    color: Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Repeater {
                    model: FocusMode.colorPresets

                    Rectangle {
                        id: swatch
                        required property var modelData
                        readonly property bool chosen: FocusMode.colorPreset === modelData.id

                        width: 20
                        height: 20
                        radius: Theme.full(width)
                        color: FocusMode.previewColor(modelData)
                        border.width: chosen ? Theme.bw(2) : Theme.bw(1)
                        border.color: chosen ? Theme.accent : Qt.alpha(Theme.fg, 0.28)
                        scale: swatchMa.containsMouse ? 1.08 : 1.0
                        Behavior on scale { NumberAnimation { duration: 100 } }

                        Text {
                            visible: swatch.modelData.id === "auto"
                            anchors.centerIn: parent
                            text: "A"
                            color: Theme.light ? "#101114" : "#e8e6e1"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.bold: true
                        }

                        MouseArea {
                            id: swatchMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Sounds.play("slide")
                                FocusMode.setColorPreset(swatch.modelData.id)
                            }
                        }
                        Accessible.role: Accessible.Button
                        Accessible.name: "Backdrop " + swatch.modelData.label
                    }
                }
            }
        }

        Text {
            width: parent.width
            text: FocusMode.locked
                ? ("Cooldown active · unlocks in " + FocusMode.remainingLabel)
                : "29m focus lock · DNS default on · durations in Settings"
            elide: Text.ElideRight
            color: Theme.fgFaint
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(10)
            font.features: ({ "tnum": 1 })
        }
    }
}
