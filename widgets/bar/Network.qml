import QtQuick
import Quickshell.Io
import "../../services"

Item {
    id: root

    property string state: "disconnected" // "wifi", "ethernet", "disconnected"
    property int strength: 0
    // Circular signal-strength ring mode (used when Network floats as its own side island).
    property bool ringMode: false
    property int ringSize: 26
    // the script's lines, collected until it finishes
    property var lines: []

    readonly property real signalFrac: state === "ethernet" ? 1
        : state === "wifi" ? Math.max(0.08, Math.min(1, strength / 100)) : 0
    property real animFrac: signalFrac
    Behavior on animFrac { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

    implicitWidth: ringMode ? ringSize : (state === "ethernet" ? 14 : 15)
    implicitHeight: ringMode ? ringSize : 12

    onStateChanged: { wifiCanvas.requestPaint(); ringCanvas.requestPaint() }
    onStrengthChanged: { wifiCanvas.requestPaint(); ringCanvas.requestPaint() }
    onAnimFracChanged: ringCanvas.requestPaint()
    onRingModeChanged: { wifiCanvas.requestPaint(); ringCanvas.requestPaint() }

    // "ethernet" or "wifi" for each link that is up, then the active network's signal (0-100)
    Process {
        id: netProc
        command: ["sh", "-c", "nmcli -t -f TYPE,STATE dev 2>/dev/null | sed -n 's/^\\(ethernet\\|wifi\\):connected.*/\\1/p'; nmcli -t -f IN-USE,SIGNAL dev wifi list --rescan no 2>/dev/null | sed -n 's/^\\*://p'"]
        stdout: SplitParser {
            onRead: data => root.lines.push(data.trim())
        }
        onRunningChanged: {
            if (running) {
                root.lines = []
                return
            }
            // wired wins over Wi-Fi when both are up, since that is the link traffic usually takes
            const wired = root.lines.includes("ethernet")
            const wifi = root.lines.includes("wifi")
            const signal = root.lines.find(l => /^\d+$/.test(l))
            root.state = wired ? "ethernet" : wifi ? "wifi" : "disconnected"
            root.strength = wifi && signal !== undefined ? parseInt(signal) : 0
        }
    }

    Timer {
        interval: 5000
        running: root.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: netProc.running = true
    }

    // Subtle translucent circular backing in ring mode so the white/fg signal arc pops on any wallpaper.
    Rectangle {
        visible: root.ringMode
        anchors.fill: parent
        radius: Theme.full(width)
        color: Qt.alpha(Theme.notchBg, Theme.light ? 0.52 : 0.42)
    }

    // Open-bottom 280-degree signal-strength arc wrapping the icon in ring mode.
    Canvas {
        id: ringCanvas
        visible: root.ringMode
        anchors.fill: parent

        readonly property color fgCol: Theme.fg
        readonly property bool squareCap: Theme.r(1) === 0
        onFgColChanged: requestPaint()
        onSquareCapChanged: requestPaint()
        onWidthChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            if (!visible || width <= 0 || height <= 0)
                return

            const cx = width / 2
            const cy = height / 2
            const lw = 2.2
            const r = Math.min(cx, cy) - lw / 2 - 0.5
            const start = Math.PI * 0.72
            const span = Math.PI * 1.56

            ctx.lineWidth = lw
            ctx.lineCap = squareCap ? "butt" : "round"

            // Background track arc
            ctx.beginPath()
            ctx.arc(cx, cy, r, start, start + span)
            ctx.strokeStyle = String(Qt.alpha(fgCol, 0.24))
            ctx.stroke()

            // Active signal strength arc
            if (root.animFrac > 0.01) {
                ctx.beginPath()
                ctx.arc(cx, cy, r, start, start + span * root.animFrac)
                ctx.strokeStyle = String(root.state === "disconnected" ? Qt.alpha(fgCol, 0.3) : fgCol)
                ctx.stroke()
            }
        }
    }

    // Wi-Fi fan: bottom dot + 3 rounded-cap arcs
    Canvas {
        id: wifiCanvas
        anchors.centerIn: parent
        width: root.ringMode ? Math.round(root.ringSize * 0.48) : root.width
        height: root.ringMode ? Math.round(root.ringSize * 0.38) : root.height
        visible: root.state !== "ethernet"

        readonly property color activeColor: Theme.fg
        readonly property color dimColor: Qt.alpha(Theme.fg, 0.22)
        onActiveColorChanged: requestPaint()
        onWidthChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.lineCap = "round"
            const s = width / 15
            ctx.lineWidth = Math.max(1.2, 1.65 * s)

            const cx = width / 2
            const cy = height - 1.8 * s
            const startAngle = -Math.PI * 0.76
            const endAngle = -Math.PI * 0.24

            // Bottom center dot (level 1: > 0%)
            ctx.fillStyle = String(root.state === "wifi" && root.strength > 0 ? activeColor : dimColor)
            ctx.beginPath()
            ctx.arc(cx, cy, 1.35 * s, 0, Math.PI * 2)
            ctx.fill()

            // 3 concentric rounded arcs (levels 2, 3, 4)
            const radii = [4.0 * s, 6.7 * s, 9.4 * s]
            const thresholds = [25, 50, 75]

            for (let i = 0; i < 3; i++) {
                const on = root.state === "wifi" && root.strength >= thresholds[i]
                ctx.strokeStyle = String(on ? activeColor : dimColor)
                ctx.beginPath()
                ctx.arc(cx, cy, radii[i], startAngle, endAngle)
                ctx.stroke()
            }
        }
    }

    // Ethernet: 4 pill-capped ascending bars
    Row {
        anchors.centerIn: root.ringMode ? parent : undefined
        anchors.bottom: root.ringMode ? undefined : parent.bottom
        anchors.bottomMargin: root.ringMode ? 0 : 0.5
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: root.ringMode ? 1.2 : 1.5
        visible: root.state === "ethernet"

        Repeater {
            model: 4
            Rectangle {
                required property int index
                anchors.bottom: parent.bottom
                width: root.ringMode ? 1.8 : 2.3
                height: (root.ringMode ? 2.0 + index * 2.1 : 2.5 + index * 2.7)
                radius: Theme.full(width)
                color: Theme.fg
            }
        }
    }
}
