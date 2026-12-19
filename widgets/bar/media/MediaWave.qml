import QtQuick
import "../../../services"

// Bar indicator for media: five bars that stay while a track is loaded. They swing in the
// accent colour while it plays, and settle into a small dim shape when it is paused, so a
// pause reads as calm rather than as a freeze mid-beat. Gone once the player is stopped or
// absent.
// Left click opens or closes the focus notch on Home, which has the now-playing card;
// right click stops the player.
Item {
    id: root

    implicitWidth: row.implicitWidth
    implicitHeight: 14

    // the wave never reads the position, which otherwise ticks four times a second while playing
    MediaState { id: media; active: false }

    // 1 while playing, eased to 0 on a pause: how far the bars follow their swing
    property real energy: media.playing ? 1 : 0
    Behavior on energy { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
    property color tone: media.playing ? Theme.accent : Qt.alpha(Theme.fg, 0.45)
    Behavior on tone { ColorAnimation { duration: 150 } }

    opacity: media.present ? 1 : 0
    visible: opacity > 0
    Behavior on opacity {
        NumberAnimation { duration: 150; easing.type: Easing.OutQuad }
    }

    Row {
        id: row
        height: root.implicitHeight
        spacing: 2

        Repeater {
            model: 5

            Rectangle {
                id: bar
                required property int index
                // the resting shape: 4, 6, 8, 6, 4
                readonly property real rest: 4 + (index === 2 ? 4 : index % 2 === 1 ? 2 : 0)
                property real swing: 4
                y: (parent.height - height) / 2
                width: 2
                height: rest + (swing - rest) * root.energy
                radius: Theme.r(1)
                color: root.tone

                // each bar gets its own tempo so the wave does not move in step; the loop
                // runs only while the bars still follow it, so a paused wave costs nothing
                SequentialAnimation on swing {
                    running: root.energy > 0
                    loops: Animation.Infinite
                    NumberAnimation { to: 13; duration: 280 + bar.index * 60; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 4; duration: 280 + bar.index * 60; easing.type: Easing.InOutSine }
                }
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        // the bars are thin: the click area reaches past them
        anchors.margins: -5
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: m => {
            if (m.button === Qt.RightButton)
                media.kill()
            else
                FocusNotchState.toggleHome()
        }
    }
}
