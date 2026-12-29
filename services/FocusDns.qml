pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "FocusLogic.js" as FocusLogic

// Hybrid self-binding DNS blocklist controller backed by the root `focus-dns`
// NixOS service (`/var/lib/focus-dns/state.json`):
//   - "active" (default, including after reboot): hosts.txt blocklist is ON
//   - "locked": blocklist is ON and breaks are refused at the root level until `untilMs`
//   - "paused": temporary timed break (2/day, max 10m, reset 04:00); systemd auto-re-enables at `untilMs`
Singleton {
    id: root

    readonly property string helperBin: "/run/current-system/sw/bin/focus-dns"
    readonly property string statePath: "/var/lib/focus-dns/state.json"

    property bool available: false
    property string mode: "active"
    property double untilMs: 0
    property int remainingSeconds: 0
    property int breaksLeft: 2
    property bool busy: false
    property bool lockFailed: false
    property string lastError: ""

    property bool _wasPaused: false
    property bool _warnedEnding: false
    property string _pendingCmd: ""
    property int _queuedLockMinutes: 0

    signal breakEndingSoon()
    signal breakEnded()
    signal lockAttemptFinished(bool ok)

    readonly property bool locked: available && mode === "locked" && remainingSeconds > 0
    readonly property bool paused: available && mode === "paused" && remainingSeconds > 0
    readonly property bool blocked: available && mode !== "paused"

    readonly property string remainingLabel: {
        const total = Math.max(0, remainingSeconds)
        const h = Math.floor(total / 3600)
        const m = Math.floor((total % 3600) / 60)
        const s = total % 60
        const pad = n => (n < 10 ? "0" : "") + n
        if (h > 0)
            return h + ":" + pad(m) + ":" + pad(s)
        return m + ":" + pad(s)
    }

    function formatMinutes(mins) {
        const m = Math.max(1, Math.round(Number(mins) || 0))
        if (m >= 60 && m % 60 === 0)
            return (m / 60) + "h"
        if (m > 60)
            return Math.floor(m / 60) + "h " + (m % 60) + "m"
        return m + "m"
    }

    function _applyDoc(raw) {
        try {
            const doc = JSON.parse(String(raw || "").trim())
            const m = String(doc?.mode || "active")
            const u = Number(doc?.untilMs || 0)
            const nextMode = (m === "locked" || m === "paused" || m === "active") ? m : "active"
            const nextUntil = isFinite(u) && u > 0 ? u : 0
            const bl = doc?.breaksLeft
            if (bl !== undefined && bl !== null && isFinite(Number(bl)))
                breaksLeft = Math.max(0, Math.floor(Number(bl)))

            const prevPaused = _wasPaused
            const nowPaused = nextMode === "paused" && nextUntil > Date.now()
            mode = nextMode
            untilMs = nextUntil
            available = true
            _wasPaused = nowPaused

            if (nextMode === "locked" && nextUntil > Date.now())
                lockFailed = false
            if (!prevPaused && nowPaused)
                _warnedEnding = false

            _syncRemaining()

            // Emit only once root focus-dns confirms the hosts blocklist is active/locked again.
            if (prevPaused && nextMode !== "paused") {
                _warnedEnding = false
                breakEnded()
            }
        } catch (e) {
            // Keep previous state on partial read
        }
    }

    function _syncRemaining() {
        if (mode === "active" || untilMs <= 0) {
            remainingSeconds = 0
            return
        }
        const left = Math.ceil((untilMs - Date.now()) / 1000)
        if (left <= 0) {
            remainingSeconds = 0
            recheckTimer.restart()
            if (left <= -3 && !probeProc.running)
                probeProc.running = true
        } else {
            remainingSeconds = left
            if (mode === "paused" && left <= 10 && !_warnedEnding) {
                _warnedEnding = true
                breakEndingSoon()
            }
        }
    }

    function _run(cmd, args, playSound) {
        if (!available || busy)
            return false
        lastError = ""
        busy = true
        _pendingCmd = cmd
        actionProc._playSound = !!playSound
        actionProc.command = ["sudo", "-n", helperBin].concat(args)
        actionProc.running = true
        return true
    }

    function lock(minutes) {
        const m = Math.max(1, Math.min(480, Math.round(minutes > 0 ? minutes : UserSettings.dnsLockMinutes)))
        if (!available) {
            lockFailed = true
            lockAttemptFinished(false)
            return false
        }
        if (busy) {
            _queuedLockMinutes = m
            return true
        }
        lockFailed = false
        return _run("lock", ["lock", String(m)], true)
    }

    function pause(minutes) {
        if (locked || paused || breaksLeft <= 0) {
            Sounds.play("slide")
            return false
        }
        const m = FocusLogic.clampBreakMinutes(minutes > 0 ? minutes : UserSettings.dnsBreakMinutes)
        return _run("pause", ["pause", String(m)], true)
    }

    function resume() {
        if (!paused)
            return false
        return _run("resume", ["resume"], true)
    }

    function refresh() {
        if (!available && !probeProc.running)
            probeProc.running = true
        stateView.reload()
    }

    Timer {
        id: tickTimer
        interval: 1000
        repeat: true
        running: root.available && root.untilMs > 0
        onTriggered: root._syncRemaining()
    }

    Timer {
        id: recheckTimer
        interval: 900
        repeat: false
        onTriggered: stateView.reload()
    }

    Timer {
        id: errorClearTimer
        interval: 4000
        repeat: false
        onTriggered: root.lastError = ""
    }

    Process {
        id: probeProc
        command: ["sh", "-c", '[ -x "$1" ] && "$1" status', "sh", root.helperBin]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = text.trim()
                if (out.startsWith("{"))
                    root._applyDoc(out)
            }
        }
        onExited: (code, status) => {
            if (code !== 0)
                root.available = false
        }
    }

    Process {
        id: actionProc
        property bool _playSound: true
        stdout: StdioCollector {
            onStreamFinished: {
                const out = text.trim()
                if (out.startsWith("{"))
                    root._applyDoc(out)
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const err = text.trim()
                if (err !== "") {
                    root.lastError = err.replace(/^focus-dns:\s*/, "")
                    errorClearTimer.restart()
                }
            }
        }
        onExited: (code, status) => {
            const cmd = root._pendingCmd
            root._pendingCmd = ""
            root.busy = false
            if (code === 0) {
                if (cmd === "lock") {
                    root.lockFailed = false
                    root.lockAttemptFinished(true)
                }
                if (_playSound)
                    Sounds.play("toggle")
                stateView.reload()
            } else {
                if (cmd === "lock") {
                    root.lockFailed = true
                    root.lockAttemptFinished(false)
                }
                if (_playSound)
                    Sounds.play("slide")
                if (root.lastError === "") {
                    root.lastError = "Needs NixOS rebuild"
                    errorClearTimer.restart()
                }
            }
            if (root._queuedLockMinutes > 0) {
                const mins = root._queuedLockMinutes
                root._queuedLockMinutes = 0
                root.lock(mins)
            }
        }
    }

    FileView {
        id: stateView
        path: root.statePath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root._applyDoc(text())
        onLoadFailed: {
            if (!probeProc.running)
                probeProc.running = true
        }
    }

    Component.onCompleted: {
        probeProc.running = true
    }

    // qs ipc call focusdns status | lock <mins> | pause <mins> | resume
    IpcHandler {
        target: "focusdns"
        function status(): string {
            return JSON.stringify({
                available: root.available,
                mode: root.mode,
                blocked: root.blocked,
                untilMs: root.untilMs,
                remainingSeconds: root.remainingSeconds,
                breaksLeft: root.breaksLeft,
                lockFailed: root.lockFailed
            })
        }
        function lock(minutes: int): void { root.lock(minutes) }
        function pause(minutes: int): void { root.pause(minutes) }
        function resume(): void { root.resume() }
    }
}
