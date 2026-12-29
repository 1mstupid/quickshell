import QtQuick
import "../../services"

// 6x6 LED dot-matrix indicator for Ophelia.
// Renders state-aware animations in the same compact 6x6 pixel grid:
//   - thinking:    smooth radial ripple (2x2 center core -> mid ring -> perimeter ring)
//   - runningStep: organic wandering pixel clusters while executing a sandbox/act step
//   - waiting:     calm breathing core + ring while awaiting user confirmation
//   - watching:    alert-tinted recording core + pulsing outer ring
//   - ready:       crisp 6x6 checkmark
//   - errored:     crisp 6x6 cross
//   - idle:        quiet hollow center ring
Item {
    id: root

    property real size: 16
    property bool thinking: false
    property bool runningStep: false
    property bool waiting: false
    property bool watching: false
    property bool ready: false
    property bool errored: false
    property color tint: (errored || watching) ? Theme.alert : Theme.accent

    implicitWidth: size
    implicitHeight: size
    width: size
    height: size

    readonly property bool animated: thinking || runningStep || waiting || watching
    property real phase: 0

    readonly property color brightTint: Theme.light
        ? Theme.mix(tint, "#000000", 0.25)
        : Theme.mix(tint, "#fff7ed", 0.58)

    Timer {
        interval: 40
        repeat: true
        running: root.animated && root.visible
        onTriggered: {
            root.phase = (root.phase + (root.waiting ? 0.014 : 0.018)) % 1.0
            matrix.requestPaint()
        }
    }

    onTintChanged: { matrix.requestPaint(); bloom.requestPaint() }
    onSizeChanged: { matrix.requestPaint(); bloom.requestPaint() }
    onThinkingChanged: matrix.requestPaint()
    onRunningStepChanged: matrix.requestPaint()
    onWaitingChanged: matrix.requestPaint()
    onWatchingChanged: matrix.requestPaint()
    onReadyChanged: matrix.requestPaint()
    onErroredChanged: matrix.requestPaint()
    onVisibleChanged: if (visible) { matrix.requestPaint(); bloom.requestPaint() }

    // Feathered radial light bloom fading smoothly to zero alpha (Soft skin when glow is on).
    Canvas {
        id: bloom
        visible: Theme.glow && !Theme.light && (root.animated || root.ready || root.errored)
        anchors.centerIn: parent
        width: Math.round(root.size * 2.4)
        height: Math.round(root.size * 2.4)

        onPaint: {
            const ctx = getContext("2d")
            const cx = width / 2
            const cy = height / 2
            const r = width / 2
            ctx.clearRect(0, 0, width, height)
            const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, r)
            g.addColorStop(0.0, String(Qt.alpha(root.tint, 0.36)))
            g.addColorStop(0.4, String(Qt.alpha(root.tint, 0.14)))
            g.addColorStop(0.75, String(Qt.alpha(root.tint, 0.03)))
            g.addColorStop(1.0, String(Qt.alpha(root.tint, 0.0)))
            ctx.fillStyle = g
            ctx.fillRect(0, 0, width, height)
        }

        SequentialAnimation on opacity {
            running: bloom.visible && root.animated
            loops: Animation.Infinite
            NumberAnimation { from: 0.6; to: 1.0; duration: 1000; easing.type: Easing.InOutSine }
            NumberAnimation { from: 1.0; to: 0.6; duration: 1000; easing.type: Easing.InOutSine }
        }
    }

    // 6x6 LED dot-matrix canvas (rounded LED pixels on Soft skin, sharp square pixels on 16-bit).
    Canvas {
        id: matrix
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative

        function cellWeight(r, c) {
            const dx = c - 2.5
            const dy = r - 2.5
            const dist = Math.sqrt(dx * dx + dy * dy)
            const p = root.phase

            if (root.errored) {
                if (r === c || r + c === 5)
                    return (r === 0 || r === 5) ? 0.72 : 0.96
                return 0.0
            }

            if (root.watching) {
                if (dist < 1.0)
                    return 0.98
                const breath = 0.5 + 0.5 * Math.sin(p * Math.PI * 2)
                const ring = Math.exp(-Math.pow((dist - 2.55) / 0.48, 2))
                return ring * (0.28 + 0.68 * breath) * (dist > 3.2 ? 0.45 : 1.0)
            }

            if (root.runningStep) {
                // Organic wandering pixel clusters (smoothly periodic across 0..1).
                const a = p * Math.PI * 2
                const x1 = 2.5 + 1.75 * Math.cos(a)
                const y1 = 2.5 + 1.55 * Math.sin(a * 2 + 0.5)
                const x2 = 2.5 + 1.65 * Math.sin(a + 1.8)
                const y2 = 2.5 + 1.70 * Math.cos(a - 0.7)
                const x3 = 2.5 + 1.75 * Math.cos(a - 0.55)
                const y3 = 2.5 + 1.55 * Math.sin((a - 0.55) * 2 + 0.5)
                const d1 = (c - x1) * (c - x1) + (r - y1) * (r - y1)
                const d2 = (c - x2) * (c - x2) + (r - y2) * (r - y2)
                const d3 = (c - x3) * (c - x3) + (r - y3) * (r - y3)
                return Math.min(1.0, Math.max(
                    Math.exp(-d1 / 1.15),
                    0.82 * Math.exp(-d2 / 1.35),
                    0.52 * Math.exp(-d3 / 0.95)
                ))
            }

            if (root.thinking) {
                // Smooth radial pulse: 2x2 center core -> mid ring -> outer circular ring.
                const span = 2.55
                const rad = 0.65 + p * span
                const w1 = Math.exp(-Math.pow((dist - rad) / 0.54, 2))
                const w2 = Math.exp(-Math.pow((dist - (rad - span)) / 0.54, 2))
                const corner = dist > 3.2 ? 0.42 : 1.0
                return Math.min(1.0, Math.max(w1, w2) * corner)
            }

            if (root.waiting) {
                // Calm breathing center core + outer ring awaiting confirmation.
                const breath = 0.5 + 0.5 * Math.sin(p * Math.PI * 2)
                if (dist < 1.0)
                    return 0.65 + 0.35 * breath
                const ring = Math.exp(-Math.pow((dist - 2.55) / 0.46, 2))
                return ring * (0.38 + 0.36 * (1.0 - breath)) * (dist > 3.2 ? 0.35 : 1.0)
            }

            if (root.ready) {
                // Crisp 6x6 checkmark.
                if ((r === 3 && c === 0) || (r === 4 && c === 1) || (r === 4 && c === 2)
                        || (r === 3 && c === 3) || (r === 2 && c === 4) || (r === 1 && c === 5))
                    return 0.96
                return 0.0
            }

            // Idle: quiet symmetrical hollow ring.
            if (dist > 1.3 && dist < 2.25)
                return 0.64
            if (dist < 1.0)
                return 0.16
            return 0.0
        }

        function fillRoundedCell(ctx, x, y, w, h, rad) {
            if (rad <= 0.25) {
                ctx.fillRect(x, y, w, h)
                return
            }
            const r = Math.min(rad, w / 2, h / 2)
            ctx.beginPath()
            ctx.moveTo(x + r, y)
            ctx.lineTo(x + w - r, y)
            ctx.quadraticCurveTo(x + w, y, x + w, y + r)
            ctx.lineTo(x + w, y + h - r)
            ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h)
            ctx.lineTo(x + r, y + h)
            ctx.quadraticCurveTo(x, y + h, x, y + h - r)
            ctx.lineTo(x, y + r)
            ctx.quadraticCurveTo(x, y, x + r, y)
            ctx.closePath()
            ctx.fill()
        }

        onPaint: {
            const ctx = getContext("2d")
            const sz = Math.min(width, height)
            ctx.clearRect(0, 0, width, height)
            if (sz <= 0)
                return

            const n = 6
            const gap = Math.max(0.75, Math.min(2.0, sz * 0.065))
            const cell = (sz - gap * (n - 1)) / n
            const ox = (width - sz) / 2
            const oy = (height - sz) / 2
            const cr = Theme.outlined ? 0 : Math.min(1.5, cell * 0.28)
            const baseAlpha = Theme.light ? 0.14 : 0.15

            for (let r = 0; r < n; r++) {
                for (let c = 0; c < n; c++) {
                    const x = ox + c * (cell + gap)
                    const y = oy + r * (cell + gap)
                    const w = cellWeight(r, c)
                    if (w <= 0.05) {
                        ctx.fillStyle = String(Qt.alpha(root.tint, baseAlpha))
                    } else {
                        const col = w > 0.65
                            ? Theme.mix(root.tint, root.brightTint, (w - 0.65) / 0.35)
                            : root.tint
                        const a = Math.min(1.0, baseAlpha + (1.0 - baseAlpha) * w)
                        ctx.fillStyle = String(Qt.alpha(col, a))
                    }
                    fillRoundedCell(ctx, x, y, cell, cell, cr)
                }
            }
        }
    }
}
