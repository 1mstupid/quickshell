pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."
import "SystemMath.js" as SystemMath

// What the bar's Stats module shows: the processor and memory, the system disk, the
// processor's temperature and the network's speed. None of them announce changes, so
// each is read on a timer, and only while the module is on and shows that figure.
// Each figure is null until it has been read; the processor and the network take two readings.
Singleton {
    id: root

    readonly property bool wantCpu: UserSettings.statsModule && UserSettings.statCpu
    readonly property bool wantNet: UserSettings.statsModule && UserSettings.statNet
    readonly property bool wantTemp: UserSettings.statsModule && UserSettings.statTemp
    readonly property bool wantDisk: UserSettings.statsModule && UserSettings.statDisk

    property var cpu: null
    property var memory: null
    property var disk: null
    property var temperature: null
    // bytes per second, { rx, tx }
    property var net: null

    property var _ticks: null
    property var _bytes: null
    property real _bytesAt: 0
    property string _tempPath: ""

    function read() {
        if (wantCpu) {
            statFile.reload()
            memoryFile.reload()
        }
        if (wantNet)
            netFile.reload()
        if (wantTemp && _tempPath !== "")
            tempFile.reload()
    }

    // after time off, the first reading has nothing to be measured against
    onWantCpuChanged: { _ticks = null; cpu = null }
    onWantNetChanged: { _bytes = null; net = null }

    Timer {
        interval: 2000
        repeat: true
        running: root.wantCpu || root.wantNet || root.wantTemp
        triggeredOnStart: true
        onTriggered: root.read()
    }

    Timer {
        interval: 30000
        repeat: true
        running: root.wantDisk
        triggeredOnStart: true
        onTriggered: diskProc.running = true
    }

    FileView {
        id: statFile
        path: "/proc/stat"
        onLoaded: {
            const now = SystemMath.cpuTicks(text())
            root.cpu = SystemMath.cpuShare(root._ticks, now) ?? root.cpu
            root._ticks = now
        }
    }

    FileView {
        id: memoryFile
        path: "/proc/meminfo"
        onLoaded: root.memory = SystemMath.memUse(text())
    }

    FileView {
        id: netFile
        path: "/proc/net/dev"
        onLoaded: {
            const now = SystemMath.netBytes(text())
            const at = Date.now()
            root.net = SystemMath.netRate(root._bytes, now, at - root._bytesAt) ?? root.net
            root._bytes = now
            root._bytesAt = at
        }
    }

    FileView {
        id: tempFile
        path: root._tempPath
        onLoaded: root.temperature = SystemMath.degrees(text())
    }

    // the processor's own sensor, looked for once the temperature is wanted: the numbers
    // of the sensors can differ from one boot to the next
    Process {
        running: root.wantTemp && root._tempPath === ""
        command: ["sh", "-c", "for d in /sys/class/hwmon/hwmon*; do "
            + "case $(cat \"$d/name\") in coretemp|k10temp|zenpower) "
            + "echo \"$d/temp1_input\"; break;; esac; done"]
        stdout: StdioCollector {
            onStreamFinished: root._tempPath = text.trim()
        }
    }

    Process {
        id: diskProc
        command: ["df", "-kP", "/"]
        stdout: StdioCollector {
            onStreamFinished: root.disk = SystemMath.diskUse(text)
        }
    }
}
