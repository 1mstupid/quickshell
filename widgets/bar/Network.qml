import QtQuick
import Quickshell.Io
import "../../services"

Item {
    id: root

    property string state: "disconnected" // "wifi", "ethernet", "disconnected"
    property int strength: 0

    implicitWidth: state === "ethernet" ? 14 : 15
    implicitHeight: 12

    onStateChanged: wifiCanvas.requestPaint()
    onStrengthChanged: wifiCanvas.requestPaint()

    // every line of one read: "wifi:connected" per device, then "yes:72" for the active
    // Wi-Fi network's signal. The state is set once the read is in, so a poll does not blink it.
    property var lines: []

    function apply() {
        const wired = lines.some(l => l.startsWith("ethernet:connected"))
        const wifi = lines.some(l => l.startsWith("wifi:connected"))
        const sig = lines.find(l => l.startsWith("yes:"))
        strength = wifi ? (parseInt(sig ? sig.slice(4) : "0") || 0) : 0
        state = wired ? "ethernet" : wifi ? "wifi" : "disconnected"
    }

    Process {
        id: netProc
        command: ["sh", "-c", "nmcli -t -f TYPE,STATE dev 2>/dev/null; nmcli -t -f ACTIVE,SIGNAL dev wifi list --rescan no 2>/dev/null | grep '^yes:'"]
        stdout: SplitParser {
            onRead: line => root.lines.push(line.trim())
        }
        onRunningChanged: {
            if (running)
                root.lines = []
            else
                root.apply()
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
                radius: width / 2
                color: Theme.accent
            }
        }
    }
}
