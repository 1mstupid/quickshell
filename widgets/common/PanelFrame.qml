import QtQuick
import QtQuick.Effects
import "../../services"

// Shared surface, placement, and entrance/exit animation for standalone overlay panels.
// Supports five positions ("top", "bottom", "left", "right", "center"):
//   - In `bar` and `pill` bar styles (or when centered): renders as a floating rounded card
//     inset cleanly from screen edges and the bar, animating with a directional slide or scale.
//   - In `notch` bar style (on an edge): attaches flush to that screen edge with concave
//     notch shoulders and expands directly out of the edge.
Item {
    id: frame

    // Panel placement: "top" | "bottom" | "left" | "right" | "center"
    property string position: "center"
    // Target body size once fully open.
    property real contentW: 320
    property real contentH: 200
    // Optional reference height for `center` placement: anchors the top edge where a full
    // panel of height `anchorH` would sit centered so dynamic height changes grow downward.
    property real anchorH: 0
    // Open progress: 0 = closed, 1 = open (elastic overshoot is clamped safely where needed).
    property real progress: 0
    // Content lives inside `body`, sized to `contentW` x `contentH`.
    default property alias content: body.data

    readonly property Item bodyItem: body
    // Flush edge-attached notch mode applies only in notch bar style for edge positions.
    readonly property bool flush: UserSettings.barStyle === "notch" && position !== "center"
    readonly property bool isHorizontalEdge: position === "top" || position === "bottom"
    readonly property bool isVerticalEdge: position === "left" || position === "right"
    // True when flush on the same horizontal edge as the center bar pill (expands directly out of the pill like FocusNotch).
    readonly property bool onBarEdge: flush
        && ((position === "top" && !UserSettings.atBottom) || (position === "bottom" && UserSettings.atBottom))
    readonly property bool activeFlush: flush && pGrow > 0.01
    // Immutable unique key for publishing this panel's live screen-edge cut to ScreenBorder.
    readonly property string _cutKey: String(frame)
    // Unified obsidian/paper base matching the bar across both flush and floating panels.
    readonly property color fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)

    // Clamped [0, 1] progress for opacity and scale; raw positive progress for elastic expansion.
    readonly property real p: Math.max(0, Math.min(1, progress))
    readonly property real pGrow: Math.max(0, progress)

    // Floating margins: keeps clear of the screen edge and of the bar on its edge.
    readonly property real edgeMargin: 12
    readonly property real barClear: Theme.effectiveBarHeight
        + (UserSettings.pill ? 8 : UserSettings.barGap) + 10
    readonly property real topClear: !UserSettings.atBottom ? barClear : edgeMargin
    readonly property real bottomClear: UserSettings.atBottom ? barClear : edgeMargin

    // Dynamic body dimensions:
    //   - On the bar edge in notch mode: expands smoothly out of the center pill (pillW x pillH -> contentW x contentH) like FocusNotch.
    //   - On other flush edges (left/right/opposite): expands elastically along BOTH axes from a compact edge tab.
    //   - Floating/centered: keeps full target size and fades/slides in.
    readonly property real curW: {
        if (!flush)
            return contentW
        if (onBarEdge)
            return Math.max(1, PillState.pillWidth + (contentW - PillState.pillWidth) * pGrow)
        if (isHorizontalEdge)
            return Math.max(48, contentW * (0.35 + 0.65 * pGrow))
        return Math.max(1, contentW * pGrow)
    }
    readonly property real curH: {
        if (!flush)
            return contentH
        if (onBarEdge)
            return Math.max(1, PillState.pillHeight + (contentH - PillState.pillHeight) * pGrow)
        if (isVerticalEdge)
            return Math.max(48, contentH * (0.30 + 0.70 * pGrow))
        return Math.max(1, contentH * pGrow)
    }

    // Publish live screen-edge cut for any flush edge panel (top, bottom, left, right)
    // so ScreenBorder opens its frame cleanly around the panel while it grows and settles,
    // and PillState automatically derives `barEdgePanel` / `barEdgePanelW` without Binding races.
    function syncEdgeCut() {
        if (!activeFlush) {
            PillState.setPanelCut(_cutKey, "", 0, 0)
            return
        }
        const sh = flushSurface.shoulder
        if (isHorizontalEdge)
            PillState.setPanelCut(_cutKey, position, bodyX - sh, curW + 2 * sh)
        else
            PillState.setPanelCut(_cutKey, position, bodyY - sh, curH + 2 * sh)
    }
    onActiveFlushChanged: syncEdgeCut()
    onPositionChanged: syncEdgeCut()
    onBodyXChanged: if (activeFlush) syncEdgeCut()
    onBodyYChanged: if (activeFlush) syncEdgeCut()
    onCurWChanged: if (activeFlush) syncEdgeCut()
    onCurHChanged: if (activeFlush) syncEdgeCut()
    Component.onDestruction: PillState.setPanelCut(_cutKey, "", 0, 0)

    // Resting position of the body on screen (before floating slide offset).
    readonly property real baseX: {
        if (position === "left")
            return flush ? 0 : edgeMargin
        if (position === "right")
            return flush ? width - curW : width - curW - edgeMargin
        return Math.round((width - curW) / 2)
    }
    readonly property real baseY: {
        if (position === "top")
            return flush ? 0 : topClear
        if (position === "bottom")
            return flush ? height - curH : height - curH - bottomClear
        const refH = position === "center" && anchorH > 0 ? anchorH : curH
        return Math.round((height - refH) / 2)
    }

    // Subtle directional slide for floating edge panels; flush panels expand out of the edge instead.
    readonly property real slideDist: 18
    readonly property real slideX: flush ? 0
        : position === "left" ? -slideDist * (1 - p)
        : position === "right" ? slideDist * (1 - p) : 0
    readonly property real slideY: flush ? 0
        : position === "top" ? -slideDist * (1 - p)
        : position === "bottom" ? slideDist * (1 - p) : 0

    readonly property real bodyX: baseX + slideX
    readonly property real bodyY: baseY + slideY

    anchors.fill: parent

    // ── Flush notch-shoulder surface (notch bar style on top/bottom/left/right) ──
    Canvas {
        id: flushSurface

        readonly property string pos: frame.position
        readonly property real shoulder: Theme.r(10)
        readonly property real corner: Theme.r(UserSettings.cornerRadius)
        readonly property real edgeT: Theme.notchFrameT
        readonly property color bg: frame.fillColor
        readonly property color accentCol: Theme.accent
        readonly property color fgCol: Theme.fg
        readonly property bool glowOn: Theme.glow
        readonly property bool outlined: Theme.outlined
        readonly property bool glassEdge: Theme.glass && !outlined
        readonly property bool softEdge: Theme.softSkin && !outlined && !glowOn && !glassEdge
        readonly property color outlineCol: Theme.outlineColor
        readonly property real outlineW: Theme.outlineWidth
        readonly property color hairlineCol: glassEdge
            ? Qt.alpha("#ffffff", Theme.light ? 0.65 : 0.24)
            : softEdge ? Theme.surfaceBorder : Qt.alpha(fgCol, 0.14)
        readonly property bool casts: Theme.shadow
        readonly property int shadowPad: casts ? Theme.shadowRoom : 0

        visible: frame.flush && frame.pGrow > 0.01
        // Extra margin on non-attached edges for concave notch shoulders and unclipped GPU shadow blur.
        readonly property real padLeft: frame.position === "left" ? 0
            : (frame.isHorizontalEdge ? shoulder + shadowPad : shadowPad)
        readonly property real padRight: frame.position === "right" ? 0
            : (frame.isHorizontalEdge ? shoulder + shadowPad : shadowPad)
        readonly property real padTop: frame.position === "top" ? 0
            : (frame.isVerticalEdge ? shoulder + shadowPad : shadowPad)
        readonly property real padBottom: frame.position === "bottom" ? 0
            : (frame.isVerticalEdge ? shoulder + shadowPad : shadowPad)

        x: frame.bodyX - padLeft
        y: frame.bodyY - padTop
        width: frame.curW + padLeft + padRight
        height: frame.curH + padTop + padBottom

        // GPU shadow on the flush Canvas silhouette only (never includes panel children).
        layer.enabled: casts
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#000000"
            shadowOpacity: Theme.shadowOpacity
            shadowBlur: Theme.shadowBlur
            blurMax: 32
            shadowHorizontalOffset: frame.position === "left" ? Theme.shadowOffset
                : frame.position === "right" ? -Theme.shadowOffset : 0
            shadowVerticalOffset: frame.position === "top" ? Theme.shadowOffset
                : frame.position === "bottom" ? -Theme.shadowOffset : 0
        }

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPosChanged: requestPaint()
        onBgChanged: requestPaint()
        onAccentColChanged: requestPaint()
        onFgColChanged: requestPaint()
        onGlowOnChanged: requestPaint()
        onOutlinedChanged: requestPaint()
        onGlassEdgeChanged: requestPaint()
        onSoftEdgeChanged: requestPaint()
        onOutlineColChanged: requestPaint()
        onOutlineWChanged: requestPaint()
        onHairlineColChanged: requestPaint()
        onCornerChanged: requestPaint()
        onShoulderChanged: requestPaint()
        onEdgeTChanged: requestPaint()
        onShadowPadChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()

        // Draws one canonical top-attached notch silhouette rotated/mirrored to whichever
        // screen edge the panel is flush with.
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            if (width <= 0 || height <= 0)
                return

            const pos = frame.position
            const s = shoulder
            const sr = shadowPad
            // Canonical dimensions: `bw` runs along the attached edge, `bh` reaches inward.
            const bw = frame.isHorizontalEdge ? frame.curW : frame.curH
            const bh = frame.isHorizontalEdge ? frame.curH : frame.curW
            if (bw <= 0 || bh <= 0)
                return

            ctx.save()
            // Map canonical (0..bw along attached edge, 0..bh inward) into canvas coordinates,
            // offset past `shadowPad` on the non-attached sides so the GPU shadow never clips.
            if (pos === "top") {
                ctx.translate(s + sr, 0)
            } else if (pos === "bottom") {
                ctx.translate(s + sr, height)
                ctx.scale(1, -1)
            } else if (pos === "left") {
                ctx.translate(0, s + sr)
                ctx.rotate(Math.PI / 2)
                ctx.scale(1, -1)
            } else if (pos === "right") {
                ctx.translate(width, s + sr)
                ctx.rotate(Math.PI / 2)
            }

            const et = edgeT
            const drop = Math.max(0, bh - et)
            const r = Math.min(corner, bw / 2, drop / 2)
            const sh = Math.min(s, drop)

            const trace = () => {
                ctx.beginPath()
                ctx.moveTo(-sh, 0)
                ctx.lineTo(bw + sh, 0)
                if (et > 0)
                    ctx.lineTo(bw + sh, et)
                // Right concave shoulder flaring from ScreenBorder's inner edge.
                ctx.quadraticCurveTo(bw, et, bw, et + sh)
                ctx.lineTo(bw, bh - r)
                ctx.quadraticCurveTo(bw, bh, bw - r, bh)
                ctx.lineTo(r, bh)
                ctx.quadraticCurveTo(0, bh, 0, bh - r)
                ctx.lineTo(0, et + sh)
                // Left concave shoulder flaring back to ScreenBorder's inner edge.
                ctx.quadraticCurveTo(0, et, -sh, et)
                if (et > 0)
                    ctx.lineTo(-sh, 0)
                ctx.closePath()
            }

            const traceExposed = () => {
                ctx.beginPath()
                if (sh > 0) {
                    ctx.moveTo(bw + sh, et)
                    ctx.quadraticCurveTo(bw, et, bw, et + sh)
                } else {
                    ctx.moveTo(bw, et)
                }
                if (r > 0) {
                    ctx.lineTo(bw, bh - r)
                    ctx.quadraticCurveTo(bw, bh, bw - r, bh)
                    ctx.lineTo(r, bh)
                    ctx.quadraticCurveTo(0, bh, 0, bh - r)
                } else {
                    ctx.lineTo(bw, bh)
                    ctx.lineTo(0, bh)
                }
                if (sh > 0) {
                    ctx.lineTo(0, et + sh)
                    ctx.quadraticCurveTo(0, et, -sh, et)
                } else {
                    ctx.lineTo(0, et)
                }
            }

            trace()
            ctx.fillStyle = String(bg)
            ctx.fill()

            // Default skin: subtle accent glow along the inward edge.
            if (glowOn) {
                const gh = Math.min(bh / 2, 16)
                ctx.save()
                trace()
                ctx.clip()
                const g = ctx.createLinearGradient(0, bh, 0, bh - gh)
                g.addColorStop(0, String(Qt.alpha(accentCol, 0.25)))
                g.addColorStop(1, "#00000000")
                ctx.fillStyle = g
                ctx.fillRect(-sh, bh - gh, bw + 2 * sh, gh)
                ctx.restore()
            }

            // Hairline edge (Liquid glass, Soft skin, or Default glow hairline), omitting the flush screen edge.
            if (glowOn || softEdge || glassEdge) {
                ctx.save()
                traceExposed()
                ctx.lineWidth = 1
                ctx.strokeStyle = String(hairlineCol)
                ctx.stroke()
                ctx.restore()
            }

            // Outlined skin (16-bit / Border setting): inner border omitting the flush screen edge,
            // reaching y=0 cleanly so corners join ScreenBorder without a gap.
            if (outlined) {
                ctx.save()
                trace()
                ctx.clip()
                traceExposed()
                ctx.lineWidth = 2 * outlineW
                ctx.strokeStyle = String(outlineCol)
                ctx.stroke()
                ctx.restore()
            }

            ctx.restore()
        }
    }

    // ── Floating card surface (bar/pill styles or centered position) ──
    // Pure Rectangle silhouette (no Canvas children) so MultiEffect can render it offscreen
    // once at full size while x/y/scale/opacity animate as a single GPU quad.
    Rectangle {
        id: floatingSurface
        visible: !frame.flush && frame.p > 0.001 && !floatingShadow.active
        x: frame.bodyX
        y: frame.bodyY
        width: frame.curW
        height: frame.curH
        radius: Theme.r(UserSettings.cornerRadius)
        color: frame.fillColor
        opacity: floatingShadow.active ? 1 : frame.p
        scale: floatingShadow.active ? 1 : (frame.position === "center" ? 0.95 + 0.05 * frame.p : 1)
    }

    MultiEffect {
        id: floatingShadow
        readonly property bool active: Theme.shadow && !frame.flush && frame.p > 0.001
        visible: active
        source: active ? floatingSurface : null
        x: frame.bodyX
        y: frame.bodyY
        width: frame.curW
        height: frame.curH
        opacity: frame.p
        scale: frame.position === "center" ? 0.95 + 0.05 * frame.p : 1
        autoPaddingEnabled: true
        shadowEnabled: true
        shadowColor: "#000000"
        shadowOpacity: Theme.shadowOpacity
        shadowBlur: Theme.shadowBlur
        blurMax: 32
        shadowVerticalOffset: Theme.shadowOffset
    }

    // Sibling above floatingShadow so the GlowRing Canvas stays visible and paints crisp
    // hairlines/glass rims without being hidden by MultiEffect or softened by FBO sampling.
    GlowRing {
        anchors.fill: undefined
        visible: !frame.flush && frame.p > 0.001 && (glowOn || outlined || softEdge || glassEdge)
        x: frame.bodyX
        y: frame.bodyY
        width: frame.curW
        height: frame.curH
        opacity: frame.p
        scale: frame.position === "center" ? 0.95 + 0.05 * frame.p : 1
        topLeft: floatingSurface.radius
        topRight: floatingSurface.radius
        bottomLeft: floatingSurface.radius
        bottomRight: floatingSurface.radius
        strength: 0.24
        spread: 7
    }

    // ── Panel content host (clips smoothly during elastic flush expansion without re-wrapping children) ──
    Item {
        id: clipHost
        x: frame.bodyX
        y: frame.bodyY
        width: frame.curW
        height: frame.curH
        clip: frame.flush && frame.p < 0.99
        opacity: frame.flush ? Math.max(0, (frame.p - 0.25) / 0.75) : frame.p
        scale: !frame.flush && frame.position === "center" ? 0.95 + 0.05 * frame.p : 1

        // Absorbs clicks inside the panel so the parent window's click-outside catcher never fires.
        MouseArea {
            anchors.fill: parent
            z: -1
        }

        Item {
            id: body
            width: frame.contentW
            height: frame.contentH
            x: !frame.flush ? 0
                : frame.position === "left" ? 0
                : frame.position === "right" ? Math.round(clipHost.width - width)
                : Math.round((clipHost.width - width) / 2)
            y: !frame.flush ? 0
                : frame.position === "top" ? 0
                : frame.position === "bottom" ? Math.round(clipHost.height - height)
                : Math.round((clipHost.height - height) / 2)
        }
    }
}
