import QtQuick
import Quickshell.Services.Mpris


// Shared now-playing state (MPRIS), no visuals. The bar's Media pill and
// the notch's Home page each own one, so they follow the same players
// but keep their own pinned player.
Item {
    id: root

    width: 0
    height: 0

    // false stops position polling while nothing shows this state
    property bool active: true

    // popup-pinned player; falls back to auto when it disappears
    property var manual: null
    // the player that last played; kept while paused or between tracks, so
    // the choice does not fall back to an unrelated player in the list
    property var lastPlayer: null

    readonly property var player: {
        const ps = Mpris.players.values
        if (manual && ps.indexOf(manual) >= 0)
            return manual
        for (let i = 0; i < ps.length; i++)
            if (ps[i].playbackState === MprisPlaybackState.Playing)
                return ps[i]
        if (lastPlayer && ps.indexOf(lastPlayer) >= 0)
            return lastPlayer
        return ps.length > 0 ? ps[0] : null
    }
    readonly property bool playing: player !== null
        && player.playbackState === MprisPlaybackState.Playing
    // a pause or resume reads the exact position, not the last one-second tick
    // a pause or resume is when the player's reported position is least reliable, so no
    // reading is taken for a second after one; the readout runs on its own until then
    property real lastToggle: 0
    // Short grace after a local seek so the 250ms poll doesn't snap back before D-Bus catches up.
    property real lastSeek: 0
    // True once a repeating track's extrapolated MPRIS position has wrapped past `len`.
    property bool _looped: false

    function settled() { return Date.now() - root.lastToggle >= 1000 }
    function seekSettled() { return Date.now() - root.lastSeek >= 450 }
    function _resetLoopState() { _looped = false }

    onPlayingChanged: {
        if (playing) lastPlayer = player
        lastToggle = Date.now()
    }
    onPlayerChanged: {
        _resetLoopState()
        syncPos()
    }
    onLenChanged: _resetLoopState()
    onActiveChanged: if (active) syncPos()

    // a track is loaded, playing or paused; stopped or no player is not
    readonly property bool hasTrack: player !== null
        && player.playbackState !== MprisPlaybackState.Stopped

    // a track change can briefly report stopped, so a stop only counts once
    // it has lasted past the grace period
    property bool present: false
    onHasTrackChanged: {
        if (hasTrack) {
            endGrace.stop()
            present = true
        } else {
            endGrace.restart()
        }
    }
    Component.onCompleted: {
        present = hasTrack
        syncPos()
    }
    Timer {
        id: endGrace
        interval: 1200
        onTriggered: root.present = root.hasTrack
    }

    // MPRIS reports artists as an array, but some players send a string
    readonly property string artistText: {
        const a = player?.trackArtists
        if (!a) return ""
        return Array.isArray(a) ? a.join(", ") : String(a)
    }

    // MPRIS doesn't push position updates, so tick it while playing
    property real pos: 0
    readonly property real len: player?.length ?? 0
    readonly property bool timed: len > 0 && isFinite(len)

    // Normalizes raw MPRIS position into [0, len]. Many players (browsers on YouTube loop,
    // mpv-mpris, mpd-mpris) restart a looping track without emitting Seeked or changing metadata,
    // causing Quickshell's clock extrapolation to climb past `len` as if playback were continuous.
    function normalizePos(raw) {
        if (!isFinite(raw) || raw < 0)
            return 0
        if (!timed)
            return raw
        if (raw <= len) {
            _looped = false
            return raw
        }
        const loopTrack = Boolean(player && player.loopSupported && player.loopState === MprisLoopState.Track)
        // Brief 1.2s end-of-track hold prevents normal non-looping endings from flashing 0:00;
        // once looping is confirmed (loopState === Track, already wrapped, or still playing past len + 1.2s),
        // wrap modulo `len` so elapsed, remaining, and the progress bar restart cleanly each loop.
        if (loopTrack || _looped || (playing && raw >= len + 1.2)) {
            _looped = true
            return raw % len
        }
        return len
    }

    function syncPos() {
        pos = normalizePos(player?.position ?? 0)
    }

    Timer {
        running: root.active && root.playing
        // short enough that a pause shows the last reading within a quarter second
        interval: 250
        repeat: true
        triggeredOnStart: true
        onTriggered: if (root.settled() && root.seekSettled()) root.syncPos()
    }

    // re-read immediately on track change or seek while paused
    Connections {
        target: root.player
        function onTrackTitleChanged() {
            root._resetLoopState()
            root.syncPos()
        }
        function onPositionChanged() {
            if (root.settled())
                root.syncPos()
        }
    }

    // right click on the wave: stop the player outright
    function kill() {
        if (player && player.canStop)
            player.stop()
    }

    // seek to a fraction of the track; the position is set at once so the bar does not
    // snap back until the player reports it
    function seek(frac) {
        if (!player || !timed || !player.canSeek)
            return
        const t = Math.max(0, Math.min(1, frac)) * len
        player.position = t
        pos = t
        _looped = false
        lastSeek = Date.now()
    }

    // Relative seek by `deltaSec` seconds (e.g. +10 / -10), computed from the normalized
    // timestamp so looping tracks seek cleanly instead of jumping past `len`.
    function seekBy(deltaSec): bool {
        if (!player || !timed || !player.canSeek)
            return false
        const t = Math.max(0, Math.min(len, pos + deltaSec))
        player.position = t
        pos = t
        _looped = false
        lastSeek = Date.now()
        return true
    }

    function fmt(s) {
        s = Math.max(0, Math.round(s))
        const m = Math.floor(s / 60), r = s % 60
        return (m >= 60 ? Math.floor(m / 60) + ":" + String(m % 60).padStart(2, "0")
                        : m) + ":" + String(r).padStart(2, "0")
    }
}
