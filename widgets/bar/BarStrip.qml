import QtQuick
import QtQuick.Effects
import "../../services"

// The filled strip of the bar style: a band across the screen's top, with rounded bottom
// corners at the screen's ends, a glow and a hairline on its bottom edge like the islands,
// and a shadow below it. The shadow is a GPU effect on the layer. The canvas is taller than
// the strip by the room under it for the shadow.
Canvas {
    id: strip

    property real stripHeight: Theme.effectiveBarHeight
    readonly property int room: Math.round(18 * Theme.barScale)
    property color fillColor: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 1)
    property bool glow: false
    property bool highlight: false
    // inset from the screen's sides, all four corners round; flush against them the top stays square
    property bool roundTop: false
    // bound here, so a colorscheme change repaints the glow and the hairline
    readonly property color accentColor: Theme.accent
    readonly property color textColor: Theme.fg

    height: stripHeight + room
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onFillColorChanged: requestPaint()
    onGlowChanged: requestPaint()
    onHighlightChanged: requestPaint()
    onAccentColorChanged: requestPaint()
    onTextColorChanged: requestPaint()
    onStripHeightChanged: requestPaint()
    onRoundTopChanged: requestPaint()

    layer.enabled: true
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#000000"
        shadowOpacity: 0.45
        shadowBlur: 0.6
        shadowHorizontalOffset: UserSettings.shadowX
        shadowVerticalOffset: UserSettings.shadowY
    }

    onPaint: {
        const ctx = getContext("2d")
        const w = width, h = stripHeight
        ctx.reset()
        // the bottom corners follow the cornerRadius setting, as the notch's do
        const r = Math.min(UserSettings.cornerRadius, h, w / 2)
        const trace = () => {
            ctx.beginPath()
            if (roundTop) {
                ctx.moveTo(0, r)
                ctx.quadraticCurveTo(0, 0, r, 0)
                ctx.lineTo(w - r, 0)
                ctx.quadraticCurveTo(w, 0, w, r)
            } else {
                ctx.moveTo(0, 0)
                ctx.lineTo(w, 0)
            }
            ctx.lineTo(w, h - r)
            ctx.quadraticCurveTo(w, h, w - r, h)
            ctx.lineTo(r, h)
            ctx.quadraticCurveTo(0, h, 0, h - r)
            ctx.closePath()
        }
        trace()
        ctx.fillStyle = String(fillColor)
        ctx.fill()
        if (glow && w > 0) {
            const gh = Math.min(h / 2, 16)
            ctx.save()
            trace()
            ctx.clip()
            const g = ctx.createLinearGradient(0, h, 0, h - gh)
            g.addColorStop(0, String(Qt.alpha(accentColor, 0.25)))
            g.addColorStop(1, String(Qt.alpha(accentColor, 0)))
            ctx.fillStyle = g
            ctx.fillRect(0, h - gh, w, gh)
            ctx.restore()
        }
        if (highlight) {
            // the bottom edge only: the top is the screen's edge, where the border line is
            ctx.beginPath()
            ctx.moveTo(0, h - r)
            ctx.quadraticCurveTo(0, h, r, h)
            ctx.lineTo(w - r, h)
            ctx.quadraticCurveTo(w, h, w, h - r)
            ctx.lineWidth = 1
            ctx.strokeStyle = String(Qt.alpha(textColor, 0.14))
            ctx.stroke()
        }
    }
}
