import QtQuick
import "../../services"

// A pill button for the notch: accent when it is the main action, grey otherwise,
// with an optional icon before the label.
Rectangle {
    id: btn

    property string label
    property string glyph: ""
    property bool main: false
    signal clicked()

    implicitWidth: content.implicitWidth + 24
    implicitHeight: 28
    radius: Theme.full(height)
    color: main ? (mouse.containsMouse ? Qt.lighter(Theme.accent, 1.1) : Theme.accent)
         : Theme.softSkin ? (mouse.containsMouse ? Theme.surfaceHover : Theme.surfaceElevated)
         : (mouse.containsMouse ? Qt.alpha(Theme.fg, 0.2) : Qt.alpha(Theme.fg, 0.1))
    border.width: Theme.softSkin && !main ? Theme.bw(1) : 0
    border.color: Theme.surfaceBorderStrong
    Behavior on color { ColorAnimation { duration: 120 } }

    // keyboard hint tools find a target by its role
    Accessible.role: Accessible.Button
    Accessible.name: btn.label

    Row {
        id: content
        anchors.centerIn: parent
        spacing: 6

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: btn.glyph !== ""
            text: btn.glyph
            color: btn.main ? Theme.onAccent : Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSm
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: btn.label
            color: btn.main ? Theme.onAccent : Theme.fg
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(12)
            font.weight: Font.DemiBold
        }
    }
    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: btn.clicked()
    }
}
