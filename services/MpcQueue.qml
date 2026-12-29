pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "MpcParse.js" as MpcParse

// Lazy MPD/mpc queue service for the Focus Notch Home page queue visualizer.
// Polls `mpc` every 3 s ONLY while `watching` is true (and immediately after any
// queue mutation like play, move, delete, or mode toggle).
Singleton {
    id: root

    // Bound by HomePage while the queue subview is visible.
    property bool watching: false

    property var tracks: []
    property int currentPos: -1
    property string state: "stopped"
    property bool repeat: false
    property bool random: false
    property bool single: false
    property bool consume: false
    property bool loaded: false
    property string error: ""

    readonly property bool playing: state === "playing"
    readonly property int currentIndex: tracks.findIndex(t => t.pos === currentPos)

    property var _actionQueue: []

    function _tracksEqual(a, b) {
        if (a === b)
            return true
        if (!a || !b || a.length !== b.length)
            return false
        for (let i = 0; i < a.length; i++) {
            const x = a[i]
            const y = b[i]
            if (x.pos !== y.pos || x.file !== y.file || x.title !== y.title
                || x.artist !== y.artist || x.duration !== y.duration)
                return false
        }
        return true
    }

    function _hasPendingActions() {
        return actProc.running || _actionQueue.length > 0
    }

    function _drainActions() {
        if (actProc.running || _actionQueue.length === 0)
            return
        const next = _actionQueue.shift()
        actProc.command = ["timeout", "3", "mpc", "-q"].concat(next)
        actProc.running = true
    }

    // Refreshes queue + playback flags in one guarded `mpc` invocation.
    function refresh() {
        if (probe.running || _hasPendingActions())
            return
        probe.running = true
        guard.restart()
    }

    // Serializes `mpc` actions in FIFO order and refreshes queue state once drained.
    function _runAction(args) {
        _actionQueue.push(args)
        _drainActions()
    }

    function playPos(pos) {
        if (pos > 0)
            _runAction(["play", String(pos)])
    }

    function togglePlay() {
        _runAction(["toggle"])
    }

    function removePos(pos) {
        if (pos <= 0 || pos > tracks.length)
            return
        const idx = pos - 1
        if (idx >= 0 && idx < tracks.length) {
            const next = tracks.slice()
            next.splice(idx, 1)
            const updated = next.map((tr, i) => ({
                pos: i + 1,
                title: tr.title,
                artist: tr.artist,
                duration: tr.duration,
                file: tr.file
            }))
            if (currentPos === pos)
                root.currentPos = -1
            else if (currentPos > pos)
                root.currentPos = currentPos - 1
            root.tracks = updated
        }
        _runAction(["del", String(pos)])
    }

    function movePos(fromPos, toPos) {
        if (fromPos <= 0 || toPos <= 0 || fromPos === toPos || fromPos > tracks.length || toPos > tracks.length)
            return false
        const fromIdx = fromPos - 1
        const toIdx = toPos - 1
        if (fromIdx >= 0 && fromIdx < tracks.length && toIdx >= 0 && toIdx < tracks.length) {
            const next = tracks.slice()
            const moved = next.splice(fromIdx, 1)[0]
            next.splice(toIdx, 0, moved)
            const updated = next.map((tr, i) => ({
                pos: i + 1,
                title: tr.title,
                artist: tr.artist,
                duration: tr.duration,
                file: tr.file
            }))
            let nextCur = currentPos
            if (currentPos === fromPos)
                nextCur = toPos
            else if (fromPos < currentPos && toPos >= currentPos)
                nextCur = currentPos - 1
            else if (fromPos > currentPos && toPos <= currentPos)
                nextCur = currentPos + 1
            root.currentPos = nextCur
            root.tracks = updated
        }
        _runAction(["mv", String(fromPos), String(toPos)])
        return true
    }

    function toggleRepeat() { _runAction(["repeat"]) }
    function toggleRandom() { _runAction(["random"]) }
    function toggleSingle() { _runAction(["single"]) }

    onWatchingChanged: if (watching) refresh()

    Timer {
        interval: 3000
        repeat: true
        running: root.watching
        onTriggered: root.refresh()
    }

    Timer {
        id: guard
        interval: 4000
        onTriggered: {
            if (probe.running) {
                probe.running = false
                root.error = "mpc timed out"
            }
        }
    }

    Process {
        id: probe
        command: [
            "sh", "-c",
            'printf "CUR\\t%s\\n" "$(mpc -f "%position%" current 2>/dev/null)"; '
            + 'printf "STATUS_START\\n"; mpc status 2>/dev/null; '
            + 'printf "PLAYLIST_START\\n"; mpc playlist -f "%position%\\t%title%\\t%artist%\\t%time%\\t%file%" 2>/dev/null'
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                guard.stop()
                if (root._hasPendingActions())
                    return
                const res = MpcParse.parse(text)
                root.loaded = true
                if (res.ok) {
                    if (!root._tracksEqual(root.tracks, res.tracks))
                        root.tracks = res.tracks
                    root.currentPos = res.currentPos
                    root.state = res.state
                    root.repeat = res.repeat
                    root.random = res.random
                    root.single = res.single
                    root.consume = res.consume
                    root.error = ""
                } else {
                    if (root.tracks.length > 0)
                        root.tracks = []
                    root.currentPos = -1
                    root.state = "stopped"
                    root.error = res.error
                }
            }
        }
        onExited: guard.stop()
    }

    Process {
        id: actProc
        onExited: {
            if (root._actionQueue.length > 0)
                root._drainActions()
            else
                root.refresh()
        }
    }
}
