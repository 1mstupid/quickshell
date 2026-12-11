import QtQuick
import Quickshell
import "../../services"

Item {
    id: root

    implicitWidth: row.implicitWidth + 16
    implicitHeight: 15

    // a right click flips the clock to the date and back; a left click is the bar's, which
    // opens the control panel. With "time and date" on there is nothing to flip.
    property bool flipped: false
    readonly property bool both: UserSettings.clockShows === "both"

    SystemClock {
        id: clock
        precision: SystemClock.Seconds
    }

    // only the right button, so the left one reaches what is under the clock
    MouseArea {
        anchors.fill: parent
        enabled: !root.both
        acceptedButtons: Qt.RightButton
        onClicked: root.flipped = !root.flipped
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 5

        // Hour and minute
        Text {
            id: timeText
            anchors.verticalCenter: parent.verticalCenter
            text: root.both
                ? Qt.formatDateTime(clock.date, UserSettings.clockFormat) + "  "
                    + Qt.formatDate(clock.date, UserSettings.dateFormat)
                : Qt.formatDateTime(clock.date, root.flipped ? UserSettings.dateFormat : UserSettings.clockFormat)
            // SF Rounded, as the lock screen's clock, so the handoff between them is the same glyphs
            font.family: Theme.fontFamilyRounded
            font.pixelSize: 15
            font.bold: true
            color: Theme.fg
        }
    }
}
