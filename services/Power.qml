pragma Singleton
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
    // without a backlight the screen is a monitor over DDC/CI, too slow to follow a drag
    readonly property int brightnessStep: hasBacklight ? 1 : 25

    // the level waiting for ddcutil, and whether one was set while the monitor was being read
    property int _wanted: -1
    property bool _readStale: false

    function refresh() { stateProc.running = true }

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
                } else if (!ddcSet.running && !ddcGet.running) {
                    root._readStale = false
                    ddcGet.running = true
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

    // `v` is a percentage, rounded to the step the screen takes
    function setBrightness(v) {
        const level = Math.max(0, Math.min(100, Math.round(v / brightnessStep) * brightnessStep))
        if (brightnessKnown && level === brightness)
            return
        brightness = level
        brightnessKnown = true
        if (hasBacklight) {
            Quickshell.execDetached(["brightnessctl", "-c", "backlight", "set", level + "%"])
        } else {
            _wanted = level
            _readStale = true
            sendDdc()
        }
    }

    // one ddcutil at a time, as they share the monitor's bus; the latest level wins
    function sendDdc() {
        if (_wanted < 0 || ddcSet.running || ddcGet.running)
            return
        ddcSet.command = ["ddcutil", "--display", "1", "setvcp", "10", String(_wanted)]
        _wanted = -1
        ddcSet.running = true
    }

    Process {
        id: ddcSet
        onExited: root.sendDdc()
    }

    Process {
        id: ddcGet
        // answers "VCP 10 C <current> <max>"
        command: ["ddcutil", "--display", "1", "getvcp", "10", "--brief"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = /^VCP 10 C (\d+) (\d+)/m.exec(text)
                if (m && Number(m[2]) > 0 && !root._readStale) {
                    root.brightness = Math.round(Number(m[1]) * 100 / Number(m[2]))
                    root.brightnessKnown = true
                }
            }
        }
        onExited: root.sendDdc()
    }
}
