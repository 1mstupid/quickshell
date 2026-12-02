pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "FileSearch.js" as FileSearch

// The launcher's file search: names under $HOME, found with fd. Same shape as
// Calc: one short process at a time, started once typing pauses. The typed text
// goes in as an argument, never through a shell. It also lists one folder at a time, for
// the launcher's browse view.
Singleton {
    id: root

    property string query: ""
    // the rows of the last finished search; while typing they lag behind the query
    property var entries: []
    readonly property bool busy: debounce.running || proc.running

    readonly property string home: Quickshell.env("HOME")
    // size and modified time by path, read once the names are in, so the names
    // show at once and the details follow
    property var meta: ({})
    // what the running process was started with
    property string ran: ""

    // the folder being browsed ("" when none), and what is in it
    property string dir: ""
    property var listing: []
    readonly property bool listBusy: lsProc.running

    onQueryChanged: {
        if (query === "") {
            debounce.stop();
            entries = [];
            return;
        }
        debounce.restart();
    }

    Timer {
        id: debounce
        interval: 150
        onTriggered: root.run()
    }

    function run() {
        // a process is still going: onExited starts the next one
        if (proc.running)
            return;
        ran = query;
        // timeout so a slow disk cannot leave the launcher waiting. fd skips
        // hidden and git-ignored files by default; -F reads the text as plain
        // text, not a regex, so "(" cannot make it fail.
        proc.command = ["timeout", "5", "fd", "--max-results", "50", "--color", "never", "--absolute-path", "-F", "--", ran, home];
        proc.running = true;
    }

    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: {
                root.entries = FileSearch.parseFd(text, root.home);
                root.statRows(root.entries);
            }
        }
        onExited: {
            if (root.query !== "" && root.query !== root.ran)
                root.run();
        }
    }

    // a folder's entries; fd skips the dotfiles, as a file manager does, but not what git ignores,
    // which is no reason to hide a build folder
    function browse(path) {
        dir = path;
        listing = [];
        // one at a time: a listing still going is stopped, and onExited starts this one
        if (lsProc.running)
            lsProc.running = false;
        else
            startList();
    }

    function startList() {
        lsProc.ran = dir;
        lsProc.command = ["timeout", "3", "fd", "--max-depth", "1", "--max-results", "500", "--no-ignore",
                          "--color", "never", "--absolute-path", "--", ".", dir];
        lsProc.running = true;
    }

    // back to the search, whose rows lost their sizes to the listing's
    function leave() {
        if (dir === "")
            return;
        dir = "";
        listing = [];
        lsProc.running = false;
        statRows(entries);
    }

    Process {
        id: lsProc
        // the folder it was started for
        property string ran: ""
        stdout: StdioCollector {
            onStreamFinished: {
                // not one that was stopped for another folder, or that has been left
                if (lsProc.ran !== root.dir)
                    return;
                root.listing = FileSearch.parseBrowse(text, root.dir, root.home);
                root.statRows(root.listing);
            }
        }
        onExited: {
            if (root.dir !== "" && root.dir !== ran)
                root.startList();
        }
    }

    // one stat over the rows; a stale one is stopped first, as the names are newer
    function statRows(rows) {
        const paths = rows.map(e => e.path);
        statProc.running = false;
        if (paths.length === 0)
            return;
        statProc.command = ["timeout", "3", "stat", "-c", "%s\t%Y\t%n", "--"].concat(paths);
        statProc.running = true;
    }

    Process {
        id: statProc
        stdout: StdioCollector {
            onStreamFinished: {
                // size, then modified time in seconds, then the path, which may hold tabs
                var m = {};
                for (const line of text.split("\n")) {
                    const a = line.indexOf("\t");
                    const b = a < 0 ? -1 : line.indexOf("\t", a + 1);
                    if (b < 0)
                        continue;
                    m[line.slice(b + 1)] = { size: parseInt(line.slice(0, a)), mtime: parseInt(line.slice(a + 1, b)) };
                }
                root.meta = m;
            }
        }
    }
}
