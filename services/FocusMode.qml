pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "FocusLogic.js" as FocusLogic

// Distraction-free Focus Mode. When active:
//   - Mutes notification toasts (restoring the previous mute state on exit)
//   - Hides the bar, screen border, and all desktop widgets
//   - Switches the wallpaper to a calm solid color via `awww clear` without touching
//     the saved colorscheme/wallpaper state, and restores the previous wallpaper on exit
//   - Blocks nonessential shell overlays and closes apps outside `[focus] apps` (via AppUsage)
//   - Locks DNS via `focus-dns` (and flags `FocusDns.lockFailed` if the lock doesn't take)
//   - Restarts listed `[focus] restart` browsers (only if running and allowed) at lock start
//     and after DNS breaks end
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
    property bool _restartAfterLock: false
    property var _restartQueue: []
    property var _activeRestart: null

    signal entered()
    signal exited()
    signal exitBlocked(int remainingSeconds)

    function _syncRemaining() {
        if (!active || unlockAtMs <= 0) {
            remainingSeconds = 0
            return
        }
        const wasLocked = remainingSeconds > 0
        const left = Math.ceil((unlockAtMs - Date.now()) / 1000)
        if (left <= 0) {
            remainingSeconds = 0
            unlockAtMs = 0
            _clearLockFile()
            if (wasLocked)
                Sounds.play("done", true)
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

    function _desktopEntryFor(appId) {
        if (!appId || typeof DesktopEntries === "undefined" || !DesktopEntries.applications)
            return null
        const vals = DesktopEntries.applications.values || []
        return vals.find(e => e.startupClass === appId || e.id === appId) ?? null
    }

    function desktopNameMap() {
        const map = {}
        const list = AppUsage.focusRestartApps || []
        for (let i = 0; i < list.length; i++) {
            const id = list[i]
            const entry = _desktopEntryFor(id)
            if (entry && entry.name)
                map[id] = entry.name
        }
        return map
    }

    // Returns currently running apps eligible for graceful quit + relaunch.
    function runningRestartTargets() {
        const eff = FocusLogic.effectiveRestartApps(AppUsage.focusApps, AppUsage.focusRestartApps)
        if (eff.length === 0 || typeof Hyprland === "undefined" || !Hyprland.toplevels)
            return []
        const toplevels = Hyprland.toplevels.values || []
        const out = []
        for (let i = 0; i < eff.length; i++) {
            const appId = eff[i]
            const pids = []
            for (let j = 0; j < toplevels.length; j++) {
                const t = toplevels[j]
                const ipc = t.lastIpcObject ?? {}
                const cls = ipc.class || t.wayland?.appId || ""
                if (cls !== appId)
                    continue
                const pid = Number(ipc.pid || 0)
                if (pid > 0 && pids.indexOf(pid) < 0)
                    pids.push(pid)
            }
            if (pids.length > 0) {
                const entry = _desktopEntryFor(appId)
                out.push({
                    appId: appId,
                    name: entry?.name || FocusLogic.displayNameForApp(appId, {}),
                    pids: pids,
                    entry: entry
                })
            }
        }
        return out
    }

    function restartListedBrowsers() {
        const targets = runningRestartTargets()
        if (targets.length === 0)
            return
        for (let i = 0; i < targets.length; i++) {
            const t = targets[i]
            if (!_restartQueue.some(q => q.appId === t.appId)
                    && (!_activeRestart || _activeRestart.appId !== t.appId)) {
                _restartQueue.push(t)
            }
        }
        _pumpRestartQueue()
    }

    function _pumpRestartQueue() {
        if (restartProc.running || _restartQueue.length === 0)
            return
        const next = _restartQueue.shift()
        _activeRestart = next
        // Send SIGTERM to the app's PID(s) so all windows quit together and session restore
        // persists cleanly, wait up to 6s for clean exit, then relaunch in onExited.
        restartProc.command = [
            "sh", "-c",
            'for p in "$@"; do kill -TERM "$p" 2>/dev/null || true; done; '
            + 'i=0; while [ "$i" -lt 40 ]; do '
            + '  alive=0; '
            + '  for p in "$@"; do if kill -0 "$p" 2>/dev/null; then alive=1; fi; done; '
            + '  [ "$alive" -eq 0 ] && exit 0; '
            + '  sleep 0.15; i=$((i + 1)); '
            + 'done; exit 0',
            "sh"
        ].concat(next.pids.map(p => String(p)))
        restartProc.running = true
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
        Notifications.hidePanel()
        ShareService.close()
        if (Overview.open)
            Overview.toggle()
        if (PillState.owner !== "" && PillState.owner !== "powermenu")
            PillState.owner = ""

        active = true
        unlockAtMs = Date.now() + cooldownSeconds * 1000
        _syncRemaining()
        _writeLockFile()

        _restartAfterLock = true
        FocusDns.lock(Math.ceil(cooldownSeconds / 60))

        entered()
        Sounds.play("toggle")
    }

    function exit() {
        if (!active)
            return false
        _syncRemaining()
        if (locked) {
            exitBlocked(remainingSeconds)
            Sounds.play("slide")
            return false
        }
        active = false
        unlockAtMs = 0
        remainingSeconds = 0
        _restartAfterLock = false
        FocusDns.lockFailed = false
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
        if (active) return exit()
        enter()
        return true
    }

    Process {
        id: restartProc
        onExited: (code, status) => {
            const done = root._activeRestart
            root._activeRestart = null
            if (done) {
                if (done.entry)
                    done.entry.execute()
                else
                    Quickshell.execDetached([done.appId])
            }
            root._pumpRestartQueue()
        }
    }

    Connections {
        target: FocusDns
        function onLockAttemptFinished(ok) {
            if (root._restartAfterLock) {
                root._restartAfterLock = false
                root.restartListedBrowsers()
            }
        }
        function onBreakEndingSoon() {
            const targets = root.runningRestartTargets()
            if (targets.length === 0)
                return
            const names = targets.map(t => t.name).join(", ")
            Quickshell.execDetached([
                "notify-send", "-a", "Lumin",
                "DNS break ending",
                "Restarting " + names + " in 10s"
            ])
            Sounds.play("slide")
        }
        function onBreakEnded() {
            root.restartListedBrowsers()
        }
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

    // qs ipc call focusmode toggle | on | off
    IpcHandler {
        target: "focusmode"
        function toggle(): void { root.toggle() }
        function on(): void { root.enter() }
        function off(): void { root.exit() }
    }
}
