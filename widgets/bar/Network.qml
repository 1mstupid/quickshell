import QtQuick
import Quickshell.Io
import "../../services"

Item {
    id: root

    property string state: "disconnected" // "wifi", "ethernet", "disconnected"
    property int strength: 0
    // the script's lines, collected until it finishes
    property var lines: []

    implicitWidth: state === "ethernet" ? 14 : 15
    implicitHeight: 12

    onStateChanged: wifiCanvas.requestPaint()
    onStrengthChanged: wifiCanvas.requestPaint()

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

    // Wi-Fi fan: bottom dot + 3 rounded-cap arcs (matches right icon in reference)
    Canvas {
        id: wifiCanvas
        anchors.fill: parent
        visible: root.state !== "ethernet"

        readonly property color activeColor: Theme.fg
        readonly property color dimColor: Qt.alpha(Theme.fg, 0.22)
        onActiveColorChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.lineCap = "round"
            ctx.lineWidth = 1.65

            const cx = width / 2
            const cy = height - 1.8
            const startAngle = -Math.PI * 0.76
            const endAngle = -Math.PI * 0.24

            // Bottom center dot (level 1: > 0%)
            ctx.fillStyle = String(root.state === "wifi" && root.strength > 0 ? activeColor : dimColor)
            ctx.beginPath()
            ctx.arc(cx, cy, 1.35, 0, Math.PI * 2)
            ctx.fill()

            // 3 concentric rounded arcs (levels 2, 3, 4)
            const radii = [4.0, 6.7, 9.4]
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

    // Ethernet: 4 pill-capped ascending bars (matches left icon in reference)
    Row {
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 0.5
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 1.5
        visible: root.state === "ethernet"

        Repeater {
            model: 4
            Rectangle {
                required property int index
                anchors.bottom: parent.bottom
                width: 2.3
                height: 2.5 + index * 2.7 // starts as a dot, grows into tall pills
                radius: Theme.full(width)
                color: Theme.fg
            }
        }
    }
}
