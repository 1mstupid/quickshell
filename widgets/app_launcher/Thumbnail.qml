import QtQuick
import QtQuick.Effects
import "../../services"

// The picture of an image, video or audio row, cropped to a small rounded tile: the image,
// a frame of the video, the cover art of the audio. Empty until there is something to show,
// and for a file that cannot be read or has no cover.
Item {
    id: root

    required property string path
    // a video or an audio file, whose picture is made by ffmpeg
    required property bool clip
    readonly property bool ready: picture.status === Image.Ready
    // a path as a url, with "#", "?" and "%" kept as part of the name
    readonly property string source: !clip ? ShareService.fileUrl(path)
        : Thumbs.done[path] === true ? Thumbs.urlOf(path) : ""

    function ask() {
        if (clip)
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
            radius: Theme.r(6)
            color: "white"
        }
    }
}
