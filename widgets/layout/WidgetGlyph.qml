import QtQuick
import "../../services"

// A round glyph button for the edit mode, filled while checked, like the control panel's
// badges. In the layout picker it has a caption and is checked while its widget is on the
// wallpaper; on a widget's outline it is a small plain button.
Item {
    id: btn

    property string glyph: ""
    // the name for keyboard hint tools
    property string label: ""
    // the text under the circle; without one the button is only the circle
    property string caption: ""
    property bool checked: false
    property bool focused: false
    signal toggled()

    readonly property bool captioned: caption !== ""
    readonly property int size: captioned ? 40 : 28

    implicitWidth: captioned ? 52 : size
    implicitHeight: captioned ? size + 6 + under.implicitHeight : size

    Accessible.role: Accessible.Button
    Accessible.name: btn.label

    Rectangle {
        id: circle
        anchors.horizontalCenter: parent.horizontalCenter
        width: btn.size
        height: btn.size
        radius: Theme.full(width)
        color: btn.checked ? (mouse.containsMouse ? Qt.lighter(Theme.accent, 1.1) : Theme.accent)
             : Qt.alpha(Theme.fg, mouse.containsMouse || btn.focused ? 0.2 : 0.1)
        border.width: btn.focused ? Theme.bw(2) : 0
        border.color: btn.checked ? Theme.fg : Theme.accent
        Behavior on color { ColorAnimation { duration: 120 } }

        Text {
            anchors.centerIn: parent
            text: btn.glyph
            color: btn.checked ? Theme.onAccent : Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fs(btn.captioned ? 17 : 14)
        }
    }

    Text {
        id: under
        visible: btn.captioned
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: circle.bottom
        anchors.topMargin: 6
        text: btn.caption
        color: Qt.alpha(Theme.fg, btn.checked ? 1 : 0.5)
        font.family: Theme.fontFamilySans
        font.pixelSize: Theme.fs(10)
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            Sounds.play("toggle")
            btn.toggled()
        }
    }
}
