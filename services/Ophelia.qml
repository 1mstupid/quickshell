pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "data"
import "OpheliaParse.js" as OpheliaParse
import "OpheliaLoop.js" as OpheliaLoop

// Ophelia: Lumin's lightweight AI assistant service backed by `agy -p`.
// Runs a single request at a time in the background so you can keep working
// while the center notch shows `Thinking`. Keeps a session history feed for
// `OpheliaPanel`, auto-dismisses the bar's `Ready` banner after 15 seconds,
// executes confirmed or auto-applied reversible skills with unified Undo, and
// supports visual Study Lens captures (`Hint`, `Explain`, `LaTeX`, `Ask`).
Singleton {
    id: root

    property bool busy: false
    property int elapsedSec: 0
    // Live screen-recording + keystroke capture state for `@watch [Ns]` (capped to 60s).
    property bool watching: false
    property int watchTotalSec: 0
    property int watchLeftSec: 0
    property string prompt: ""
    property var result: null
    property string error: ""

    // True when a response finished while OpheliaPanel was closed; auto-clears after 15s.
    property bool unread: false
    // True once the latest action card's mutation (todo/workspaces/action) was applied.
    property bool applied: false
    // Controls visibility of the dedicated `OpheliaPanel` overlay and detached `FloatingWindow`.
    property bool panelOpen: false
    property bool detached: false
    // Shared unsent prompt text preserved when popping out to a window or docking back.
    property string draftText: ""

    // Session conversation feed (newest last, capped to 20 entries):
    //   [{ id, prompt, imagePath, mode, result, error, applied, autoCopied, pinned, muted, time }]
    property var history: []
    property int _nextId: 1

    // Persistent pinned context stored as plain markdown (`- [x]` / `- [ ]`), editable in nvim.
    readonly property string pinsPath: Quickshell.env("HOME") + "/.local/xdg/config/ophelia-context.md"
    property var pins: []
    // Command auto-run policy (`+ prefix` whitelist, `- prefix` blacklist; also accepts JSON).
    readonly property string commandPolicyPath: Quickshell.env("HOME") + "/.local/xdg/config/ophelia-commands.txt"
    property var commandPolicy: ({ allow: [], deny: [] })
    // True while a background compaction pass is distilling old turns into a pinned summary.
    property bool compacting: false
    // Last real token usage reported by `agy --output-format json`, or null.
    property var lastUsage: null

    // Multi-item attachments tray queued for the next prompt:
    //   [{ id, kind: "image"|"file"|"clip", label, path, text, tokens, temp }]
    property var attachments: []
    property int _nextAttId: 1
    // Study Lens capture state for screenshot vision queries.
    property string lensImagePath: ""
    property string lensMode: ""
    property string lensCustomPrompt: ""
    property bool lensAutoCopied: false
    readonly property bool isLensRun: lensMode !== ""

    // Unified undo record for the last applied reversible mutation:
    //   { kind: "workspaces", moves: [...] }
    //   { kind: "planner", snapshot: "<planner.json>" }
    //   { kind: "action", restore: [{ target, value }] }
    property var lastUndo: null
    readonly property bool canUndo: lastUndo !== null
    readonly property string undoLabel: !lastUndo ? ""
        : lastUndo.kind === "workspaces" ? "Undo layout"
        : lastUndo.kind === "planner" ? "Undo planner"
        : lastUndo.kind === "todo" ? "Undo tasks"
        : "Undo toggle"

    // Auto-detected Flash model id from `agy models` when `UserSettings.opheliaModel === "auto"`.
    property string detectedFlashModel: ""
    // The model identifier passed to `agy --model` ("" means CLI default).
    readonly property string activeModel: {
        const cfg = (UserSettings.opheliaModel || "").trim()
        if (cfg !== "" && cfg.toLowerCase() !== "auto")
            return cfg
        return detectedFlashModel
    }

    // Signals so `services/` never imports `widgets/`.
    signal runCommandRequested(string command)
    signal screenshotRequested()
    signal pastePlainText(string text)
    signal attachmentNotice(string message)

    // Multi-step sandboxed task loop state (owned by OpheliaLoop.js; QML only spawns processes and shows state).
    property var activeTask: null
    property int taskRevision: 0
    property bool bwrapAvailable: false
    readonly property bool waitingForUser: {
        taskRevision
        return activeTask !== null && (activeTask.status === "waiting_step_confirm" || activeTask.status === "waiting_act_confirm")
    }
    readonly property bool runningStep: {
        taskRevision
        return activeTask !== null && (activeTask.status === "running_step" || activeTask.status === "running_act")
    }
    readonly property bool taskActive: {
        taskRevision
        return activeTask !== null && (
            activeTask.status === "running_model"
            || activeTask.status === "running_step"
            || activeTask.status === "waiting_step_confirm"
            || activeTask.status === "waiting_act_confirm"
            || activeTask.status === "running_act"
        )
    }
    readonly property string activeStepReason: {
        taskRevision
        if (!activeTask)
            return ""
        if (activeTask.status === "waiting_step_confirm" && activeTask.pendingStep)
            return "Confirm: " + (activeTask.pendingStep.reason || activeTask.pendingStep.command)
        if (activeTask.status === "waiting_act_confirm" && activeTask.pendingAct)
            return "Confirm: " + (activeTask.pendingAct.summary || "action")
        if (activeTask.status === "running_step" && activeTask.steps.length > 0)
            return activeTask.steps[activeTask.steps.length - 1].reason || "Running step"
        if (activeTask.status === "running_act" && activeTask.pendingAct)
            return "Running " + (activeTask.pendingAct.activeIndex + 1) + "/" + activeTask.pendingAct.commands.length
        return ""
    }

    // Internal staging for the in-flight request (optional clipboard + file tree + screen + attachments -> agy run).
    property string _pendingPrompt: ""
    property var _pendingWindows: []
    property var _pendingAttachments: []
    property bool _waitClip: false
    property bool _waitFiles: false
    property bool _waitScreen: false
    property bool _waitStage: false
    property bool _waitWatch: false
    property string _clipText: ""
    property string _filesText: ""
    property string _screenPath: ""
    property string _watchPath: ""
    property string _watchKeysPath: ""
    property string _watchKeysText: ""
    property int _watchKeysCount: 0
    property string _watchPidFile: ""
    property int _watchDuration: 0
    property string _watchErr: ""
    property bool _watchProcExited: false
    property bool _watchStdoutDone: false
    property int _watchExitCode: 0
    property var _stagedInline: []
    property var _stagedMedia: []
    property var _tempPaths: []
    property bool _agyLaunched: false
    property bool _hadOutput: false
    readonly property string _home: Quickshell.env("HOME")

    // Builds the compact in-memory snapshot of live Planner state + active focus timer.
    function captureStudyContext() {
        const activeFocus = TaskFocus.active
            ? (TaskFocus.title + " (" + Math.floor(TaskFocus.elapsedMs / 60000) + "m" + (TaskFocus.paused ? ", paused" : "") + ")")
            : ""
        return OpheliaParse.formatStudyContext({
            currentBlock: Planner.currentBlockTitle,
            activeFocus: activeFocus,
            plannerState: Planner.state,
            today: Planner.today
        })
    }

    // Estimated tokens for the current Planner state snapshot (zero disk I/O).
    readonly property int studyContextTokens: {
        Planner.revision
        return OpheliaParse.estimateTokens(
            OpheliaParse.formatStudyContext({
                currentBlock: Planner.currentBlockTitle,
                activeFocus: TaskFocus.active ? TaskFocus.title : "",
                plannerState: Planner.state,
                today: Planner.today
            })
        )
    }

    // Computes live token breakdown for OpheliaPanel's Context Strip and Drawer.
    function contextStats(draft, willClip, willFiles, willWindows, willScreen, willStudy) {
        return OpheliaParse.computeContextStats({
            budgetK: UserSettings.opheliaContextBudget,
            memoryEnabled: UserSettings.opheliaMemory,
            pins: pins,
            history: history,
            draft: draft || "",
            willClip: !!willClip,
            willFiles: !!willFiles,
            willWindows: !!willWindows,
            willScreen: !!willScreen,
            willStudy: !!willStudy,
            studyTokens: studyContextTokens,
            attachments: attachments
        })
    }

    // ── Multi-attachment helpers (drag-drop, Ctrl+V / Ctrl+Shift+V, screenshots) ──
    function _trackTemp(p) {
        if (p && _tempPaths.indexOf(p) < 0)
            _tempPaths = _tempPaths.concat([p])
    }

    function attachFile(rawPath) {
        const p = OpheliaParse.decodeFileUrl(rawPath)
        if (!p)
            return false
        if (attachments.some(a => a.path === p))
            return false
        const isImg = OpheliaParse.isImageFile(p)
        const isMedia = OpheliaParse.isMediaOrPdf(p)
        const att = {
            id: _nextAttId++,
            kind: isImg ? "image" : "file",
            label: OpheliaParse.basenameOf(p),
            path: p,
            text: "",
            tokens: isMedia ? 750 : 600,
            temp: false
        }
        attachments = attachments.concat([att])
        Sounds.play("slide")
        return true
    }

    function attachFiles(urls) {
        if (!urls || urls.length === 0)
            return 0
        let added = 0
        for (let i = 0; i < urls.length; i++) {
            if (attachFile(String(urls[i])))
                added++
        }
        return added
    }

    function attachImage(path, customLabel, isTemp) {
        if (!path)
            return false
        if (attachments.some(a => a.path === path))
            return false
        if (isTemp)
            _trackTemp(path)
        const att = {
            id: _nextAttId++,
            kind: "image",
            label: customLabel || OpheliaParse.basenameOf(path),
            path: path,
            text: "",
            tokens: 750,
            temp: !!isTemp
        }
        attachments = attachments.concat([att])
        Sounds.play("slide")
        return true
    }

    function attachClipText(text) {
        const clean = String(text || "").trim()
        if (clean === "")
            return false
        const lines = clean.split("\n").length
        const tok = OpheliaParse.estimateTokens(clean.slice(0, 12000))
        const label = lines > 1 ? ("Clip (" + lines + "L)") : "Clip"
        const att = {
            id: _nextAttId++,
            kind: "clip",
            label: label,
            path: "",
            text: clean.slice(0, 12000),
            tokens: tok,
            temp: false
        }
        attachments = attachments.concat([att])
        Sounds.play("slide")
        return true
    }

    function removeAttachment(id) {
        attachments = attachments.filter(a => a.id !== id)
        Sounds.play("slide")
    }

    function clearAttachments() {
        attachments = []
    }

    // Smart Wayland paste for OpheliaPanel (`Ctrl+V` / `Ctrl+Shift+V`):
    //   - Copied files (`text/uri-list`) -> attached as file/image chips
    //   - Copied image (`image/png` etc.) -> saved to `/tmp/ophelia-paste-*.png` and attached
    //   - Long/multiline text (or always on `forceChip` / `Ctrl+Shift+V`) -> attached as a Clip chip
    //   - Short single-line text on regular `Ctrl+V` -> emitted via `pastePlainText` into the input box
    function pasteFromClipboard(forceChip) {
        if (pasteProc.running)
            return
        const stamp = Date.now()
        const imgOut = "/tmp/ophelia-paste-" + stamp + ".png"
        pasteProc.forceChip = !!forceChip
        pasteProc.imgOut = imgOut
        pasteProc.command = [
            "sh", "-c",
            'img="$1"; types="$(timeout 2 wl-paste --list-types 2>/dev/null)"; '
            + 'if printf "%s\n" "$types" | grep -qx "text/uri-list"; then '
            + '  printf "URIS\n"; timeout 2 wl-paste --type text/uri-list 2>/dev/null; '
            + 'elif printf "%s\n" "$types" | grep -qE "^image/(png|jpeg|webp)$"; then '
            + '  mime="$(printf "%s\n" "$types" | grep -E "^image/(png|jpeg|webp)$" | head -n1)"; '
            + '  if timeout 2 wl-paste --type "$mime" > "$img" 2>/dev/null && [ -s "$img" ]; then '
            + '    printf "IMAGE\n%s\n" "$img"; '
            + '  fi; '
            + 'else '
            + '  printf "TEXT\n"; timeout 2 wl-paste --no-newline 2>/dev/null; '
            + 'fi',
            "sh", imgOut
        ]
        pasteProc.running = true
    }

    // Active `[x]` pin strings sent with every prompt.
    function activePinTexts() {
        return pins.filter(p => p && p.enabled && p.text).map(p => p.text)
    }

    // Turns selected to ride along in multi-turn memory, within the configured token budget.
    function selectedTurns() {
        if (!UserSettings.opheliaMemory)
            return []
        const budgetTok = Math.max(1000, Math.round((UserSettings.opheliaContextBudget || 12) * 1000))
        const pinsTok = OpheliaParse.estimateTokens(activePinTexts().join("\n"))
        const maxTurnBudget = Math.max(500, budgetTok - 380 - pinsTok - 600)
        return OpheliaParse.selectHistoryTurns(history, maxTurnBudget)
    }

    // Pin file mutations (synced atomically to ~/.local/xdg/config/ophelia-context.md).
    function _writePins(next) {
        pins = next
        pinsFile.setText(OpheliaParse.serializePins(next))
    }

    function addPin(text) {
        const clean = String(text || "").trim().replace(/\r?\n/g, " ")
        if (clean === "")
            return false
        _writePins(pins.concat([{ text: clean, enabled: true }]))
        Sounds.play("done")
        return true
    }

    function togglePin(idx) {
        if (idx < 0 || idx >= pins.length)
            return
        const next = pins.map((p, i) => i === idx ? { text: p.text, enabled: !p.enabled } : p)
        _writePins(next)
        Sounds.play("toggle")
    }

    function removePin(idx) {
        if (idx < 0 || idx >= pins.length)
            return
        const next = pins.filter((_, i) => i !== idx)
        _writePins(next)
        Sounds.play("slide")
    }

    function openPinsInNvim() {
        if (pins.length === 0)
            pinsFile.setText(OpheliaParse.serializePins([]))
        UserSettings.openInEditor(pinsPath)
    }

    // Initializes ophelia-commands.txt with noclobber (never overwrites existing edits) and opens it in nvim.
    function openCommandPolicyInNvim() {
        UserSettings.openInEditor(commandPolicyPath, OpheliaParse.defaultCommandPolicyText())
    }

    // Runs an allowed or explicitly confirmed command in $HOME and attaches combined output to the entry.
    function _runCommandInShell(cmd, entryId) {
        if (autoCmdProc.running)
            autoCmdProc.running = false
        autoCmdProc.entryId = entryId
        autoCmdProc.gotStdout = false
        autoCmdProc.command = ["timeout", "10", "sh", "-c", 'exec 2>&1; sh -c "$1"', "sh", cmd]
        autoCmdProc.running = true
    }

    // Executes a non-blocked `run`-intent command after the user clicks the confirmation `Run` chip.
    function runEntryCommand(cmd, entryId) {
        const clean = typeof cmd === "string" ? cmd.trim() : ""
        if (clean === "")
            return false
        const check = OpheliaParse.evaluateCommandPolicy(clean, commandPolicy)
        if (check.decision === "blocked")
            return false
        _runCommandInShell(clean, entryId || 0)
        if (entryId) {
            history = history.map(h => h.id === entryId
                ? Object.assign({}, h, { applied: true, cmdRanManually: true, cmdOutput: "" }) : h)
        }
        Sounds.play("done")
        return true
    }

    // Per-turn context controls: pin to preserve across trims/compacts, or mute to drop from context.
    function toggleTurnPin(entryId) {
        history = history.map(h => h.id === entryId
            ? Object.assign({}, h, { pinned: !h.pinned, muted: !h.pinned ? false : h.muted }) : h)
        Sounds.play("toggle")
    }

    function toggleTurnMute(entryId) {
        history = history.map(h => h.id === entryId
            ? Object.assign({}, h, { muted: !h.muted, pinned: !h.muted ? false : h.pinned }) : h)
        Sounds.play("toggle")
    }

    // Mutes all non-pinned turns so Ophelia starts with a fresh context window while keeping pins.
    function dropTurnsFromContext() {
        let changed = false
        history = history.map(h => {
            if (!h.pinned && !h.muted && !h.error && h.result) {
                changed = true
                return Object.assign({}, h, { muted: true })
            }
            return h
        })
        if (changed)
            Sounds.play("slide")
        return changed
    }

    // Distills all non-pinned active turns into one compact pinned memory note, then mutes
    // those raw turns so context shrinks dramatically without losing key decisions.
    function compactContext() {
        if (compacting || compactProc.running)
            return false
        const targets = []
        const ids = []
        for (const h of history) {
            if (!h || h.pinned || h.muted || h.error || !h.result)
                continue
            const txt = OpheliaParse.formatTurnForContext(h)
            if (txt) {
                targets.push({ text: txt })
                ids.push(h.id)
            }
        }
        if (targets.length === 0)
            return false
        compacting = true
        compactProc.targetIds = ids
        const promptText = OpheliaParse.buildCompactPrompt(targets)
        const cmd = ["timeout", "30"].concat(OpheliaParse.buildAgyArgs(promptText, root.activeModel))
        compactProc.command = cmd
        compactProc.running = true
        return true
    }

    // Captures a compact snapshot of placed Hyprland windows for workspace organizing.
    function captureWindows() {
        if (typeof Hyprland === "undefined" || !Hyprland.toplevels)
            return []
        const list = Hyprland.toplevels.values || []
        const out = []
        for (const t of list) {
            if (!t.workspace)
                continue
            const ipc = t.lastIpcObject ?? {}
            const addr = ipc.address ?? t.address
            if (!addr)
                continue
            out.push({
                address: String(addr),
                appId: ipc.class || t.wayland?.appId || "",
                title: t.title || "",
                workspace: String(t.workspace.name ?? t.workspace.id ?? "")
            })
        }
        return out
    }

    // Starts a new Ophelia request, consuming any queued attachments (files, images, clipboard
    // snippets) plus automatic `@clip`, file tree, and `@screen` context when relevant.
    function ask(rawPrompt) {
        const clean = OpheliaParse.stripPrefix(rawPrompt)
        const queued = attachments.slice()
        if (clean === "" && queued.length === 0)
            return
        cancel()
        if (!bwrapAvailable && !bwrapProbe.running)
            bwrapProbe.running = true
        attachments = []
        lensMode = ""
        lensCustomPrompt = ""
        lensAutoCopied = false
        const watchReq = OpheliaParse.parseWatchRequest(clean)
        prompt = clean !== "" ? clean : ("Analyze " + queued.map(a => a.label).join(", "))
        result = null
        error = ""
        unread = false
        unreadTimer.stop()
        applied = false
        busy = true
        elapsedSec = 0

        _pendingPrompt = watchReq ? watchReq.instruction : prompt
        _pendingWindows = OpheliaParse.needsWindows(_pendingPrompt) ? captureWindows() : []
        _pendingAttachments = queued
        _clipText = ""
        _filesText = ""
        _screenPath = ""
        _watchPath = ""
        _watchKeysPath = ""
        _watchKeysText = ""
        _watchKeysCount = 0
        _watchPidFile = ""
        _watchDuration = watchReq ? watchReq.seconds : 0
        _watchErr = ""
        _watchProcExited = false
        _watchStdoutDone = false
        _watchExitCode = 0
        _stagedInline = []
        _stagedMedia = []
        _agyLaunched = false

        _waitClip = OpheliaParse.needsClipboard(_pendingPrompt)
        const roots = UserSettings.opheliaFileTree
            ? OpheliaParse.parseFileRoots(UserSettings.opheliaFileRoots, _home) : []
        _waitFiles = UserSettings.opheliaFileTree && roots.length > 0 && OpheliaParse.needsFiles(_pendingPrompt)
        // Skip redundant static @screen capture when @watch is already recording video.
        _waitWatch = watchReq !== null
        _waitScreen = !_waitWatch && UserSettings.opheliaScreenVision && OpheliaParse.needsScreen(_pendingPrompt)

        if (_waitWatch) {
            watching = true
            watchTotalSec = watchReq.seconds
            watchLeftSec = watchReq.seconds
            // Hide OpheliaPanel before recording so it doesn't cover the bug being reproduced.
            panelOpen = false
            watchDelay.restart()
        } else {
            elapsedTimer.restart()
        }

        // Separate in-memory clipboard chips from filesystem attachments that need staging
        const fileAtts = []
        for (const a of queued) {
            if (a.kind === "clip" && a.text)
                _stagedInline.push({ label: a.label, content: a.text })
            else if (a.path)
                fileAtts.push(a)
        }
        _waitStage = fileAtts.length > 0

        if (_waitClip)
            clipProc.running = true
        if (_waitFiles) {
            const depth = String(Math.max(1, Math.min(5, Math.round(UserSettings.opheliaFileDepth))))
            filesProc.command = [
                "sh", "-c",
                "depth=\"$1\"; shift; "
                + "for p in \"$@\"; do "
                + "  if [ -d \"$p\" ]; then "
                + "    timeout 2 fd --max-depth \"$depth\" --max-results 150 --color never --absolute-path -- . \"$p\" 2>/dev/null; "
                + "  fi; "
                + "done | head -n 150",
                "sh", depth
            ].concat(roots)
            filesProc.running = true
        }
        if (_waitScreen) {
            const mon = Hyprland.focusedMonitor?.name || Quickshell.screens[0]?.name || ""
            const outPath = "/tmp/ophelia-screen-" + Date.now() + ".png"
            _trackTemp(outPath)
            screenProc.outPath = outPath
            screenProc.command = mon !== ""
                ? ["timeout", "3", "grim", "-l", "1", "-o", mon, outPath]
                : ["timeout", "3", "grim", "-l", "1", outPath]
            screenProc.running = true
        }
        if (_waitStage) {
            // Stage text/code files inline and copy images/PDFs into /tmp so `agy`'s read_file
            // can read them cleanly regardless of where they live on disk.
            const payload = JSON.stringify(fileAtts.map(a => ({
                label: a.label,
                path: a.path,
                media: OpheliaParse.isMediaOrPdf(a.path),
                ext: OpheliaParse.extOf(a.path)
            })))
            const py = [
                "import json, os, shutil, sys, time",
                "items = json.loads(sys.argv[1])",
                "stamp = str(int(time.time() * 1000))",
                "inline, media = [], []",
                "for i, it in enumerate(items):",
                "    p = it['path']",
                "    if not os.path.isfile(p): continue",
                "    if it['media']:",
                "        if p.startswith('/tmp/ophelia-'):",
                "            media.append(p)",
                "        else:",
                "            dst = f'/tmp/ophelia-att-{stamp}-{i}.{it[\"ext\"]}'",
                "            shutil.copy2(p, dst)",
                "            media.append(dst)",
                "    else:",
                "        try:",
                "            with open(p, 'rb') as f: raw = f.read(14000)",
                "            if b'\\x00' in raw[:1024]: continue",
                "            inline.append({'label': it['label'], 'content': raw.decode('utf-8', 'replace')})",
                "        except Exception: pass",
                "print(json.dumps({'inline': inline, 'media': media}))"
            ].join("\n")
            stageProc.command = ["python3", "-I", "-c", py, payload]
            stageProc.running = true
        }
        if (!_waitClip && !_waitFiles && !_waitScreen && !_waitStage && !_waitWatch)
            _launchAgy()
    }

    // Launches GPU-accelerated video-only `gpu-screen-recorder` (via XDPH portal + lumin-share-picker)
    // and evdev keystroke capture (`scripts/watch_keys.py`) in sync after OpheliaPanel finishes hiding.
    function _startWatchCapture() {
        if (!busy || !_waitWatch)
            return
        const mon = Hyprland.focusedMonitor?.name || Quickshell.screens[0]?.name || ""
        const stamp = Date.now()
        const outPath = "/tmp/ophelia-watch-" + stamp + ".mp4"
        const keysPath = "/tmp/ophelia-watch-" + stamp + ".keys.txt"
        const pidFile = "/tmp/ophelia-watch-" + stamp + ".pid"
        const keyScript = Quickshell.shellDir + "/scripts/watch_keys.py"
        _watchPath = outPath
        _watchKeysPath = keysPath
        _watchKeysText = ""
        _watchKeysCount = 0
        _watchPidFile = pidFile
        _watchErr = ""
        _watchProcExited = false
        _watchStdoutDone = false
        _watchExitCode = 0
        _trackTemp(outPath)
        _trackTemp(keysPath)
        _trackTemp(pidFile)

        // Video-only 720p @ 10fps via gpu-screen-recorder (portal + lumin-share-picker for zero-popup,
        // zero-root capture). Keystroke telemetry runs alongside it so both start/stop in sync,
        // writes the export to `keysPath`, and prints it to stdout for Ophelia once both finish.
        const script = [
            'out="$1"; dur="$2"; pidfile="$3"; mon="$4"; keysout="$5"; keyscript="$6"; handoff="$7"',
            'if ! command -v gpu-screen-recorder >/dev/null 2>&1; then',
            '  echo "gpu-screen-recorder not found in PATH" >&2; exit 127',
            'fi',
            'if [ -n "$mon" ]; then',
            '  printf "ts=%s\\nkind=screen\\nclass=%s\\n" "$(date +%s)" "$mon" > "$handoff"',
            'fi',
            'kpid=""',
            'if [ -f "$keyscript" ]; then',
            '  python3 -I "$keyscript" "$keysout" "$dur" >/dev/null 2>&1 &',
            '  kpid=$!',
            'fi',
            'gpu-screen-recorder -w portal -f 10 -q medium -c mp4 -pixfmt yuv420 -cursor yes -s 1280x720 -o "$out" >/dev/null &',
            'pid=$!',
            'printf "%s %s\\n" "$pid" "$kpid" > "$pidfile"',
            '(sleep "$dur"; kill -INT "$pid" 2>/dev/null; [ -n "$kpid" ] && kill -TERM "$kpid" 2>/dev/null) &',
            'killer=$!',
            'wait "$pid"',
            'rc=$?',
            '[ -n "$kpid" ] && kill -TERM "$kpid" 2>/dev/null',
            '[ -n "$kpid" ] && wait "$kpid" 2>/dev/null',
            'kill "$killer" 2>/dev/null',
            'rm -f "$pidfile" "$handoff"',
            '[ -s "$keysout" ] && cat "$keysout"',
            '[ -s "$out" ] && exit 0 || exit "${rc:-1}"'
        ].join("\n")

        watchProc.command = [
            "sh", "-c", script, "sh",
            outPath, String(_watchDuration), pidFile, mon, keysPath, keyScript, Recorder.xdphHandoffFile
        ]
        watchProc.running = true
        watchCountdown.restart()
        Sounds.play("toggle")
    }

    // Stops an active `@watch` recording (video + keystroke capture) early and sends both to Ophelia.
    function stopWatchEarly() {
        if (!watching || !_waitWatch || !watchProc.running || _watchPidFile === "")
            return
        Sounds.play("slide")
        Quickshell.execDetached([
            "sh", "-c",
            'read -r pid kpid < "$1" 2>/dev/null; [ -n "$pid" ] && kill -INT "$pid" 2>/dev/null; [ -n "$kpid" ] && kill -TERM "$kpid" 2>/dev/null',
            "sh", _watchPidFile
        ])
    }

    // Finalizes `@watch` once both the process exit code and stdout keystroke export have arrived.
    function _maybeFinishWatch() {
        if (!_waitWatch || !_watchProcExited || !_watchStdoutDone)
            return
        watchCountdown.stop()
        _waitWatch = false
        watching = false
        watchLeftSec = 0
        _watchPidFile = ""
        if (_watchExitCode === 0 && _watchPath !== "") {
            elapsedSec = 0
            elapsedTimer.restart()
            _launchAgy()
        } else {
            const errLine = _watchErr.trim().split("\n").filter(Boolean).pop()
            _watchPath = ""
            _watchKeysPath = ""
            _watchKeysText = ""
            _watchKeysCount = 0
            _finish(null, "Watch failed: " + (errLine || ("gpu-screen-recorder exited (" + _watchExitCode + ")")))
        }
    }

    // Starts a visual Study Lens request on a cropped `/tmp/ophelia-shot-*.png` image.
    function askImage(imagePath, mode, customPrompt) {
        if (!imagePath)
            return
        cancel()
        _pendingAttachments = []
        _screenPath = ""
        _trackTemp(imagePath)

        const m = (mode || "explain").toLowerCase()
        const custom = (customPrompt || "").trim()
        lensImagePath = imagePath
        lensMode = m
        lensCustomPrompt = custom
        lensAutoCopied = false

        const label = m === "hint" ? "Hint · screenshot"
            : m === "latex" ? "LaTeX · screenshot"
            : m === "ask" && custom !== "" ? custom
            : "Explain · screenshot"

        prompt = label
        result = null
        error = ""
        unread = false
        unreadTimer.stop()
        applied = false
        busy = true
        elapsedSec = 0
        elapsedTimer.restart()

        const fullPrompt = OpheliaParse.buildVisionPrompt(imagePath, m, custom, UserSettings.opheliaStyle)
        const cmd = OpheliaParse.buildAgyArgs(fullPrompt, root.activeModel)

        _agyLaunched = true
        _hadOutput = false
        agyProc.command = cmd
        agyProc.running = true
        guard.restart()
    }

    // Re-runs a screenshot in a different Study Lens mode (`hint`, `explain`, `latex`).
    function reanalyzeImage(imagePath, mode) {
        const path = imagePath || lensImagePath
        if (!path)
            return
        askImage(path, mode, "")
    }

    // Launches `agy -p` once all staged context probes (clipboard, file tree, screen, watch, attachments) finish.
    function _launchAgy() {
        if (!busy || _agyLaunched || _waitClip || _waitFiles || _waitScreen || _waitStage || _waitWatch)
            return
        _agyLaunched = true
        if (!isLensRun) {
            activeTask = OpheliaLoop.createTask(_pendingPrompt, { nowMs: Date.now() })
            taskRevision += 1
        }
        _launchLoopModelTurn()
    }

    function _launchLoopModelTurn() {
        if (!busy)
            return
        const now = new Date()
        const today = Qt.formatDate(now, "yyyy-MM-dd")
        const nowTime = Qt.formatTime(now, "HH:mm")
        const studyText = UserSettings.opheliaStudyContext ? captureStudyContext() : ""
        const loopInstr = (!isLensRun && activeTask)
            ? OpheliaLoop.buildLoopInstructions(activeTask, {
                homeDir: _home,
                fileRoots: UserSettings.opheliaFileRoots,
                nowMs: Date.now()
            })
            : ""
        const fullPrompt = OpheliaParse.buildPrompt(_pendingPrompt, {
            today: today,
            nowTime: nowTime,
            pins: activePinTexts(),
            turns: selectedTurns(),
            studyContext: studyText,
            windows: _pendingWindows,
            files: _filesText,
            screenImage: _screenPath,
            watchVideo: _watchPath,
            watchSeconds: _watchDuration,
            watchKeys: _watchKeysText,
            watchKeysPath: _watchKeysPath,
            inlineAttachments: _stagedInline,
            mediaFiles: _stagedMedia,
            clipboard: _clipText,
            style: UserSettings.opheliaStyle,
            loopInstructions: loopInstr
        })

        const cmd = OpheliaParse.buildAgyArgs(fullPrompt, root.activeModel)

        _hadOutput = false
        agyProc.command = cmd
        agyProc.running = true
        guard.restart()
    }

    function _runSandboxStep(command, sandboxed) {
        if (!activeTask)
            return
        guard.stop()
        if (!sandboxed) {
            _spawnStepProcess(["timeout", String(OpheliaLoop.STEP_TIMEOUT_SEC), "sh", "-c", command], false)
            return
        }
        const candidateRoots = OpheliaLoop.resolveSandboxRoots(UserSettings.opheliaFileRoots, _home)
        secretScanProc.pendingCmd = command
        secretScanProc._stdout = ""
        if (candidateRoots.length === 0) {
            const argv = OpheliaLoop.buildBwrapArgs(command, {
                homeDir: _home,
                fileRoots: [],
                secretPaths: [],
                langEnv: Quickshell.env("LANG") || "C.UTF-8"
            })
            _spawnStepProcess(argv, true)
            return
        }
        const scanScript =
            'for d in "$@"; do ' +
            '  if [ -d "$d" ]; then ' +
            '    printf "ROOT\\t%s\\n" "$d"; ' +
            '    fd --hidden --no-ignore --type f --absolute-path --color never ' +
            '      "^(\\.env.*|.*\\.[pP][eE][mM]|.*\\.[kK][eE][yY]|id_.*|\\.git-credentials)$" "$d" 2>/dev/null ' +
            '      | sed "s/^/SEC\\t/"; ' +
            '    fd --hidden --no-ignore --type l --absolute-path --color never ' +
            '      "^(\\.env.*|.*\\.[pP][eE][mM]|.*\\.[kK][eE][yY]|id_.*|\\.git-credentials)$" "$d" 2>/dev/null ' +
            '      | while IFS= read -r lp; do [ -f "$lp" ] && printf "SEC\\t%s\\n" "$lp"; done; ' +
            '  fi; ' +
            'done'
        secretScanProc.command = ["sh", "-c", scanScript, "sh"].concat(candidateRoots)
        secretScanProc.running = true
    }

    function _spawnStepProcess(argv, sandboxed) {
        stepProc.sandboxed = sandboxed
        stepProc.startedMs = Date.now()
        stepProc.outText = ""
        stepProc.errText = ""
        stepProc.exitCode = 0
        stepProc.outDone = false
        stepProc.errDone = false
        stepProc.exited = false
        stepProc.command = argv
        stepProc.running = true
    }

    function _maybeFinishStep() {
        if (!stepProc.exited || !stepProc.outDone || !stepProc.errDone || !activeTask)
            return
        const durationMs = Math.max(0, Date.now() - stepProc.startedMs)
        const out = stepProc.outText || ""
        const err = stepProc.errText || ""

        // If `bwrap` itself failed to start, never run unsandboxed silently — ask the user first.
        if (stepProc.sandboxed && stepProc.exitCode !== 0 && out.trim() === "" && (stepProc.exitCode === 127 || /^\s*bwrap:/i.test(err))) {
            const fb = OpheliaLoop.handleSandboxStartFailure(activeTask, err.trim(), Date.now())
            taskRevision += 1
            if (fb.ok) {
                busy = false
                elapsedTimer.stop()
                Sounds.play("toggle")
                _notifyNeedsUser("Sandbox unavailable — confirm step", fb.pendingStep.reason + "\n" + fb.pendingStep.command)
                return
            }
        }

        const combined = out && err ? (out + (out.endsWith("\n") ? "" : "\n") + err) : (out || err)
        const rec = OpheliaLoop.recordStepResult(activeTask, stepProc.exitCode, combined, durationMs, Date.now())
        taskRevision += 1

        if (rec.next === "ask_model") {
            _launchLoopModelTurn()
        } else if (rec.next === "limit") {
            _finish(rec.result, "")
        } else {
            _finish(null, rec.error || "step loop error")
        }
    }

    function _runActCommand(cmd) {
        actDrainTimer.stop()
        actProc.outText = ""
        actProc.errText = ""
        actProc.exitCode = 0
        actProc.outDone = false
        actProc.errDone = false
        actProc.exited = false
        actProc.command = ["timeout", String(OpheliaLoop.STEP_TIMEOUT_SEC), "sh", "-c", cmd]
        actProc.running = true
    }

    function _maybeFinishAct(forceDrain) {
        if (!actProc.exited || !activeTask)
            return
        if (!forceDrain && (!actProc.outDone || !actProc.errDone)) {
            if (!actDrainTimer.running)
                actDrainTimer.restart()
            return
        }
        actDrainTimer.stop()
        const out = actProc.outText || ""
        const err = actProc.errText || ""
        const combined = out && err ? (out + (out.endsWith("\n") ? "" : "\n") + err) : (out || err)
        const step = OpheliaLoop.advanceActQueue(activeTask, actProc.exitCode, combined, Date.now())
        taskRevision += 1
        if (step.next === "run_next") {
            _runActCommand(step.command)
        } else if (step.next === "done") {
            _finish(step.result, "")
        } else {
            _finish(null, step.error || "command failed")
        }
    }

    function _notifyNeedsUser(title, body) {
        if (!panelOpen) {
            unread = true
            unreadTimer.stop()
            if (UserSettings.opheliaNotify)
                Quickshell.execDetached(["notify-send", "-a", "Ophelia", title || "Ophelia needs confirmation", body || ""])
        }
    }

    // Confirms a waiting sandbox step or `act` command list (enforces 500ms stray-Enter guard).
    function confirmActiveTask() {
        if (!activeTask)
            return { ok: false, reason: "no_task" }
        const now = Date.now()
        if (activeTask.status === "waiting_step_confirm") {
            const res = OpheliaLoop.approvePendingStep(activeTask, now)
            taskRevision += 1
            if (!res.ok)
                return res
            busy = true
            elapsedTimer.restart()
            Sounds.play("done")
            _runSandboxStep(res.command, res.sandboxed)
            return { ok: true, kind: "step" }
        }
        if (activeTask.status === "waiting_act_confirm") {
            const res = OpheliaLoop.startActExecution(activeTask, now)
            taskRevision += 1
            if (!res.ok)
                return res
            busy = true
            elapsedTimer.restart()
            Sounds.play("done")
            _runActCommand(res.command)
            return { ok: true, kind: "act" }
        }
        return { ok: false, reason: "not_waiting" }
    }

    function _handleLoopTurn(turn) {
        if (!activeTask)
            return
        const next = OpheliaLoop.applyModelTurn(activeTask, turn, {
            autoRunSteps: UserSettings.opheliaAutoCommands,
            bwrapAvailable: root.bwrapAvailable,
            evaluatePolicy: cmd => OpheliaParse.evaluateCommandPolicy(cmd, commandPolicy)
        }, Date.now())
        taskRevision += 1

        if (next.action === "run_step") {
            _runSandboxStep(next.command, next.sandboxed)
        } else if (next.action === "confirm_step") {
            busy = false
            elapsedTimer.stop()
            guard.stop()
            Sounds.play("toggle")
            _notifyNeedsUser("Ophelia needs confirmation", (next.reason || "Run step") + "\n" + next.command)
        } else if (next.action === "confirm_act") {
            busy = false
            elapsedTimer.stop()
            guard.stop()
            Sounds.play("done")
            const first = next.pendingAct.commands.length > 0 ? next.pendingAct.commands[0].command : ""
            _notifyNeedsUser(next.pendingAct.summary || "Ophelia needs confirmation", first)
        } else if (next.action === "finish" || next.action === "limit") {
            _finish(next.result, "")
        } else {
            _finish(null, next.error || "invalid loop reply")
        }
    }

    // Cancels any running watch capture, context probe, sandbox step, or agy request without losing session history.
    function cancel() {
        guard.stop()
        elapsedTimer.stop()
        watchDelay.stop()
        watchCountdown.stop()
        actDrainTimer.stop()
        if (activeTask) {
            OpheliaLoop.stopTask(activeTask, Date.now())
            activeTask = null
            taskRevision += 1
        }
        if (secretScanProc.running)
            secretScanProc.running = false
        if (stepProc.running)
            stepProc.running = false
        if (actProc.running)
            actProc.running = false
        if (_watchPidFile !== "") {
            Quickshell.execDetached([
                "sh", "-c",
                'read -r pid kpid < "$1" 2>/dev/null; [ -n "$pid" ] && kill -INT "$pid" 2>/dev/null; [ -n "$kpid" ] && kill -TERM "$kpid" 2>/dev/null; rm -f "$1" "$2" "$3" "$4"',
                "sh", _watchPidFile, _watchPath, _watchKeysPath, Recorder.xdphHandoffFile
            ])
        }
        _waitClip = false
        _waitFiles = false
        _waitScreen = false
        _waitStage = false
        _waitWatch = false
        watching = false
        watchTotalSec = 0
        watchLeftSec = 0
        _watchPath = ""
        _watchKeysPath = ""
        _watchKeysText = ""
        _watchKeysCount = 0
        _watchPidFile = ""
        _watchDuration = 0
        _watchErr = ""
        _watchProcExited = false
        _watchStdoutDone = false
        _watchExitCode = 0
        if (clipProc.running)
            clipProc.running = false
        if (filesProc.running)
            filesProc.running = false
        if (screenProc.running)
            screenProc.running = false
        if (stageProc.running)
            stageProc.running = false
        if (watchProc.running)
            watchProc.running = false
        if (agyProc.running)
            agyProc.running = false
        busy = false
        elapsedSec = 0
    }

    function markRead() {
        unread = false
        unreadTimer.stop()
    }

    function openPanel() {
        markRead()
        detached = false
        panelOpen = true
    }

    function closePanel() {
        panelOpen = false
    }

    function togglePanel() {
        if (panelOpen) closePanel()
        else openPanel()
    }

    function openWindow() {
        markRead()
        panelOpen = false
        detached = true
    }

    function closeWindow() {
        detached = false
    }

    function toggleWindow() {
        if (detached) closeWindow()
        else openWindow()
    }

    function detach() {
        markRead()
        panelOpen = false
        detached = true
        Sounds.play("open")
    }

    function dock() {
        detached = false
        openPanel()
    }

    function toggleDetach() {
        if (detached) dock()
        else detach()
    }

    // Called by Bar.qml / OpheliaModule.qml when clicking the center notch takeover.
    function openInLauncher() {
        if (detached) markRead()
        else openPanel()
    }

    // Closes OpheliaPanel and waits for its exit morph before freezing the screen with grim.
    function startScreenshot() {
        panelOpen = false
        shotDelay.restart()
    }

    // Hands a shell command to AppLauncher's `>` run mode for inspection before executing.
    function loadCommandToLauncher(cmd) {
        if (!cmd)
            return
        panelOpen = false
        runCommandRequested(cmd)
    }

    // Clears session history while preserving a recoverable undo snapshot (Ctrl+Z).
    function clear() {
        cancel()
        const hadContent = history.length > 0 || result !== null || attachments.length > 0
        if (hadContent) {
            // If overwriting a prior cleared snapshot, clean up its deferred temp files first.
            if (lastUndo && lastUndo.kind === "clear" && lastUndo.tempPaths && lastUndo.tempPaths.length > 0)
                Quickshell.execDetached(["rm", "-f"].concat(lastUndo.tempPaths))
            lastUndo = {
                kind: "clear",
                history: history.slice(),
                attachments: attachments.slice(),
                prompt: prompt,
                result: result,
                error: error,
                applied: applied,
                lensImagePath: lensImagePath,
                lensMode: lensMode,
                lensCustomPrompt: lensCustomPrompt,
                tempPaths: _tempPaths.slice(),
                entryId: 0
            }
        } else {
            const paths = _tempPaths.slice()
            if (_screenPath && paths.indexOf(_screenPath) < 0)
                paths.push(_screenPath)
            if (_watchPath && paths.indexOf(_watchPath) < 0)
                paths.push(_watchPath)
            if (_watchKeysPath && paths.indexOf(_watchKeysPath) < 0)
                paths.push(_watchKeysPath)
            if (paths.length > 0)
                Quickshell.execDetached(["rm", "-f"].concat(paths))
        }
        _tempPaths = []
        history = []
        attachments = []
        lensImagePath = ""
        _screenPath = ""
        lensMode = ""
        lensCustomPrompt = ""
        lensAutoCopied = false
        prompt = ""
        result = null
        error = ""
        markRead()
        applied = false
    }

    // Copies the text (or command) from `res` (defaults to the latest result).
    function copyResult(res) {
        const target = res || result
        if (!target)
            return false
        const text = target.kind === "command" ? (target.command || target.answer) : target.answer
        if (!text)
            return false
        Quickshell.execDetached(["wl-copy", "--", text])
        Sounds.play("done")
        return true
    }

    function copyAnswer() {
        return copyResult(result)
    }

    // Updates `applied` flag on the matching history entry so the card reflects state immediately.
    function _markHistoryApplied(entryId, val) {
        if (!entryId)
            return
        history = history.map(h => h.id === entryId ? Object.assign({}, h, { applied: val }) : h)
    }

    // Atomically commits projects, milestones, tasks/subtasks, and events to Planner with snapshot Undo.
    function applyPlanner(res, entryId) {
        const target = res || result
        if (!target || target.kind !== "planner" || !target.planner)
            return false
        if (!res && applied)
            return false
        const outcome = Planner.applyBatch(target.planner)
        if (!outcome || !outcome.ok)
            return false
        lastUndo = { kind: "planner", snapshot: outcome.prevJson, entryId: entryId || 0 }
        if (!res || res === result)
            applied = true
        if (entryId) {
            history = history.map(h => h.id === entryId
                ? Object.assign({}, h, {
                    applied: true,
                    plannerTab: outcome.primaryTab || "today",
                    plannerProjectId: outcome.primaryProjectId || "",
                    plannerGoalId: outcome.primaryGoalId || ""
                }) : h)
        }
        Sounds.play("done")
        return true
    }

    // Backward-compatible alias
    function applyTodos(res, entryId) {
        return applyPlanner(res, entryId)
    }

    // Applies Hyprland workspace moves in one atomic `hyprctl eval` call with Undo snapshot.
    function applyWorkspaces(res, entryId) {
        const target = res || result
        if (!target || target.kind !== "workspaces" || target.moves.length === 0)
            return false
        if (!res && applied)
            return false
        const lua = OpheliaParse.buildMoveLua(target.moves)
        if (lua === "")
            return false
        const snap = target.moves
            .filter(m => m.fromWorkspace !== "")
            .map(m => ({ address: m.address, workspace: m.fromWorkspace, label: m.label }))
        lastUndo = snap.length > 0 ? { kind: "workspaces", moves: snap, entryId: entryId || 0 } : null
        Quickshell.execDetached(["hyprctl", "eval", lua])
        if (!res || res === result)
            applied = true
        _markHistoryApplied(entryId, true)
        Sounds.play("done")
        return true
    }

    // Applies whitelisted reversible Lumin shell toggles and snapshots previous states for Undo.
    function applyActions(res, entryId) {
        const target = res || result
        if (!target || target.kind !== "action" || !target.actions || target.actions.length === 0)
            return false
        if (!res && applied)
            return false
        const restore = []
        for (const a of target.actions) {
            if (a.target === "nightLight") {
                restore.push({ target: "nightLight", value: Power.nightLight })
                Power.setNightLight(a.value)
            } else if (a.target === "caffeine") {
                restore.push({ target: "caffeine", value: Power.caffeine })
                Power.setCaffeine(a.value)
            } else if (a.target === "dnd") {
                restore.push({ target: "dnd", value: Notifications.muted })
                Notifications.muted = a.value
            } else if (a.target === "powerProfile") {
                restore.push({ target: "powerProfile", value: Power.profile })
                Power.setProfile(a.value)
            } else if (a.target === "pomodoro") {
                const prev = Pomodoro.running ? "running" : Pomodoro.paused ? "paused" : "idle"
                restore.push({ target: "pomodoro", value: prev })
                if (a.value === "start") Pomodoro.start()
                else if (a.value === "pause") Pomodoro.pause()
                else if (a.value === "resume") Pomodoro.resume()
                else if (a.value === "stop") Pomodoro.stop()
                else if (a.value === "toggle") Pomodoro.toggle()
            }
        }
        lastUndo = restore.length > 0 ? { kind: "action", restore: restore, entryId: entryId || 0 } : null
        if (!res || res === result)
            applied = true
        _markHistoryApplied(entryId, true)
        Sounds.play("done")
        return true
    }

    // Reverts the last applied reversible mutation (workspaces, todo additions, or shell toggles).
    function undoLast() {
        if (!lastUndo)
            return false
        const u = lastUndo
        lastUndo = null
        if (u.kind === "workspaces") {
            const lua = OpheliaParse.buildMoveLua(u.moves)
            if (lua === "")
                return false
            Quickshell.execDetached(["hyprctl", "eval", lua])
        } else if (u.kind === "planner") {
            if (!Planner.restoreSnapshot(u.snapshot))
                return false
        } else if (u.kind === "action") {
            for (let i = u.restore.length - 1; i >= 0; i--) {
                const r = u.restore[i]
                if (r.target === "nightLight") Power.setNightLight(r.value)
                else if (r.target === "caffeine") Power.setCaffeine(r.value)
                else if (r.target === "dnd") Notifications.muted = r.value
                else if (r.target === "powerProfile") Power.setProfile(r.value)
                else if (r.target === "pomodoro") {
                    if (r.value === "idle") Pomodoro.stop()
                    else if (r.value === "paused") Pomodoro.pause()
                    else if (r.value === "running") {
                        if (Pomodoro.paused) Pomodoro.resume()
                        else Pomodoro.start()
                    }
                }
            }
        } else if (u.kind === "clear") {
            history = u.history || []
            attachments = u.attachments || []
            prompt = u.prompt || ""
            result = u.result || null
            error = u.error || ""
            applied = !!u.applied
            lensImagePath = u.lensImagePath || ""
            lensMode = u.lensMode || ""
            lensCustomPrompt = u.lensCustomPrompt || ""
            _tempPaths = u.tempPaths || []
            Sounds.play("slide")
            return true
        }
        applied = false
        _markHistoryApplied(u.entryId, false)
        Sounds.play("slide")
        return true
    }

    // Vault folder where saved Ophelia notes land (`[journal] dir` in config.toml, "~" expanded).
    readonly property string vaultDir: {
        const d = Config.data.journal?.dir
        const s = typeof d === "string" && d !== "" ? d : "~/Documents/Vaults/personal"
        return s.startsWith("~/") ? _home + s.slice(1) : s
    }

    // Saves a reply as a timestamped markdown note in vaultDir.
    function saveEntryToVault(entryPrompt, entryResult) {
        const res = entryResult || result
        if (!res)
            return ""
        const t = new Date()
        const pad = n => String(n).padStart(2, "0")
        const fileName = "ophelia_" + pad(t.getDate()) + "_" + pad(t.getMonth() + 1) + "_" + t.getFullYear()
            + "_" + pad(t.getHours()) + pad(t.getMinutes()) + ".md"
        const fullPath = vaultDir + "/" + fileName
        const content = OpheliaParse.formatVaultNote(entryPrompt || prompt, res, Qt.formatDateTime(t, "yyyy-MM-dd HH:mm"))
        Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && printf '%s' \"$2\" > \"$3\"",
                                 "sh", vaultDir, content, fullPath])
        Sounds.play("done")
        return fullPath
    }

    function saveToVault() {
        return saveEntryToVault(prompt, result)
    }

    // Appends a finished exchange to the session feed (capping at 20 entries).
    function _pushHistory(entry) {
        const next = history.concat([entry])
        if (next.length > 20)
            next.shift()
        history = next
    }

    // Finalizes a completed request, records history, auto-applies reversible skills,
    // and notifies + starts the 15s `Ready` bar timer when OpheliaPanel is closed.
    function _finish(parsedResult, errMsg) {
        guard.stop()
        elapsedTimer.stop()
        busy = false
        const entryId = _nextId++
        const stamp = Qt.formatTime(new Date(), "HH:mm")
        const firstImgAtt = _pendingAttachments.find(a => a.kind === "image")
        const img = isLensRun ? lensImagePath : (_screenPath || (firstImgAtt ? firstImgAtt.path : ""))
        const mode = isLensRun ? lensMode : (img !== "" ? "ask" : "")
        const attLabels = _pendingAttachments.map(a => a.label)
        if (_watchPath !== "")
            attLabels.push(_watchKeysCount > 0
                ? ("watch (" + _watchDuration + "s · " + _watchKeysCount + " keys)")
                : ("watch (" + _watchDuration + "s)"))

        const taskSteps = activeTask && Array.isArray(activeTask.steps) ? activeTask.steps.slice() : []
        const taskAct = activeTask && activeTask.pendingAct ? activeTask.pendingAct : null
        const taskLimit = activeTask ? (activeTask.limitReason || "") : ""
        activeTask = null
        taskRevision += 1

        if (errMsg) {
            error = errMsg
            result = null
            _pushHistory({
                id: entryId, prompt: prompt, imagePath: img, mode: mode,
                attLabels: attLabels, result: null, error: errMsg, applied: false,
                autoCopied: false, pinned: false, muted: true, time: stamp,
                createdMs: Date.now(), steps: taskSteps, actInfo: taskAct, limitReason: taskLimit
            })
            if (!panelOpen) {
                unread = true
                unreadTimer.restart()
                if (UserSettings.opheliaNotify)
                    Quickshell.execDetached(["notify-send", "-a", "Ophelia", "-u", "low", "Ophelia error", errMsg])
            }
            return
        }

        error = ""
        if (isLensRun)
            parsedResult.kind = "lens"
        result = parsedResult
        applied = false

        let autoCopied = false
        if (isLensRun && lensMode === "latex" && parsedResult.answer !== "") {
            Quickshell.execDetached(["wl-copy", "--", parsedResult.answer])
            lensAutoCopied = true
            autoCopied = true
        }

        // Only evaluate ophelia-commands.txt when the user asked Ophelia to execute the command (`run: true`).
        // Commands suggested for the user to run themselves (`run: false`) are never auto-run or blocked.
        let cmdDecision = { decision: "", reason: "" }
        if (parsedResult.kind === "command") {
            const wantsRun = OpheliaParse.resolveCommandIntent(prompt, parsedResult)
            parsedResult.run = wantsRun
            if (wantsRun) {
                cmdDecision = OpheliaParse.evaluateCommandPolicy(parsedResult.command, commandPolicy)
                if (cmdDecision.decision === "allow" && !UserSettings.opheliaAutoCommands)
                    cmdDecision = { decision: "confirm", reason: "auto-run disabled in settings" }
            }
        }

        const entry = {
            id: entryId, prompt: prompt, imagePath: img, mode: mode,
            attLabels: attLabels, result: parsedResult, error: "", applied: false,
            autoCopied: autoCopied, pinned: false, muted: false, time: stamp,
            createdMs: Date.now(),
            steps: taskSteps, actInfo: taskAct, limitReason: taskLimit,
            cmdPolicy: cmdDecision.decision, cmdReason: cmdDecision.reason,
            cmdOutput: "", cmdRanManually: false,
            plannerTab: "", plannerProjectId: "", plannerGoalId: ""
        }
        _pushHistory(entry)

        // Auto-apply reversible skills when enabled on the Ophelia settings page, plus
        // commands the user asked Ophelia to run that are explicitly allowed in ophelia-commands.txt.
        let autoRan = false
        let autoRanCmd = false
        if (parsedResult.kind === "workspaces" && UserSettings.opheliaAutoWorkspaces)
            autoRan = applyWorkspaces(parsedResult, entryId)
        else if (parsedResult.kind === "planner" && UserSettings.opheliaAutoTodo)
            autoRan = applyPlanner(parsedResult, entryId)
        else if (parsedResult.kind === "action" && UserSettings.opheliaAutoActions)
            autoRan = applyActions(parsedResult, entryId)
        else if (parsedResult.kind === "command" && parsedResult.run && cmdDecision.decision === "allow") {
            _runCommandInShell(parsedResult.command, entryId)
            _markHistoryApplied(entryId, true)
            autoRanCmd = true
            Sounds.play("done")
        } else
            Sounds.play("done")

        if (!panelOpen) {
            unread = true
            unreadTimer.restart()
            if (UserSettings.opheliaNotify) {
                const title = parsedResult.summary || "Ophelia"
                const rawBody = OpheliaParse.notifyBody(parsedResult)
                const suffix = autoRan ? "Applied · ^z in Ophelia to undo"
                    : autoRanCmd ? "Auto-ran command"
                    : autoCopied ? "Copied to clipboard" : ""
                const body = suffix ? (rawBody + (rawBody ? "\n" : "") + suffix) : rawBody
                Quickshell.execDetached(["notify-send", "-a", "Ophelia", title, body])
            }
        }
    }

    onPanelOpenChanged: {
        if (panelOpen && unread)
            markRead()
    }

    // Auto-dismisses the bar's `Ready` takeover after 15 seconds while keeping the reply in OpheliaPanel.
    Timer {
        id: unreadTimer
        interval: 15000
        onTriggered: root.unread = false
    }

    // Waits for OpheliaPanel's exit animation to finish before `grim` captures the screen.
    Timer {
        id: shotDelay
        interval: Math.round(UserSettings.morphMs) + 60
        onTriggered: root.screenshotRequested()
    }

    // Waits for OpheliaPanel's exit animation to finish before `gpu-screen-recorder` starts `@watch`.
    Timer {
        id: watchDelay
        interval: Math.round(UserSettings.morphMs) + 80
        onTriggered: root._startWatchCapture()
    }

    // Counts down remaining seconds while `@watch` is recording the screen.
    Timer {
        id: watchCountdown
        interval: 1000
        repeat: true
        onTriggered: {
            if (root.watchLeftSec > 0)
                root.watchLeftSec -= 1
        }
    }

    // Counts elapsed seconds while thinking.
    Timer {
        id: elapsedTimer
        interval: 1000
        repeat: true
        onTriggered: root.elapsedSec += 1
    }

    // Kills a hung agy call so future prompts are never permanently blocked.
    Timer {
        id: guard
        // Give video + keystroke analysis at least 90s before timing out so multi-second clips finish reliably.
        interval: Math.max(root._watchPath !== "" ? 90000 : 10000, Math.round(UserSettings.opheliaTimeout * 1000))
        onTriggered: {
            if (agyProc.running) {
                agyProc.running = false
                root._finish(null, "timed out after " + Math.round(interval / 1000) + "s")
            }
        }
    }

    // Reads Wayland clipboard text when the prompt references `@clip`.
    Process {
        id: clipProc
        command: ["timeout", "2", "wl-paste", "--no-newline"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root._waitClip)
                    return
                root._clipText = text
                root._waitClip = false
                root._launchAgy()
            }
        }
        onExited: (code, status) => {
            if (root._waitClip && code !== 0) {
                root._waitClip = false
                root._launchAgy()
            }
        }
    }

    // Fast shallow `fd` scan over configured user folders when the prompt mentions files/media.
    Process {
        id: filesProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root._waitFiles)
                    return
                root._filesText = OpheliaParse.formatFileTree(text, root._home, 150)
                root._waitFiles = false
                root._launchAgy()
            }
        }
        onExited: (code, status) => {
            if (root._waitFiles && code !== 0) {
                root._waitFiles = false
                root._launchAgy()
            }
        }
    }

    // Video-only display recorder + evdev keystroke exporter for `@watch [Ns]`.
    // Finalizes cleanly via SIGINT and transitions seamlessly into Thinking once both finish.
    Process {
        id: watchProc
        stdout: StdioCollector {
            onStreamFinished: {
                root._watchKeysText = text.trim()
                const m = root._watchKeysText.match(/^# Watch Keystroke Export \((\d+) keydowns/)
                root._watchKeysCount = m ? parseInt(m[1], 10) : 0
                root._watchStdoutDone = true
                root._maybeFinishWatch()
            }
        }
        stderr: StdioCollector {
            onStreamFinished: root._watchErr = text
        }
        onExited: (code, status) => {
            root._watchExitCode = code
            root._watchProcExited = true
            root._maybeFinishWatch()
        }
    }

    // Silent focused-monitor capture via `grim` when the prompt asks Ophelia to look at the screen.
    Process {
        id: screenProc
        property string outPath: ""
        onExited: (code, status) => {
            if (!root._waitScreen)
                return
            root._screenPath = code === 0 ? outPath : ""
            root._waitScreen = false
            root._launchAgy()
        }
    }

    // Stages queued file/image/PDF attachments (inlines text files, copies media/PDFs into /tmp).
    Process {
        id: stageProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root._waitStage)
                    return
                try {
                    const parsed = JSON.parse(text)
                    if (Array.isArray(parsed.inline))
                        root._stagedInline = root._stagedInline.concat(parsed.inline)
                    if (Array.isArray(parsed.media)) {
                        for (const p of parsed.media) {
                            if (p.startsWith("/tmp/ophelia-"))
                                root._trackTemp(p)
                            root._stagedMedia.push(p)
                        }
                    }
                } catch (e) {}
                root._waitStage = false
                root._launchAgy()
            }
        }
        onExited: (code, status) => {
            if (root._waitStage && code !== 0) {
                root._waitStage = false
                root._launchAgy()
            }
        }
    }

    // Smart clipboard inspector for `Ctrl+V` and `Ctrl+Shift+V` inside OpheliaPanel.
    Process {
        id: pasteProc
        property bool forceChip: false
        property string imgOut: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const nl = text.indexOf("\n")
                if (nl < 0)
                    return
                const kind = text.slice(0, nl).trim()
                const body = text.slice(nl + 1)
                if (kind === "URIS") {
                    const lines = body.split(/\r?\n/).map(l => l.trim()).filter(l => l && !l.startsWith("#"))
                    const n = root.attachFiles(lines)
                    if (n > 0)
                        root.attachmentNotice("Attached " + n + (n === 1 ? " file" : " files"))
                } else if (kind === "IMAGE") {
                    const p = body.trim()
                    if (p !== "" && root.attachImage(p, "Pasted image", true))
                        root.attachmentNotice("Attached image")
                } else if (kind === "TEXT") {
                    if (body === "")
                        return
                    if (pasteProc.forceChip || body.length > 120 || body.indexOf("\n") >= 0) {
                        if (root.attachClipText(body))
                            root.attachmentNotice("Attached clipboard")
                    } else {
                        root.pastePlainText(body)
                    }
                }
            }
        }
    }

    // Single-flight headless `agy -p` worker. Runs in `/tmp` so agy does not
    // scan the current repo's workspace files or AGENTS.md on quick questions.
    Process {
        id: agyProc
        workingDirectory: "/tmp"
        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.busy)
                    return
                root._hadOutput = true
                const env = OpheliaParse.parseAgyOutput(text)
                if (env.usage)
                    root.lastUsage = env.usage
                if (!env.ok) {
                    root._finish(null, env.error)
                    return
                }
                if (!root.isLensRun && root.activeTask !== null) {
                    const loopTurn = OpheliaLoop.parseLoopTurn(env.text)
                    if (loopTurn !== null) {
                        root._handleLoopTurn(loopTurn)
                        return
                    }
                }
                const today = Qt.formatDate(new Date(), "yyyy-MM-dd")
                const parsed = OpheliaParse.parseResponse(env.text, root._pendingWindows, today)
                root._finish(parsed, "")
            }
        }
        onExited: (code, status) => {
            if (!root.busy)
                return
            if (!root._hadOutput)
                root._finish(null, code === 0 ? "empty response" : ("agy exited (" + code + ")"))
        }
    }

    // One-shot startup probe to discover the fastest Flash model ID available in `agy`.
    // Tries `agy models` first, then falls back once to `agy -p "/model" --output-format json`.
    Process {
        id: modelProbe
        property bool triedSlash: false
        command: ["timeout", "6", "agy", "models"]
        stdout: StdioCollector {
            onStreamFinished: {
                const picked = OpheliaParse.pickFlashModel(text)
                if (picked !== "")
                    root.detectedFlashModel = picked
            }
        }
        onExited: {
            if (root.detectedFlashModel === "" && !triedSlash) {
                triedSlash = true
                command = ["timeout", "6", "agy", "-p", "/model", "--output-format", "json"]
                running = true
            }
        }
    }

    // Distills raw session turns into a single compact pin without interrupting chat state.
    Process {
        id: compactProc
        workingDirectory: "/tmp"
        property var targetIds: []
        stdout: StdioCollector {
            onStreamFinished: {
                const env = OpheliaParse.parseAgyOutput(text)
                if (env.ok) {
                    const parsed = OpheliaParse.parseResponse(env.text, [], "")
                    const summary = (parsed.answer || parsed.summary || "").replace(/\s+/g, " ").trim()
                    if (summary !== "") {
                        root.addPin("[Compact] " + summary.slice(0, 440))
                        const idSet = {}
                        for (const id of compactProc.targetIds)
                            idSet[id] = true
                        root.history = root.history.map(h => idSet[h.id]
                            ? Object.assign({}, h, { muted: true }) : h)
                    }
                }
                root.compacting = false
            }
        }
        onExited: (code, status) => {
            if (root.compacting)
                root.compacting = false
        }
    }

    // Executes a whitelisted (or explicitly user-confirmed) command and captures output for the card.
    Process {
        id: autoCmdProc
        workingDirectory: root._home
        property int entryId: 0
        property bool gotStdout: false
        stdout: StdioCollector {
            onStreamFinished: {
                const out = text.trim().slice(0, 6000)
                if (out !== "" && autoCmdProc.entryId > 0) {
                    autoCmdProc.gotStdout = true
                    root.history = root.history.map(h => h.id === autoCmdProc.entryId
                        ? Object.assign({}, h, { cmdOutput: out }) : h)
                }
            }
        }
        onExited: (code, status) => {
            if (code !== 0 && !autoCmdProc.gotStdout && autoCmdProc.entryId > 0) {
                const msg = "Exited (" + code + ")"
                root.history = root.history.map(h => h.id === autoCmdProc.entryId
                    ? Object.assign({}, h, { cmdOutput: msg }) : h)
            }
        }
    }

    // Watches ~/.local/xdg/config/ophelia-commands.txt so whitelist/blacklist edits apply immediately.
    FileView {
        id: policyFile
        path: root.commandPolicyPath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.commandPolicy = OpheliaParse.parseCommandPolicy(text())
        onLoadFailed: root.commandPolicy = ({ allow: [], deny: [] })
    }

    // Watches ~/.local/xdg/config/ophelia-context.md so edits in nvim stay synced live.
    FileView {
        id: pinsFile
        path: root.pinsPath
        atomicWrites: true
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.pins = OpheliaParse.parsePins(text())
        onLoadFailed: root.pins = []
    }

    // Startup probe checking whether `bubblewrap` (`bwrap`) is available on PATH.
    Process {
        id: bwrapProbe
        command: ["sh", "-c", "command -v bwrap 2>/dev/null || true"]
        stdout: StdioCollector {
            onStreamFinished: root.bwrapAvailable = text.trim() !== ""
        }
    }

    // Fast pre-step scan discovering existing safe roots and sensitive files to overlay with `/dev/null`.
    Process {
        id: secretScanProc
        property string pendingCmd: ""
        property string _stdout: ""
        stdout: StdioCollector {
            onStreamFinished: secretScanProc._stdout = text
        }
        onExited: {
            if (!root.activeTask || root.activeTask.status !== "running_step")
                return
            const existingRoots = []
            const secrets = []
            const lines = secretScanProc._stdout.split("\n")
            for (let i = 0; i < lines.length; i++) {
                const ln = lines[i]
                if (ln.indexOf("ROOT\t") === 0)
                    existingRoots.push(ln.slice(5).trim())
                else if (ln.indexOf("SEC\t") === 0)
                    secrets.push(ln.slice(4).trim())
            }
            const argv = OpheliaLoop.buildBwrapArgs(secretScanProc.pendingCmd, {
                homeDir: root._home,
                fileRoots: existingRoots,
                secretPaths: secrets,
                langEnv: Quickshell.env("LANG") || "C.UTF-8"
            })
            root._spawnStepProcess(argv, true)
        }
    }

    // Executes a single sandboxed `step` (or user-approved fallback step) with 60s timeout.
    Process {
        id: stepProc
        property bool sandboxed: true
        property double startedMs: 0
        property string outText: ""
        property string errText: ""
        property int exitCode: 0
        property bool outDone: false
        property bool errDone: false
        property bool exited: false
        stdout: StdioCollector {
            onStreamFinished: {
                stepProc.outText = text
                stepProc.outDone = true
                root._maybeFinishStep()
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                stepProc.errText = text
                stepProc.errDone = true
                root._maybeFinishStep()
            }
        }
        onExited: (code, status) => {
            stepProc.exitCode = code
            stepProc.exited = true
            root._maybeFinishStep()
        }
    }

    // Executes confirmed `act` commands sequentially outside the sandbox, stopping at first failure.
    Process {
        id: actProc
        workingDirectory: root._home
        property string outText: ""
        property string errText: ""
        property int exitCode: 0
        property bool outDone: false
        property bool errDone: false
        property bool exited: false
        stdout: StdioCollector {
            onStreamFinished: {
                actProc.outText = text
                actProc.outDone = true
                root._maybeFinishAct(false)
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                actProc.errText = text
                actProc.errDone = true
                root._maybeFinishAct(false)
            }
        }
        onExited: (code, status) => {
            actProc.exitCode = code
            actProc.exited = true
            root._maybeFinishAct(false)
        }
    }

    // Prevents `xdg-open` GUI launches that inherit stdout/stderr FDs from stalling `_maybeFinishAct`.
    Timer {
        id: actDrainTimer
        interval: 250
        onTriggered: root._maybeFinishAct(true)
    }

    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", Quickshell.env("HOME") + "/.local/xdg/config"])
        modelProbe.running = true
        bwrapProbe.running = true
    }

    // qs ipc call ophelia toggle | open | close | detach | dock | toggleWindow | ask "<prompt>" | stopWatch | cancel | undo | compact
    IpcHandler {
        target: "ophelia"
        function toggle(): void { root.togglePanel() }
        function open(): void { root.openPanel() }
        function close(): void { root.closePanel(); root.closeWindow() }
        function detach(): void { root.detach() }
        function dock(): void { root.dock() }
        function toggleWindow(): void { root.toggleWindow() }
        function ask(prompt: string): void { root.ask(prompt) }
        function stopWatch(): void { root.stopWatchEarly() }
        function cancel(): void { root.cancel() }
        function undo(): void { root.undoLast() }
        function compact(): void { root.compactContext() }
    }
}
