import QtQuick
import "../../services"

// Focus sub-panel inside Control Center (ControlPage.qml):
// separates full distraction-free Focus Mode from plain Notification Mute (DND),
// and lets you pick the solid backdrop color used while Focus Mode is active.
Item {
    id: panel

    anchors.fill: parent

    // Focusable rows: 0 = Focus mode, 1 = Mute notifications, 2 = Solid backdrop color
    property int selectedIndex: 0
    signal focusBack()

    function handleKey(event): bool {
        const k = event.key
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            selectedIndex = Math.min(2, selectedIndex + 1)
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            selectedIndex = Math.max(0, selectedIndex - 1)
            return true
        }
        if (selectedIndex === 2 && (k === Qt.Key_Left || k === Qt.Key_H || k === Qt.Key_Right || k === Qt.Key_L)) {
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
                Sounds.play("toggle")
                Notifications.muted = !Notifications.muted
            } else if (selectedIndex === 2) {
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
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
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

    Column {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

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

        ToggleRow {
            glyph: "󰂛"
            title: "Mute notifications"
            subtitle: "Silence toasts (keep shell & wallpaper)"
            on: Notifications.muted
            selected: panel.selectedIndex === 1
            onToggled: {
                Sounds.play("toggle")
                Notifications.muted = !Notifications.muted
            }
        }

        // Solid backdrop color selector for Focus Mode
        Rectangle {
            width: parent.width
            height: 54
            radius: Theme.r(10)
            color: panel.selectedIndex === 2
                ? Qt.alpha(Theme.fg, 0.08)
                : (Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04))
            border.width: panel.selectedIndex === 2 ? Theme.bw(1.5) : (Theme.softSkin ? Theme.bw(1) : 0)
            border.color: panel.selectedIndex === 2 ? Theme.accent : Theme.surfaceBorder

            Column {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                spacing: 6

                Row {
                    width: parent.width
                    spacing: 6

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
                        color: Qt.alpha(Theme.fg, 0.5)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                    }
                }

                Row {
                    spacing: 10

                    Repeater {
                        model: FocusMode.colorPresets

                        Rectangle {
                            id: swatch
                            required property var modelData
                            readonly property bool chosen: FocusMode.colorPreset === modelData.id

                            width: 22
                            height: 22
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
        }

        Text {
            width: parent.width
            text: FocusMode.locked
                ? ("Cooldown active · unlocks in " + FocusMode.remainingLabel)
                : "29m cooldown on enable · exit via Control Center"
            elide: Text.ElideRight
            color: Qt.alpha(Theme.fg, 0.42)
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(10)
        }
    }
}
