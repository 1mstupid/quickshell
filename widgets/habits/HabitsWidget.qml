import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../common"
import "../../services/data"
import "../../services/data/MonthGrid.js" as Month

// Habits on the wallpaper layer, top-right: one habit per page, shown as its
// streak and total over this month's days, a dot each, Monday first. Click today's
// dot, the ringed one, to tick the habit. The dots under the month are the pages,
// filled for the habits done today; click one or scroll to change page. Habits are
// listed in habits.json. Hidden while the overview is open. Only the card takes
// pointer events.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
    anchors {
        left: WidgetLayout.hasLeft("habits")
        right: WidgetLayout.hasRight("habits")
        top: WidgetLayout.hasTop("habits")
        bottom: WidgetLayout.hasBottom("habits")
    }
    margins {
        left: WidgetLayout.insetX("habits")
        right: WidgetLayout.insetX("habits")
        top: WidgetLayout.insetY("habits")
        bottom: WidgetLayout.insetY("habits")
    }
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-habits"
    mask: Region { item: card }

    Component.onCompleted: WidgetLayout.register("habits", root)

    // the day is empty only until habits.json has been read
    visible: WidgetLayout.shown("habits") && !Overview.open && Habits.data.day !== ""

    IpcHandler {
        target: "habits"
        function toggle(): void { WidgetLayout.toggle("habits") }
    }

    readonly property var habits: Habits.data.habits
    readonly property int count: habits.length
    readonly property string day: Habits.data.day

    // the page asked for, kept in range if habits are removed from the file
    property int page: 0
    readonly property int current: count > 0 ? Math.min(page, count - 1) : 0
    readonly property var habit: count > 0 ? habits[current] : null
    readonly property var cells: Month.grid(day)

    readonly property int dotSize: 16

    function step(delta) {
        if (count > 1)
            page = (current + delta + count) % count
    }

    // around the card, so the wheel works anywhere on it, the header included
    Item {
        anchors.fill: parent

        // a wheel notch changes the page; the sum keeps a touchpad from skipping several
        WheelHandler {
            property real sum: 0
            onWheel: event => {
                sum += event.angleDelta.y
                if (Math.abs(sum) < 120)
                    return
                root.step(sum < 0 ? 1 : -1)
                sum = 0
            }
        }

        WidgetCard {
            id: card
            width: root.width
            glyph: WidgetLayout.glyphs.habits
            title: "HABITS"
            note: Qt.formatDate(Habits.toDate(root.day), "MMMM")

            Text {
                visible: root.count === 0
                width: card.contentWidth
                wrapMode: Text.WordWrap
                text: "No habits yet.\nAdd them to ~/.local/state/lumin/habits.json"
                color: Theme.disabled
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }

            // the name and total at the left, the streak large at the right
            Item {
                visible: root.count > 0
                width: card.contentWidth
                height: streak.implicitHeight

                Column {
                    anchors.left: parent.left
                    anchors.right: streak.left
                    anchors.rightMargin: 8
                    anchors.bottom: parent.bottom
                    spacing: 4

                    Text {
                        width: parent.width
                        // names are typed by hand, so never read them as markup
                        textFormat: Text.PlainText
                        text: root.habit ? root.habit.name : ""
                        elide: Text.ElideRight
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        font.bold: true
                    }
                    Text {
                        readonly property int days: root.habit ? Habits.total(root.habit.id) : 0

                        width: parent.width
                        elide: Text.ElideRight
                        text: days + (days === 1 ? " day" : " days") + " in total"
                        color: Qt.alpha(Theme.fg, 0.6)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                    }
                }

                Column {
                    id: streak
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom

                    Text {
                        anchors.right: parent.right
                        text: root.habit ? Habits.streak(root.habit.id) : ""
                        color: Theme.fg
                        font.family: Theme.fontFamilyDisplay
                        font.pixelSize: Theme.fs(28)
                        font.bold: true
                    }
                    Text {
                        anchors.right: parent.right
                        text: "day streak"
                        color: Qt.alpha(Theme.fg, 0.6)
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(10)
                    }
                }
            }

            Grid {
                visible: root.count > 0
                columns: 7
                // the outer dots flush with the card's content
                columnSpacing: (card.contentWidth - columns * root.dotSize) / (columns - 1)
                rowSpacing: 9

                Repeater {
                    model: root.cells

                    Rectangle {
                        id: cell
                        required property var modelData
                        readonly property bool today: modelData.date === root.day
                        readonly property bool future: modelData.date > root.day
                        readonly property bool done: root.habit !== null
                            && Habits.doneOn(root.habit.id, modelData.date)

                        width: root.dotSize
                        height: root.dotSize
                        radius: Theme.full(width)
                        // the neighbouring months' days keep their place but are not
                        // drawn; hiding them would close the gap
                        opacity: modelData.inMonth ? 1 : 0
                        color: done ? Theme.accent
                             : today ? "transparent"
                             : Qt.alpha(Theme.fg, future ? 0.05 : 0.14)
                        Behavior on color { ColorAnimation { duration: 120 } }

                        // today's ring moves out once ticked, so it can still be found
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: cell.done ? -3 : 0
                            visible: cell.today
                            radius: Theme.full(width)
                            color: "transparent"
                            border.width: Theme.bw(1.5)
                            border.color: Qt.alpha(Theme.fg, 0.8)
                        }

                        // only today can be ticked; past days are read-only, as in Habits
                        MouseArea {
                            anchors.fill: parent
                            // the dot is small, so the click reaches past it
                            anchors.margins: -4
                            enabled: cell.today
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: Habits.toggle(root.habit.id)
                        }
                    }
                }
            }

            // the pages: the current one is long, the filled ones are done today
            Row {
                visible: root.count > 1
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 6

                Repeater {
                    model: root.habits

                    Rectangle {
                        id: dot
                        required property var modelData
                        required property int index
                        readonly property bool selected: index === root.current
                        readonly property bool done: Habits.doneOn(modelData.id, root.day)

                        width: selected ? 16 : 6
                        height: 6
                        radius: Theme.r(3)
                        color: done ? Theme.accent : Qt.alpha(Theme.fg, selected ? 0.4 : 0.15)
                        Behavior on width {
                            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                        }
                        Behavior on color { ColorAnimation { duration: 150 } }

                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.page = dot.index
                        }
                    }
                }
            }
        }
    }
}
