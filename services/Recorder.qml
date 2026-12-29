pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// GPU-accelerated screen, isolated window (XDPH portal), workspace, and region recorder
// backed by `gpu-screen-recorder`. Drives both the bar's `RecordingDot` and standalone
// `RecordPanel` (in-shell target picker, zero-popup XDPH handoff, and recent clips).
Singleton {
    id: root

    property bool panelOpen: false

    function openPanel() {
        panelOpen = true
    }

    function hidePanel() {
        panelOpen = false
    }

    function togglePanel() {
        panelOpen = !panelOpen
    }

    readonly property string outputDir: Quickshell.env("HOME") + "/Videos/Recordings"
    readonly property string pidFile: "/tmp/lumin-gsr.pid"
    readonly property string xdphHandoffFile: "/tmp/lumin-xdph-target"

    // Capture configuration
    // mode: "screen" | "window" | "workspace" | "region"
    property string mode: "window"
    property bool systemAudio: true
    property bool micAudio: false
    property int fps: 60
    property string quality: "very_high" // "medium" | "high" | "very_high"
    property string container: "mp4"     // "mp4" | "mkv"
    property bool showCursor: true
    property int delaySec: 0             // 0 | 3

    // Selected targets for in-shell picking (empty/null falls back to focused or interactive picker)
    property string selectedMonitor: ""
    property var selectedWindow: null
    property int selectedWorkspace: -1

    // Live Hyprland monitors, open windows, and workspaces (in-memory, zero subprocess polling)
    readonly property var monitors: {
        const focused = Hyprland.focusedMonitor?.name ?? ""
        const list = []
        for (const s of Quickshell.screens) {
            list.push({
                name: s.name,
                width: s.width,
                height: s.height,
                focused: s.name === focused
            })
        }
        return list
    }

    readonly property var windows: {
        if (typeof Hyprland === "undefined" || !Hyprland.toplevels)
            return []
        const raw = Hyprland.toplevels.values || []
        const out = []
        for (const t of raw) {
            if (!t.workspace)
                continue
            const ipc = t.lastIpcObject ?? {}
            const addr = ipc.address ?? t.address
            if (!addr)
                continue
            const wsId = Number(t.workspace.id ?? 0)
            out.push({
                address: String(addr),
                appClass: String(ipc.class || t.wayland?.appId || "window"),
                title: String(t.title || ipc.title || ""),
                workspace: String(t.workspace.name ?? wsId),
                wsId: wsId,
                activated: Boolean(t.activated)
            })
        }
        out.sort((a, b) => (b.activated - a.activated) || (a.wsId - b.wsId))
        return out
    }

    readonly property var workspaces: {
        if (typeof Hyprland === "undefined" || !Hyprland.workspaces)
            return []
        const counts = {}
        for (const w of windows)
            counts[w.wsId] = (counts[w.wsId] || 0) + 1
        const raw = Hyprland.workspaces.values || []
        const out = []
        for (const ws of raw) {
            if (ws.id <= 0)
                continue
            out.push({
                id: ws.id,
                name: String(ws.name ?? ws.id),
                active: Boolean(ws.active),
                monitor: String(ws.monitor?.name ?? ""),
                count: counts[ws.id] || 0
            })
        }
        out.sort((a, b) => a.id - b.id)
        return out
    }

    // Human-readable label of the target that will be captured on Start.
    readonly property string targetLabel: {
        if (mode === "window") {
            const w = _resolvedWindow()
            return w ? w.appClass : "Window"
        }
        if (mode === "workspace") {
            const ws = _resolvedWorkspace()
            return ws > 0 ? ("WS " + ws) : "Workspace"
        }
        if (mode === "region")
            return "Region"
        return _resolvedMonitor()
    }

    function _resolvedMonitor() {
        if (selectedMonitor !== "" && monitors.some(m => m.name === selectedMonitor))
            return selectedMonitor
        return Hyprland.focusedMonitor?.name || (monitors.length > 0 ? monitors[0].name : "screen")
    }

    function _resolvedWindow() {
        if (selectedWindow && windows.some(w => w.address === selectedWindow.address))
            return selectedWindow
        return windows.length > 0 ? windows[0] : null
    }

    function _resolvedWorkspace() {
        if (selectedWorkspace > 0 && workspaces.some(ws => ws.id === selectedWorkspace))
            return selectedWorkspace
        const act = workspaces.find(ws => ws.active)
        return act ? act.id : (workspaces.length > 0 ? workspaces[0].id : -1)
    }

    // Live recording state (consumed by RecordingDot and RecordPage)
    property bool _managedActive: false
    property bool _externalActive: false
    readonly property bool recording: _managedActive || _externalActive
    property int elapsed: 0
    property bool countingDown: false
    property int countdownLeft: 0
    property string activeFile: ""
    property string lastFile: ""
    property string errorMsg: ""

    // Recent clips list (populated lazily while RecordPage is visible or after a save/delete)
    property bool watching: false
    property var recentClips: []
    property string armedPath: ""

    property string _recErr: ""
    property string _pendingMode: ""

    readonly property var qualityOrder: ["medium", "high", "very_high"]
    readonly property var qualityLabels: ({ medium: "Med", high: "High", very_high: "V.High" })

    function fmt(s) {
        s = Math.max(0, Math.floor(s))
        const h = Math.floor(s / 3600)
        const m = Math.floor((s % 3600) / 60)
        const r = s % 60
        const rr = String(r).padStart(2, "0")
        return h > 0
            ? h + ":" + String(m).padStart(2, "0") + ":" + rr
            : m + ":" + rr
    }

    function cycleFps() {
        fps = fps === 60 ? 30 : 60
        Sounds.play("toggle")
    }

    function cycleContainer() {
        container = container === "mp4" ? "mkv" : "mp4"
        Sounds.play("toggle")
    }

    function cycleQuality() {
        const i = qualityOrder.indexOf(quality)
        quality = qualityOrder[(i + 1) % qualityOrder.length]
        Sounds.play("toggle")
    }

    function cycleDelay() {
        delaySec = delaySec === 0 ? 3 : 0
        Sounds.play("toggle")
    }

    function setMode(m) {
        if (m === "screen" || m === "window" || m === "workspace" || m === "region") {
            mode = m
            Sounds.play("toggle")
        }
    }

    function selectMonitor(name) {
        selectedMonitor = name || ""
        Sounds.play("toggle")
    }

    function selectWindow(winObj) {
        selectedWindow = winObj || null
        Sounds.play("toggle")
    }

    function selectWorkspace(wsId) {
        selectedWorkspace = wsId
        Sounds.play("toggle")
    }

    // Starts a recording in `overrideMode` (or current `mode`). Hides RecordPanel cleanly
    // first so the panel itself doesn't appear in the recording or overlap slurp.
    function start(overrideMode) {
        if (recording || countingDown)
            return
        errorMsg = ""
        const valid = ["screen", "window", "workspace", "region"]
        _pendingMode = valid.includes(overrideMode) ? overrideMode : mode
        if (overrideMode && valid.includes(overrideMode))
            mode = _pendingMode

        hidePanel()

        if (delaySec > 0 && _pendingMode !== "region") {
            countingDown = true
            countdownLeft = delaySec
            Sounds.play("toggle")
            countdownTimer.restart()
        } else {
            // Short grace for the notch exit morph before launching capture.
            launchDelay.restart()
        }
    }

    function cancelCountdown() {
        if (!countingDown)
            return
        countdownTimer.stop()
        countingDown = false
        countdownLeft = 0
        Sounds.play("slide")
    }

    // Stops an active recording cleanly with SIGINT so MP4/MKV headers flush properly.
    function stop() {
        if (countingDown) {
            cancelCountdown()
            return
        }
        launchDelay.stop()
        if (!recording)
            return
        Sounds.play("slide")
        Quickshell.execDetached([
            "sh", "-c",
            'p="$(cat "$1" 2>/dev/null)"; if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then kill -INT "$p" 2>/dev/null; else pkill -INT -x gpu-screen-recorder 2>/dev/null; fi',
            "sh", pidFile
        ])
    }

    function toggle() {
        if (recording || countingDown) stop()
        else start()
    }

    function _launchNow() {
        if (recording)
            return
        const m = _pendingMode || mode
        const t = new Date()
        const pad = n => String(n).padStart(2, "0")
        const fname = "rec_" + t.getFullYear() + "-" + pad(t.getMonth() + 1) + "-" + pad(t.getDate())
            + "_" + pad(t.getHours()) + "-" + pad(t.getMinutes()) + "-" + pad(t.getSeconds())
            + "." + container
        const outPath = outputDir + "/" + fname
        const mon = _resolvedMonitor()
        const audioArg = (systemAudio && micAudio) ? "default_output|default_input"
            : systemAudio ? "default_output"
            : micAudio ? "default_input"
            : ""

        // Build optional line-oriented XDPH handoff payload so the pure-sh `lumin-share-picker`
        // selects the exact window/workspace silently with zero popup dialog.
        let handoffBody = ""
        const nowSec = String(Math.floor(Date.now() / 1000))
        if (m === "window") {
            const win = _resolvedWindow()
            if (win) {
                const cleanHex = String(win.address || "").replace(/^0x/i, "").replace(/[^0-9a-fA-F]/g, "")
                const parsed = cleanHex !== "" ? parseInt(cleanHex, 16) : NaN
                const addrDec = !isNaN(parsed) ? String(parsed) : ""
                const addrLow = !isNaN(parsed) ? String(parsed >>> 0) : ""
                const safeCls = String(win.appClass || "").replace(/[\r\n]+/g, " ")
                const safeTitle = String(win.title || "").replace(/[\r\n]+/g, " ")
                handoffBody = "ts=" + nowSec
                    + "\nkind=window"
                    + "\naddr_dec=" + addrDec
                    + "\naddr_low=" + addrLow
                    + "\nclass=" + safeCls
                    + "\ntitle=" + safeTitle + "\n"
            }
        } else if (m === "workspace") {
            const wsId = _resolvedWorkspace()
            if (wsId > 0) {
                handoffBody = "ts=" + nowSec + "\nkind=workspace\naddr_dec=" + String(wsId) + "\n"
            }
        } else if (m === "screen") {
            // Route monitor capture through XDPH portal (`lumin-share-picker`) so recording works
            // without root/CAP_SYS_ADMIN KMS permissions (`gsr-kms-server`).
            handoffBody = "ts=" + nowSec + "\nkind=screen\nclass=" + mon + "\n"
        }

        activeFile = outPath
        _recErr = ""
        errorMsg = ""
        _managedActive = true
        elapsed = 0
        elapsedTimer.restart()

        // Wrapper writes any XDPH handoff file atomically, enforces clean PID tracking,
        // supports slurp region picking (exit 2 on cancel), and finalizes MP4/MKV via SIGINT.
        const script = [
            'mode="$1"; out="$2"; dir="$3"; pidfile="$4"; mon="$5"; fps="$6"; qual="$7"; cont="$8"; cur="$9"; shift 9',
            'audio="$1"; handoff_file="$2"; handoff_body="$3"',
            'if ! command -v gpu-screen-recorder >/dev/null 2>&1; then',
            '  echo "gpu-screen-recorder not found in PATH" >&2; exit 127',
            'fi',
            'mkdir -p "$dir"',
            'rm -f "$handoff_file"',
            'if [ -n "$handoff_body" ]; then printf "%s" "$handoff_body" > "$handoff_file"; fi',
            'set -- -f "$fps" -q "$qual" -c "$cont" -cursor "$cur"',
            'if [ -n "$audio" ]; then set -- "$@" -a "$audio"; fi',
            'if [ "$mode" = "screen" ] || [ "$mode" = "window" ] || [ "$mode" = "workspace" ]; then',
            '  set -- -w portal "$@"',
            'elif [ "$mode" = "region" ]; then',
            '  if ! command -v slurp >/dev/null 2>&1; then',
            '    echo "slurp not found in PATH" >&2; exit 127',
            '  fi',
            '  geom="$(slurp -f "%wx%h+%x+%y" 2>/dev/null)" || exit 2',
            '  [ -n "$geom" ] || exit 2',
            '  set -- -w region -region "$geom" "$@"',
            'else',
            '  set -- -w "${mon:-screen}" "$@"',
            'fi',
            'gpu-screen-recorder "$@" -o "$out" &',
            'pid=$!',
            'printf "%s\\n" "$pid" > "$pidfile"',
            'wait "$pid"',
            'rc=$?',
            'rm -f "$pidfile" "$handoff_file"',
            'if [ -s "$out" ]; then exit 0; fi',
            'exit "${rc:-1}"'
        ].join("\n")

        recProc.command = [
            "sh", "-c", script, "sh",
            m, outPath, outputDir, pidFile, mon,
            String(fps), quality, container, showCursor ? "yes" : "no",
            audioArg, xdphHandoffFile, handoffBody
        ]
        recProc.running = true
    }

    // Recent clip actions
    function refreshClips() {
        if (!clipsProc.running)
            clipsProc.running = true
    }

    function openClip(path) {
        if (!path) return
        Sounds.play("toggle")
        Quickshell.execDetached(["xdg-open", path])
    }

    function openFolder() {
        Sounds.play("toggle")
        Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && exec xdg-open "$1"', "sh", outputDir])
    }

    function copyFile(path) {
        if (!path) return
        TrayService.copyFiles([path])
    }

    function copyPath(path) {
        if (!path) return
        TrayService.copyPaths([path])
    }

    // Attaches a recorded clip directly to Ophelia for bug analysis.
    function sendToOphelia(path) {
        if (!path) return
        Ophelia.attachFiles([path])
        hidePanel()
        if (!Ophelia.detached)
            Ophelia.openPanel()
        Sounds.play("toggle")
    }

    // Two-tap delete matching PortsPage: first press arms, second press removes.
    function armOrDelete(path) {
        if (!path) return
        if (armedPath === path) {
            armedPath = ""
            armTimer.stop()
            Sounds.play("slide")
            delProc.command = ["rm", "-f", "--", path]
            delProc.running = true
        } else {
            armedPath = path
            armTimer.restart()
            Sounds.play("toggle")
        }
    }

    onWatchingChanged: if (watching) refreshClips()

    Timer {
        id: launchDelay
        interval: Math.round(UserSettings.morphMs) + 60
        onTriggered: root._launchNow()
    }

    Timer {
        id: countdownTimer
        interval: 1000
        repeat: true
        onTriggered: {
            if (root.countdownLeft > 1) {
                root.countdownLeft -= 1
                Sounds.play("toggle")
            } else {
                countdownTimer.stop()
                root.countingDown = false
                root.countdownLeft = 0
                root._launchNow()
            }
        }
    }

    Timer {
        id: elapsedTimer
        interval: 1000
        repeat: true
        onTriggered: root.elapsed += 1
    }

    Timer {
        id: armTimer
        interval: 3000
        onTriggered: root.armedPath = ""
    }

    Process {
        id: recProc
        stderr: StdioCollector {
            onStreamFinished: root._recErr = text
        }
        onExited: (code, status) => {
            elapsedTimer.stop()
            root._managedActive = false
            const saved = root.activeFile
            root.activeFile = ""
            if (code === 0 && saved !== "") {
                root.lastFile = saved
                root.errorMsg = ""
                Sounds.play("done")
                const base = saved.slice(saved.lastIndexOf("/") + 1)
                Quickshell.execDetached(["notify-send", "-a", "Lumin", "Recording saved", base])
                root.refreshClips()
            } else if (code === 2 || /cancel|declin|closed/i.test(root._recErr)) {
                root.errorMsg = ""
            } else {
                const line = root._recErr.trim().split("\n").filter(Boolean).pop()
                root.errorMsg = line || ("Recorder exited (" + code + ")")
            }
        }
    }

    Process {
        id: delProc
        onExited: root.refreshClips()
    }

    // Scans ~/Videos/Recordings for the 12 newest video clips with human-readable size and age.
    Process {
        id: clipsProc
        command: [
            "python3", "-I", "-c",
            [
                "import json, os, sys, time",
                "d = sys.argv[1]",
                "if not os.path.isdir(d): print('[]'); raise SystemExit(0)",
                "exts = ('.mp4', '.mkv', '.webm', '.mov', '.gif')",
                "now = time.time()",
                "items = []",
                "for name in os.listdir(d):",
                "    if not name.lower().endswith(exts): continue",
                "    p = os.path.join(d, name)",
                "    if not os.path.isfile(p): continue",
                "    try: st = os.stat(p)",
                "    except OSError: continue",
                "    sz = st.st_size",
                "    size_str = f'{sz/1048576:.1f} MB' if sz >= 1048576 else f'{max(1, sz//1024)} KB'",
                "    dt = max(0, int(now - st.st_mtime))",
                "    age = f'{dt}s' if dt < 60 else f'{dt//60}m' if dt < 3600 else f'{dt//3600}h' if dt < 86400 else f'{dt//86400}d'",
                "    items.append((st.st_mtime, {'name': name, 'path': p, 'size': size_str, 'age': age}))",
                "items.sort(key=lambda x: x[0], reverse=True)",
                "print(json.dumps([x[1] for x in items[:12]]))"
            ].join("\n"),
            root.outputDir
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text)
                    if (Array.isArray(parsed))
                        root.recentClips = parsed
                } catch (e) {}
            }
        }
    }

    // Detects externally launched gpu-screen-recorder instances so RecordingDot always stays accurate.
    Process {
        id: probe
        command: ["sh", "-c", "ps -o etimes= -C gpu-screen-recorder | head -n 1"]
        stdout: StdioCollector {
            id: probeOut
            onStreamFinished: {
                const s = parseInt(probeOut.text.trim())
                const runningExt = !isNaN(s) && !Ophelia.watching
                root._externalActive = runningExt
                if (runningExt && !root._managedActive)
                    root.elapsed = s
                else if (!runningExt && !root._managedActive)
                    root.elapsed = 0
            }
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: if (!probe.running) probe.running = true
    }

    // qs ipc call recorder toggle | panel | show | hide | start | stop | window | workspace | region | screen
    IpcHandler {
        target: "recorder"
        function toggle(): void { root.toggle() }
        function panel(): void { root.togglePanel() }
        function show(): void { root.openPanel() }
        function hide(): void { root.hidePanel() }
        function start(): void { root.start() }
        function stop(): void { root.stop() }
        function window(): void { root.start("window") }
        function workspace(): void { root.start("workspace") }
        function region(): void { root.start("region") }
        function screen(): void { root.start("screen") }
    }
}
