import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"

// A thin border around one screen in the notch's colour, with rounded inner corners, so
// the notch reads as part of the screen's edge. Only with the notch style, islands included:
// a pill floats clear of the edge and the filled bar has an edge of its own. Hidden while
// the overview is open. Clicks pass through.
PanelWindow {
    id: root

    property var modelData
    screen: modelData

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-border"
    visible: Theme.barStateReady && UserSettings.barStyle === "notch" && !Overview.open
    // an empty region: every click goes through
    mask: Region {}

    readonly property int thickness: 2
    // the inner corners' radius (squared by a skin with radiusScale 0, e.g. 16-bit)
    readonly property real corner: Theme.r(12)

    // A rectangle's border, larger than the screen by the corner radius, so that only
    // its straight inner part and its inner corners are on screen
    Rectangle {
        anchors.fill: parent
        anchors.margins: -root.corner
        color: "transparent"
        radius: root.corner > 0 ? 2 * root.corner + root.thickness : 0
        border.width: root.corner + root.thickness
        // as translucent as the notch under the Liquid glass setting
        border.color: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 1)
    }

    // outline along the desktop border when outlined skins or the Border setting are on;
    // clears the edge above notch islands and panels so their tops stay open
    Canvas {
        id: outlineCanvas
        anchors.fill: parent
        visible: Theme.outlined

        readonly property real inset: root.corner > 0 ? root.thickness : 0
        readonly property real r: root.corner
        readonly property real bw: Theme.outlineWidth
        readonly property color col: Theme.outlineColor
        readonly property bool atBottom: UserSettings.atBottom
        readonly property var cuts: root.modelData ? (PillState.barCuts[root.modelData.name] ?? []) : []

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onInsetChanged: requestPaint()
        onRChanged: requestPaint()
        onBwChanged: requestPaint()
        onColChanged: requestPaint()
        onAtBottomChanged: requestPaint()
        onCutsChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            const w = width, h = height
            ctx.reset()
            if (w <= 0 || h <= 0)
                return

            const x = inset
            const y = inset
            const rw = w - 2 * inset
            const rh = h - 2 * inset

            ctx.save()
            const trace = () => {
                ctx.beginPath()
                if (r > 0) {
                    const rr = Math.min(r, rw / 2, rh / 2)
                    ctx.moveTo(x + rr, y)
                    ctx.lineTo(x + rw - rr, y)
                    ctx.quadraticCurveTo(x + rw, y, x + rw, y + rr)
                    ctx.lineTo(x + rw, y + rh - rr)
                    ctx.quadraticCurveTo(x + rw, y + rh, x + rw - rr, y + rh)
                    ctx.lineTo(x + rr, y + rh)
                    ctx.quadraticCurveTo(x, y + rh, x, y + rh - rr)
                    ctx.lineTo(x, y + rr)
                    ctx.quadraticCurveTo(x, y, x + rr, y)
                } else {
                    ctx.rect(x, y, rw, rh)
                }
                ctx.closePath()
            }
            // inner half of a doubled stroke, matching Notch and GlowRing
            trace()
            ctx.clip()
            ctx.lineWidth = 2 * bw
            ctx.strokeStyle = String(col)
            trace()
            ctx.stroke()
            ctx.restore()

            // open the screen-edge border above notch islands and panels, keeping each side corner
            const edgeY = atBottom ? h - inset - bw : inset
            for (const [cx, cw] of cuts) {
                const gx = cx + bw
                const gw = cw - 2 * bw
                if (gw > 0)
                    ctx.clearRect(gx, edgeY, gw, bw)
            }
        }
    }
}
