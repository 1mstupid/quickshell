import QtQuick
import QtQuick.Effects
import "../../services"

// The picture of an image or video row, cropped to a small rounded tile. Empty until
// there is something to show, and for a file that cannot be read.
Item {
    id: root

    required property string path
    required property bool video
    readonly property bool ready: picture.status === Image.Ready
    // a path as a url, with "#", "?" and "%" kept as part of the name
    readonly property string source: !video ? ShareService.fileUrl(path)
        : Thumbs.done[path] === true ? Thumbs.urlOf(path) : ""

    function ask() {
        if (video)
            Thumbs.request(path)
    }

    Component.onCompleted: ask()

    Image {
        id: picture
        anchors.fill: parent
        source: root.source
        // decoded small, at twice the tile for sharpness
        sourceSize.width: 72
        sourceSize.height: 64
        fillMode: Image.PreserveAspectCrop
        autoTransform: true
        asynchronous: true
        visible: root.ready

        layer.enabled: true
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: corners
            // keeps the rounded edge smooth
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }
    }

    Item {
        id: corners
        anchors.fill: parent
        visible: false
        layer.enabled: true

        Rectangle {
            anchors.fill: parent
            radius: 6
            color: "white"
        }
    }
}
