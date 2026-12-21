import QtQuick
import "../../services"

// Tactile 3x3 glowing pixel-mosaic indicator for Luma.
// Shifts warm luminance weights smoothly across its 9 cells while thinking,
// settles into a glowing diamond when a reply is ready, and shows an X on error.
// Uses a feathered Canvas radial bloom rather than a hard circle behind the grid.
Item {
    id: root

    property real size: 12
    property bool thinking: false
    property bool watching: false
    property bool ready: false
    property bool errored: false
    property color tint: (errored || watching) ? Theme.alert : Theme.accent

    implicitWidth: size
    implicitHeight: size
    width: size
    height: size

    // Current animation frame (0..7) advanced while thinking.
    property int phase: 0

    // Per-cell brightness weights (0..1) for each 3x3 frame (row-major).
    // Diagonal shimmer + center-corner pulse for a living light-mote feel.
    readonly property var frames: [
        [0.14, 0.35, 0.85,  0.30, 0.92, 1.00,  0.22, 0.78, 0.96],
        [0.24, 0.72, 1.00,  0.18, 0.88, 0.95,  0.14, 0.45, 0.82],
        [0.62, 0.96, 0.88,  0.38, 1.00, 0.65,  0.18, 0.28, 0.42],
        [0.95, 0.84, 0.42,  0.80, 0.95, 0.32,  0.34, 0.22, 0.16],
        [0.86, 0.46, 0.18,  0.98, 0.88, 0.26,  0.76, 0.48, 0.20],
        [0.42, 0.24, 0.15,  0.78, 0.94, 0.48,  0.96, 0.86, 0.38],
        [0.20, 0.22, 0.34,  0.42, 1.00, 0.82,  0.84, 0.98, 0.74],
        [0.15, 0.28, 0.64,  0.24, 0.86, 0.98,  0.48, 0.90, 1.00]
    ]
    readonly property var readyFrame: [
        0.18, 0.82, 0.18,
        0.82, 1.00, 0.82,
        0.18, 0.82, 0.18
    ]
    readonly property var errorFrame: [
        0.95, 0.14, 0.95,
        0.14, 1.00, 0.14,
        0.95, 0.14, 0.95
    ]
    readonly property var idleFrame: [
        0.16, 0.55, 0.16,
        0.55, 0.92, 0.55,
        0.16, 0.55, 0.16
    ]

    readonly property var weights: errored ? errorFrame
        : (thinking || watching) ? frames[phase % frames.length]
        : ready ? readyFrame
        : idleFrame

    readonly property color brightTint: Theme.mix(tint, "#fff7ed", 0.52)

    Timer {
        interval: 130
        repeat: true
        running: (root.thinking || root.watching) && root.visible
        onTriggered: root.phase = (root.phase + 1) % root.frames.length
    }

    // Feathered radial light bloom fading smoothly to zero alpha (no visible circular edge).
    Canvas {
        id: bloom
        visible: Theme.skin.glow && (root.thinking || root.watching || root.ready || root.errored)
        anchors.centerIn: parent
        width: Math.round(root.size * 2.8)
        height: Math.round(root.size * 2.8)

        readonly property color col: root.tint
        onColChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()
        onWidthChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            const cx = width / 2
            const cy = height / 2
            const r = width / 2
            ctx.clearRect(0, 0, width, height)
            const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, r)
            g.addColorStop(0.0, String(Qt.alpha(col, 0.42)))
            g.addColorStop(0.35, String(Qt.alpha(col, 0.18)))
            g.addColorStop(0.68, String(Qt.alpha(col, 0.04)))
            g.addColorStop(1.0, String(Qt.alpha(col, 0.0)))
            ctx.fillStyle = g
            ctx.fillRect(0, 0, width, height)
        }

        SequentialAnimation on opacity {
            running: bloom.visible && (root.thinking || root.watching || root.ready)
            loops: Animation.Infinite
            NumberAnimation { from: 0.65; to: 1.0; duration: 950; easing.type: Easing.InOutSine }
            NumberAnimation { from: 1.0; to: 0.65; duration: 950; easing.type: Easing.InOutSine }
        }
    }

    // 3x3 flush pixel grid matching the glowing light-mote mosaic.
    Grid {
        id: mosaic
        anchors.centerIn: parent
        columns: 3
        rows: 3
        spacing: 0

        readonly property real cell: Math.max(2, Math.round(root.size / 3))

        Repeater {
            model: 9

            Rectangle {
                required property int index
                readonly property real w: root.weights[index] ?? 0.2

                width: mosaic.cell
                height: mosaic.cell
                // Brightest cells shift toward a warm white-tinted core.
                color: w > 0.85 ? root.brightTint : root.tint
                opacity: w
                Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutQuad } }
            }
        }
    }
}
