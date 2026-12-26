pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// Default sink volume and a 1.2 s "shown" flag, read by every bar's pill
// so the readout appears inside each bar when the volume changes.
Singleton {
    id: root

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink]
    }

    readonly property var audio: Pipewire.defaultAudioSink?.audio ?? null
    readonly property bool muted: audio?.muted ?? false
    // PipeWire allows boosting past 100%; the readout caps at 100
    readonly property int volume: audio ? Math.min(100, Math.round(audio.volume * 100)) : 0

    // Every program audio stream, playback and capture. Event-driven, the list
    // follows PipeWire as streams appear and go. The drawer binds them
    // (PwObjectTracker) while its mixer is open and keeps the playback ones.
    readonly property var streams: Pipewire.nodes.values.filter(n => n.isStream && n.audio)

    property bool shown: false
    property bool armed: false   // ignore the initial values at startup

    signal changedForOsd()

    Timer {
        interval: 1000
        running: true
        onTriggered: root.armed = true
    }

    Timer {
        id: hideTimer
        interval: 1200
        onTriggered: root.shown = false
    }

    function poke() {
        if (!armed) return
        shown = true
        hideTimer.restart()
        changedForOsd()
    }

    onVolumeChanged: poke()
    onMutedChanged: poke()
}
