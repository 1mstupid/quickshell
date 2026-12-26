import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../common"

// Edge-docked vertical notch OSD for Volume and Brightness:
//   - In `notch` bar style (outside Focus Mode): attaches flush to the left screen border with
//     concave shoulders, seamlessly cutting ScreenBorder while visible.
//   - In `pill` / `bar` styles (or during Focus Mode): floats beside the left edge as a vertical
//     rounded capsule with matching surface alpha, GPU shadow, and skin rim.
//   - Inside: a macOS/iOS-style vertical rounded capsule track with crisp solid fill rising from
//     the bottom and a contrast-adaptive bottom glyph. Interactive on hover/drag/scroll without
//     stealing keyboard focus or blocking clicks outside the slim dock.
PanelWindow {
    id: root

    property var activeScreen: null
    screen: root.activeScreen ?? PillState.focusedScreen
    visible: false

    anchors {
        left: true
        top: true
        bottom: true
    }

    readonly property real dockW: 54
    readonly property real dockH: 168
    readonly property real floatGap: WidgetLayout.edgeFloatGap
    readonly property bool flush: UserSettings.barStyle === "notch" && !FocusMode.active
    readonly property real shoulder: Theme.r(18)
    readonly property real corner: Theme.r(22)
    readonly property real edgeT: Theme.notchFrameT
    readonly property color fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)
    readonly property int shadowPad: Theme.shadow ? Theme.shadowRoom : 0

    implicitWidth: Math.round(dockW + floatGap + shadowPad + 16)
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-osd"

    // Only capture pointer events strictly over the visible OSD capsule; everything else passes through.
    mask: Region {
        Region {
            x: root.visible && root.p > 0.05 ? Math.round(root.bodyX) : 0
            y: root.visible && root.p > 0.05 ? Math.round(root.bodyY) : 0
            width: root.visible && root.p > 0.05 ? Math.round(root.curW) : 0
            height: root.visible && root.p > 0.05 ? Math.round(root.curH) : 0
        }
    }

    // Active OSD kind: "volume" | "brightness"
    property string mode: "volume"
    property bool open: false
    property real t: 0
    readonly property real p: Math.max(0, Math.min(1, t))
    readonly property real pGrow: Math.max(0, t)

    readonly property real curW: flush ? Math.max(1, dockW * pGrow) : dockW
    readonly property real curH: flush ? Math.max(48, dockH * (0.45 + 0.55 * pGrow)) : dockH
    readonly property real slideX: flush ? 0 : -18 * (1 - p)
    readonly property real bodyX: (flush ? 0 : floatGap) + slideX
    readonly property real screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property real bodyY: Math.round((screenH - curH) / 2)
    readonly property real opticalOffsetX: flush ? Math.round(edgeT / 2) : 0

    // Live value & visual state for the active mode.
    readonly property bool isMuted: mode === "volume" && Volume.muted
    readonly property real valueFrac: mode === "brightness"
        ? Math.max(0, Math.min(1, Power.brightness / 100))
        : (Volume.muted ? 0 : Math.max(0, Math.min(1, Volume.volume / 100)))
    readonly property string glyph: {
        if (mode === "brightness")
            return Power.brightness < 34 ? "󰃞" : Power.brightness < 67 ? "󰃟" : "󰃠"
        if (Volume.muted || Volume.volume <= 0)
            return "󰝟"
        if (Volume.volume < 34)
            return "󰕿"
        if (Volume.volume < 67)
            return "󰖀"
        return "󰕾"
    }

    // Publish live ScreenBorder left-edge cut while extending in flush notch mode.
    readonly property string _cutKey: String(root)
    readonly property bool activeFlush: visible && flush && pGrow > 0.01

    function syncEdgeCut() {
        if (!activeFlush) {
            PillState.setPanelCut(_cutKey, "", 0, 0, "")
            return
        }
        PillState.setPanelCut(_cutKey, "left", bodyY - shoulder, curH + 2 * shoulder,
            root.screen ? root.screen.name : "")
    }
    onActiveFlushChanged: syncEdgeCut()
    onBodyYChanged: if (activeFlush) syncEdgeCut()
    onCurHChanged: if (activeFlush) syncEdgeCut()
    onShoulderChanged: if (activeFlush) syncEdgeCut()
    onScreenChanged: if (activeFlush) syncEdgeCut()
    Component.onDestruction: PillState.setPanelCut(_cutKey, "", 0, 0, "")

    function showMode(kind) {
        if (DrawerState.open || PillState.owner === "drawer" || PillState.locking)
            return
        const wasOpen = open
        mode = kind
        if (!visible)
            activeScreen = PillState.focusedScreen
        open = true
        visible = true
        hideTimer.restart()
        if (!wasOpen || root.t < 0.999) {
            morph.stop()
            morph.from = root.t
            morph.to = 1
            morph.start()
        }
    }

    function dismiss() {
        if (!open)
            return
        open = false
        hideTimer.stop()
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    Timer {
        id: hideTimer
        interval: 1350
        onTriggered: {
            if (!osdHover.hovered && !capMouse.dragging)
                root.dismiss()
            else
                hideTimer.restart()
        }
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? Math.min(220, PillState.morphMs) : PillState.closeMs
        easing.type: to > 0.5 ? (root.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.05 && !root.open) {
                root.visible = false
                root.activeScreen = null
            }
        }
    }

    // Trigger on live PipeWire volume/mute changes.
    Connections {
        target: Volume
        function onChangedForOsd() {
            root.showMode("volume")
        }
    }

    // Trigger on external/IPC brightness changes.
    Connections {
        target: Power
        function onBrightnessOsdRequested() {
            root.showMode("brightness")
        }
    }

    // Hide cleanly if Control Center drawer opens or screen locks.
    Connections {
        target: DrawerState
        function onOpenChanged() {
            if (DrawerState.open && root.visible)
                root.dismiss()
        }
    }
    Connections {
        target: PillState
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                root.dismiss()
        }
    }

    // qs ipc call osd volume | brightness | hide
    IpcHandler {
        target: "osd"
        function volume(): void { root.showMode("volume") }
        function brightness(): void { root.showMode("brightness") }
        function hide(): void { root.dismiss() }
    }

    // ── Flush concave-shoulder edge surface (`notch` bar style) ──
    Canvas {
        id: flushSurface

        readonly property real sh: root.shoulder
        readonly property real cr: root.corner
        readonly property real et: root.edgeT
        readonly property color bg: root.fillColor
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
        readonly property int sp: root.shadowPad

        visible: root.flush && root.pGrow > 0.01
        readonly property real padVert: sh + sp
        x: 0
        y: root.bodyY - padVert
        width: root.curW + sp
        height: root.curH + 2 * padVert

        layer.enabled: casts
        layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: "#000000"
            shadowOpacity: Theme.shadowOpacity
            shadowBlur: Theme.shadowBlur
            blurMax: 32
            shadowHorizontalOffset: Theme.shadowOffset
            shadowVerticalOffset: 0
        }

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onShChanged: requestPaint()
        onCrChanged: requestPaint()
        onEtChanged: requestPaint()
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
        onSpChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            if (width <= 0 || height <= 0)
                return

            const bw = root.curH
            const bh = root.curW
            if (bw <= 0 || bh <= 0)
                return

            ctx.save()
            // Map canonical (u along left screen edge, v inward) into canvas coordinates.
            ctx.translate(0, padVert)
            ctx.rotate(Math.PI / 2)
            ctx.scale(1, -1)

            const drop = Math.max(0, bh - et)
            const s = Math.min(sh, drop)
            const r = Math.min(cr, bw / 2, Math.max(0, drop - s))

            const trace = () => {
                ctx.beginPath()
                ctx.moveTo(-s, 0)
                ctx.lineTo(bw + s, 0)
                if (et > 0)
                    ctx.lineTo(bw + s, et)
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
                if (s > 0)
                    ctx.quadraticCurveTo(0, et, -s, et)
                if (et > 0)
                    ctx.lineTo(-s, 0)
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

    // ── Floating edge capsule (`pill` / `bar` styles or Focus Mode) ──
    Rectangle {
        id: floatingSurface
        visible: !root.flush && root.p > 0.001 && !floatingShadow.active
        x: root.bodyX
        y: root.bodyY
        width: root.curW
        height: root.curH
        radius: Theme.r(Math.min(UserSettings.cornerRadius, root.dockW / 2))
        color: root.fillColor
        opacity: floatingShadow.active ? 1 : root.p
    }

    MultiEffect {
        id: floatingShadow
        readonly property bool active: Theme.shadow && !root.flush && root.p > 0.001
        visible: active
        source: active ? floatingSurface : null
        x: root.bodyX
        y: root.bodyY
        width: root.curW
        height: root.curH
        opacity: root.p
        autoPaddingEnabled: true
        shadowEnabled: true
        shadowColor: "#000000"
        shadowOpacity: Theme.shadowOpacity
        shadowBlur: Theme.shadowBlur
        blurMax: 32
        shadowHorizontalOffset: Theme.shadowOffset
        shadowVerticalOffset: Math.round(Theme.shadowOffset * 0.4)
    }

    GlowRing {
        anchors.fill: undefined
        visible: !root.flush && root.p > 0.001 && (glowOn || outlined || softEdge || glassEdge)
        x: root.bodyX
        y: root.bodyY
        width: root.curW
        height: root.curH
        opacity: root.p
        topLeft: floatingSurface.radius
        topRight: floatingSurface.radius
        bottomLeft: floatingSurface.radius
        bottomRight: floatingSurface.radius
        strength: 0.24
        spread: 7
    }

    // ── Inner vertical rounded capsule slider (clipped cleanly during flush expansion) ──
    Item {
        id: clipHost
        x: root.bodyX
        y: root.bodyY
        width: root.curW
        height: root.curH
        clip: root.flush && root.p < 0.99
        opacity: root.flush ? Math.max(0, (root.p - 0.22) / 0.78) : root.p

        HoverHandler { id: osdHover }

        Item {
            id: body
            width: root.dockW
            height: root.dockH
            x: 0
            y: Math.round((clipHost.height - height) / 2)

            // Vertical slider capsule: dark grey recessed track + flat-top bright fill + bottom glyph.
            Item {
                id: capsule
                width: 38
                height: 150
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: root.opticalOffsetX

                readonly property real capRadius: Theme.r(14)

                // Rounded mask for the crisp bottom-up fill so its top stays razor-flat while
                // bottom (and top at 100%) corners hug the capsule radius seamlessly.
                Item {
                    id: capMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    Rectangle {
                        anchors.fill: parent
                        radius: capsule.capRadius
                        color: "white"
                    }
                }

                Item {
                    anchors.fill: parent
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        maskEnabled: true
                        maskSource: capMask
                        maskThresholdMin: 0.5
                        maskSpreadAtMin: 1.0
                    }

                    // Recessed dark track
                    Rectangle {
                        anchors.fill: parent
                        color: Theme.light ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.22)
                    }

                    // Solid bright bottom-up fill (flat top edge, identical to reference)
                    Rectangle {
                        id: fillBar
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: Math.round(parent.height * root.valueFrac)
                        color: Theme.fg

                        Behavior on height {
                            enabled: !capMouse.dragging
                            NumberAnimation { duration: 85; easing.type: Easing.OutCubic }
                        }
                    }
                }

                // Subtle hairline rim in outlined / light mode
                Rectangle {
                    anchors.fill: parent
                    radius: capsule.capRadius
                    color: "transparent"
                    border.width: Theme.outlined ? Theme.outlineWidth : (Theme.light ? Theme.bw(1) : 0)
                    border.color: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder
                }

                // Bottom speaker / sun icon with automatic contrast flip over the bright fill.
                Text {
                    id: osdGlyph
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 13
                    text: root.glyph
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(17)
                    readonly property bool covered: !root.isMuted
                        && fillBar.height >= (anchors.bottomMargin + implicitHeight * 0.5)
                    color: covered ? Theme.onColor(Theme.fg)
                        : (root.isMuted ? Theme.fgFaint : Theme.fgMuted)

                    Behavior on color { ColorAnimation { duration: 85 } }
                }

                // Interactive vertical scrub, wheel step, and tap-bottom-icon to mute.
                MouseArea {
                    id: capMouse
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor

                    property bool dragging: false
                    property bool iconTapCandidate: false
                    property real pressY: 0

                    function applyFrac(f) {
                        const clamped = Math.max(0, Math.min(1, f))
                        hideTimer.restart()
                        if (root.mode === "brightness") {
                            Power.setBrightness(clamped * 100)
                        } else if (Volume.audio) {
                            Volume.audio.volume = clamped
                            if (Volume.audio.muted && clamped > 0)
                                Volume.audio.muted = false
                        }
                    }

                    function fracAtY(my) {
                        return Math.max(0, Math.min(1, 1 - (my / height)))
                    }

                    onPressed: mouse => {
                        pressY = mouse.y
                        if (root.mode === "volume" && mouse.y >= height - 38) {
                            iconTapCandidate = true
                            dragging = false
                            hideTimer.restart()
                            return
                        }
                        iconTapCandidate = false
                        dragging = true
                        Sounds.play("slide")
                        applyFrac(fracAtY(mouse.y))
                    }

                    onPositionChanged: mouse => {
                        if (!pressed)
                            return
                        if (iconTapCandidate) {
                            if (Math.abs(mouse.y - pressY) <= 4)
                                return
                            iconTapCandidate = false
                            dragging = true
                            Sounds.play("slide")
                        }
                        if (dragging)
                            applyFrac(fracAtY(mouse.y))
                    }

                    onReleased: {
                        if (iconTapCandidate) {
                            iconTapCandidate = false
                            if (Volume.audio) {
                                Sounds.play("toggle")
                                Volume.audio.muted = !Volume.audio.muted
                            }
                            hideTimer.restart()
                            return
                        }
                        dragging = false
                        hideTimer.restart()
                    }

                    onCanceled: {
                        iconTapCandidate = false
                        dragging = false
                        hideTimer.restart()
                    }

                    onWheel: wheel => {
                        const step = wheel.angleDelta.y > 0 ? 0.05 : -0.05
                        Sounds.play("slide")
                        applyFrac(root.valueFrac + step)
                    }
                }
            }
        }
    }
}
