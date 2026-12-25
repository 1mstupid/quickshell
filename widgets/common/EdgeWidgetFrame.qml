import QtQuick
import QtQuick.Effects
import "../../services"

// Reusable surface & geometry host for edge-docked widgets (left or right screen edge):
//   - In `notch` bar style: attaches flush to the screen border with smooth concave shoulders,
//     seamlessly joining ScreenBorder (cutting it when on Top/Reserved layer, or tucking cleanly
//     against its inner boundary when on the Desktop layer so ScreenBorder stays unbroken over windows).
//   - In `pill` and `bar` bar styles: floats beside the edge as a rounded vertical capsule with
//     matching surface alpha, drop shadow, and skin rim (Glow / Soft / Liquid Glass / Outlined).
Item {
    id: frame

    // Which vertical screen edge this widget hugs: "left" | "right".
    property string edge: "right"
    // Dimensions of the slim dock body.
    property real dockW: 62
    property real dockH: 180
    // True screen-space top Y (for ScreenBorder cuts) and window-local top Y (for painting).
    property real screenDockY: 0
    property real localDockY: 0
    // Set to the host PanelWindow's visible state so hidden widgets release ScreenBorder cuts.
    property bool active: true
    // True when hosted on WlrLayer.Top (On top / Reserved space); false on Desktop (WlrLayer.Bottom).
    property bool cutScreenBorder: false
    // Screen name of the host window so ScreenBorder cuts target only this monitor.
    property string screenName: ""
    // Distance from the screen edge when floating in `pill` / `bar` styles.
    property real floatGap: WidgetLayout.edgeFloatGap

    default property alias content: body.data

    readonly property bool flush: UserSettings.barStyle === "notch"
    readonly property real shoulder: Theme.r(16)
    readonly property real corner: Theme.r(Math.min(24, dockW * 0.45))
    readonly property real edgeT: Theme.notchFrameT
    readonly property color fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)
    readonly property real dockX: edge === "left"
        ? (flush ? 0 : floatGap)
        : Math.round(width - dockW - (flush ? 0 : floatGap))
    // X coordinate of the inward-facing side of the dock (where callouts anchor).
    readonly property real inwardX: edge === "left" ? dockX + dockW : dockX
    // Width to reserve as exclusiveZone when in "reserved" layer mode.
    readonly property real reserveWidth: flush ? dockW : dockW + floatGap
    // Subtle optical shift in flush mode so centered glyphs sit balanced away from the 2px screen frame.
    readonly property real opticalOffsetX: flush ? (edge === "right" ? -Math.round(edgeT / 2) : Math.round(edgeT / 2)) : 0

    readonly property string _cutKey: String(frame)
    readonly property bool publishesCut: active && flush && cutScreenBorder && dockH > 0

    function syncEdgeCut() {
        if (!publishesCut) {
            PillState.setPanelCut(_cutKey, "", 0, 0, "")
            return
        }
        PillState.setPanelCut(_cutKey, edge, screenDockY - shoulder, dockH + 2 * shoulder, screenName)
    }

    onPublishesCutChanged: syncEdgeCut()
    onEdgeChanged: if (publishesCut) syncEdgeCut()
    onScreenDockYChanged: if (publishesCut) syncEdgeCut()
    onDockHChanged: if (publishesCut) syncEdgeCut()
    onShoulderChanged: if (publishesCut) syncEdgeCut()
    onScreenNameChanged: if (publishesCut) syncEdgeCut()
    Component.onCompleted: syncEdgeCut()
    Component.onDestruction: PillState.setPanelCut(_cutKey, "", 0, 0, "")

    anchors.fill: parent

    // ── Flush concave-shoulder edge surface (`notch` bar style) ──
    Canvas {
        id: flushSurface

        readonly property string side: frame.edge
        readonly property real sh: frame.shoulder
        readonly property real cr: frame.corner
        readonly property real et: frame.edgeT
        readonly property bool cuts: frame.cutScreenBorder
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

        visible: frame.flush && frame.active && frame.dockW > 0 && frame.dockH > 0

        readonly property real padLeft: side === "left" ? 0 : shadowPad
        readonly property real padRight: side === "right" ? 0 : shadowPad
        readonly property real padVert: sh + shadowPad

        x: frame.dockX - padLeft
        y: frame.localDockY - padVert
        width: frame.dockW + padLeft + padRight
        height: frame.dockH + 2 * padVert

        layer.enabled: casts
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#000000"
            shadowOpacity: Theme.shadowOpacity
            shadowBlur: Theme.shadowBlur
            blurMax: 32
            shadowHorizontalOffset: flushSurface.side === "left" ? Theme.shadowOffset : -Theme.shadowOffset
            shadowVerticalOffset: 0
        }

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onSideChanged: requestPaint()
        onShChanged: requestPaint()
        onCrChanged: requestPaint()
        onEtChanged: requestPaint()
        onCutsChanged: requestPaint()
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
        onShadowPadChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            if (width <= 0 || height <= 0)
                return

            const bw = frame.dockH
            const bh = frame.dockW
            if (bw <= 0 || bh <= 0)
                return

            ctx.save()
            // Canonical frame: u in [0..bw] runs top->bottom along the edge;
            // v in [0..bh] runs inward from the screen border.
            if (side === "left") {
                ctx.translate(0, padVert)
                ctx.rotate(Math.PI / 2)
                ctx.scale(1, -1)
            } else {
                ctx.translate(width, padVert)
                ctx.rotate(Math.PI / 2)
            }

            const drop = Math.max(0, bh - et)
            const s = Math.min(sh, drop)
            const r = Math.min(cr, bw / 2, Math.max(0, drop - s))
            // When sitting on the Desktop layer behind a translucent ScreenBorder (without cutting it),
            // begin the fill at `et` so the border strip never double-blends.
            const startV = (!cuts && bg.a < 0.999) ? et : 0

            const trace = () => {
                ctx.beginPath()
                ctx.moveTo(-s, startV)
                ctx.lineTo(bw + s, startV)
                if (et > startV)
                    ctx.lineTo(bw + s, et)
                // Bottom concave shoulder flaring out of ScreenBorder's inner edge.
                if (s > 0)
                    ctx.quadraticCurveTo(bw, et, bw, et + s)
                else
                    ctx.lineTo(bw, et)
                ctx.lineTo(bw, bh - r)
                if (r > 0)
                    ctx.quadraticCurveTo(bw, bh, bw - r, bh)
                ctx.lineTo(r, bh)
                if (r > 0)
                    ctx.quadraticCurveTo(0, bh, 0, bh - r)
                ctx.lineTo(0, et + s)
                // Top concave shoulder flaring back into ScreenBorder's inner edge.
                if (s > 0)
                    ctx.quadraticCurveTo(0, et, -s, et)
                if (et > startV)
                    ctx.lineTo(-s, startV)
                ctx.closePath()
            }

            const traceExposed = () => {
                ctx.beginPath()
                if (s > 0) {
                    ctx.moveTo(bw + s, et)
                    ctx.quadraticCurveTo(bw, et, bw, et + s)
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
                if (s > 0) {
                    ctx.lineTo(0, et + s)
                    ctx.quadraticCurveTo(0, et, -s, et)
                } else {
                    ctx.lineTo(0, et)
                }
            }

            trace()
            ctx.fillStyle = String(bg)
            ctx.fill()

            if (glowOn) {
                const gh = Math.min(bh / 2, 14)
                ctx.save()
                trace()
                ctx.clip()
                const g = ctx.createLinearGradient(0, bh, 0, bh - gh)
                g.addColorStop(0, String(Qt.alpha(accentCol, 0.24)))
                g.addColorStop(1, "#00000000")
                ctx.fillStyle = g
                ctx.fillRect(-s, bh - gh, bw + 2 * s, gh)
                ctx.restore()
            }

            if (glowOn || softEdge || glassEdge) {
                ctx.save()
                traceExposed()
                ctx.lineWidth = 1
                ctx.strokeStyle = String(hairlineCol)
                ctx.stroke()
                ctx.restore()
            }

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

    // ── Floating edge capsule (`pill` and `bar` bar styles) ──
    Rectangle {
        id: floatingSurface
        visible: !frame.flush && frame.active && !floatingShadow.active
        x: frame.dockX
        y: frame.localDockY
        width: frame.dockW
        height: frame.dockH
        radius: Theme.r(Math.min(UserSettings.cornerRadius, frame.dockW / 2))
        color: frame.fillColor
    }

    MultiEffect {
        id: floatingShadow
        readonly property bool active: Theme.shadow && !frame.flush && frame.active
        visible: active
        source: active ? floatingSurface : null
        x: frame.dockX
        y: frame.localDockY
        width: frame.dockW
        height: frame.dockH
        autoPaddingEnabled: true
        shadowEnabled: true
        shadowColor: "#000000"
        shadowOpacity: Theme.shadowOpacity
        shadowBlur: Theme.shadowBlur
        blurMax: 32
        shadowHorizontalOffset: frame.edge === "left" ? Theme.shadowOffset : -Theme.shadowOffset
        shadowVerticalOffset: Math.round(Theme.shadowOffset * 0.5)
    }

    GlowRing {
        anchors.fill: undefined
        visible: !frame.flush && frame.active && (glowOn || outlined || softEdge || glassEdge)
        x: frame.dockX
        y: frame.localDockY
        width: frame.dockW
        height: frame.dockH
        topLeft: floatingSurface.radius
        topRight: floatingSurface.radius
        bottomLeft: floatingSurface.radius
        bottomRight: floatingSurface.radius
        strength: 0.24
        spread: 7
    }

    // ── Widget content host ──
    Item {
        id: body
        x: frame.dockX
        y: frame.localDockY
        width: frame.dockW
        height: frame.dockH
    }
}
