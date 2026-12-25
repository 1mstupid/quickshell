import QtQuick
import "../../services"

// A round icon button for the notch: accent when it is the main action, red when it is
// armed to close something (danger), grey otherwise.
Rectangle {
    id: btn

    property string glyph
    property bool main: false
    property bool danger: false
    signal clicked()

    implicitWidth: 32
    implicitHeight: 32
    radius: Theme.full(width)
    color: danger ? (mouse.containsMouse ? Qt.lighter(Theme.red, 1.1) : Theme.red)
         : main ? (mouse.containsMouse ? Qt.lighter(Theme.accent, 1.1) : Theme.accent)
         : Theme.softSkin ? (mouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)
         : (mouse.containsMouse ? Qt.alpha(Theme.fg, 0.2) : Qt.alpha(Theme.fg, 0.1))
    border.width: Theme.softSkin && !main && !danger ? Theme.bw(1) : 0
    border.color: Theme.surfaceBorderStrong
    Behavior on color { ColorAnimation { duration: 120 } }

    // keyboard hint tools find a target by its role; the owner gives it a name
    Accessible.role: Accessible.Button

    Text {
        anchors.centerIn: parent
        text: btn.glyph
        color: btn.danger ? Theme.onAlert : btn.main ? Theme.onAccent : Theme.fg
        font.family: Theme.fontFamily
        font.pixelSize: Theme.iconLg
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: btn.clicked()
    }
}
