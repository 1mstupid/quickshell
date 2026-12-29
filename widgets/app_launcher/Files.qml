pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../../services"
import "FileSearch.js" as FileSearch

// The launcher's file search, folder browser, live path completer, and on-demand previewer:
//   - Respects `UserSettings.launcherFileRoots`, `launcherFileHidden`, `launcherFileMaxResults`,
//     and `launcherFileMaxDepth` live.
//   - Excludes noisy cache/store/build trees during global search so `--max-results` never
//     starves out real files in Documents, Downloads, Projects, Pictures, or ~/.config.
//   - Runs at most one search `fd`, one directory `fd`, one `stat`, and one preview reader at a time.
Singleton {
    id: root

    property string query: ""
    // Raw candidate rows from the latest finished search; ranked in JS by relevance + frecency.
    property var entries: []
    readonly property bool busy: debounce.running || proc.running

    readonly property string home: Quickshell.env("HOME")
    // size and modified time by path, read once the names are in
    property var meta: ({})
    // what the running process was started with
    property string ran: ""

    // Explicit folder browse mode (`dir !== ""`)
    property string dir: ""
    property var listing: []
    readonly property bool listBusy: lsProc.running

    // Live path completion cache for `~/...` or `/...` queries before pressing Enter
    property string pathDir: ""
    property var pathListing: []
    readonly property bool pathBusy: pathProc.running

    // Live split preview state (text file snippet or directory child listing)
    property string previewPath: ""
    property string previewText: ""
    property var previewChildren: []
    property bool previewBinary: false
    property bool previewBusy: false
    property string _previewWanted: ""
    property bool _previewWantedDir: false

    // Noisy dot/cache/build directories excluded from recursive search (still browsable explicitly).
    readonly property var noiseExcludes: [
        ".git", ".cache", ".steam", ".mozilla", ".cargo", ".npm",
        ".nix-profile", ".nix-defexpr", ".compose-cache", ".pki", ".gnupg",
        ".omp", ".atuin", ".icons", ".themes",
        ".local/share", ".local/state", ".local/lib",
        "node_modules", "target", "__pycache__", ".venv", ".direnv"
    ]

    // Parsed search roots from `UserSettings.launcherFileRoots` (comma-separated, expands `~`).
    readonly property var searchRoots: {
        const raw = String(UserSettings.launcherFileRoots || "~")
        const parts = raw.split(",").map(s => s.trim()).filter(Boolean)
        const out = []
        for (let i = 0; i < parts.length; i++) {
            const p = FileSearch.expandHome(parts[i], home)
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
        interval: 110
        onTriggered: root.run()
    }

    function run() {
        if (proc.running)
            return
        ran = query
        const built = FileSearch.buildFdPattern(ran)
        if (built.pattern === "") {
            entries = []
            return
        }
        // Pull a generous candidate pool so relevance ranking always sees exact filename matches.
        const maxR = String(Math.min(400, Math.max(200, Math.round(UserSettings.launcherFileMaxResults) * 5)))
        const maxD = String(Math.max(1, Math.round(UserSettings.launcherFileMaxDepth)))
        const hid = UserSettings.launcherFileHidden ? "1" : "0"
        const fullP = built.fullPath ? "1" : "0"
        const excludeFlags = noiseExcludes.map(ex => '--exclude "' + ex + '"').join(" ")

        const script = [
            'pat="$1"; maxr="$2"; maxd="$3"; hid="$4"; fullp="$5"; shift 5',
            'n=$#; i=0',
            'while [ "$i" -lt "$n" ]; do',
            '  p="$1"; shift',
            '  [ -d "$p" ] && set -- "$@" "$p"',
            '  i=$((i + 1))',
            'done',
            '[ $# -eq 0 ] && set -- "$HOME"',
            'set -- --no-ignore ' + excludeFlags + ' --max-results "$maxr" --max-depth "$maxd" --color never --absolute-path -- "$pat" "$@"',
            '[ "$fullp" = "1" ] && set -- --full-path "$@"',
            '[ "$hid" = "1" ] && set -- --hidden "$@"',
            'exec timeout 5 fd "$@"'
        ].join("\n")
        proc.command = ["sh", "-c", script, "sh", built.pattern, maxR, maxD, hid, fullP].concat(searchRoots)
        proc.running = true
    }

    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: {
                root.entries = FileSearch.parseFd(text, root.home)
                root.statRows(root.entries.slice(0, 80))
            }
        }
        onExited: {
            if (root.query !== "" && root.query !== root.ran)
                root.run()
        }
    }

    // Explicit folder browsing (lists direct children including gitignored items)
    function browse(path) {
        let target = FileSearch.expandHome(path, home)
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
        statRows(entries.slice(0, 80))
    }

    Process {
        id: lsProc
        property string ran: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (lsProc.ran !== root.dir)
                    return
                root.listing = FileSearch.parseBrowse(text, root.dir, root.home)
                root.statRows(root.listing.slice(0, 120))
            }
        }
        onExited: {
            if (root.dir !== "" && root.dir !== ran)
                root.startList()
        }
    }

    // Live path-query directory listing (e.g. typing `~/Projects/qui` lists `~/Projects` once)
    function ensurePathDir(targetDir) {
        let clean = FileSearch.expandHome(targetDir, home)
        if (clean.length > 1) clean = clean.replace(/\/+$/, "")
        if (clean === "") {
            pathDir = ""
            pathListing = []
            pathProc.running = false
            return
        }
        if (clean === pathDir && (pathListing.length > 0 || pathProc.running))
            return
        pathDir = clean
        pathListing = []
        if (pathProc.running)
            pathProc.running = false
        else
            _startPathList()
    }

    function _startPathList() {
        if (pathDir === "")
            return
        pathProc.ran = pathDir
        const args = ["timeout", "3", "fd", "--max-depth", "1", "--max-results", "500", "--no-ignore",
                      "--color", "never", "--absolute-path"]
        if (UserSettings.launcherFileHidden)
            args.push("--hidden", "--exclude", ".git")
        args.push("--", ".", pathDir)
        pathProc.command = args
        pathProc.running = true
    }

    Process {
        id: pathProc
        property string ran: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (pathProc.ran !== root.pathDir)
                    return
                root.pathListing = FileSearch.parseBrowse(text, root.pathDir, root.home)
                root.statRows(root.pathListing.slice(0, 100))
            }
        }
        onExited: {
            if (root.pathDir !== "" && root.pathDir !== ran)
                root._startPathList()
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
                var m = Object.assign({}, root.meta)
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
