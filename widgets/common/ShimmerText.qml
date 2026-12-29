import QtQuick
import QtQuick.Effects
import "../../services"

// Single-line text with an optional warm sweeping light shimmer (masked cleanly to the glyphs).
Item {
    id: root

    property string text: ""
    property string fontFamily: Theme.fontFamilySans
    property real pixelSize: Theme.fs(12)
    property int fontWeight: Font.Medium
    property color color: Theme.fg
    property color shimmerColor: Theme.light
        ? Theme.accent
        : Theme.mix(Theme.accent, "#fff7ed", 0.55)
    property bool shimmering: false
    property int elide: Text.ElideRight

    implicitWidth: baseText.implicitWidth
    implicitHeight: baseText.implicitHeight
    width: implicitWidth
    height: implicitHeight

    Text {
        id: baseText
        anchors.fill: parent
        text: root.text
        textFormat: Text.PlainText
        maximumLineCount: 1
        elide: root.elide
        verticalAlignment: Text.AlignVCenter
        font.family: root.fontFamily
        font.pixelSize: root.pixelSize
        font.weight: root.fontWeight
        color: root.shimmering ? Qt.alpha(root.color, 0.54) : root.color
    }

    Text {
        id: maskText
        anchors.fill: baseText
        visible: false
        layer.enabled: root.shimmering && root.visible
        text: root.text
        textFormat: Text.PlainText
        maximumLineCount: 1
        elide: root.elide
        verticalAlignment: Text.AlignVCenter
        font.family: root.fontFamily
        font.pixelSize: root.pixelSize
        font.weight: root.fontWeight
        color: "#ffffff"
    }

    Item {
        id: shimmerLayer
        anchors.fill: baseText
        visible: false
        layer.enabled: root.shimmering && root.visible
        clip: true

        Rectangle {
            id: gleam
            y: 0
            width: Math.max(36, Math.round(shimmerLayer.width * 0.58))
            height: shimmerLayer.height
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.5; color: root.shimmerColor }
                GradientStop { position: 1.0; color: "transparent" }
            }

            SequentialAnimation on x {
                running: root.shimmering && root.visible && shimmerLayer.width > 0
                loops: Animation.Infinite
                NumberAnimation {
                    from: -gleam.width
                    to: shimmerLayer.width
                    duration: 1050
                    easing.type: Easing.InOutSine
                }
                PauseAnimation { duration: 950 }
            }
        }
    }

    MultiEffect {
        anchors.fill: baseText
        visible: root.shimmering && root.visible
        source: visible ? shimmerLayer : null
        maskEnabled: true
        maskSource: visible ? maskText : null
    }
}
