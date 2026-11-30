import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../focus_notch"
import "../../services/menu/SystemMath.js" as SystemMath

// How busy the machine is, on the wallpaper: a ring each for the processor, the memory
// and the processor's temperature. The kernel's files announce no changes, so they are
// read every two seconds, and only while the widget shows. Off until switched on in the
// layout edit mode, or with `qs ipc call metrics toggle`. Nothing on it is clickable.
// Hidden while the overview is open.
PanelWindow {
    id: root

    screen: PillState.originScreen
    anchors {
        left: WidgetLayout.hasLeft("metrics")
        right: WidgetLayout.hasRight("metrics")
        top: WidgetLayout.hasTop("metrics")
        bottom: WidgetLayout.hasBottom("metrics")
    }
    margins {
        left: WidgetLayout.insetX("metrics")
        right: WidgetLayout.insetX("metrics")
        top: WidgetLayout.insetY("metrics")
        bottom: WidgetLayout.insetY("metrics")
    }
    implicitWidth: 240
    implicitHeight: card.height

    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.layer: WlrLayer.Background
    WlrLayershell.namespace: "quickshell-metrics"
    // an empty region: clicks go through to the wallpaper
    mask: Region {}

    Component.onCompleted: WidgetLayout.register("metrics", root)

    visible: WidgetLayout.shown("metrics") && !Overview.open

    // each null until it has been read; the processor takes two readings
    property var cpu: null
    property var memory: null
    property var temperature: null
    // the processor's counters at the last reading
    property var ticks: null
    // looked for once, as the sensors' numbers can differ from one boot to the next
    property string temperaturePath: ""

    function read() {
        statFile.reload()
        memoryFile.reload()
        temperatureFile.reload()
    }

    function percent(share) { return share === null ? "–" : Math.round(share * 100) + "%" }

    Timer {
        interval: 2000
        repeat: true
        running: root.visible
        onTriggered: root.read()
        // after time hidden, start again from a new reading
        onRunningChanged: {
            if (running) {
                root.ticks = null
                root.read()
            }
        }
    }

    FileView {
        id: statFile
        path: "/proc/stat"
        onLoaded: {
            const now = SystemMath.cpuTicks(text())
            root.cpu = SystemMath.cpuShare(root.ticks, now) ?? root.cpu
            root.ticks = now
        }
    }

    FileView {
        id: memoryFile
        path: "/proc/meminfo"
        onLoaded: root.memory = SystemMath.memShare(text())
    }

    FileView {
        id: temperatureFile
        path: root.temperaturePath
        onLoaded: root.temperature = SystemMath.degrees(text())
    }

    // the processor's own sensor: Intel's driver or one of AMD's
    Process {
        running: true
        command: ["sh", "-c", "for d in /sys/class/hwmon/hwmon*; do "
            + "case $(cat \"$d/name\") in coretemp|k10temp|zenpower) "
            + "echo \"$d/temp1_input\"; break;; esac; done"]
        stdout: StdioCollector {
            onStreamFinished: root.temperaturePath = text.trim()
        }
    }

    IpcHandler {
        target: "metrics"
        function toggle(): void { WidgetLayout.toggle("metrics") }
    }

    // a ring with an icon in it, and its figure underneath
    component Gauge: Column {
        id: gauge

        property alias glyph: ring.label
        property alias fraction: ring.fraction
        property string caption

        spacing: 8

        Ring {
            id: ring
            anchors.horizontalCenter: parent.horizontalCenter
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: gauge.caption
            color: Qt.alpha(Theme.fg, 0.8)
            font.family: Theme.fontFamilyNum
            font.pixelSize: 11
        }
    }

    Rectangle {
        id: card

        readonly property int pad: 14

        width: root.width
        height: col.implicitHeight + 2 * pad
        radius: Theme.cardRadius
        // translucent under the Liquid glass setting, so a compositor blur shows through the card
        color: Qt.alpha(Theme.bg, UserSettings.liquidGlass ? 0.72 : 0.92)

        Column {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: card.pad
            spacing: 12

            Row {
                spacing: 7

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: WidgetLayout.glyphs.metrics
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamily
                    font.pixelSize: 13
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "SYSTEM"
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamily
                    font.pixelSize: 10
                    font.bold: true
                    font.letterSpacing: 1.5
                }
            }

            Row {
                id: gauges

                readonly property real cellW: col.width / 3

                Gauge {
                    width: gauges.cellW
                    glyph: "󰻠"
                    fraction: root.cpu ?? 0
                    caption: "CPU " + root.percent(root.cpu)
                }
                Gauge {
                    width: gauges.cellW
                    glyph: "󰍛"
                    fraction: root.memory ?? 0
                    caption: "RAM " + root.percent(root.memory)
                }
                // the ring is full at 100 degrees
                Gauge {
                    width: gauges.cellW
                    glyph: "󰔏"
                    fraction: Math.max(0, Math.min(1, (root.temperature ?? 0) / 100))
                    caption: "Temp " + (root.temperature === null ? "–" : root.temperature + "°C")
                }
            }
        }
    }
}
