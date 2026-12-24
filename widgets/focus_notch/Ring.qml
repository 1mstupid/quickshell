
import QtQuick
import "../../services"

// A progress ring with a label in the middle.
// Circular by default; square outline in the 16-bit skin.
Item {
    id: ring

    property real fraction: 0
    property string label: ""
    property color tint: Theme.accent
    property int size: 48

    readonly property bool square: Theme.skin.outline

    implicitWidth: size
    implicitHeight: size

    onFractionChanged: canvas.requestPaint()
    onTintChanged: canvas.requestPaint()
    onSquareChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent

        readonly property color trackColor: Qt.alpha(Theme.fg, 0.15)
        onTrackColorChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            const w = width
            const h = height
            const c = w / 2

            ctx.reset()
            ctx.lineWidth = 3
            ctx.lineCap = ring.square ? "butt" : "round"
            ctx.lineJoin = "miter"

            if (ring.square) {
                // Square outline, inset so the stroke stays inside the canvas.
                const inset = 2.5
                const left = inset
                const top = inset
                const right = w - inset
                const bottom = h - inset
                const perimeter = 2 * ((right - left) + (bottom - top))

                ctx.strokeStyle = String(trackColor)
                ctx.beginPath()
                ctx.rect(left, top, right - left, bottom - top)
                ctx.stroke()

                if (ring.fraction > 0) {
                    // Progress starts at the top-left and follows the perimeter.
                    const distance = perimeter * Math.min(1, ring.fraction)
                    const segments = [
                        [left, top, right, top],
                        [right, top, right, bottom],
                        [right, bottom, left, bottom],
                        [left, bottom, left, top]
                    ]

                    ctx.strokeStyle = String(ring.tint)
                    ctx.beginPath()

                    let remaining = distance
                    for (const segment of segments) {
                        if (remaining <= 0)
                            break

                        const dx = segment[2] - segment[0]
                        const dy = segment[3] - segment[1]
                        const length = Math.abs(dx) + Math.abs(dy)
                        const used = Math.min(remaining, length)

                        ctx.moveTo(segment[0], segment[1])
                        ctx.lineTo(
                            segment[0] + dx * used / length,
                            segment[1] + dy * used / length
                        )

                        remaining -= used
                    }

                    ctx.stroke()
                }
            } else {
                const r = c - 2.5

                ctx.strokeStyle = String(trackColor)
                ctx.beginPath()
                ctx.arc(c, c, r, 0, 2 * Math.PI)
                ctx.stroke()

                if (ring.fraction > 0) {
                    ctx.strokeStyle = String(ring.tint)
                    ctx.beginPath()
                    ctx.arc(c, c, r, -Math.PI / 2,
                        -Math.PI / 2 + 2 * Math.PI * ring.fraction)
                    ctx.stroke()
                }
            }
        }
    }

    Text {
        anchors.centerIn: parent
        text: ring.label
        color: Theme.fg
        font.family: Theme.fontFamilyNum
        font.pixelSize: Math.round(ring.size * 0.34)
        font.bold: true
        font.features: ({ "tnum": 1 })
    }
}

