pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Distraction-free Focus Mode. When active:
//   - Mutes notification toasts (restoring the previous mute state on exit)
//   - Hides the bar, screen border, and all desktop widgets
//   - Switches the wallpaper to a calm solid color via `awww clear` without touching
//     the saved colorscheme/wallpaper state, and restores the previous wallpaper on exit
//   - Blocks nonessential shell toggles/overlays (app launcher, wallpaper/colorscheme
//     pickers, focus notch, overview, layout editor, settings, Luma, share, widget toggles)
//     while keeping essential controls (Control Center drawer, Power Menu, Lock,
//     Screenshot, Recorder, Clipboard, hardware volume/brightness, and `focusmode` IPC).
Singleton {
    id: root

    property bool active: false

    // 29-minute minimum lock-in cooldown before Focus Mode can be turned off.
    readonly property int cooldownSeconds: 29 * 60
    property double unlockAtMs: 0
    property int remainingSeconds: 0
    readonly property bool locked: active && remainingSeconds > 0
    readonly property string remainingLabel: {
        const s = Math.max(0, remainingSeconds)
        const m = Math.floor(s / 60)
        const r = s % 60
        return m + ":" + (r < 10 ? "0" : "") + r
    }

    // Solid backdrop presets for Focus Mode (hex without leading `#` for `awww clear`).
    // "auto" adapts to Theme.light so dark and light themes both stay calm and low-contrast.
    readonly property var colorPresets: [
        { id: "auto",     label: "Auto",     hex: "" },
        { id: "pitch",    label: "Pitch",    hex: "09090b" },
        { id: "charcoal", label: "Charcoal", hex: "141518" },
        { id: "slate",    label: "Slate",    hex: "161b22" },
        { id: "pine",     label: "Pine",     hex: "101614" },
        { id: "paper",    label: "Paper",    hex: "e8e6e1" }
    ]

    property string colorPreset: "auto"

    readonly property string resolvedHex: {
        for (let i = 0; i < colorPresets.length; i++) {
            if (colorPresets[i].id === colorPreset && colorPresets[i].hex !== "")
                return colorPresets[i].hex
        }
        return Theme.light ? "e8e6e1" : "101114"
    }

    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/lumin"
    readonly property string colorFile: stateDir + "/focus-color"
    readonly property string lockFile: stateDir + "/focus-lock"
    readonly property string prevWallFile: stateDir + "/focus-prev-wallpaper"
    readonly property string currentWallFile: stateDir + "/wallpaper-current"

    property bool _prevMuted: false
    property string _prevWallpaper: ""

    signal entered()
    signal exited()
    signal exitBlocked(int remainingSeconds)

    function _syncRemaining() {
        if (!active || unlockAtMs <= 0) {
            remainingSeconds = 0
            return
        }
        const left = Math.ceil((unlockAtMs - Date.now()) / 1000)
        if (left <= 0) {
            remainingSeconds = 0
            unlockAtMs = 0
            _clearLockFile()
        } else {
            remainingSeconds = left
        }
    }

    function _writeLockFile() {
        lockFileView.setText(JSON.stringify({ unlockAtMs: unlockAtMs, prevMuted: _prevMuted }) + "\n")
    }

    function _clearLockFile() {
        lockFileView.setText("{}\n")
    }

    function previewColor(preset) {
        if (!preset || preset.hex === "")
            return Theme.light ? "#e8e6e1" : "#101114"
        return "#" + preset.hex
    }

    function setColorPreset(id) {
        if (!colorPresets.some(p => p.id === id))
            return
        if (colorPreset === id)
            return
        colorPreset = id
        colorFileView.setText(id + "\n")
        if (active)
            _applySolidWallpaper()
    }

    function _applySolidWallpaper() {
        Quickshell.execDetached(["awww", "clear", resolvedHex])
    }

    function enter() {
        if (active)
            return
        _prevMuted = Notifications.muted
        Notifications.muted = true

        // Snapshot live wallpaper from `awww query` (falling back to wallpaper-current),
        // persist it so restores survive shell reloads, then fill outputs with a solid color.
        Quickshell.execDetached([
            "sh", "-c",
            'mkdir -p "$1"; '
            + 'cur="$(awww query 2>/dev/null | sed -n "s/.*image: //p" | head -n 1)"; '
            + 'if [ -z "$cur" ] && [ -f "$3" ]; then cur="$(head -n 1 "$3")"; fi; '
            + 'if [ -n "$cur" ] && [ -f "$cur" ]; then printf "%s\\n" "$cur" >| "$2"; fi; '
            + 'exec awww clear "$4"',
            "sh", stateDir, prevWallFile, currentWallFile, resolvedHex
        ])

        // Close open shell overlays cleanly before locking out nonessentials.
        DrawerState.hide()
        FocusNotchState.hide()
        ShareService.close()
        Luma.closePanel()
        Luma.closeWindow()
        if (Overview.open)
            Overview.toggle()
        if (PillState.owner !== "" && PillState.owner !== "powermenu")
            PillState.owner = ""

        active = true
        unlockAtMs = Date.now() + cooldownSeconds * 1000
        _syncRemaining()
        _writeLockFile()
        if (FocusDns.available)
            FocusDns.lock(Math.ceil(cooldownSeconds / 60))
        entered()
        Sounds.play("toggle")
    }

    function exit(force) {
        if (!active)
            return false
        _syncRemaining()
        if (locked && !force) {
            exitBlocked(remainingSeconds)
            Sounds.play("slide")
            return false
        }
        active = false
        unlockAtMs = 0
        remainingSeconds = 0
        _clearLockFile()
        Notifications.muted = _prevMuted

        // Restore the previously active wallpaper with a smooth fade.
        Quickshell.execDetached([
            "sh", "-c",
            'prev=""; '
            + 'if [ -f "$1" ]; then prev="$(head -n 1 "$1")"; rm -f "$1"; fi; '
            + 'if [ -z "$prev" ] && [ -f "$2" ]; then prev="$(head -n 1 "$2")"; fi; '
            + 'if [ -n "$prev" ] && [ -f "$prev" ]; then '
            + '  exec awww img "$prev" --transition-type fade --transition-duration 0.4; '
            + 'fi',
            "sh", prevWallFile, currentWallFile
        ])

        exited()
        Sounds.play("toggle")
        return true
    }

    function toggle() {
        if (active) return exit(false)
        enter()
        return true
    }

    // Ticks once per second while the 29-minute cooldown is active so UI countdowns stay live.
    Timer {
        id: cooldownTimer
        interval: 1000
        repeat: true
        running: root.active && root.unlockAtMs > 0
        onTriggered: root._syncRemaining()
    }

    // Persists active cooldown across Quickshell reloads so reloading cannot bypass the lock.
    FileView {
        id: lockFileView
        path: root.lockFile
        atomicWrites: true
        onLoaded: {
            try {
                const raw = text().trim()
                if (!raw || raw === "{}")
                    return
                const doc = JSON.parse(raw)
                const until = Number(doc?.unlockAtMs || 0)
                if (until > Date.now()) {
                    root._prevMuted = !!doc.prevMuted
                    root.unlockAtMs = until
                    root.active = true
                    Notifications.muted = true
                    root._syncRemaining()
                } else {
                    root._clearLockFile()
                }
            } catch (e) {
                root._clearLockFile()
            }
        }
        onLoadFailed: lockFileView.setText("{}\n")
    }

    FileView {
        id: colorFileView
        path: root.colorFile
        atomicWrites: true
        onLoaded: {
            const v = text().trim()
            if (root.colorPresets.some(p => p.id === v))
                root.colorPreset = v
        }
        onLoadFailed: root.colorPreset = "auto"
    }

    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", stateDir])
    }

    // qs ipc call focusmode toggle | on | off | forceOff
    IpcHandler {
        target: "focusmode"
        function toggle(): void { root.toggle() }
        function on(): void { root.enter() }
        function off(): void { root.exit(false) }
        function forceOff(): void { root.exit(true) }
    }
}
