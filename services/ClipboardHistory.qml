pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Self-managed Wayland clipboard history backed by `services/clip_helper.py`
// (~/.local/state/lumin/clipboard/). Runs supervised `wl-paste --type text`
// and `wl-paste --type image` watchers directly inside Quickshell so text,
// screenshots, browser images, and file URI lists are captured reliably with
// zero external compositor watcher setup required.
Singleton {
    id: root

    readonly property string helper: Quickshell.shellDir + "/services/clip_helper.py"

    property bool open: false
    // Ordered newest-first:
    //   { id, kind: "text"|"image"|"files"|"link"|"color", mime, preview, snippet,
    //     text, blobPath, imagePath, width, height, size, color, lines, chars,
    //     paths, fileCount, uriList, ts, pinned }
    property var entries: []

    // Live watcher health surfaced directly in ClipboardPanel's header
    readonly property bool watcherActive: textWatchProc.running && imageWatchProc.running
    property string watcherError: ""
    property int _restartAttempts: 0
    property bool _restarting: false
    property string _textWatchErr: ""
    property string _imageWatchErr: ""

    function toggle() { open = !open }
    function show()   { open = true }
    function hide()   { open = false }

    function reload() {
        if (listProc.running) {
            _reloadQueued = true
            return
        }
        _reloadQueued = false
        listProc.running = true
    }

    // Snapshot the live clipboard on open (safety net in case a copy raced startup)
    function syncAndReload() {
        if (!syncProc.running)
            syncProc.running = true
        reload()
    }

    function restartWatchers() {
        _restarting = true
        _restartAttempts = 0
        watcherError = ""
        _textWatchErr = ""
        _imageWatchErr = ""
        watcherRestartTimer.stop()
        textWatchProc.running = false
        imageWatchProc.running = false
        Qt.callLater(() => {
            _restarting = false
            textWatchProc.running = true
            imageWatchProc.running = true
            syncAndReload()
        })
    }

    function copy(entry, plainMode) {
        if (!entry || !entry.id)
            return
        const args = ["python3", helper, "copy", entry.id]
        if (plainMode)
            args.push("plain")
        Quickshell.execDetached(args)
        // Optimistically bump the copied entry to the top locally
        const bumped = Object.assign({}, entry, { ts: Math.floor(Date.now() / 1000) })
        entries = [bumped].concat(entries.filter(e => e.id !== entry.id))
    }

    function togglePin(entry) {
        if (!entry || !entry.id || pinProc.running)
            return
        pinProc.command = ["python3", helper, "pin", entry.id]
        pinProc.running = true
    }

    function remove(entry) {
        if (!entry || !entry.id || deleteProc.running)
            return
        entries = entries.filter(e => e.id !== entry.id)
        deleteProc.command = ["python3", helper, "delete", entry.id]
        deleteProc.running = true
    }

    function restore(items) {
        if (!items || restoreProc.running)
            return
        const payload = JSON.stringify(Array.isArray(items) ? items : [items])
        restoreProc.command = ["python3", helper, "restore", payload]
        restoreProc.running = true
    }

    function clearUnpinned() {
        if (clearProc.running)
            return
        clearProc.running = true
    }

    // Emitted when a deletion/clear completes with recoverable entry data for Undo
    signal deletedForUndo(var items, string label)

    function _handleWatchExit(label, code, errText) {
        if (_restarting)
            return
        const err = (errText || "").trim()
        if (code === 127) {
            watcherError = "wl-paste not found"
            return
        }
        watcherError = err !== "" ? err : (label + " watcher stopped (" + code + ")")
        if (_restartAttempts < 6) {
            _restartAttempts++
            watcherRestartTimer.interval = Math.min(10000, 1500 * _restartAttempts)
            watcherRestartTimer.restart()
        }
    }

    // ── Live Wayland Watchers (text + URI lists, and dedicated image watcher) ──
    Process {
        id: textWatchProc
        command: ["wl-paste", "--no-newline", "--type", "text", "--watch", "python3", root.helper, "capture-text"]
        running: false

        stdout: SplitParser {
            onRead: line => {
                if (line.trim() === "UPDATED") {
                    root._restartAttempts = 0
                    root.watcherError = ""
                    root.reload()
                }
            }
        }
        stderr: StdioCollector { onStreamFinished: root._textWatchErr = text }
        onExited: code => root._handleWatchExit("text", code, root._textWatchErr)
    }

    Process {
        id: imageWatchProc
        command: ["wl-paste", "--type", "image", "--watch", "python3", root.helper, "capture-image"]
        running: false

        stdout: SplitParser {
            onRead: line => {
                if (line.trim() === "UPDATED") {
                    root._restartAttempts = 0
                    root.watcherError = ""
                    root.reload()
                }
            }
        }
        stderr: StdioCollector { onStreamFinished: root._imageWatchErr = text }
        onExited: code => root._handleWatchExit("image", code, root._imageWatchErr)
    }

    Timer {
        id: watcherRestartTimer
        interval: 2000
        onTriggered: {
            if (!textWatchProc.running)
                textWatchProc.running = true
            if (!imageWatchProc.running)
                imageWatchProc.running = true
        }
    }

    Component.onCompleted: {
        textWatchProc.running = true
        imageWatchProc.running = true
        syncAndReload()
    }

    // ── History List / Sync / Mutation Processes ───────────────────────────
    property bool _reloadQueued: false

    Process {
        id: listProc
        command: ["python3", root.helper, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text)
                    if (Array.isArray(parsed))
                        root.entries = parsed
                } catch (e) {}
            }
        }
        onExited: {
            if (root._reloadQueued) {
                root._reloadQueued = false
                listProc.running = true
            }
        }
    }

    Process {
        id: syncProc
        command: ["python3", root.helper, "sync"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.indexOf("UPDATED") >= 0)
                    root.reload()
            }
        }
    }

    Process {
        id: pinProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text)
                    if (Array.isArray(parsed))
                        root.entries = parsed
                } catch (e) {}
            }
        }
    }

    Process {
        id: deleteProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text)
                    if (Array.isArray(res.entries))
                        root.entries = res.entries
                    if (res.removed)
                        root.deletedForUndo([res.removed], res.removed.kind === "image" ? "Deleted image" : "Deleted clip")
                } catch (e) {}
            }
        }
    }

    Process {
        id: restoreProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text)
                    if (Array.isArray(parsed))
                        root.entries = parsed
                } catch (e) {}
            }
        }
    }

    Process {
        id: clearProc
        command: ["python3", root.helper, "clear-unpinned"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text)
                    if (Array.isArray(res.entries))
                        root.entries = res.entries
                    if (Array.isArray(res.removed) && res.removed.length > 0)
                        root.deletedForUndo(res.removed, "Cleared " + res.removed.length + " clips")
                } catch (e) {}
            }
        }
    }
}
