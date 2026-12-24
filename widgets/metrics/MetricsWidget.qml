import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../common"
import "../focus_notch"
import "../../services/data/SystemMath.js" as SystemMath

// How busy the machine is, on the wallpaper: a ring each for the processor, the memory
// and the system disk, with the processor's temperature and the sizes underneath. None
// of these announce changes, so they are read only while the widget shows: the kernel's
// files every two seconds, the disk every half minute. Off until switched on in the
// layout edit mode, or with `qs ipc call metrics toggle`. Nothing on it is clickable.
// Hidden while the overview is open.
PanelWindow {
    id: root

    screen: PillState.primaryScreen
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
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "quickshell-metrics"
    // an empty region: clicks go through to the wallpaper
    mask: Region {}

    Component.onCompleted: WidgetLayout.register("metrics", root)

    visible: WidgetLayout.shown("metrics") && !Overview.open

    // each null until it has been read; the processor takes two readings
    property var cpu: null
    property var memory: null
    property var disk: null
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

    Timer {
        interval: 30000
        repeat: true
        running: root.visible
        triggeredOnStart: true
        onTriggered: diskProc.running = true
    }

    Process {
        id: diskProc
        command: ["df", "-kP", "/"]
        stdout: StdioCollector {
            onStreamFinished: root.disk = SystemMath.diskUse(text)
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
        onLoaded: root.memory = SystemMath.memUse(text())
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

    // a ring with an icon in it, its figure underneath and a quieter detail below that
    component Gauge: Column {
        id: gauge

        property alias glyph: ring.label
        property alias fraction: ring.fraction
        property string caption
        property string detail

        spacing: 8

        Ring {
            id: ring
            anchors.horizontalCenter: parent.horizontalCenter
        }
        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 2

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: gauge.caption
                color: Qt.alpha(Theme.fg, 0.8)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(11)
                font.features: ({ "tnum": 1 })
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: gauge.detail
                color: Qt.alpha(Theme.fg, 0.5)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(10)
                font.features: ({ "tnum": 1 })
            }
        }
    }

    WidgetCard {
        id: card
        width: root.width
        glyph: WidgetLayout.glyphs.metrics
        title: "SYSTEM"

        Row {
            id: gauges

            readonly property real cellW: card.contentWidth / 3

            Gauge {
                width: gauges.cellW
                glyph: "󰻠"
                fraction: root.cpu ?? 0
                caption: "CPU " + root.percent(root.cpu)
                detail: root.temperature === null ? "–" : root.temperature + "°C"
            }
            Gauge {
                width: gauges.cellW
                glyph: "󰍛"
                fraction: root.memory?.share ?? 0
                caption: "RAM " + root.percent(root.memory?.share ?? null)
                detail: root.memory ? SystemMath.sizes(root.memory.used, root.memory.total) : "–"
            }
            Gauge {
                width: gauges.cellW
                glyph: "󰋊"
                fraction: root.disk?.share ?? 0
                caption: "Disk " + root.percent(root.disk?.share ?? null)
                detail: root.disk ? SystemMath.sizes(root.disk.used, root.disk.total) : "–"
            }
        }
    }
}
