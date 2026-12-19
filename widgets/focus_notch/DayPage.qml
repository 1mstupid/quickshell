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

// The Day page of the focus notch: what is left to do today, tasks and schedule blocks
// together, with an add-task box. Its state and actions come from the notch, passed in as `notch`.
Item {
    id: page

    // the notch that owns the state and the actions this page shows
    required property var notch

    function focusInput() { input.forceActiveFocus() }

    // what is left to do: tasks and the schedule's blocks, scrolling when long
    Item {
        id: todoList
        x: 12
        width: page.width - x - 18
        height: parent.height - 12

        Item {
            id: listHead
            width: parent.width
            height: 20

            Text {
                text: "Next"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }
            Text {
                anchors.right: parent.right
                text: notch.leftText
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }
        }

        ListView {
            id: dayList
            y: listHead.height + 4
            width: parent.width
            height: todoList.height - y - addRow.height - 6
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: notch.rows

            delegate: Item {
                id: dayRowItem
                required property var modelData

                readonly property bool isSlot: modelData.kind === "slot"
                readonly property bool inFocus: TaskFocus.sameTask(modelData)
                readonly property bool isNow: modelData.due === Todo.today && modelData.title === Schedule.currentTitle
                // p1, p2 and p3 keep their colours; the rest get one of their own
                readonly property color tint: modelData.late || modelData.priority === 1 ? Theme.red
                    : modelData.priority === 2 ? Theme.accent
                    : modelData.priority === 3 ? Theme.secondary
                    : notch.titleTint(modelData.title)
                // scrolled out of the list, a row gets no hint
                readonly property bool onScreen: y + height / 2 > dayList.contentY
                    && y + height / 2 < dayList.contentY + dayList.height

                width: dayList.width
                height: 32

                HoverHandler { id: rowHover }

                Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: 1
                    anchors.bottomMargin: 1
                    radius: Theme.r(8)
                    color: dayRowItem.inFocus ? Qt.alpha(Theme.accent, 0.14)
                         : dayRowItem.isNow ? Qt.alpha(Theme.accent, 0.07)
                         : rowHover.hovered ? Qt.alpha(Theme.fg, 0.06) : "transparent"
                    Behavior on color { ColorAnimation { duration: 120 } }
                }

                // a click puts it in focus; it does not tick it
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: notch.focusRow(dayRowItem.modelData)
                    Accessible.role: Accessible.Button
                    Accessible.name: dayRowItem.modelData.title
                    Accessible.ignored: !dayRowItem.onScreen
                }

                Rectangle {
                    id: dot
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    width: 16
                    height: 16
                    radius: Theme.r(8)
                    color: dayRowItem.inFocus ? dayRowItem.tint : "transparent"
                    border.width: Theme.bw(dayRowItem.isSlot ? 1.5 : 2)
                    border.color: dayRowItem.tint
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: dot.right
                    anchors.leftMargin: 12
                    anchors.right: whenLabel.left
                    anchors.rightMargin: 10
                    text: dayRowItem.modelData.title
                    color: Theme.fg
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    font.weight: dayRowItem.inFocus || dayRowItem.isNow ? Font.DemiBold : Font.Normal
                    elide: Text.ElideRight
                }
                Text {
                    id: whenLabel
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: tick.left
                    anchors.rightMargin: 6
                    text: {
                        const spent = notch.rowSpentMin(dayRowItem.modelData)
                        const planned = dayRowItem.modelData.task && dayRowItem.modelData.task.estimate > 0 
                            ? dayRowItem.modelData.task.estimate 
                            : Schedule.minutesFor(dayRowItem.modelData.title)

                        // If time spent > 0 or there's an active run, show spent / planned
                        if (spent > 0 || planned > 0) {
                            return (spent > 0 ? notch.fmtMin(Math.floor(spent)) : "0m") + (planned > 0 ? " / " + notch.fmtMin(planned) : "")
                        }
                        return notch.whenText(dayRowItem.modelData)
                    }
                    color: dayRowItem.modelData.late ? Theme.red : Qt.alpha(Theme.fg, 0.5)
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(11)
                  }
                  // nf-md-check: ticks it, shown on a hovered row
                Text {
                    id: tick
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    width: 16
                    horizontalAlignment: Text.AlignHCenter
                    text: "󰄬"
                    opacity: rowHover.hovered && notch.rowClearable(dayRowItem.modelData) ? 1 : 0
                    color: tickMouse.containsMouse ? Theme.accent : Qt.alpha(Theme.fg, 0.7)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconSize
                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    MouseArea {
                        id: tickMouse
                        anchors.fill: parent
                        anchors.margins: -5
                        enabled: rowHover.hovered && notch.rowClearable(dayRowItem.modelData)
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: notch.tickRow(dayRowItem.modelData)
                    }
                }
                // the tick only shows under the pointer, and a hidden item gets no hint: this
                // stands in its place, and the click lands on the tick
                Item {
                    anchors.fill: tick
                    visible: dayRowItem.onScreen && notch.rowClearable(dayRowItem.modelData)
                    Accessible.role: Accessible.Button
                    Accessible.name: "Done: " + dayRowItem.modelData.title
                }
            }
        }

        Text {
            visible: notch.rows.length === 0
            y: listHead.height + 12
            text: "Nothing left today"
            color: Qt.alpha(Theme.fg, 0.5)
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
        }

        // adds a task to today, typed in todo.md's own syntax: Call mom @16:30 =45m p2
        Rectangle {
            id: addRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 30
            radius: Theme.r(8)
            color: input.activeFocus ? Qt.alpha(Theme.fg, 0.08) : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.IBeamCursor
                onClicked: input.forceActiveFocus()
            }

            // the plus sits under the row dots
            Text {
                id: plus
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 8
                width: 16
                horizontalAlignment: Text.AlignHCenter
                text: "󰐕"
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.iconMd
            }
            TextInput {
                id: input
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: plus.right
                anchors.leftMargin: 12
                anchors.right: parent.right
                anchors.rightMargin: 10
                clip: true
                selectByMouse: true
                color: Theme.fg
                selectionColor: Theme.accent
                selectedTextColor: Theme.bg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)

                onAccepted: {
                    if (Todo.addTask(text))
                        text = ""
                }
                // Escape empties the box and gives the keys back; a second one closes the panel
                Keys.onEscapePressed: {
                    text = ""
                    notch.focusKeys()
                }

                Text {
                    visible: input.text === ""
                    text: "Add a task"
                    color: Qt.alpha(Theme.fg, 0.4)
                    font: input.font
                }
            }
            // the syntax, faint, while the box is empty
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: 10
                visible: input.text === ""
                text: "@16:30  =45m  p2"
                color: Qt.alpha(Theme.fg, 0.3)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
            }
        }
    }
}
