import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../../services"

// A picture on the wallpaper, in a fixed shape, cropped from its centre; a GIF
// animates and an MP4 plays in a loop. There can be several: each is added and removed in the layout
// edit mode, which also sets its shape and size. It starts empty and takes a file
// dropped on it; one that cannot be read leaves it empty. In the sticker shape it is
// the picture alone, uncropped, with no card, on the layer under the other widgets.
// Hidden while the overview is open.
PanelWindow {
    id: root

    // the layout id, frame-N, from the Variants in shell.qml
    required property string modelData

    screen: PillState.originScreen
    anchors {
        left: WidgetLayout.hasLeft(root.modelData)
        right: WidgetLayout.hasRight(root.modelData)
        top: WidgetLayout.hasTop(root.modelData)
        bottom: WidgetLayout.hasBottom(root.modelData)
    }
    margins {
        left: WidgetLayout.insetX(root.modelData)
        right: WidgetLayout.insetX(root.modelData)
        top: WidgetLayout.insetY(root.modelData)
        bottom: WidgetLayout.insetY(root.modelData)
    }
    readonly property string shape: WidgetLayout.shapeOf(root.modelData)
    readonly property bool sticker: shape === "sticker"
    // the box the picture is decoded for, at scale 1; a sticker fits in the square's
    readonly property var base: WidgetLayout.shapes[sticker ? "square" : shape]
    readonly property real zoom: WidgetLayout.scaleOf(root.modelData)
    readonly property var fitted: sizeFor(shape)
    implicitWidth: fitted[0]
    implicitHeight: fitted[1]

    // The edit mode also asks this before changing shape. A sticker takes its
    // picture's proportions, its longer side the square's; square while empty.
    function sizeFor(name) {
        if (name !== "sticker")
            return WidgetLayout.shapes[name].map(v => Math.round(v * zoom))
        const side = WidgetLayout.shapes.square[0] * zoom
        const ratio = filled && art ? art.implicitWidth / art.implicitHeight : 1
        return [Math.round(side * Math.min(1, ratio)), Math.round(side / Math.max(1, ratio))]
    }

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    // the other widgets are on Bottom, so a sticker is under them whichever mapped first
    WlrLayershell.layer: root.sticker ? WlrLayer.Background : WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-frame"

    Component.onCompleted: WidgetLayout.register(root.modelData, root)

    visible: WidgetLayout.shown(root.modelData) && !Overview.open

    readonly property string path: WidgetLayout.imageOf(root.modelData)
    readonly property url pathUrl: path !== "" ? ShareService.fileUrl(path) : ""
    readonly property bool isGif: /\.gif$/i.test(path)
    readonly property bool isVideo: /\.mp4$/i.test(path)
    // the item showing the file; null for a video that QtMultimedia cannot load
    readonly property Item art: isVideo ? video.item : isGif ? gif : picture
    readonly property bool filled: isVideo ? video.item?.ready === true
        : (isGif ? gif : picture).status === Image.Ready
    readonly property bool loading: isVideo ? video.item?.ready === false && !video.item.failed
        : (isGif ? gif : picture).status === Image.Loading

    // the empty frame, also behind a picture that is still loading
    Rectangle {
        id: card

        anchors.fill: parent
        radius: Theme.cardRadius
        // translucent under the Liquid glass setting, so a compositor blur shows through the card
        color: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 0.92)
        border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: Theme.outlined ? Theme.outlineColor : Theme.border
        // a sticker has no card, so none flashes up while its picture loads
        visible: !root.filled && !(root.sticker && root.loading)

        Column {
            anchors.centerIn: parent
            spacing: 8
            visible: !root.loading

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰋩"
                color: Qt.alpha(Theme.fg, 0.45)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(28)
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "drop media"
                color: Qt.alpha(Theme.fg, 0.45)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
            }
        }
    }

    Item {
        anchors.fill: parent
        visible: root.filled

        // rounded corners, which a sticker goes without
        layer.enabled: !root.sticker
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: corners
            // keeps the rounded edge smooth
            maskThresholdMin: 0.5
            maskSpreadAtMin: 1.0
        }

        Image {
            id: picture
            anchors.fill: parent
            source: root.isGif || root.isVideo ? "" : root.pathUrl
            fillMode: root.sticker ? Image.PreserveAspectFit : Image.PreserveAspectCrop
            asynchronous: true
            // phone photos are often stored sideways, with the turn noted in the file
            autoTransform: true
            // decoded once for the largest scale, so resizing does not reload it
            sourceSize.width: root.base[0] * WidgetLayout.maxScale
            sourceSize.height: root.base[1] * WidgetLayout.maxScale
            mipmap: true
            visible: !root.isGif && !root.isVideo
        }

        AnimatedImage {
            id: gif
            anchors.fill: parent
            source: root.isGif ? root.pathUrl : ""
            fillMode: picture.fillMode
            asynchronous: true
            // decoded as it plays: keeping every frame of a long GIF costs a lot of memory
            cache: false
            paused: !root.visible
            visible: root.isGif
        }

        Loader {
            id: video
            anchors.fill: parent
            active: root.isVideo
            source: "FrameVideo.qml"
            onLoaded: {
                item.crop = Qt.binding(() => !root.sticker)
                item.file = Qt.binding(() => root.pathUrl)
                item.playing = Qt.binding(() => root.visible)
            }
        }
    }

    Item {
        id: corners
        anchors.fill: parent
        visible: false
        layer.enabled: true

        Rectangle {
            anchors.fill: parent
            radius: Theme.cardRadius
            color: "white"
        }
    }

    // surface outline drawn over filled non-sticker media
    Rectangle {
        anchors.fill: parent
        radius: Theme.cardRadius
        color: "transparent"
        border.width: Theme.outlineWidth
        border.color: Theme.outlineColor
        visible: Theme.outlined && root.filled && !root.sticker
    }

    // lit while a file is held over the frame
    Rectangle {
        anchors.fill: parent
        radius: Theme.cardRadius
        color: "transparent"
        border.width: Theme.bw(2)
        border.color: Theme.accent
        visible: drop.containsDrag
    }

    // the first image or MP4 among the dropped files fills the frame; anything else
    // is refused, so it cannot clear a picture
    DropArea {
        id: drop
        anchors.fill: parent
        keys: ["text/uri-list"]
        onDropped: event => {
            const image = ShareService.pathsOf(event.urls)
                .find(p => /\.(png|jpe?g|webp|gif|bmp|mp4)$/i.test(p))
            if (image === undefined) {
                event.accepted = false
                return
            }
            WidgetLayout.save(root.modelData, { image: image })
            event.accept(Qt.CopyAction)
        }
    }
}
