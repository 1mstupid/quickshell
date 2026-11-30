import QtQuick
import QtMultimedia

// A video in a frame, looped, and silent as it has no audio output. It has a file of
// its own, loaded only for a video: on a Quickshell without QtMultimedia the frame
// stays empty and the rest of the shell still loads.
VideoOutput {
    id: root

    property url file
    property bool playing: false
    // cropped to fill the frame, or shown whole as a sticker
    property bool crop: true
    // a frame has arrived, so the video's size is known
    readonly property bool ready: !failed && player.hasVideo && implicitWidth > 0
    // unreadable, or loaded with no picture in it
    readonly property bool failed: player.error !== MediaPlayer.NoError
        || (player.mediaStatus === MediaPlayer.LoadedMedia && !player.hasVideo)

    fillMode: crop ? VideoOutput.PreserveAspectCrop : VideoOutput.PreserveAspectFit

    // paused rather than stopped, so a hidden frame comes back where it was
    function sync() {
        if (playing)
            player.play()
        else
            player.pause()
    }

    onPlayingChanged: sync()

    MediaPlayer {
        id: player
        source: root.file
        videoOutput: root
        loops: MediaPlayer.Infinite
        onSourceChanged: root.sync()
    }
}
