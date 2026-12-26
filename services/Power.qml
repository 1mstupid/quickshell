pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Power and session controls: power profile, keep-awake, night light,
// brightness. State is read on demand via refresh(), not polled.
Singleton {
    id: root

    readonly property var profileOrder: ["performance", "balanced", "power-saver"]

    property string profile: "balanced"
    // whether powerprofilesctl answered, so a machine without it shows no selector
    property bool hasProfiles: false
    property bool caffeine: false
    property bool nightLight: false
    property bool hasBacklight: false
    property int brightness: 50
    // false until a level has been read or set, so the default of 50 can still be picked
    property bool brightnessKnown: false
    // Without a backlight the screen is a monitor over DDC/CI; step by 10% to match
    // typical brightness keybinds without hammering the slow I2C bus.
    readonly property int brightnessStep: hasBacklight ? 1 : 10

    // Latest queued DDC/CI target percentage (-1 when idle), max VCP 0x10 value reported
    // by the monitor, and whether a user change superseded an in-flight read.
    property int _wanted: -1
    property int _ddcMax: 100
    property bool _readStale: false

    signal brightnessOsdRequested()

    function refresh() {
        if (!stateProc.running)
            stateProc.running = true
    }

    Process {
        id: stateProc
        // one printf, one guaranteed line per field
        command: ["sh", "-c",
            "printf '%s\\n' " +
            "\"$(powerprofilesctl get 2>/dev/null)\" " +
            "\"$(brightnessctl -m -c backlight 2>/dev/null | head -n1)\" " +
            "\"$(pgrep -f '[w]hy=quickshell-caffeine' >/dev/null && echo awake)\" " +
            "\"$(pgrep -x wlsunset >/dev/null && echo night)\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.split("\n")
                root.hasProfiles = root.profileOrder.indexOf(lines[0]) >= 0
                if (root.hasProfiles)
                    root.profile = lines[0]
                const bl = (lines[1] ?? "").split(",")
                root.hasBacklight = bl.length >= 4
                if (root.hasBacklight) {
                    const level = parseInt(bl[3])
                    if (!isNaN(level)) {
                        root.brightness = level
                        root.brightnessKnown = true
                    }
                } else if (!ddcSet.running && !ddcGet.running && !ddcDebounce.running && root._wanted < 0) {
                    root._readStale = false
                    ddcGet.running = true
                    ddcGetGuard.restart()
                }
                root.caffeine = lines[2] === "awake"
                root.nightLight = lines[3] === "night"
            }
        }
    }

    function cycleProfile() {
        const next = profileOrder[(profileOrder.indexOf(profile) + 1) % profileOrder.length]
        Quickshell.execDetached(["powerprofilesctl", "set", next])
        profile = next
    }

    function setProfile(p) {
        profile = p
        Quickshell.execDetached(["powerprofilesctl", "set", p])
    }

    function setCaffeine(on) {
        caffeine = on
        Quickshell.execDetached(["sh", "-c", on
            ? "systemd-inhibit --what=idle --who=quickshell --why=quickshell-caffeine sleep infinity >/dev/null 2>&1 &"
            : "pkill -f '[w]hy=quickshell-caffeine'"])
    }

    function setNightLight(on) {
        nightLight = on
        Quickshell.execDetached(["sh", "-c", on
            ? "command -v wlsunset >/dev/null && (wlsunset -t 4500 -T 6500 >/dev/null 2>&1 &)"
            : "pkill -x wlsunset"])
    }

    // `v` is a percentage (0..100), snapped to the step the screen takes.
    function setBrightness(v, showOsd) {
        const level = Math.max(0, Math.min(100, Math.round(v / brightnessStep) * brightnessStep))
        if (brightnessKnown && level === brightness) {
            if (showOsd)
                brightnessOsdRequested()
            return
        }
        brightness = level
        brightnessKnown = true
        if (hasBacklight) {
            Quickshell.execDetached(["brightnessctl", "-c", "backlight", "set", level + "%"])
        } else {
            _wanted = level
            _readStale = true
            // Coalesce drags and key repeats into one DDC/CI write.
            ddcDebounce.restart()
        }
        if (showOsd)
            brightnessOsdRequested()
    }

    function stepBrightness(delta) {
        const step = Math.max(5, brightnessStep)
        const minB = hasBacklight ? 1 : 0
        setBrightness(Math.max(minB, Math.min(100, brightness + delta * step)), true)
    }

    // qs ipc call power brightnessUp | brightnessDown
    IpcHandler {
        target: "power"
        function brightnessUp(): void { root.stepBrightness(1) }
        function brightnessDown(): void { root.stepBrightness(-1) }
    }

    // One ddcutil at a time, as reads and writes share the monitor's I2C bus;
    // the latest queued target wins once any active ddcutil call stops.
    function sendDdc() {
        if (_wanted < 0 || ddcSet.running || ddcGet.running)
            return
        const raw = Math.max(0, Math.min(_ddcMax, Math.round(_wanted * _ddcMax / 100)))
        _wanted = -1
        ddcSet.command = ["ddcutil", "--display", "1", "setvcp", "10", String(raw)]
        ddcSet.running = true
        ddcSetGuard.restart()
    }

    Timer {
        id: ddcDebounce
        interval: 120
        onTriggered: root.sendDdc()
    }

    // Watchdogs so a hung I2C/DDC transaction can never wedge future brightness writes.
    Timer {
        id: ddcSetGuard
        interval: 6000
        onTriggered: if (ddcSet.running) ddcSet.running = false
    }

    Timer {
        id: ddcGetGuard
        interval: 6000
        onTriggered: if (ddcGet.running) ddcGet.running = false
    }

    Process {
        id: ddcSet
        // Drain queued targets after `running` is definitively false (also handles FailedToStart).
        onRunningChanged: {
            if (!running) {
                ddcSetGuard.stop()
                if (!ddcDebounce.running)
                    Qt.callLater(root.sendDdc)
            }
        }
    }

    Process {
        id: ddcGet
        // answers "VCP 10 C <current> <max>"
        command: ["ddcutil", "--display", "1", "getvcp", "10", "--brief"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = /^VCP 10 C (\d+) (\d+)/m.exec(text)
                if (m && Number(m[2]) > 0) {
                    root._ddcMax = Number(m[2])
                    if (!root._readStale) {
                        root.brightness = Math.round(Number(m[1]) * 100 / root._ddcMax)
                        root.brightnessKnown = true
                    }
                }
            }
        }
        onRunningChanged: {
            if (!running) {
                ddcGetGuard.stop()
                if (!ddcDebounce.running)
                    Qt.callLater(root.sendDdc)
            }
        }
    }
}
