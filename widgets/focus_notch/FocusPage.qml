import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Notifications
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import "../../services"
import "../../services/data"
import "../notch"
import "../bar/media"
import "../bar"

// The Focus page of the focus notch: the task in hand with its timer, and the time tracked
// today and this week. Its state and actions come from the notch, passed in as `notch`.
Item {
    id: page

    // the notch that owns the state and the actions this page shows
    required property var notch

    // the task in focus: its timer and controls; with none, what the schedule offers
    Rectangle {
        id: focusCard
        x: 12
        width: 232
        height: parent.height - 12
        radius: Theme.r(12)
        color: Qt.alpha(Theme.fg, 0.06)

        Column {
            visible: notch.focusOn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 8

            Row {
                spacing: 12

                Ring {
                    fraction: notch.ringFraction
                    label: notch.ringLabel
                    size: 52
                    tint: notch.tint
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Row {
                        spacing: 6

                        Text {
                            text: notch.stripLabel
                            color: Qt.alpha(Theme.fg, 0.55)
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 6
                            radius: Theme.r(3)
                            color: TaskFocus.running ? Theme.green : Theme.disabled
                        }
                    }
                    Text {
                        text: notch.clockText
                        color: Theme.fg
                        font.family: Theme.fontFamilyDisplay
                        font.pixelSize: Theme.fs(22)
                        font.bold: true
                    }
                }
            }

            Text {
                width: parent.width
                text: TaskFocus.title
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(13)
                font.weight: Font.DemiBold
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            // a block of the schedule counts down, any other task shows its total
            Text {
                width: parent.width
                text: notch.plannedMin > 0 ? notch.timeText
                    : "total " + notch.totalText + (TaskFocus.item && TaskFocus.item.time !== "" ? "  ·  due " + TaskFocus.item.time : "")
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: notch.plannedMin > 0 ? Theme.fontFamilyNum : Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                elide: Text.ElideRight
            }
        }

        Row {
            visible: notch.focusOn
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.margins: 12
            spacing: 8

            PillButton {
                label: TaskFocus.running ? "Pause" : "Resume"
                glyph: TaskFocus.running ? "󰏤" : "󰐊"
                onClicked: TaskFocus.toggle()
            }
            PillButton {
                visible: notch.focusClearable
                label: "Done"
                glyph: "󰄬"
                main: true
                onClicked: TaskFocus.complete()
            }
            IconButton {
                width: 28
                height: 28
                glyph: "󰓛"
                Accessible.name: "Stop"
                onClicked: TaskFocus.stop()
            }
        }

        // nothing in focus
        Column {
            visible: !notch.focusOn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 8

            Text {
                text: "Nothing in focus"
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(13)
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                text: notch.nextRow !== null ? "Next: " + notch.nextRow.title : "Nothing left today"
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            PillButton {
                visible: notch.nextRow !== null
                label: "Focus"
                glyph: "󰐊"
                main: true
                onClicked: notch.focusRow(notch.nextRow)
            }
        }
    }

    // the time tracked today, most first, against the planned minutes where there are any
    Item {
        id: trackedList
        x: focusCard.x + focusCard.width + 14
        width: page.width - x - 18
        height: parent.height - 12

        Item {
            id: trackedHead
            width: parent.width
            height: 20

            Text {
                text: "Tracked today"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }
            Text {
                anchors.right: parent.right
                text: notch.fmtMin(notch.tracked.today) + " today  ·  " + notch.fmtMin(notch.tracked.week) + " this week"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
            }
        }

        Column {
            y: trackedHead.height + 4
            width: parent.width

            Repeater {
                model: notch.tracked.rows.slice(0, 5)

                Item {
                    id: trackedRow
                    required property var modelData
                    width: parent.width
                    height: 28

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - amount.implicitWidth - 12
                        text: trackedRow.modelData.title
                        color: trackedRow.modelData.focused ? Theme.fg : Qt.alpha(Theme.fg, 0.8)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: trackedRow.modelData.focused ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }
                    Text {
                        id: amount
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            let p = trackedRow.modelData.planned
                            if (p <= 0) {
                                // Look up the task in notch.rows to grab its =estimate
                                const match = notch.rows.find(r => r.title === trackedRow.modelData.title)
                                if (match && match.task && match.task.estimate > 0)
                                    p = match.task.estimate
                            }
                            return notch.fmtMin(trackedRow.modelData.spent) + (p > 0 ? " / " + notch.fmtMin(p) : "")
                        }
                        color: Qt.alpha(Theme.fg, 0.6)
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                    }
                }
            }
        }

        Text {
            visible: notch.tracked.rows.length === 0
            y: trackedHead.height + 12
            text: "No time tracked today"
            color: Qt.alpha(Theme.fg, 0.4)
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
        }
    }
}
