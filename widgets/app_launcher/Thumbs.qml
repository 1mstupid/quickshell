pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../focus_notch/TrayGlyphs.js" as TrayGlyphs

// A frame of each video the file search shows, or the cover art of an audio file, made with
// ffmpeg one at a time and only for rows on screen. An audio file with no cover art has
// no thumbnail. The cache and its names are the tray's, so either one reuses the other's.
Singleton {
    id: root

    readonly property string dir: Quickshell.env("HOME") + "/.cache/lumin/tray-thumbs"
    // path -> whether there is a thumbnail, for the videos asked about so far
    property var done: ({})
    property var queue: []

    function urlOf(path) { return "file://" + dir + "/" + TrayGlyphs.thumbName(path) }

    function request(path) {
        if (done[path] !== undefined || queue.indexOf(path) >= 0 || (proc.running && proc.path === path))
            return
        queue = queue.concat([path])
        next()
    }

    // asked afresh on each opening, so a file that has changed since is looked at again
    function forget() {
        queue = []
        done = ({})
    }

    function next() {
        if (proc.running || queue.length === 0)
            return
        proc.path = queue[0]
        queue = queue.slice(1)
        // Kept while newer than the file. Written under another name first, so a cut-off
        // run leaves no half picture. A clip shorter than a second gives its first frame. An
        // audio file's cover is its attached picture: nothing to seek to, so one try.
        const audio = TrayGlyphs.isAudio(proc.path)
        proc.command = ["sh", "-c",
            "[ \"$2\" -nt \"$1\" ] && exit 0\n"
            + "mkdir -p \"$(dirname \"$2\")\" || exit 1\n"
            + "for at in " + (audio ? "0" : "1 0") + "; do\n"
            + "  timeout 10 ffmpeg -v error -y " + (audio ? "-an" : "-ss $at") + " -i \"$1\" -frames:v 1 -vf scale=320:-2 \"$2.part.png\""
            + " && [ -s \"$2.part.png\" ] && exec mv -f \"$2.part.png\" \"$2\"\n"
            + "done\n"
            + "rm -f \"$2.part.png\"\n"
            + "exit 1",
            "sh", proc.path, dir + "/" + TrayGlyphs.thumbName(proc.path)]
        proc.running = true
    }

    Process {
        id: proc
        property string path: ""
        onExited: code => {
            const d = Object.assign({}, root.done)
            d[path] = code === 0
            root.done = d
            root.next()
        }
    }
}
