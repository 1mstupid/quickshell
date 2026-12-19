import QtQuick
import "../../services"

// The card the wallpaper widgets sit in, so their look is set in one place: a glyph
// and a title in small capitals, one value for context at the right, then whatever
// the widget puts inside. Its height follows the content.
Rectangle {
    id: root

    property string glyph
    property string title
    // the date, a total: empty for none
    property string note
    // for a note that is the card's main figure
    property bool strongNote
    // between the things inside
    property alias spacing: body.spacing
    default property alias content: body.data

    readonly property int pad: 14
    readonly property real contentWidth: width - 2 * pad
    // for what a note cannot say: items at the right of the header, in a row
    property alias aside: side.data

    height: col.implicitHeight + 2 * pad
    radius: Theme.cardRadius
    // translucent under the Liquid glass setting, so a compositor blur shows through the card
    color: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 0.92)

    // a soft ring just inside the edge, under the content; Glow in the settings turns it off
    GlowRing {
        topLeft: root.radius
        topRight: root.radius
        bottomLeft: root.radius
        bottomRight: root.radius
        strength: 0.26
        spread: 7
    }

    Column {
        id: col
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: root.pad
        spacing: 12

        Item {
            width: col.width
            height: heading.implicitHeight

            Row {
                id: heading
                spacing: 7

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.glyph
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconMd
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.title
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(10)
                    font.bold: true
                    font.letterSpacing: 1.5
                }
            }

            Row {
                id: side
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5
            }

            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: root.note
                color: root.strongNote ? Theme.fg : Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(root.strongNote ? 14 : 11)
                font.bold: root.strongNote
            }
        }

        Column {
            id: body
            width: col.width
            spacing: 12
        }
    }
}
