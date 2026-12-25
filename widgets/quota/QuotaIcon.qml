import QtQuick
import "../../services"

// Crisp vector provider/model glyphs rendered on Canvas so AI quota rings and
// callout headers stay sharp at every DPI without relying on missing Nerd Font icons.
Canvas {
    id: root

    // "claude" | "gemini" | "gemini-flash" | "openai" | "perplexity" | "spark"
    property string kind: "spark"
    property color tint: Theme.fg

    implicitWidth: 16
    implicitHeight: 16
    width: implicitWidth
    height: implicitHeight

    onKindChanged: requestPaint()
    onTintChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        ctx.clearRect(0, 0, width, height)
        if (width <= 0 || height <= 0)
            return

        const cx = width / 2
        const cy = height / 2
        const rad = Math.min(width, height) * 0.45
        const col = String(tint)

        ctx.save()
        ctx.fillStyle = col
        ctx.strokeStyle = col
        ctx.lineCap = "round"
        ctx.lineJoin = "round"

        if (kind === "claude") {
            // Iconic radiating starburst (12 spokes alternating slightly in length).
            const spokes = 12
            ctx.lineWidth = Math.max(1.2, rad * 0.20)
            for (let i = 0; i < spokes; i++) {
                const a = (i / spokes) * Math.PI * 2 - Math.PI / 2
                const inner = rad * 0.18
                const outer = i % 2 === 0 ? rad * 1.02 : rad * 0.78
                ctx.beginPath()
                ctx.moveTo(cx + Math.cos(a) * inner, cy + Math.sin(a) * inner)
                ctx.lineTo(cx + Math.cos(a) * outer, cy + Math.sin(a) * outer)
                ctx.stroke()
            }
            ctx.beginPath()
            ctx.arc(cx, cy, rad * 0.18, 0, Math.PI * 2)
            ctx.fill()
        } else if (kind === "gemini" || kind === "gemini-flash") {
            // 4-pointed curved Gemini star (with a small satellite sparkle for Flash).
            const drawStar = (sx, sy, sr) => {
                ctx.beginPath()
                ctx.moveTo(sx, sy - sr)
                ctx.quadraticCurveTo(sx, sy, sx + sr, sy)
                ctx.quadraticCurveTo(sx, sy, sx, sy + sr)
                ctx.quadraticCurveTo(sx, sy, sx - sr, sy)
                ctx.quadraticCurveTo(sx, sy, sx, sy - sr)
                ctx.closePath()
                ctx.fill()
            }
            if (kind === "gemini-flash") {
                drawStar(cx - rad * 0.12, cy + rad * 0.12, rad * 0.84)
                drawStar(cx + rad * 0.56, cy - rad * 0.56, rad * 0.36)
            } else {
                drawStar(cx, cy, rad * 1.02)
            }
        } else if (kind === "openai") {
            // 6-petal interlocking hexagonal swirl blossom.
            const petals = 6
            const ringR = rad * 0.34
            const armR = rad * 0.52
            ctx.lineWidth = Math.max(1.15, rad * 0.17)
            for (let i = 0; i < petals; i++) {
                const a = (i / petals) * Math.PI * 2 - Math.PI / 6
                const px = cx + Math.cos(a) * ringR
                const py = cy + Math.sin(a) * ringR
                ctx.beginPath()
                ctx.arc(px, py, armR, a - Math.PI * 0.55, a + Math.PI * 0.55)
                ctx.stroke()
            }
        } else if (kind === "perplexity") {
            // Faceted geometric prism / star.
            ctx.lineWidth = Math.max(1.1, rad * 0.16)
            ctx.beginPath()
            ctx.moveTo(cx, cy - rad)
            ctx.lineTo(cx, cy + rad)
            ctx.moveTo(cx - rad * 0.72, cy - rad * 0.58)
            ctx.lineTo(cx + rad * 0.72, cy + rad * 0.58)
            ctx.moveTo(cx + rad * 0.72, cy - rad * 0.58)
            ctx.lineTo(cx - rad * 0.72, cy + rad * 0.58)
            ctx.stroke()
            ctx.strokeRect(cx - rad * 0.56, cy - rad * 0.42, rad * 1.12, rad * 0.84)
        } else {
            // Clean 8-ray sparkle fallback for any other model group.
            const rays = 8
            ctx.lineWidth = Math.max(1.2, rad * 0.19)
            for (let i = 0; i < rays; i++) {
                const a = (i / rays) * Math.PI * 2
                const outer = i % 2 === 0 ? rad : rad * 0.68
                ctx.beginPath()
                ctx.moveTo(cx, cy)
                ctx.lineTo(cx + Math.cos(a) * outer, cy + Math.sin(a) * outer)
                ctx.stroke()
            }
        }

        ctx.restore()
    }
}
