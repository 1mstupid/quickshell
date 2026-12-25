import QtQuick
import Quickshell
import "../../services"

Item {
    id: root

    implicitWidth: row.implicitWidth + 16
    implicitHeight: Math.round(15 * Theme.barScale / 0.95)

    // a right click flips the clock to the date and back; a left click is the bar's, which
    // opens the control panel. With "time and date" on there is nothing to flip.
    property bool flipped: false
    readonly property bool both: UserSettings.clockShows === "both"

    // neither the time nor the date format shows seconds, so one wake a minute is enough
    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // only the right button, so the left one reaches what is under the clock
    MouseArea {
        anchors.fill: parent
        enabled: !root.both
        acceptedButtons: Qt.RightButton
        onClicked: root.flipped = !root.flipped
    }

    // The line box of SF Rounded Nerd Font is not centred on its digits, so the time sat off
    // the other modules. Its digits are centred on the module instead: `lift` is how far they
    // are from the middle of the text's own box.
    readonly property string clockFontFamily: Theme.skin.font !== "" ? Theme.fontFamilyDisplay : Theme.fontFamilyRounded

    TextMetrics {
        id: digits
        text: "0"
        font.family: root.clockFontFamily
        font.pixelSize: Theme.fs(Math.round(15 * Theme.barScale / 0.95))
        font.bold: true
        font.features: ({ "tnum": 1 })
    }
    readonly property real lift: timeText.height / 2
        - (timeText.baselineOffset + digits.tightBoundingRect.y + digits.tightBoundingRect.height / 2)

    Row {
        id: row
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(root.height / 2 - row.height / 2 + root.lift)
        spacing: 5

        // Status glyphs while notifications are muted or keep-awake is on.
        Text {
            visible: Notifications.muted
            anchors.verticalCenter: parent.verticalCenter
            text: "󰂛"
            color: Theme.fgMuted
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSm
        }
        Text {
            visible: Power.caffeine
            anchors.verticalCenter: parent.verticalCenter
            text: "󰅶"
            color: Theme.accent
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSm
        }

        // Hour and minute
        Text {
            id: timeText
            anchors.verticalCenter: parent.verticalCenter
            text: root.both
                ? Qt.formatDateTime(clock.date, UserSettings.clockFormat) + "  "
                    + Qt.formatDate(clock.date, UserSettings.dateFormat)
                : Qt.formatDateTime(clock.date, root.flipped ? UserSettings.dateFormat : UserSettings.clockFormat)
            // SF Rounded (or skin display font when overridden, e.g. 16-bit)
            font.family: root.clockFontFamily
            font.pixelSize: Theme.fs(Math.round(15 * Theme.barScale / 0.95))
            font.bold: true
            font.features: ({ "tnum": 1 })
            color: Theme.fg
        }
    }
}
