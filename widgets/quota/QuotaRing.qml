import QtQuick
import "../../services"

// Single circular AI usage ring slot inside the vertical edge dock:
// circular track + semantic % Used arc (green -> yellow -> orange -> red),
// vector provider glyph inside, and tabular percentage figure underneath.
Item {
    id: root

    property string iconKind: "spark"
    property real usedFraction: 0
    property int usedPct: 0
    property bool active: false
    property bool pulsing: false
    property bool errorState: false
    property string labelText: usedPct + "%"
    property string accessibleLabel: ""

    signal ringHovered(bool entered)
    signal activated()

    // Semantic % Used colour ramp matching the edge-dock reference across dark & light modes.
    readonly property color semanticColor: {
        if (errorState)
            return Theme.alert
        if (pulsing)
            return Qt.alpha(Theme.fg, 0.35)
        if (usedPct < 40)
            return Theme.light ? "#16a34a" : "#22c55e"
        if (usedPct < 65)
            return Theme.light ? "#ca8a04" : "#facc15"
        if (usedPct < 85)
            return Theme.light ? "#ea580c" : "#f97316"
        return Theme.alert
    }

    // Animated ring sweep & tint (non-readonly so Behaviors attach cleanly).
    property real animFraction: Math.max(0, Math.min(1, usedFraction))
    property color animColor: semanticColor

    Behavior on animFraction { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    Behavior on animColor { ColorAnimation { duration: 200 } }

    implicitWidth: 50
    implicitHeight: 54
    width: implicitWidth
    height: implicitHeight

    // Subtle circular backing highlight while hovered or keyboard-selected.
    Rectangle {
        id: ringBackdrop
        anchors.horizontalCenter: parent.horizontalCenter
        y: 0
        width: 38
        height: 38
        radius: Theme.full(height)
        color: root.active ? Qt.alpha(Theme.fg, Theme.light ? 0.08 : 0.10) : "transparent"
        scale: root.active ? 1.05 : 1.0

        Behavior on color { ColorAnimation { duration: 120 } }
        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        Canvas {
            id: ringCanvas
            anchors.fill: parent

            readonly property real frac: root.animFraction
            readonly property color arcCol: root.animColor
            readonly property color trackCol: Qt.alpha(Theme.fg, Theme.light ? 0.14 : 0.16)
            readonly property bool hi: root.active
            readonly property bool squareCap: Theme.r(1) === 0

            onFracChanged: requestPaint()
            onArcColChanged: requestPaint()
            onTrackColChanged: requestPaint()
            onHiChanged: requestPaint()
            onSquareCapChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)
                if (width <= 0 || height <= 0)
                    return

                const cx = width / 2
                const cy = height / 2
                const strokeW = hi ? 3.5 : 3.1
                const r = Math.min(cx, cy) - strokeW / 2 - 1

                // Background capacity track.
                ctx.beginPath()
                ctx.arc(cx, cy, r, 0, Math.PI * 2)
                ctx.lineWidth = 3.0
                ctx.strokeStyle = String(trackCol)
                ctx.stroke()

                // Foreground used arc sweeping clockwise from 12 o'clock.
                if (frac > 0.004) {
                    const start = -Math.PI / 2
                    const sweep = Math.max(0.035, Math.min(1, frac)) * Math.PI * 2
                    ctx.beginPath()
                    ctx.arc(cx, cy, r, start, start + sweep)
                    ctx.lineWidth = strokeW
                    ctx.lineCap = squareCap ? "butt" : "round"
                    ctx.strokeStyle = String(arcCol)
                    ctx.stroke()
                }
            }
        }

        // Vector provider glyph (or alert mark on error).
        QuotaIcon {
            id: icon
            visible: !root.errorState
            anchors.centerIn: parent
            implicitWidth: 16
            implicitHeight: 16
            kind: root.iconKind
            tint: root.active ? Theme.fg : Qt.alpha(Theme.fg, 0.92)

            SequentialAnimation on opacity {
                running: root.pulsing && root.visible
                loops: Animation.Infinite
                NumberAnimation { to: 0.35; duration: 480; easing.type: Easing.InOutQuad }
                NumberAnimation { to: 1.0; duration: 480; easing.type: Easing.InOutQuad }
                onRunningChanged: if (!running) icon.opacity = 1
            }
        }

        Text {
            visible: root.errorState
            anchors.centerIn: parent
            text: "!"
            color: Theme.alert
            font.family: Theme.fontFamilyNum
            font.pixelSize: Theme.fs(13)
            font.bold: true
        }
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: 41
        text: root.labelText
        color: root.errorState ? Theme.alert : root.active ? Theme.fg : Theme.fgMuted
        font.family: Theme.fontFamilyNum
        font.pixelSize: Theme.fs(11)
        font.weight: root.active ? Font.DemiBold : Font.Medium
        font.features: ({ "tnum": 1 })

        Behavior on color { ColorAnimation { duration: 120 } }
    }

    MouseArea {
        anchors.fill: parent
        anchors.leftMargin: -6
        anchors.rightMargin: -6
        anchors.topMargin: -4
        anchors.bottomMargin: -4
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: root.ringHovered(true)
        onExited: root.ringHovered(false)
        onClicked: root.activated()
        Accessible.role: Accessible.Button
        Accessible.name: root.accessibleLabel
    }
}
