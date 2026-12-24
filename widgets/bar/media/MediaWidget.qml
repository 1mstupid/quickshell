import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick
import QtQuick.Effects
import "../../../services"

PanelWindow {
    id: root

    screen: PillState.primaryScreen

    anchors {
        left: WidgetLayout.hasLeft("media")
        right: WidgetLayout.hasRight("media")
        top: WidgetLayout.hasTop("media")
        bottom: WidgetLayout.hasBottom("media")
    }
    margins {
        left: WidgetLayout.insetX("media")
        right: WidgetLayout.insetX("media")
        top: WidgetLayout.insetY("media")
        bottom: WidgetLayout.insetY("media")
    }
    implicitWidth: px(base[0])
    implicitHeight: px(base[1])

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-media"

    mask: Region { item: card }

    visible: WidgetLayout.shown("media") && media.present && !Overview.open

    Component.onCompleted: {
        WidgetLayout.register("media", root);
        cavaConfigWriter.running = true;
    }

    // cava listens only while the card is up and a track plays, so it is not left running
    property bool cavaReady: false

    // the shape and size are set in the layout edit mode; everything is sized by the
    // zoom rather than transformed, so it stays sharp
    readonly property string shape: WidgetLayout.shapeOf("media")
    readonly property var base: WidgetLayout.shapes[shape]
    readonly property real zoom: WidgetLayout.scaleOf("media")

    // a length of the design at scale 1, in pixels at this size
    function px(v) { return Math.round(v * zoom) }

    // mpv gives a YouTube video a 480×360 thumbnail with black bars above and below.
    // The 720p one has none, but not every video has it.
    readonly property string artUrl: media.player?.trackArtUrl ?? ""
    readonly property string largeArtUrl: artUrl.replace(
        /^(https:\/\/i1\.ytimg\.com\/vi\/[^\/]+\/)hqdefault\.jpg$/, "$1maxresdefault.jpg")
    // a large one that would not load, so that video keeps what the player sent
    property string missingArtUrl: ""

    property real livePos: 0.0
    property var audioBars: [10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10]

    MediaState {
        id: media
        active: root.visible
    }

    Connections {
        target: media
        function onPosChanged() {
            root.livePos = media.pos
        }
        function onPlayingChanged() {
            waveCanvas.requestPaint()
        }
    }

    IpcHandler {
        target: "media"
        function toggle(): void { WidgetLayout.toggle("media") }
        function show(): void { if (!WidgetLayout.shown("media")) WidgetLayout.toggle("media") }
        function hide(): void { if (WidgetLayout.shown("media")) WidgetLayout.toggle("media") }
        function kill(): void { media.kill() }
    }

    // ── 1. Write temp config file for Cava ─────────────────────────────────
    Process {
        id: cavaConfigWriter
        command: [
            "sh", "-c",
            "printf '[general]\nbars = 20\nframerate = 60\n[input]\nmethod = pipewire\nsource = auto\n[output]\nmethod = raw\ndata_format = ascii\nascii_max_range = 100\n' > /tmp/quickshell_cava_config"
        ]
        onExited: root.cavaReady = true
    }

    // ── 2. Run Cava using the generated config file ────────────────────────
    Process {
        id: cavaProcess
        running: root.cavaReady && root.visible && media.playing
        command: ["cava", "-p", "/tmp/quickshell_cava_config"]

        stdout: SplitParser {
            onRead: data => {
                var trimmed = data.trim();
                if (trimmed.length > 0) {
                    var parts = trimmed.split(";");
                    if (parts.length >= 20) {
                        var newBars = [];
                        for (var i = 0; i < 20; i++) {
                            var val = parseInt(parts[i]) || 0;
                            newBars.push(val);
                        }
                        root.audioBars = newBars;
                        waveCanvas.requestPaint();
                    }
                }
            }
        }
    }

    // ── Card ───────────────────────────────────────────────────────────────
    // Square lays the text over the cover. Tall and wide show the whole cover, flush to
    // the top or the left (portrait and landscape), and give the text the rest of the card.
    Rectangle {
        id: card

        readonly property bool portrait: root.shape === "tall"
        readonly property bool landscape: root.shape === "wide"
        readonly property bool overlaid: !portrait && !landscape

        // the cover's box
        readonly property int coverW: landscape ? height : width
        readonly property int coverH: portrait ? width : height

        // where the text's side starts, and its inner margin
        readonly property int infoX: landscape ? coverW : 0
        readonly property int pad: root.px(14)

        width: root.implicitWidth
        height: root.implicitHeight
        radius: Theme.cardRadius
        color: overlaid ? Theme.altbg : Theme.bg
        // the cover would hide only half of an outline in the other shapes
        border.width: Theme.outlined ? 0 : Theme.bw(overlaid ? 1 : 0)
        border.color: Qt.alpha(Theme.border, 0.6)

        Item {
            id: art
            anchors.fill: parent
            layer.enabled: true
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: cardMask
                // keeps the rounded edge smooth
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            // stands in while there is no cover; a square card is that colour already
            Rectangle {
                visible: !card.overlaid
                width: card.coverW
                height: card.coverH
                color: Theme.altbg
            }

            Image {
                width: card.coverW
                height: card.coverH
                source: root.largeArtUrl === root.missingArtUrl ? root.artUrl : root.largeArtUrl
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                // decoded to the screen pixels it covers: Qt scales it down more cleanly
                // than the GPU does, and a wide cover keeps its full height
                sourceSize: Qt.size(Math.round(width * root.devicePixelRatio),
                    Math.round(height * root.devicePixelRatio))
                // the last picture stays up while the next one, or the next size, loads
                retainWhileLoading: true
                onStatusChanged: {
                    if (status === Image.Error && source.toString() === root.largeArtUrl)
                        root.missingArtUrl = root.largeArtUrl
                }
            }

            // fades into the theme background, so the text sits on the card's own colour
            Rectangle {
                visible: card.overlaid
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: parent.height * 0.7
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.alpha(Theme.bg, 0) }
                    GradientStop { position: 0.5; color: Qt.alpha(Theme.bg, 0.6) }
                    GradientStop { position: 1.0; color: Qt.alpha(Theme.bg, 0.95) }
                }
            }

            // the same fade, softening the cover's edge where it meets the text
            Rectangle {
                visible: card.portrait
                y: card.coverH - height
                width: card.coverW
                height: Math.round(card.coverH * 0.35)
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.alpha(Theme.bg, 0) }
                    GradientStop { position: 1.0; color: Theme.bg }
                }
            }
            Rectangle {
                visible: card.landscape
                x: card.coverW - width
                width: Math.round(card.coverW * 0.35)
                height: card.coverH
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.alpha(Theme.bg, 0) }
                    GradientStop { position: 1.0; color: Theme.bg }
                }
            }
        }

        Item {
            id: cardMask
            anchors.fill: parent
            visible: false
            layer.enabled: true

            Rectangle {
                anchors.fill: parent
                radius: card.radius
                color: "white"
            }
        }

        // drawn above the cover so it stays intact across every shape
        Rectangle {
            anchors.fill: parent
            z: 3
            radius: card.radius
            color: "transparent"
            border.width: Theme.outlineWidth
            border.color: Theme.outlineColor
            visible: Theme.outlined
        }

        // ── Anchored, Symmetrically Mirrored Wave Visualizer ─────────────────
        Item {
            id: waveContainer
            x: card.infoX + card.pad
            // across the middle of a square card, over the seam under a portrait cover, and
            // centred in the room above the text beside a landscape one
            y: Math.round(card.portrait ? card.coverH - height / 2
                : card.landscape ? (info.y - height) / 2
                : (card.height - height) / 2)
            width: card.width - card.infoX - 2 * card.pad
            height: root.px(55)
            z: 2
            visible: media.present

            Canvas {
                id: waveCanvas
                anchors.fill: parent

                // a paused line is not repainted by cava, so a resize asks for it
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    var ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);

                    if (!media.playing) {
                        ctx.beginPath();
                        ctx.strokeStyle = Qt.alpha(Theme.fg, 0.25);
                        ctx.lineWidth = 2 * root.zoom;
                        ctx.moveTo(0, height / 2);
                        ctx.lineTo(width, height / 2);
                        ctx.stroke();
                        return;
                    }

                    ctx.beginPath();
                    ctx.strokeStyle = Qt.alpha(Theme.fg, 0.9);
                    ctx.lineWidth = 2.5 * root.zoom;
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";

                    // Mirror the cava bars array for a centered, symmetric wave layout
                    var rawBars = root.audioBars;
                    var bars = rawBars.slice().reverse().concat(rawBars);

                    var step = width / (bars.length - 1);
                    var centerY = height / 2;

                    for (var i = 0; i < bars.length; i++) {
                        var x = i * step;
                        var normalizedVal = (bars[i] / 100.0) * (height * 0.42);
                        var y = centerY + (i % 2 === 0 ? -1 : 1) * normalizedVal;

                        if (i === 0) {
                            ctx.moveTo(x, y);
                        } else {
                            var prevX = (i - 1) * step;
                            var prevNormalized = (bars[i - 1] / 100.0) * (height * 0.42);
                            var prevY = centerY + ((i - 1) % 2 === 0 ? -1 : 1) * prevNormalized;
                            
                            var xc = (prevX + x) / 2;
                            var yc = (prevY + y) / 2;
                            ctx.quadraticCurveTo(prevX, prevY, xc, yc);
                        }
                    }
                    ctx.stroke();
                }
            }
        }

        // ── Metadata & Progress Bar ─────────────────────────────────────────
        Column {
            id: info
            x: card.infoX + card.pad
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.px(14)
            width: card.width - card.infoX - 2 * card.pad
            spacing: root.px(4)

            Text {
                width: parent.width
                elide: Text.ElideRight
                text: media.artistText
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamily
                font.pixelSize: root.px(12)
            }

            MarqueeText {
                width: parent.width
                height: root.px(20)
                text: media.player?.trackTitle ?? ""
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: root.px(16)
                font.bold: true
            }

            Item {
                width: parent.width
                height: root.px(2)

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.full(height)
                    color: Qt.alpha(Theme.fg, 0.2)
                }
                Rectangle {
                    height: parent.height
                    radius: Theme.full(height)
                    color: Theme.fg
                    width: parent.width * (media.timed ? Math.min(1, root.livePos / media.len) : 0)
                }
            }

            Item {
                width: parent.width
                height: root.px(22)

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 0

                    Text {
                        text: media.fmt(root.livePos)
                        color: Theme.fg
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: root.px(11)
                        font.bold: true
                        font.features: ({ "tnum": 1 })
                    }
                    Text {
                        visible: media.timed
                        text: " / " + media.fmt(media.len)
                        color: Qt.alpha(Theme.fg, 0.6)
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: root.px(11)
                        font.features: ({ "tnum": 1 })
                    }
                }
            }
        }
    }
}
