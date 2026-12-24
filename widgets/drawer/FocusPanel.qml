import QtQuick
import "../../services"

// Focus sub-panel inside Control Center (ControlPage.qml):
// separates full distraction-free Focus Mode, hybrid self-binding DNS shield,
// plain Notification Mute (DND), and the solid backdrop color used in Focus Mode.
Item {
    id: panel

    anchors.fill: parent
    implicitHeight: contentCol.implicitHeight + 20

    // Focusable rows: 0 = Focus mode, 1 = DNS shield, 2 = Mute notifications, 3 = Backdrop
    property int selectedIndex: 0
    // Sub-action on DNS shield when active: 0 = Break, 1 = Lock (default)
    property int dnsActionIdx: 1
    signal focusBack()

    readonly property bool dnsCanChoose: FocusDns.available && !FocusDns.locked && !FocusDns.paused

    Component.onCompleted: FocusDns.refresh()

    function handleKey(event): bool {
        const k = event.key
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            selectedIndex = Math.min(3, selectedIndex + 1)
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            selectedIndex = Math.max(0, selectedIndex - 1)
            return true
        }
        if (selectedIndex === 1 && FocusDns.available) {
            if (dnsCanChoose && (k === Qt.Key_Left || k === Qt.Key_H) && dnsActionIdx === 1) {
                dnsActionIdx = 0
                Sounds.play("slide")
                return true
            }
            if (dnsCanChoose && (k === Qt.Key_Right || k === Qt.Key_L)) {
                if (dnsActionIdx !== 1) {
                    dnsActionIdx = 1
                    Sounds.play("slide")
                }
                return true
            }
            if (k === Qt.Key_B && dnsCanChoose) {
                FocusDns.pause()
                return true
            }
            if (k === Qt.Key_R && FocusDns.paused) {
                FocusDns.resume()
                return true
            }
        }
        if (selectedIndex === 3 && (k === Qt.Key_Left || k === Qt.Key_H || k === Qt.Key_Right || k === Qt.Key_L)) {
            const list = FocusMode.colorPresets
            const cur = Math.max(0, list.findIndex(p => p.id === FocusMode.colorPreset))
            const delta = (k === Qt.Key_Left || k === Qt.Key_H) ? -1 : 1
            const next = (cur + delta + list.length) % list.length
            Sounds.play("slide")
            FocusMode.setColorPreset(list[next].id)
            return true
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
            if (selectedIndex === 0) {
                FocusMode.toggle()
            } else if (selectedIndex === 1) {
                if (!FocusDns.available || FocusDns.busy)
                    return true
                if (FocusDns.paused)
                    FocusDns.resume()
                else if (FocusDns.locked)
                    Sounds.play("slide")
                else if (dnsActionIdx === 0)
                    FocusDns.pause()
                else
                    FocusDns.lock()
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
        signal toggled()

        width: parent.width
        height: 46
        radius: Theme.r(10)
        color: row.selected || rowMa.containsMouse
            ? Qt.alpha(Theme.fg, 0.08)
            : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04))
        border.width: row.selected ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
        border.color: row.selected ? Theme.accent : Theme.surfaceBorder
        Behavior on color { ColorAnimation { duration: 120 } }

        Text {
            id: rowIcon
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: row.glyph
            color: row.on ? Theme.accent : Qt.alpha(Theme.fg, 0.7)
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(16)
        }

        Column {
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
                elide: Text.ElideRight
                color: Theme.fgFaint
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
        property bool disabled: false
        signal triggered()

        width: pillLabel.implicitWidth + 14
        height: 24
        radius: Theme.r(7)
        opacity: disabled ? 0.45 : 1
        color: {
            if (accent)
                return Qt.alpha(Theme.primary, pillMa.containsMouse || highlighted ? 0.28 : 0.18)
            return Qt.alpha(Theme.fg, pillMa.containsMouse || highlighted ? 0.14 : 0.08)
        }
        border.width: highlighted ? Theme.bw(1) : 0
        border.color: accent ? Theme.accent : Qt.alpha(Theme.fg, 0.35)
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
            title: "Focus mode"
            subtitle: FocusMode.locked
                ? ("Locked for " + FocusMode.remainingLabel + " before exit")
                : "Hide shell · solid backdrop · block extras"
            on: FocusMode.active
            locked: FocusMode.locked
            selected: panel.selectedIndex === 0
            onToggled: FocusMode.toggle()
        }

        // Hybrid self-binding DNS blocklist: default ON, timed breaks auto-resume,
        // and timed locks disable breaks at the root service level.
        Rectangle {
            id: dnsRow
            width: parent.width
            height: 46
            radius: Theme.r(10)
            opacity: FocusDns.available ? 1 : 0.6
            color: panel.selectedIndex === 1
                ? Qt.alpha(Theme.fg, 0.08)
                : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04))
            border.width: panel.selectedIndex === 1 ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
            border.color: panel.selectedIndex === 1 ? Theme.accent : Theme.surfaceBorder
            Behavior on color { ColorAnimation { duration: 120 } }

            Text {
                id: dnsIcon
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: FocusDns.locked ? "󰌾" : (FocusDns.paused ? "󰦞" : "󰒃")
                color: !FocusDns.available ? Theme.fgFaint
                    : FocusDns.paused ? Theme.alert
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
                    text: "DNS shield"
                    elide: Text.ElideRight
                    color: Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    font.bold: true
                }
                Text {
                    width: parent.width
                    text: {
                        if (FocusDns.lastError !== "")
                            return FocusDns.lastError
                        if (!FocusDns.available)
                            return "Rebuild NixOS to enable"
                        if (FocusDns.locked)
                            return "Locked · " + FocusDns.remainingLabel + " left"
                        if (FocusDns.paused)
                            return "Break · resumes in " + FocusDns.remainingLabel
                        return "Active · " + FocusDns.formatMinutes(UserSettings.dnsBreakMinutes)
                            + " break / " + FocusDns.formatMinutes(UserSettings.dnsLockMinutes) + " lock"
                    }
                    elide: Text.ElideRight
                    color: (FocusDns.lastError !== "" || FocusDns.paused) ? Theme.alert : Theme.fgFaint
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
                    disabled: FocusDns.busy
                    onTriggered: FocusDns.pause()
                }

                ActionPill {
                    visible: panel.dnsCanChoose
                    label: "Lock"
                    accent: true
                    highlighted: panel.selectedIndex === 1 && panel.dnsActionIdx === 1
                    disabled: FocusDns.busy
                    onTriggered: FocusDns.lock()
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
