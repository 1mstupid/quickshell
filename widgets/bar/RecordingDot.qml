import QtQuick
import "../../services"

// Recording indicator: the time so far and a blinking dot, shown while recording; a click
// stops it.
Item {
    id: root

    // the Recorder singleton
    required property var source

    implicitWidth: recRow.implicitWidth
    implicitHeight: recRow.implicitHeight
    opacity: source.recording ? 1 : 0
    visible: UserSettings.recording && opacity > 0

    Behavior on opacity {
        NumberAnimation { duration: 150; easing.type: Easing.OutQuad }
    }

    Row {
        id: recRow
        spacing: 4

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.source.fmt(root.source.elapsed)
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(Math.round(11 * Theme.barScale / 0.95))
            font.bold: true
            font.features: ({ "tnum": 1 })
            color: Theme.red
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 5
            height: 5
            radius: Theme.r(2.5)
            color: Theme.red

            SequentialAnimation on opacity {
                running: root.source.recording && root.visible
                loops: Animation.Infinite
                NumberAnimation { to: 0.2; duration: 600 }
                NumberAnimation { to: 1; duration: 600 }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        cursorShape: Qt.PointingHandCursor
        onClicked: FocusNotchState.showRecord()
        onDoubleClicked: root.source.stop()
        Accessible.role: Accessible.Button
        Accessible.name: "Recording controls"
    }
}
