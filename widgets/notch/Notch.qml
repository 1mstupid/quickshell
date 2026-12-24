import QtQuick
import QtQuick.Effects
import "../../services"

// Notch outline: flat top flush with the screen edge, rounded bottom corners,
// and optional concave shoulders that flare out to the sides. The body is
// bodyWidth x bodyHeight. A shoulder adds to the width on its side, so the
// body starts at x = bodyX. Content should be placed inside the body.
// With the `pill` setting it is a pill instead: all four corners round and no
// shoulders, for a bar that floats clear of the screen edge (see Bar.topGap).
// With the "bar" style the screen's top is a filled strip (see Bar), so the shoulders flare
// from the strip's lower edge instead, and a panel reads as part of the strip.
Canvas {
    id: notch

    property real bodyWidth: 0
    property real bodyHeight: 0
    property real shoulder: Theme.r(10)
    property real corner: Theme.r(UserSettings.cornerRadius)
    property bool leftShoulder: true
    property bool rightShoulder: true
    // a square bottom corner, for a notch flush with that side of the screen
    property bool bottomLeftSquare: false
    property bool bottomRightSquare: false
    // Solid unless Transparency (or Liquid glass) is enabled.
    property color fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)

    // islands: an accent glow inside the rounded bottom, and a hairline outline in the text colour
    property bool glow: false
    property bool highlight: false
    // an island under the screen's top edge: the glow is radial from the bottom middle, and the
    // hairline fades in from the edge, where the screen border line takes over
    property bool island: false

    // the bar's own pill, which is part of the strip: it stays below the strip's edge even where
    // the strip is cut for a panel, or it would show over that panel as it fades out
    property bool ofStrip: false

    // false where there is no filled strip behind the notch, as on the lock screen
    property bool inBar: true
    // true to render as a floating rounded pill even in filled-bar style (eliminating bar seams)
    property bool floating: false

    readonly property bool asPill: UserSettings.pill || floating
    readonly property bool asBar: inBar && UserSettings.filledBar && !floating
    // a bar at the bottom: drawn upside down, so the flat side is on the bottom edge
    readonly property bool atBottom: UserSettings.atBottom
    // bound here, so a colorscheme change repaints the glow and the outline
    readonly property color accentColor: Theme.accent
    readonly property color textColor: Theme.fg
    onAccentColorChanged: requestPaint()
    onTextColorChanged: requestPaint()
    // a skin's border, in place of the glow and the hairline
    readonly property bool outlined: Theme.outlined
    readonly property color outlineColor: Theme.outlineColor
    readonly property real outlineWidth: Theme.outlineWidth
    onOutlinedChanged: requestPaint()
    onOutlineColorChanged: requestPaint()
    onOutlineWidthChanged: requestPaint()
    // gated on Theme.glow so every caller obeys both the Glow setting and the skin;
    // Soft skin renders a crisp 1px architectural hairline whenever Glow is off.
    readonly property bool glowOn: glow && Theme.glow
    readonly property bool softEdge: Theme.softSkin && !outlined && !glowOn
    readonly property bool highlightOn: (highlight && Theme.glow) || softEdge
    readonly property color hairlineColor: softEdge ? Theme.surfaceBorder : Qt.alpha(textColor, 0.14)
    onGlowOnChanged: requestPaint()
    onSoftEdgeChanged: requestPaint()
    onHighlightOnChanged: requestPaint()
    onHairlineColorChanged: requestPaint()
    // a soft shadow falls around the body, so the canvas reserves padding on left, right, and bottom
    property bool shadow: false
    // The shadow is a GPU effect on the layer: it follows the morph without a blur on each frame.
    // Not on the filled strip: there it would fall on the strip beside the panel, and show through
    // a see-through body.
    readonly property bool casts: shadow && Theme.shadow && !atBottom && !asBar
    readonly property int shadowRoom: casts ? Theme.shadowRoom : 0
    // a pill has no shoulders, so its body starts right after the left shadow margin
    readonly property real bodyX: (leftShoulder && !asPill ? shoulder : 0) + shadowRoom
    // concave flush fillets where a corner notch meets the left or right screen edge
    readonly property bool bottomLeftFlush: bottomLeftSquare && !asPill && !asBar
    readonly property bool bottomRightFlush: bottomRightSquare && !asPill && !asBar
    readonly property real bottomShoulder: (bottomLeftFlush || bottomRightFlush) ? shoulder : 0
    // when flipped to the bottom screen edge, the vertical fillet extends above the body
    readonly property real bodyY: atBottom ? bottomShoulder : 0

    width: bodyWidth + bodyX + (rightShoulder && !asPill ? shoulder : 0) + shadowRoom
    height: bodyHeight + bottomShoulder + shadowRoom

    layer.enabled: casts
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: "#000000"
        shadowOpacity: Theme.shadowOpacity
        shadowBlur: Theme.shadowBlur
        blurMax: 32
        shadowVerticalOffset: Theme.shadowOffset
    }

    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onShadowRoomChanged: requestPaint()
    onFillColorChanged: requestPaint()
    onAsPillChanged: requestPaint()
    onAsBarChanged: requestPaint()
    // the paint reads it, so a panel opening or closing repaints the body
    readonly property bool stripGap: PillState.stripGap
    onStripGapChanged: requestPaint()
    onAtBottomChanged: requestPaint()
    // a floating filled bar has rounded ends, which a panel at an end has to share
    readonly property real barInset: UserSettings.barInset
    readonly property real barGap: UserSettings.barGap
    onBarInsetChanged: requestPaint()
    onBarGapChanged: requestPaint()
    onShadowChanged: requestPaint()
    // the paint's shape reads these too; without them a change that leaves the size as it was (a
    // flag flipping, the skin's shoulder) kept the old outline until something else repainted
    onLeftShoulderChanged: requestPaint()
    onRightShoulderChanged: requestPaint()
    onBottomLeftSquareChanged: requestPaint()
    onBottomRightSquareChanged: requestPaint()
    onBottomShoulderChanged: requestPaint()
    onBodyYChanged: requestPaint()
    onShoulderChanged: requestPaint()
    onIslandChanged: requestPaint()
    onOfStripChanged: requestPaint()
    readonly property real stripHeight: Theme.effectiveBarHeight
    onStripHeightChanged: requestPaint()
    readonly property real frameT: Theme.notchFrameT
    onFrameTChanged: requestPaint()
    // a panel can animate its corner while it morphs
    onCornerChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        const w = bodyWidth, h = bodyHeight
        ctx.reset()
        ctx.clearRect(0, 0, width, height)
        if (atBottom) {
            ctx.translate(0, bodyY + h)
            ctx.scale(1, -1)
        }
        ctx.translate(bodyX, 0)
        ctx.beginPath()
        if (asPill) {
            // never past half the shorter side, or a small pill would fold over itself
            const r = Math.min(corner, w / 2, h / 2)
            ctx.moveTo(r, 0)
            ctx.lineTo(w - r, 0)
            ctx.quadraticCurveTo(w, 0, w, r)
            ctx.lineTo(w, h - r)
            ctx.quadraticCurveTo(w, h, w - r, h)
            ctx.lineTo(r, h)
            ctx.quadraticCurveTo(0, h, 0, h - r)
            ctx.lineTo(0, r)
            ctx.quadraticCurveTo(0, 0, r, 0)
            ctx.closePath()
            ctx.fillStyle = String(fillColor)
            ctx.fill()
            // the same glow and hairline as the notch's islands, clipped to the rounded shape
            if (glowOn && w > 0) {
                const gh = Math.min(h / 2, 16)
                const rx = w / 2
                ctx.save()
                ctx.clip()
                ctx.translate(w / 2, h)
                ctx.scale(1, gh / rx)
                const g = ctx.createRadialGradient(0, 0, 0, 0, 0, rx)
                g.addColorStop(0, String(Qt.alpha(accentColor, 0.3)))
                g.addColorStop(1, String(Qt.alpha(accentColor, 0)))
                ctx.fillStyle = g
                ctx.fillRect(-rx, -rx, 2 * rx, rx)
                ctx.restore()
            }
            if (highlightOn) {
                ctx.lineWidth = 1
                ctx.strokeStyle = String(hairlineColor)
                ctx.stroke()
            }
            // the border is the inner half of a stroke twice as wide, clipped to the shape
            if (outlined) {
                ctx.save()
                ctx.clip()
                ctx.lineWidth = 2 * outlineWidth
                ctx.strokeStyle = String(outlineColor)
                ctx.stroke()
                ctx.restore()
            }
            return
        }
        // the edge the shoulders flare from: the filled strip's lower edge, or ScreenBorder's inner edge
        const edge = asBar ? Theme.effectiveBarHeight : (inBar ? frameT : 0)
        // how far the body reaches past that edge
        const drop = Math.max(0, h - edge)
        // a see-through fill starts at the edge, or it would darken where it overlaps the strip: only
        // where the strip steps aside for an open panel does it start at the screen's edge
        const top = asBar && fillColor.a < 1 && (ofStrip || !stripGap) ? edge : 0
        if (h <= top)
            return
        // a side without a shoulder is at an end of the strip, so it takes that end's corners
        const endR = asBar && barInset > 0 ? Math.min(corner, edge / 2, w / 2) : 0
        const capR = barGap > 0 && top === 0 ? endR : 0
        const atEnd = endR > 0 && (!leftShoulder || !rightShoulder)
        // still inside the strip: a plain block, which cannot be told from the strip
        if (drop === 0 && !atEnd) {
            ctx.fillStyle = String(fillColor)
            ctx.fillRect(0, top, w, h - top)
            return
        }
        const r = Math.min(corner, w / 2, drop / 2)
        // in the strip, the shoulders grow in as the body comes out of it
        const s = asBar ? Math.min(shoulder, drop - r) : Math.min(shoulder, drop)
        const topLeft = leftShoulder ? 0 : capR
        const topRight = rightShoulder ? 0 : capR
        const bottomRight = !rightShoulder && endR > 0 ? Math.max(r, endR) : bottomRightSquare ? 0 : r
        const bottomLeft = !leftShoulder && endR > 0 ? Math.max(r, endR) : bottomLeftSquare ? 0 : r
        // concave flush fillets flaring down onto ScreenBorder's left/right inner edge for corner notches
        const sideEdge = !asBar && inBar ? frameT : 0
        const bls = bottomLeftFlush ? Math.min(s, Math.max(0, w - sideEdge - bottomRight)) : 0
        const brs = bottomRightFlush ? Math.min(s, Math.max(0, w - sideEdge - bottomLeft)) : 0
        // in notch mode with ScreenBorder (`!asBar && edge > 0`), extend the top fill across the
        // shoulders (0..edge) so the concave curve joins ScreenBorder's inner edge seamlessly
        const joinFrame = !asBar && edge > 0
        // a fill uses up the path, so the outline is traced again for the glow clip and the stroke
        const trace = () => {
            ctx.beginPath()
            ctx.moveTo(joinFrame && leftShoulder ? -s : topLeft, top)
            ctx.lineTo(joinFrame && rightShoulder ? w + s : w - topRight, top)
            if (topRight > 0)
                ctx.quadraticCurveTo(w, top, w, top + topRight)
            if (rightShoulder) {
                if (joinFrame) {
                    ctx.lineTo(w + s, edge)
                } else {
                    ctx.lineTo(w, edge)
                    ctx.lineTo(w + s, edge)
                }
                ctx.quadraticCurveTo(w, edge, w, edge + s)
            }
            if (brs > 0) {
                ctx.lineTo(w, h + brs)
                if (sideEdge > 0)
                    ctx.lineTo(w - sideEdge, h + brs)
                ctx.quadraticCurveTo(w - sideEdge, h, w - sideEdge - brs, h)
            } else {
                ctx.lineTo(w, h - bottomRight)
                ctx.quadraticCurveTo(w, h, w - bottomRight, h)
            }
            if (bls > 0) {
                ctx.lineTo(sideEdge + bls, h)
                ctx.quadraticCurveTo(sideEdge, h, sideEdge, h + bls)
                if (sideEdge > 0)
                    ctx.lineTo(0, h + bls)
            } else {
                ctx.lineTo(bottomLeft, h)
                ctx.quadraticCurveTo(0, h, 0, h - bottomLeft)
            }
            if (leftShoulder) {
                ctx.lineTo(0, edge + s)
                ctx.quadraticCurveTo(0, edge, -s, edge)
                if (joinFrame)
                    ctx.lineTo(-s, top)
                else
                    ctx.lineTo(0, edge)
            }
            if (topLeft > 0) {
                ctx.lineTo(0, top + topLeft)
                ctx.quadraticCurveTo(0, top, topLeft, top)
            }
            ctx.closePath()
        }
        // open path of only desktop-facing edges (omitting flush top/side screen edges),
        // meeting ScreenBorder's inner edge (`edge` / `sideEdge`) with zero step or overlap
        const traceExposed = () => {
            ctx.beginPath()
            if (rightShoulder && s > 0) {
                ctx.moveTo(w + s, edge)
                ctx.quadraticCurveTo(w, edge, w, edge + s)
            } else if (bottomRightFlush) {
                ctx.moveTo(w - sideEdge, h + brs)
            } else {
                ctx.moveTo(w, edge)
            }
            if (brs > 0) {
                ctx.quadraticCurveTo(w - sideEdge, h, w - sideEdge - brs, h)
            } else if (!bottomRightFlush) {
                if (bottomRight > 0) {
                    ctx.lineTo(w, h - bottomRight)
                    ctx.quadraticCurveTo(w, h, w - bottomRight, h)
                } else {
                    ctx.lineTo(w, h)
                }
            }
            if (bls > 0) {
                ctx.lineTo(sideEdge + bls, h)
                ctx.quadraticCurveTo(sideEdge, h, sideEdge, h + bls)
            } else if (bottomLeftFlush) {
                ctx.lineTo(sideEdge, h)
            } else if (bottomLeft > 0) {
                ctx.lineTo(bottomLeft, h)
                ctx.quadraticCurveTo(0, h, 0, h - bottomLeft)
            } else {
                ctx.lineTo(0, h)
            }
            if (leftShoulder && s > 0) {
                ctx.lineTo(0, edge + s)
                ctx.quadraticCurveTo(0, edge, -s, edge)
            } else if (!bottomLeftFlush) {
                ctx.lineTo(0, edge)
            }
        }
        // on the strip the ring is drawn first and the body beneath it: the top of the ring thins out
        // toward its ends by a mask, which only works while the ring is all that is on the canvas
        const ring = glowOn && w > 0 && asBar && !island
        if (!ring) {
            trace()
            ctx.fillStyle = String(fillColor)
            ctx.fill()
        }
        if (ring) {
            const steps = 16, spread = 6, strength = 0.2
            // wide, faint strokes first, each adding to the ones before: strongest at the edge
            const a = 1 - Math.pow(1 - strength, 1 / steps)
            const strokeRing = () => {
                for (let i = steps; i >= 1; i--) {
                    ctx.lineWidth = 2 * spread * i / steps
                    ctx.stroke()
                }
            }
            ctx.strokeStyle = String(Qt.alpha(accentColor, a))
            // Where the strip steps aside for the panel, its top has the ring too, thinning out toward
            // both ends so it does not close the panel off from the strip beside it. A see-through body
            // that starts at the strip's lower edge has no top of its own.
            if (top === 0) {
                ctx.save()
                trace()
                ctx.clip()
                ctx.beginPath()
                ctx.moveTo(0, top)
                ctx.lineTo(w, top)
                strokeRing()
                ctx.restore()
                // a mask on the whole ring, not a gradient on each stroke: those are too faint to
                // fade in smooth steps and came out as blocks
                const fade = Math.min(0.5, 28 / w)
                const g = ctx.createLinearGradient(0, 0, w, 0)
                g.addColorStop(0, "#00000000")
                g.addColorStop(fade, "#ff000000")
                g.addColorStop(1 - fade, "#ff000000")
                g.addColorStop(1, "#00000000")
                ctx.globalCompositeOperation = "destination-in"
                ctx.fillStyle = g
                ctx.fillRect(-s - 2, -2, w + 2 * s + 4, h + 4)
                ctx.globalCompositeOperation = "source-over"
            }
            // as on the strip: a soft ring just inside the outline. The shoulders carry it up to the
            // strip's lower edge.
            ctx.save()
            trace()
            ctx.clip()
            ctx.beginPath()
            if (rightShoulder) {
                ctx.moveTo(w + s, edge)
                ctx.quadraticCurveTo(w, edge, w, edge + s)
            } else {
                // an end on a floating bar has its side too; one on the screen's edge has none
                ctx.moveTo(w, barInset > 0 ? top + topRight : h - bottomRight)
            }
            // rounder bottom corners than the shape's: the ring's inner edge is the outline moved in,
            // which turns a small corner square
            const gr = bottomRightSquare ? 0 : Math.min(bottomRight + spread / 2, w / 2, drop / 2)
            const gl = bottomLeftSquare ? 0 : Math.min(bottomLeft + spread / 2, w / 2, drop / 2)

            ctx.lineTo(w, h - gr)
            if (gr > 0)
                ctx.quadraticCurveTo(w, h, w - gr, h)
            else
                ctx.lineTo(w, h)

            ctx.lineTo(gl, h)
            if (gl > 0)
                ctx.quadraticCurveTo(0, h, 0, h - gl)
            else
                ctx.lineTo(0, h)
            
            if (leftShoulder) {
                ctx.lineTo(0, edge + s)
                ctx.quadraticCurveTo(0, edge, -s, edge)
            } else if (barInset > 0) {
                ctx.lineTo(0, top + topLeft)
            }
            strokeRing()
            ctx.restore()
            // the body, under the ring
            ctx.globalCompositeOperation = "destination-over"
            trace()
            ctx.fillStyle = String(fillColor)
            ctx.fill()
            ctx.globalCompositeOperation = "source-over"
        } else if (glowOn && w > 0) {
            // clipped to the shape, so the glow follows the rounded bottom
            const gh = Math.min(h / 2, 16)
            ctx.save()
            trace()
            ctx.clip()
            ctx.beginPath()
            if (island) {
                // a radial glow from the bottom middle, squashed to gh tall: brightest at the
                // middle of the bottom edge and fading toward the sides
                const rx = w / 2 + s
                ctx.translate(w / 2, h)
                ctx.scale(1, gh / rx)
                const g = ctx.createRadialGradient(0, 0, 0, 0, 0, rx)
                g.addColorStop(0, String(Qt.alpha(accentColor, 0.3)))
                g.addColorStop(1, String(Qt.alpha(accentColor, 0)))
                ctx.fillStyle = g
                ctx.fillRect(-rx, -rx, 2 * rx, rx)
            } else {
                ctx.rect(-s, h - gh, w + 2 * s, gh)
                const g = ctx.createLinearGradient(0, h, 0, h - gh)
                g.addColorStop(0, String(Qt.alpha(accentColor, 0.25)))
                g.addColorStop(1, String(Qt.alpha(accentColor, 0)))
                ctx.fillStyle = g
                ctx.fill()
            }
            ctx.restore()
        }
        if (highlightOn) {
            ctx.save()
            // the filled strip has no outline, so the hairline starts below it
            if (asBar) {
                ctx.beginPath()
                ctx.rect(-s - 1, edge + 1, w + 2 * s + 2, h)
                ctx.clip()
                trace()
            } else {
                traceExposed()
            }
            ctx.lineWidth = 1
            if (island) {
                const fade = ctx.createLinearGradient(0, 0, 0, Math.min(h, 12))
                fade.addColorStop(0, String(Qt.alpha(hairlineColor, 0)))
                fade.addColorStop(1, String(hairlineColor))
                ctx.strokeStyle = fade
            } else {
                ctx.strokeStyle = String(hairlineColor)
            }
            ctx.stroke()
            ctx.restore()
        }
        if (outlined) {
            ctx.save()
            // clip inside the shape so the doubled stroke sits flush on the inner edge
            trace()
            ctx.clip()
            ctx.lineWidth = 2 * outlineWidth
            ctx.strokeStyle = String(outlineColor)
            if (asBar) {
                // body and shoulders below the strip edge (the strip itself carries the rest)
                ctx.save()
                ctx.beginPath()
                ctx.rect(-s - 1, edge, w + 2 * s + 2, h)
                ctx.clip()
                trace()
                ctx.stroke()
                ctx.restore()
                // a floating strip also has a top border across the panel (and outer ends if inset)
                const hasLeftEnd = barInset > 0 && !leftShoulder
                const hasRightEnd = barInset > 0 && !rightShoulder
                if (top === 0 && (barGap > 0 || hasLeftEnd || hasRightEnd)) {
                    ctx.beginPath()
                    if (barGap > 0)
                        ctx.rect(-1, -1, w + 2, outlineWidth + 1)
                    if (hasLeftEnd)
                        ctx.rect(-1, -1, topLeft + outlineWidth + 1, edge + 2)
                    if (hasRightEnd)
                        ctx.rect(w - topRight - outlineWidth, -1, topRight + outlineWidth + 1, edge + 2)
                    ctx.clip()
                    trace()
                    ctx.stroke()
                }
            } else {
                // desktop-facing edges only: omits flush top/side screen edges while reaching
                // y=0 cleanly so borders join ScreenBorder with no corner gap
                traceExposed()
                ctx.stroke()
            }
            ctx.restore()
        }
    }
}
