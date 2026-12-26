pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../../services"
import "FileSearch.js" as FileSearch

// The launcher's file search, folder browser, and on-demand text/directory previewer:
//   - Respects `UserSettings.launcherFileRoots`, `launcherFileHidden`, `launcherFileMaxResults`,
//     and `launcherFileMaxDepth` live.
//   - Runs at most one `fd`, one `stat`, and one debounced preview reader at a time.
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

    // Live split preview state (text file snippet or directory child listing)
    property string previewPath: ""
    property string previewText: ""
    property var previewChildren: []
    property bool previewBinary: false
    property bool previewBusy: false
    property string _previewWanted: ""
    property bool _previewWantedDir: false

    // Parsed search roots from `UserSettings.launcherFileRoots` (comma-separated, expands `~`).
    readonly property var searchRoots: {
        const raw = String(UserSettings.launcherFileRoots || "~")
        const parts = raw.split(",").map(s => s.trim()).filter(Boolean)
        const out = []
        for (let i = 0; i < parts.length; i++) {
            let p = parts[i]
            if (p === "~") p = home
            else if (p.indexOf("~/") === 0) p = home + p.slice(1)
            if (p !== "" && out.indexOf(p) < 0)
                out.push(p)
        }
        return out.length > 0 ? out : [home]
    }

    onQueryChanged: {
        if (query === "") {
            debounce.stop()
            entries = []
            return
        }
        debounce.restart()
    }

    Timer {
        id: debounce
        interval: 130
        onTriggered: root.run()
    }

    function run() {
        // a process is still going: onExited starts the next one
        if (proc.running)
            return
        ran = query
        const maxR = String(Math.max(5, Math.round(UserSettings.launcherFileMaxResults)))
        const maxD = String(Math.max(1, Math.round(UserSettings.launcherFileMaxDepth)))
        const hid = UserSettings.launcherFileHidden ? "1" : "0"
        const script = [
            'q="$1"; maxr="$2"; maxd="$3"; hid="$4"; shift 4',
            'n=$#; i=0',
            'while [ "$i" -lt "$n" ]; do',
            '  p="$1"; shift',
            '  [ -d "$p" ] && set -- "$@" "$p"',
            '  i=$((i + 1))',
            'done',
            '[ $# -eq 0 ] && set -- "$HOME"',
            'if [ "$hid" = "1" ]; then',
            '  exec timeout 5 fd --hidden --exclude .git --max-results "$maxr" --max-depth "$maxd" --color never --absolute-path -F -- "$q" "$@"',
            'else',
            '  exec timeout 5 fd --max-results "$maxr" --max-depth "$maxd" --color never --absolute-path -F -- "$q" "$@"',
            'fi'
        ].join("\n")
        proc.command = ["sh", "-c", script, "sh", ran, maxR, maxD, hid].concat(searchRoots)
        proc.running = true
    }

    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: {
                root.entries = FileSearch.parseFd(text, root.home)
                root.statRows(root.entries)
            }
        }
        onExited: {
            if (root.query !== "" && root.query !== root.ran)
                root.run()
        }
    }

    // a folder's entries; honors `launcherFileHidden` while keeping git-ignored build folders visible
    function browse(path) {
        let target = String(path || "").trim()
        if (target === "~") target = home
        else if (target.indexOf("~/") === 0) target = home + target.slice(1)
        if (target.length > 1) target = target.replace(/\/+$/, "")
        dir = target
        listing = []
        if (lsProc.running)
            lsProc.running = false
        else
            startList()
    }

    function startList() {
        lsProc.ran = dir
        const args = ["timeout", "3", "fd", "--max-depth", "1", "--max-results", "500", "--no-ignore",
                      "--color", "never", "--absolute-path"]
        if (UserSettings.launcherFileHidden)
            args.push("--hidden", "--exclude", ".git")
        args.push("--", ".", dir)
        lsProc.command = args
        lsProc.running = true
    }

    function leave() {
        if (dir === "")
            return
        dir = ""
        listing = []
        lsProc.running = false
        statRows(entries)
    }

    Process {
        id: lsProc
        property string ran: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (lsProc.ran !== root.dir)
                    return
                root.listing = FileSearch.parseBrowse(text, root.dir, root.home)
                root.statRows(root.listing)
            }
        }
        onExited: {
            if (root.dir !== "" && root.dir !== ran)
                root.startList()
        }
    }

    // one stat over the rows; a stale one is stopped first, as the names are newer
    function statRows(rows) {
        const paths = rows.map(e => e.path)
        statProc.running = false
        if (paths.length === 0)
            return
        statProc.command = ["timeout", "3", "stat", "-c", "%s\t%Y\t%n", "--"].concat(paths)
        statProc.running = true
    }

    Process {
        id: statProc
        stdout: StdioCollector {
            onStreamFinished: {
                var m = {}
                for (const line of text.split("\n")) {
                    const a = line.indexOf("\t")
                    const b = a < 0 ? -1 : line.indexOf("\t", a + 1)
                    if (b < 0)
                        continue
                    m[line.slice(b + 1)] = { size: parseInt(line.slice(0, a)), mtime: parseInt(line.slice(a + 1, b)) }
                }
                root.meta = m
            }
        }
    }

    // ── On-Demand Debounced Text / Directory Preview Reader ────────────────
    function requestPreview(path, isDir) {
        if (!path) {
            clearPreview()
            return
        }
        if (path === previewPath && !previewBusy)
            return
        _previewWanted = path
        _previewWantedDir = !!isDir
        previewDebounce.restart()
    }

    function clearPreview() {
        previewDebounce.stop()
        _previewWanted = ""
        _previewWantedDir = false
        previewPath = ""
        previewText = ""
        previewChildren = []
        previewBinary = false
        previewBusy = false
    }

    Timer {
        id: previewDebounce
        interval: 90
        onTriggered: root._runPreview()
    }

    function _runPreview() {
        if (_previewWanted === "")
            return
        if (previewProc.running)
            return
        previewProc.targetPath = _previewWanted
        previewBusy = true
        const py = [
            "import json, os, sys",
            "p = sys.argv[1]",
            "show_hid = sys.argv[2] == '1'",
            "if os.path.isdir(p):",
            "    try:",
            "        items = []",
            "        with os.scandir(p) as it:",
            "            for e in it:",
            "                if not show_hid and e.name.startswith('.'): continue",
            "                try: d = e.is_dir()",
            "                except OSError: d = False",
            "                items.append({'name': e.name, 'dir': d})",
            "        items.sort(key=lambda x: (0 if x['dir'] else 1, x['name'].lower()))",
            "        print(json.dumps({'kind': 'dir', 'total': len(items), 'children': items[:12]}))",
            "    except Exception:",
            "        print(json.dumps({'kind': 'dir', 'total': 0, 'children': []}))",
            "elif os.path.isfile(p):",
            "    try:",
            "        with open(p, 'rb') as f: raw = f.read(2400)",
            "        if b'\\x00' in raw:",
            "            print(json.dumps({'kind': 'bin'}))",
            "        else:",
            "            txt = raw.decode('utf-8', errors='replace')",
            "            lines = txt.splitlines()[:22]",
            "            print(json.dumps({'kind': 'text', 'text': '\\n'.join(lines)}))",
            "    except Exception:",
            "        print(json.dumps({'kind': 'bin'}))",
            "else:",
            "    print(json.dumps({'kind': 'none'}))"
        ].join("\n")
        previewProc.command = ["python3", "-I", "-c", py, _previewWanted, UserSettings.launcherFileHidden ? "1" : "0"]
        previewProc.running = true
    }

    Process {
        id: previewProc
        property string targetPath: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (previewProc.targetPath !== root._previewWanted)
                    return
                root.previewPath = previewProc.targetPath
                try {
                    const res = JSON.parse(text)
                    if (res.kind === "dir") {
                        root.previewChildren = res.children || []
                        root.previewText = ""
                        root.previewBinary = false
                    } else if (res.kind === "text") {
                        root.previewText = res.text || ""
                        root.previewChildren = []
                        root.previewBinary = false
                    } else {
                        root.previewText = ""
                        root.previewChildren = []
                        root.previewBinary = true
                    }
                } catch (e) {
                    root.previewText = ""
                    root.previewChildren = []
                    root.previewBinary = true
                }
            }
        }
        onExited: {
            root.previewBusy = false
            if (root._previewWanted !== "" && root._previewWanted !== previewProc.targetPath)
                root._runPreview()
        }
    }
}
