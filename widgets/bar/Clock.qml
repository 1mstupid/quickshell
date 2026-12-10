import QtQuick
import Quickshell
import "../../services"

Item {
    id: root

    implicitWidth: row.implicitWidth + 16
    implicitHeight: 15

    SystemClock {
        id: clock
        precision: SystemClock.Seconds
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 5

        // Hour and minute
        Text {
            id: timeText
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDateTime(clock.date, UserSettings.clockFormat)
            // SF Rounded, as the lock screen's clock, so the handoff between them is the same glyphs
            font.family: Theme.fontFamilyRounded
            font.pixelSize: Math.round(15 * Theme.barScale / 0.95)
            font.bold: true
            color: Theme.fg
        }
    }
}
