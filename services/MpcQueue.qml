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

    // Refreshes queue + playback flags in one guarded `mpc` invocation.
    function refresh() {
        if (probe.running)
            return
        probe.running = true
        guard.restart()
    }

    // Runs a single `mpc` action and refreshes queue state immediately on completion.
    function _runAction(args) {
        if (actProc.running)
            actProc.running = false
        actProc.command = ["timeout", "3", "mpc", "-q"].concat(args)
        actProc.running = true
    }

    function playPos(pos) {
        if (pos > 0)
            _runAction(["play", String(pos)])
    }

    function togglePlay() {
        _runAction(["toggle"])
    }

    function removePos(pos) {
        if (pos > 0)
            _runAction(["del", String(pos)])
    }

    function movePos(fromPos, toPos) {
        if (fromPos <= 0 || toPos <= 0 || fromPos === toPos || toPos > tracks.length)
            return false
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
                const res = MpcParse.parse(text)
                root.loaded = true
                if (res.ok) {
                    root.tracks = res.tracks
                    root.currentPos = res.currentPos
                    root.state = res.state
                    root.repeat = res.repeat
                    root.random = res.random
                    root.single = res.single
                    root.consume = res.consume
                    root.error = ""
                } else {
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
        onExited: root.refresh()
    }
}
