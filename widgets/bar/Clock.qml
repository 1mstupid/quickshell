import QtQuick
import Quickshell
import "../../services"

Item {
    id: root

    readonly property real uiScale: Theme.barScale / 0.95
    // a right click flips the clock to the date and back in "time" mode; left click passes through to open the drawer
    property bool flipped: false
    readonly property bool both: UserSettings.clockShows === "both"
    readonly property bool stacked: UserSettings.clockShows === "stacked"
    readonly property color timeColor: UserSettings.clockAccent ? Theme.accent : Theme.fg
    readonly property string timeStr: Qt.formatDateTime(clock.date, UserSettings.clockFormat)
    readonly property string dateStr: Qt.formatDate(clock.date, UserSettings.dateFormat)

    implicitWidth: stacked
        ? Math.ceil(stackCol.implicitWidth) + 14
        : Math.ceil(row.implicitWidth) + 16
    implicitHeight: stacked
        ? Math.ceil(stackCol.implicitHeight)
        : Math.round(15 * uiScale)

    // neither the time nor the date format shows seconds, so one wake a minute is enough
    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    // only the right button, so the left one reaches what is under the clock
    MouseArea {
        anchors.fill: parent
        enabled: !root.both && !root.stacked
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
        font.pixelSize: Theme.fs(Math.round(15 * root.uiScale))
        font.bold: true
        font.features: ({ "tnum": 1 })
    }
    readonly property real lift: timeText.height / 2
        - (timeText.baselineOffset + digits.tightBoundingRect.y + digits.tightBoundingRect.height / 2)

    // Single-line layout ("time" or "both" inline)
    Row {
        id: row
        visible: !root.stacked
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

        // Primary readout: time (or flipped date in "time" mode)
        Text {
            id: timeText
            anchors.verticalCenter: parent.verticalCenter
            text: (!root.both && root.flipped) ? root.dateStr : root.timeStr
            font.family: root.clockFontFamily
            font.pixelSize: Theme.fs(Math.round(15 * root.uiScale))
            font.bold: true
            font.features: ({ "tnum": 1 })
            color: (!root.both && root.flipped) ? Theme.fg : root.timeColor
        }

        // Secondary inline date in "both" mode
        Text {
            visible: root.both
            anchors.verticalCenter: parent.verticalCenter
            text: root.dateStr
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(Math.round(12 * root.uiScale))
            font.weight: Font.Medium
            font.features: ({ "tnum": 1 })
            color: Theme.fgMuted
        }
    }

    // 2-line stacked layout ("stacked"): bold time over compact date
    Column {
        id: stackCol
        visible: root.stacked
        anchors.centerIn: parent
        spacing: -1

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 4

            Text {
                visible: Notifications.muted
                anchors.verticalCenter: parent.verticalCenter
                text: "󰂛"
                color: Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(Math.round(10 * root.uiScale))
            }
            Text {
                visible: Power.caffeine
                anchors.verticalCenter: parent.verticalCenter
                text: "󰅶"
                color: Theme.accent
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(Math.round(10 * root.uiScale))
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.timeStr
                font.family: root.clockFontFamily
                font.pixelSize: Theme.fs(Math.round(13.5 * root.uiScale))
                font.bold: true
                font.features: ({ "tnum": 1 })
                color: root.timeColor
                lineHeight: 1.0
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.dateStr
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(Math.round(10 * root.uiScale))
            font.weight: Font.Medium
            font.features: ({ "tnum": 1 })
            color: Theme.fgMuted
            lineHeight: 1.0
        }
    }
}
