pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Standalone Tray state, persistence, folder/recent scanner, and multi-file operations.
// Persists pinned real folders and virtual drop shelves to ~/.local/state/lumin/tray.json
// (automatically migrating legacy ~/.local/state/lumin/tray entries on first run).
Singleton {
    id: root

    readonly property string home: Quickshell.env("HOME")
    readonly property string stateDir: home + "/.local/state/lumin"
    readonly property string statePath: stateDir + "/tray.json"
    readonly property string legacyPath: stateDir + "/tray"

    // Panel visibility & pinned (non-blocking edge-docked) state
    property bool open: false
    property bool pinned: false

    // Persisted model:
    //   folders: [{ id, name, path }]
    //   shelves: [{ id, name, items: [path, ...], updatedAt: epochSec }]
    property var folders: []
    property var shelves: [{ id: "drops", name: "Drops", items: [], updatedAt: 0 }]
    property bool loaded: false

    // Live scan metadata (refreshed on open and after mutations; zero idle polling while closed):
    //   folderMeta[id] = { count, latestMtime, missing, previews: [path, ...] }
    //   shelfMeta[id]  = { count, latestMtime, previews: [path, ...], entries: [...] }
    property var folderMeta: ({})
    property var shelfMeta: ({})
    // Up to 36 newest non-directory files merged across all pinned real folders.
    property var recentFiles: []
    property bool scanning: false

    // Quick path suggestions populated from existing $HOME / XDG directories.
    property var homeDirs: []
    // Live directory autocompletions for the Pin Folder input box: [{ name, path, display, pinned }]
    property var dirCompletions: []
    property string _dirCompQuery: ""

    // Active real-folder drill-in listing
    property string listedDir: ""
    property var dirEntries: []
    property bool dirLoading: false

    // Yazi-style yank / cut file register:
    //   clipMode: "" | "copy" | "cut"
    //   clipPaths: [path, ...]
    //   clipMap: { [path]: "copy" | "cut" }
    //   clipSourceShelf: shelf id when cut originated inside a virtual shelf
    property string clipMode: ""
    property var clipPaths: []
    property var clipMap: ({})
    property string clipSourceShelf: ""
    readonly property bool hasClipboard: clipMode !== "" && clipPaths.length > 0

    // Status message signal for inline feedback inside TrayPanel
    signal feedback(string message, bool isError)
    // Emitted after a successful disk move so TrayPanel can offer 5s Ctrl+Z undo
    signal moveCompleted(var movedPairs, string destLabel)

    // Convenience accessors for AppLauncher (`^t`) and SharePanel drops
    readonly property var dropsShelf: {
        for (let i = 0; i < shelves.length; i++) {
            if (shelves[i].id === "drops")
                return shelves[i]
        }
        return { id: "drops", name: "Drops", items: [], updatedAt: 0 }
    }
    readonly property var dropsItems: dropsShelf ? (dropsShelf.items || []) : []
    readonly property int dropsCount: dropsItems.length

    function inDrops(path) {
        return dropsItems.indexOf(path) >= 0
    }

    function fileUrl(path) {
        return "file://" + String(path).split("/").map(encodeURIComponent).join("/")
    }

    function nameOf(path) {
        const clean = String(path || "").replace(/\/+$/, "")
        const i = clean.lastIndexOf("/")
        return i >= 0 ? clean.slice(i + 1) : clean
    }

    function parentOf(path) {
        const clean = String(path || "").replace(/\/+$/, "")
        const i = clean.lastIndexOf("/")
        return i <= 0 ? "/" : clean.slice(0, i)
    }

    function tilde(path) {
        if (!path)
            return ""
        if (home !== "" && path === home)
            return "~"
        if (home !== "" && path.indexOf(home + "/") === 0)
            return "~" + path.slice(home.length)
        return path
    }

    function expandPath(raw) {
        let s = String(raw || "").trim()
        if (s === "")
            return ""
        if (s.indexOf("file://") === 0) {
            try {
                s = decodeURIComponent(s.slice(7))
            } catch (e) {
                return ""
            }
        }
        if (s === "~")
            s = home
        else if (s.indexOf("~/") === 0)
            s = home + s.slice(1)
        if (s.length > 1)
            s = s.replace(/\/+$/, "")
        return s
    }

    function normalizePaths(input) {
        const out = []
        if (!input)
            return out
        const len = input.length !== undefined ? input.length : 0
        for (let i = 0; i < len; i++) {
            const p = expandPath(input[i])
            if (p !== "" && out.indexOf(p) < 0)
                out.push(p)
        }
        return out
    }

    function isImagePath(path) {
        return /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(String(path || ""))
    }

    function isMediaPath(path) {
        return /\.(mp4|mkv|webm|mov|avi|m4v|flv|wmv|mpg|mpeg|ogv|3gp|mp3|m4a|flac|ogg|opus|wav|aac|alac|wma|psd|xcf|tif|tiff|heic|heif|avif|jxl|ico|tga|dds|exr|hdr|cr2|nef|arw|dng|raf|orf)$/i.test(String(path || ""))
    }

    function isThumbablePath(path) {
        return /\.(mp4|mkv|webm|mov|avi|m4v|flv|wmv|mpg|mpeg|ogv|3gp|mp3|m4a|flac|ogg|opus|wav|aac|alac|wma|pdf|ps|eps|ai|epub|cbz|odt|ods|odp|docx|pptx|xlsx|kra|ora|psd|xcf|tif|tiff|heic|heif|avif|jxl|ico|tga|dds|exr|hdr|cr2|nef|arw|dng|raf|orf|ttf|otf|woff|woff2)$/i.test(String(path || ""))
    }

    // Debounced live directory autocompletion for the Pin Folder input box
    function requestDirComplete(rawText) {
        const q = String(rawText || "").trim()
        _dirCompQuery = q
        if (q === "") {
            dirCompTimer.stop()
            dirCompletions = []
            return
        }
        dirCompTimer.restart()
    }

    function clearDirCompletions() {
        _dirCompQuery = ""
        dirCompTimer.stop()
        dirCompletions = []
    }

    Timer {
        id: dirCompTimer
        interval: 80
        onTriggered: root.runDirComplete()
    }

    function runDirComplete() {
        if (_dirCompQuery === "") {
            dirCompletions = []
            return
        }
        if (dirCompProc.running)
            return
        const q = _dirCompQuery
        dirCompProc.ranFor = q
        const pinnedPaths = folders.map(f => f.path)
        const req = JSON.stringify({ query: q, home: home, pinned: pinnedPaths })
        dirCompProc.command = ["python3", "-c", `
import json, os, sys

req = json.loads(sys.argv[1])
raw = req["query"]
home = req["home"]
pinned = set(req.get("pinned", []))

# Resolve ~ and treat bare relative input as relative to $HOME
if raw == "~":
    expanded = home
    trailing = False
elif raw.startswith("~/"):
    expanded = home + raw[1:]
    trailing = raw.endswith("/")
elif raw.startswith("/"):
    expanded = raw
    trailing = raw.endswith("/")
else:
    expanded = os.path.join(home, raw)
    trailing = raw.endswith("/")

if trailing and os.path.isdir(expanded):
    parent = expanded.rstrip("/") or "/"
    prefix = ""
else:
    clean = expanded.rstrip("/")
    parent = os.path.dirname(clean) or "/"
    prefix = os.path.basename(clean)

show_hidden = prefix.startswith(".")
pref_low = prefix.lower()
exact_prefix = []
contains = []

if os.path.isdir(parent):
    try:
        with os.scandir(parent) as it:
            for entry in it:
                name = entry.name
                if not show_hidden and name.startswith("."):
                    continue
                try:
                    if not entry.is_dir(follow_symlinks=True):
                        continue
                except OSError:
                    continue
                low = name.lower()
                if pref_low == "" or low.startswith(pref_low):
                    exact_prefix.append((name, entry.path))
                elif pref_low in low:
                    contains.append((name, entry.path))
    except OSError:
        pass

exact_prefix.sort(key=lambda t: t[0].lower())
contains.sort(key=lambda t: t[0].lower())
merged = (exact_prefix + contains)[:10]

def tilde(p):
    if home and p == home:
        return "~"
    if home and p.startswith(home + "/"):
        return "~" + p[len(home):]
    return p

out = []
for name, p in merged:
    out.append({
        "name": name,
        "path": p,
        "display": tilde(p),
        "pinned": p in pinned,
    })

print(json.dumps(out))
`, req]
        dirCompProc.running = true
    }

    Process {
        id: dirCompProc
        property string ranFor: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (dirCompProc.ranFor !== root._dirCompQuery)
                    return
                try {
                    const parsed = JSON.parse(text)
                    root.dirCompletions = Array.isArray(parsed) ? parsed : []
                } catch (e) {
                    root.dirCompletions = []
                }
            }
        }
        onExited: {
            if (root._dirCompQuery !== "" && root._dirCompQuery !== ranFor)
                root.runDirComplete()
        }
    }

    // ── Panel lifecycle & IPC ──────────────────────────────────────────────
    function show() {
        if (FocusMode.active)
            return
        open = true
        scanAll()
    }

    function hide() {
        open = false
    }

    function toggle() {
        if (FocusMode.active) {
            open = false
            return
        }
        if (open)
            hide()
        else
            show()
    }

    function togglePin() {
        pinned = !pinned
        Sounds.play("toggle")
    }

    IpcHandler {
        target: "tray"
        function toggle(): void { root.toggle() }
        function show(): void { root.show() }
        function hide(): void { root.hide() }
        function pin(): void {
            if (!root.open)
                root.show()
            root.togglePin()
        }
    }

    // ── Persistence (~/.local/state/lumin/tray.json) ───────────────────────
    function ensureDropsShelf(list) {
        const out = Array.isArray(list) ? list.slice() : []
        if (!out.some(s => s && s.id === "drops"))
            out.push({ id: "drops", name: "Drops", items: [], updatedAt: 0 })
        return out.map(s => ({
            id: String(s.id || "shelf-" + Math.random().toString(36).slice(2, 7)),
            name: String(s.name || "Shelf"),
            items: Array.isArray(s.items) ? s.items.filter(p => typeof p === "string" && p !== "") : [],
            updatedAt: Number(s.updatedAt || 0)
        }))
    }

    function sanitizeFolders(list) {
        if (!Array.isArray(list))
            return []
        const seen = {}
        const out = []
        for (const f of list) {
            if (!f || typeof f.path !== "string")
                continue
            const p = expandPath(f.path)
            if (p === "" || seen[p])
                continue
            seen[p] = true
            out.push({
                id: String(f.id || slugify(f.name || nameOf(p))),
                name: String(f.name || nameOf(p) || p),
                path: p
            })
        }
        return out
    }

    function slugify(name) {
        const base = String(name || "item").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "item"
        let id = base
        let n = 2
        const used = {}
        for (const f of folders) used[f.id] = true
        for (const s of shelves) used[s.id] = true
        while (used[id]) {
            id = base + "-" + n
            n++
        }
        return id
    }

    function save() {
        const payload = JSON.stringify({
            version: 1,
            folders: folders,
            shelves: shelves
        }, null, 2) + "\n"
        stateFile.setText(payload)
    }

    FileView {
        id: stateFile
        path: root.statePath
        atomicWrites: true
        onLoaded: {
            try {
                const parsed = JSON.parse(text())
                root.folders = root.sanitizeFolders(parsed.folders)
                root.shelves = root.ensureDropsShelf(parsed.shelves)
                root.loaded = true
                root.probeHomeDirs()
                root.scanAll()
            } catch (e) {
                root.initFirstRun()
            }
        }
        onLoadFailed: root.initFirstRun()
    }

    function initFirstRun() {
        if (initProc.running)
            return
        initProc.command = ["python3", "-c", `
import json, os, subprocess, sys

home = os.path.expanduser("~")
state_dir = os.path.join(home, ".local", "state", "lumin")
os.makedirs(state_dir, exist_ok=True)

def xdg(key, fallback):
    try:
        out = subprocess.check_output(["xdg-user-dir", key], stderr=subprocess.DEVNULL, text=True).strip()
        if out and out != home and os.path.isdir(out):
            return out
    except Exception:
        pass
    p = os.path.join(home, fallback)
    return p if os.path.isdir(p) else ""

pics = xdg("PICTURES", "Pictures")
dl = xdg("DOWNLOAD", "Downloads")
docs = xdg("DOCUMENTS", "Documents")
shots = os.path.join(pics, "Screenshots") if pics else os.path.join(home, "Pictures", "Screenshots")

folders = []
seen = set()
def add_folder(fid, name, path):
    if path and os.path.isdir(path) and path not in seen:
        seen.add(path)
        folders.append({"id": fid, "name": name, "path": path})

add_folder("screenshots", "Screenshots", shots)
add_folder("downloads", "Downloads", dl)
add_folder("pictures", "Pictures", pics)

drops_items = []
legacy_path = os.path.join(state_dir, "tray")
if os.path.isfile(legacy_path):
    try:
        with open(legacy_path, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                p = line.strip()
                if not p:
                    continue
                if os.path.isdir(p):
                    add_folder("dir-" + str(len(folders)), os.path.basename(p.rstrip("/")) or p, p)
                elif p not in drops_items:
                    drops_items.append(p)
    except Exception:
        pass

if not folders and docs:
    add_folder("documents", "Documents", docs)

suggestions = []
for name, p in [
    ("Screenshots", shots),
    ("Downloads", dl),
    ("Pictures", pics),
    ("Documents", docs),
    ("Desktop", os.path.join(home, "Desktop")),
    ("Videos", os.path.join(home, "Videos")),
    ("Projects", os.path.join(home, "Projects")),
]:
    if p and os.path.isdir(p) and not any(s["path"] == p for s in suggestions):
        suggestions.append({"name": name, "path": p})

print(json.dumps({
    "folders": folders,
    "dropsItems": drops_items,
    "suggestions": suggestions
}))
`]
        initProc.running = true
    }

    Process {
        id: initProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text)
                    root.folders = root.sanitizeFolders(data.folders || [])
                    const drops = {
                        id: "drops",
                        name: "Drops",
                        items: Array.isArray(data.dropsItems) ? data.dropsItems : [],
                        updatedAt: (data.dropsItems && data.dropsItems.length > 0) ? Math.floor(Date.now() / 1000) : 0
                    }
                    root.shelves = [drops]
                    root.homeDirs = Array.isArray(data.suggestions) ? data.suggestions : []
                } catch (e) {
                    root.folders = []
                    root.shelves = [{ id: "drops", name: "Drops", items: [], updatedAt: 0 }]
                }
                root.loaded = true
                root.save()
                root.scanAll()
            }
        }
    }

    function probeHomeDirs() {
        if (probeProc.running)
            return
        probeProc.command = ["python3", "-c", `
import json, os, subprocess
home = os.path.expanduser("~")
def xdg(key, fallback):
    try:
        out = subprocess.check_output(["xdg-user-dir", key], stderr=subprocess.DEVNULL, text=True).strip()
        if out and out != home and os.path.isdir(out):
            return out
    except Exception:
        pass
    p = os.path.join(home, fallback)
    return p if os.path.isdir(p) else ""
pics = xdg("PICTURES", "Pictures")
candidates = [
    ("Screenshots", os.path.join(pics, "Screenshots") if pics else os.path.join(home, "Pictures", "Screenshots")),
    ("Downloads", xdg("DOWNLOAD", "Downloads")),
    ("Pictures", pics),
    ("Documents", xdg("DOCUMENTS", "Documents")),
    ("Desktop", xdg("DESKTOP", "Desktop")),
    ("Videos", xdg("VIDEOS", "Videos")),
    ("Projects", os.path.join(home, "Projects")),
]
out = []
seen = set()
for name, p in candidates:
    if p and os.path.isdir(p) and p not in seen:
        seen.add(p)
        out.append({"name": name, "path": p})
print(json.dumps(out))
`]
        probeProc.running = true
    }

    Process {
        id: probeProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text)
                    if (Array.isArray(parsed))
                        root.homeDirs = parsed
                } catch (e) {}
            }
        }
    }

    // ── Batched Folder & Recent Scanner ────────────────────────────────────
    property bool _rescanQueued: false

    function scanAll() {
        if (!loaded)
            return
        if (scanProc.running) {
            _rescanQueued = true
            return
        }
        scanning = true
        _rescanQueued = false
        const req = JSON.stringify({ folders: folders, shelves: shelves })
        scanProc.command = ["python3", "-c", `
import json, os, sys

IMG_EXT = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".svg"}
RICH_IMG_EXT = {".psd", ".xcf", ".tif", ".tiff", ".heic", ".heif", ".avif", ".jxl", ".ico", ".tga", ".dds", ".exr", ".hdr", ".cr2", ".nef", ".arw", ".dng", ".raf", ".orf"}
AV_EXT = {".mp4", ".mkv", ".webm", ".mov", ".avi", ".m4v", ".flv", ".wmv", ".mpg", ".mpeg", ".ogv", ".3gp", ".mp3", ".m4a", ".flac", ".ogg", ".opus", ".wav", ".aac", ".alac", ".wma"}
DOC_THUMB_EXT = {".pdf", ".ps", ".eps", ".ai", ".epub", ".cbz", ".odt", ".ods", ".odp", ".docx", ".pptx", ".xlsx", ".kra", ".ora", ".ttf", ".otf", ".woff", ".woff2"}
MEDIA_EXT = AV_EXT | RICH_IMG_EXT
THUMB_EXT = MEDIA_EXT | DOC_THUMB_EXT

def ext_flags(name):
    _, ext = os.path.splitext(name.lower())
    return (ext in IMG_EXT), (ext in MEDIA_EXT), (ext in THUMB_EXT)

payload = json.loads(sys.argv[1])
folder_meta = {}
recent_map = {}

for f in payload.get("folders", []):
    fid = f.get("id", "")
    fname = f.get("name", "")
    fpath = f.get("path", "")
    if not fpath or not os.path.isdir(fpath):
        folder_meta[fid] = {"count": 0, "latestMtime": 0, "missing": True, "previews": []}
        continue
    items = []
    latest = 0.0
    count = 0
    try:
        with os.scandir(fpath) as it:
            for entry in it:
                if entry.name.startswith("."):
                    continue
                try:
                    st = entry.stat(follow_symlinks=True)
                    is_dir = entry.is_dir(follow_symlinks=True)
                except OSError:
                    continue
                count += 1
                mt = float(st.st_mtime)
                if mt > latest:
                    latest = mt
                is_img, is_med, has_thumb = (False, False, False) if is_dir else ext_flags(entry.name)
                if not is_dir:
                    items.append((is_img or has_thumb, mt, entry.path))
                    prev = recent_map.get(entry.path)
                    if prev is None or mt > prev["mtime"]:
                        recent_map[entry.path] = {
                            "path": entry.path,
                            "name": entry.name,
                            "folderId": fid,
                            "folderName": fname,
                            "dir": False,
                            "size": int(st.st_size),
                            "mtime": mt,
                            "isImage": is_img,
                            "isMedia": is_med,
                            "hasThumb": has_thumb,
                        }
    except OSError:
        folder_meta[fid] = {"count": 0, "latestMtime": 0, "missing": True, "previews": []}
        continue
    # Previews: newest visual media first, then newest files
    items.sort(key=lambda t: (1 if t[0] else 0, t[1]), reverse=True)
    previews = [t[2] for t in items[:3]]
    folder_meta[fid] = {
        "count": count,
        "latestMtime": latest,
        "missing": False,
        "previews": previews,
    }

recent_list = sorted(recent_map.values(), key=lambda x: x["mtime"], reverse=True)[:36]

shelf_meta = {}
for s in payload.get("shelves", []):
    sid = s.get("id", "")
    entries = []
    previews = []
    latest = float(s.get("updatedAt") or 0)
    for p in s.get("items", []):
        name = os.path.basename(p.rstrip("/")) or p
        if not os.path.exists(p):
            entries.append({
                "path": p,
                "name": name,
                "dir": False,
                "size": 0,
                "mtime": 0.0,
                "missing": True,
                "isImage": False,
                "isMedia": False,
                "hasThumb": False,
            })
            continue
        try:
            st = os.stat(p)
            is_dir = os.path.isdir(p)
            mt = float(st.st_mtime)
            if mt > latest:
                latest = mt
            is_img, is_med, has_thumb = (False, False, False) if is_dir else ext_flags(name)
            entries.append({
                "path": p,
                "name": name,
                "dir": is_dir,
                "size": int(st.st_size),
                "mtime": mt,
                "missing": False,
                "isImage": is_img,
                "isMedia": is_med,
                "hasThumb": has_thumb,
            })
            if not is_dir and (is_img or has_thumb) and len(previews) < 3:
                previews.append(p)
        except OSError:
            continue
    if len(previews) < 3:
        for e in entries:
            if not e["missing"] and not e["dir"] and e["path"] not in previews:
                previews.append(e["path"])
                if len(previews) >= 3:
                    break
    shelf_meta[sid] = {
        "count": len(entries),
        "latestMtime": latest,
        "previews": previews,
        "entries": entries,
    }

print(json.dumps({
    "folderMeta": folder_meta,
    "shelfMeta": shelf_meta,
    "recent": recent_list,
}))
`, req]
        scanProc.running = true
    }

    Process {
        id: scanProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const data = JSON.parse(text)
                    root.folderMeta = data.folderMeta || ({})
                    root.shelfMeta = data.shelfMeta || ({})
                    root.recentFiles = Array.isArray(data.recent) ? data.recent : []
                } catch (e) {}
            }
        }
        onExited: {
            root.scanning = false
            if (root._rescanQueued) {
                root._rescanQueued = false
                root.scanAll()
            }
        }
    }

    // ── Active Real-Folder Listing (Drill-in) ──────────────────────────────
    function listDir(path) {
        const clean = expandPath(path)
        listedDir = clean
        if (clean === "") {
            dirEntries = []
            dirLoading = false
            dirProc.running = false
            return
        }
        dirLoading = true
        dirProc.ranFor = clean
        dirProc.running = false
        dirProc.command = ["python3", "-c", `
import json, os, sys

IMG_EXT = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp", ".svg"}
RICH_IMG_EXT = {".psd", ".xcf", ".tif", ".tiff", ".heic", ".heif", ".avif", ".jxl", ".ico", ".tga", ".dds", ".exr", ".hdr", ".cr2", ".nef", ".arw", ".dng", ".raf", ".orf"}
AV_EXT = {".mp4", ".mkv", ".webm", ".mov", ".avi", ".m4v", ".flv", ".wmv", ".mpg", ".mpeg", ".ogv", ".3gp", ".mp3", ".m4a", ".flac", ".ogg", ".opus", ".wav", ".aac", ".alac", ".wma"}
DOC_THUMB_EXT = {".pdf", ".ps", ".eps", ".ai", ".epub", ".cbz", ".odt", ".ods", ".odp", ".docx", ".pptx", ".xlsx", ".kra", ".ora", ".ttf", ".otf", ".woff", ".woff2"}
MEDIA_EXT = AV_EXT | RICH_IMG_EXT
THUMB_EXT = MEDIA_EXT | DOC_THUMB_EXT

target = sys.argv[1]
out = []
try:
    with os.scandir(target) as it:
        for entry in it:
            if entry.name.startswith("."):
                continue
            try:
                st = entry.stat(follow_symlinks=True)
                is_dir = entry.is_dir(follow_symlinks=True)
            except OSError:
                continue
            _, ext = os.path.splitext(entry.name.lower())
            out.append({
                "path": entry.path,
                "name": entry.name,
                "dir": is_dir,
                "size": int(st.st_size),
                "mtime": float(st.st_mtime),
                "missing": False,
                "isImage": (not is_dir) and (ext in IMG_EXT),
                "isMedia": (not is_dir) and (ext in MEDIA_EXT),
                "hasThumb": (not is_dir) and (ext in THUMB_EXT),
            })
except OSError:
    pass

print(json.dumps(out))
`, clean]
        dirProc.running = true
    }

    Process {
        id: dirProc
        property string ranFor: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (dirProc.ranFor !== root.listedDir)
                    return
                try {
                    const parsed = JSON.parse(text)
                    root.dirEntries = Array.isArray(parsed) ? parsed : []
                } catch (e) {
                    root.dirEntries = []
                }
            }
        }
        onExited: {
            if (dirProc.ranFor === root.listedDir)
                root.dirLoading = false
        }
    }

    // ── Folder & Shelf Management ──────────────────────────────────────────
    function pinFolder(rawPath, customName) {
        const p = expandPath(rawPath)
        if (p === "")
            return null
        for (let i = 0; i < folders.length; i++) {
            if (folders[i].path === p) {
                feedback(folders[i].name + " is already pinned", false)
                return folders[i]
            }
        }
        const label = (customName && customName.trim() !== "") ? customName.trim() : (nameOf(p) || p)
        const entry = { id: slugify(label), name: label, path: p }
        folders = folders.concat([entry])
        save()
        scanAll()
        Sounds.play("done")
        feedback("Pinned " + label, false)
        return entry
    }

    function unpinFolder(id) {
        const idx = folders.findIndex(f => f.id === id)
        if (idx < 0)
            return null
        const removed = folders[idx]
        folders = folders.filter(f => f.id !== id)
        save()
        scanAll()
        Sounds.play("toggle")
        return { folder: removed, index: idx }
    }

    function restoreFolder(folder, idx) {
        if (!folder || folders.some(f => f.path === folder.path))
            return
        const next = folders.slice()
        const pos = Math.max(0, Math.min(next.length, idx !== undefined ? idx : next.length))
        next.splice(pos, 0, folder)
        folders = next
        save()
        scanAll()
        Sounds.play("done")
    }

    function createShelf(name) {
        const label = String(name || "").trim()
        if (label === "")
            return null
        const entry = { id: slugify(label), name: label, items: [], updatedAt: Math.floor(Date.now() / 1000) }
        shelves = shelves.concat([entry])
        save()
        scanAll()
        Sounds.play("done")
        feedback("Created shelf " + label, false)
        return entry
    }

    function deleteShelf(id) {
        if (id === "drops")
            return null
        const idx = shelves.findIndex(s => s.id === id)
        if (idx < 0)
            return null
        const removed = shelves[idx]
        shelves = shelves.filter(s => s.id !== id)
        save()
        scanAll()
        Sounds.play("toggle")
        return { shelf: removed, index: idx }
    }

    function restoreShelf(shelf, idx) {
        if (!shelf || shelves.some(s => s.id === shelf.id))
            return
        const next = shelves.slice()
        const pos = Math.max(0, Math.min(next.length, idx !== undefined ? idx : next.length))
        next.splice(pos, 0, shelf)
        shelves = next
        save()
        scanAll()
        Sounds.play("done")
    }

    function addToDrops(pathsOrUrls) {
        return addToShelf("drops", pathsOrUrls)
    }

    function addToShelf(shelfId, pathsOrUrls) {
        const paths = normalizePaths(pathsOrUrls)
        if (paths.length === 0)
            return 0
        const targetId = shelfId || "drops"
        let added = 0
        let targetName = "Drops"
        const nowSec = Math.floor(Date.now() / 1000)
        const next = shelves.map(s => {
            if (s.id !== targetId)
                return s
            targetName = s.name
            const merged = (s.items || []).slice()
            for (const p of paths) {
                if (merged.indexOf(p) < 0) {
                    merged.unshift(p)
                    added++
                }
            }
            return { id: s.id, name: s.name, items: merged, updatedAt: nowSec }
        })
        if (added > 0) {
            shelves = next
            save()
            scanAll()
            Sounds.play("done")
            const msg = added === 1 ? ("Added to " + targetName) : ("Added " + added + " to " + targetName)
            PillState.flash(msg)
            feedback(msg, false)
        } else {
            feedback("Already in " + targetName, false)
        }
        return added
    }

    function removeFromShelf(shelfId, paths) {
        const dropSet = {}
        for (const p of normalizePaths(paths))
            dropSet[p] = true
        let removedItems = []
        const nowSec = Math.floor(Date.now() / 1000)
        const next = shelves.map(s => {
            if (s.id !== shelfId)
                return s
            const kept = []
            for (const p of (s.items || [])) {
                if (dropSet[p])
                    removedItems.push(p)
                else
                    kept.push(p)
            }
            return { id: s.id, name: s.name, items: kept, updatedAt: nowSec }
        })
        if (removedItems.length > 0) {
            shelves = next
            save()
            scanAll()
            Sounds.play("toggle")
        }
        return removedItems
    }

    function clearShelf(shelfId) {
        let prev = []
        const next = shelves.map(s => {
            if (s.id !== shelfId)
                return s
            prev = (s.items || []).slice()
            return { id: s.id, name: s.name, items: [], updatedAt: Math.floor(Date.now() / 1000) }
        })
        if (prev.length > 0) {
            shelves = next
            save()
            scanAll()
            Sounds.play("toggle")
        }
        return prev
    }

    function restoreShelfItems(shelfId, items) {
        if (!items || items.length === 0)
            return
        addToShelf(shelfId, items)
    }

    // ── Multi-file Clipboard, Taildrop, Disk Copy/Move, Open & Trash ───────
    function copyFiles(paths) {
        const list = normalizePaths(paths)
        if (list.length === 0)
            return false
        const payload = list.length === 1
            ? fileUrl(list[0])
            : list.map(fileUrl).join("\r\n") + "\r\n"
        Quickshell.execDetached(["wl-copy", "--type", "text/uri-list", "--", payload])
        Sounds.play("done")
        const msg = list.length === 1 ? "Copied file" : ("Copied " + list.length + " files")
        PillState.flash(msg)
        feedback(msg, false)
        return true
    }

    function copyPaths(paths) {
        const list = normalizePaths(paths)
        if (list.length === 0)
            return false
        Quickshell.execDetached(["wl-copy", "--", list.join("\n")])
        Sounds.play("done")
        const msg = list.length === 1 ? "Copied path" : ("Copied " + list.length + " paths")
        PillState.flash(msg)
        feedback(msg, false)
        return true
    }

    function sendToTaildrop(paths, openShareTab) {
        const list = normalizePaths(paths)
        if (list.length === 0)
            return false
        for (const p of list)
            ShareService.addFile(p)
        Sounds.play("done")
        const msg = list.length === 1 ? "Queued for Taildrop" : ("Queued " + list.length + " for Taildrop")
        PillState.flash(msg)
        feedback(msg, false)
        if (openShareTab) {
            if (!pinned)
                hide()
            FocusNotchState.page = "share"
            FocusNotchState.show()
        }
        return true
    }

    function openFiles(paths) {
        const list = normalizePaths(paths)
        if (list.length === 0)
            return
        // Safety cap so accidentally selecting 50 files doesn't spawn 50 windows
        const batch = list.slice(0, 8)
        Sounds.play("launch")
        for (const p of batch)
            Quickshell.execDetached(["xdg-open", p])
        if (list.length > batch.length)
            feedback("Opened first " + batch.length + " of " + list.length + " files", false)
    }

    function openExternal(path) {
        const p = expandPath(path)
        if (p === "")
            return
        Sounds.play("launch")
        Quickshell.execDetached(["xdg-open", p])
    }

    // ── Yazi-Style Yank / Cut / Paste Register ────────────────────────────
    function stageClipboard(mode, paths, sourceShelfId) {
        const list = normalizePaths(paths)
        if (list.length === 0)
            return false
        const m = mode === "cut" ? "cut" : "copy"
        const map = {}
        for (const p of list)
            map[p] = m
        clipMode = m
        clipPaths = list
        clipMap = map
        clipSourceShelf = (m === "cut" && sourceShelfId) ? String(sourceShelfId) : ""

        // Yank also populates Wayland `text/uri-list` clipboard so external Ctrl+V works too
        if (m === "copy") {
            const payload = list.length === 1
                ? fileUrl(list[0])
                : list.map(fileUrl).join("\r\n") + "\r\n"
            Quickshell.execDetached(["wl-copy", "--type", "text/uri-list", "--", payload])
        }
        Sounds.play(m === "cut" ? "toggle" : "done")
        const noun = list.length === 1 ? nameOf(list[0]) : (list.length + " items")
        const msg = (m === "cut" ? "Cut " : "Yanked ") + noun
        PillState.flash(msg)
        feedback(msg, false)
        return true
    }

    function clearClipboard(silent) {
        if (!hasClipboard)
            return false
        clipMode = ""
        clipPaths = []
        clipMap = ({})
        clipSourceShelf = ""
        if (!silent) {
            Sounds.play("toggle")
            feedback("Cleared register", false)
        }
        return true
    }

    function _remapShelfPaths(movedPairs) {
        if (!Array.isArray(movedPairs) || movedPairs.length === 0)
            return
        const map = {}
        for (const pair of movedPairs) {
            if (pair && pair.from && pair.to)
                map[pair.from] = pair.to
        }
        let changed = false
        const next = shelves.map(s => {
            let sChanged = false
            const updated = []
            for (const p of (s.items || [])) {
                const rep = map[p] || p
                if (rep !== p)
                    sChanged = true
                if (updated.indexOf(rep) < 0)
                    updated.push(rep)
            }
            if (sChanged) {
                changed = true
                return { id: s.id, name: s.name, items: updated, updatedAt: Math.floor(Date.now() / 1000) }
            }
            return s
        })
        if (changed) {
            shelves = next
            save()
        }
    }

    function pasteToFolder(destDir) {
        if (!hasClipboard)
            return false
        const isCut = clipMode === "cut"
        transferToFolder(destDir, clipPaths, isCut, isCut)
        return true
    }

    function pasteToShelf(shelfId) {
        if (!hasClipboard || !shelfId)
            return null
        const target = shelves.find(s => s.id === shelfId)
        if (!target)
            return null
        const isCut = clipMode === "cut"
        const srcShelf = clipSourceShelf
        const before = (target.items || []).slice()
        const paths = clipPaths.slice()
        const newlyAdded = paths.filter(p => before.indexOf(p) < 0)
        addToShelf(shelfId, paths)
        let removedFromSrc = []
        if (isCut && srcShelf !== "" && srcShelf !== shelfId)
            removedFromSrc = removeFromShelf(srcShelf, paths)
        if (isCut)
            clearClipboard(true)
        return {
            shelfId: shelfId,
            shelfName: target.name,
            addedPaths: newlyAdded,
            fromShelfId: srcShelf !== shelfId ? srcShelf : "",
            removedPaths: removedFromSrc
        }
    }

    function transferToFolder(destDir, pathsOrUrls, moveMode, clearClipOnDone) {
        const dest = expandPath(destDir)
        const list = normalizePaths(pathsOrUrls)
        if (dest === "" || list.length === 0 || transferProc.running)
            return
        const req = JSON.stringify({ dest: dest, paths: list, move: !!moveMode })
        transferProc.destLabel = nameOf(dest) || dest
        transferProc.moveMode = !!moveMode
        transferProc.clearClipOnDone = !!clearClipOnDone
        transferProc.command = ["python3", "-c", `
import json, os, shutil, sys

req = json.loads(sys.argv[1])
dest = req["dest"]
paths = req["paths"]
move = bool(req.get("move"))

if not os.path.isdir(dest):
    print(json.dumps({"ok": False, "count": 0, "skippedSame": 0, "moved": [], "error": "Destination folder does not exist"}))
    sys.exit(0)

dest_abs = os.path.abspath(dest)

def unique_target(directory, name):
    base, ext = os.path.splitext(name)
    cand = os.path.join(directory, name)
    i = 1
    while os.path.exists(cand):
        cand = os.path.join(directory, f"{base}-{i}{ext}")
        i += 1
    return cand

done = 0
skipped_same = 0
moved = []
errors = []
for src in paths:
    if not os.path.exists(src):
        errors.append(os.path.basename(src) + " not found")
        continue
    try:
        src_abs = os.path.abspath(src)
        if os.path.dirname(src_abs) == dest_abs and move:
            skipped_same += 1
            continue
        if os.path.isdir(src_abs):
            try:
                if os.path.commonpath([src_abs, dest_abs]) == src_abs:
                    errors.append("Cannot " + ("move" if move else "copy") + " folder into itself")
                    continue
            except ValueError:
                pass
        dst = unique_target(dest_abs, os.path.basename(src_abs.rstrip("/")))
        if move:
            shutil.move(src_abs, dst)
            moved.append({"from": src_abs, "to": dst})
        elif os.path.isdir(src_abs):
            shutil.copytree(src_abs, dst)
        else:
            shutil.copy2(src_abs, dst)
        done += 1
    except Exception as e:
        errors.append(str(e))

print(json.dumps({"ok": len(errors) == 0, "count": done, "skippedSame": skipped_same, "moved": moved, "error": errors[0] if errors else ""}))
`, req]
        transferProc.running = true
    }

    Process {
        id: transferProc
        property string destLabel: ""
        property bool moveMode: false
        property bool clearClipOnDone: false
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text)
                    if (res.count > 0) {
                        Sounds.play("done")
                        const verb = transferProc.moveMode ? "Moved " : "Copied "
                        const msg = verb + res.count + (res.count === 1 ? " item" : " items") + " to " + transferProc.destLabel
                        PillState.flash(msg)
                        root.feedback(msg, false)
                        if (transferProc.moveMode && Array.isArray(res.moved) && res.moved.length > 0) {
                            root._remapShelfPaths(res.moved)
                            root.moveCompleted(res.moved, transferProc.destLabel)
                        }
                        if (transferProc.clearClipOnDone)
                            root.clearClipboard(true)
                        root.scanAll()
                        if (root.listedDir !== "")
                            root.listDir(root.listedDir)
                    } else if (res.error) {
                        root.feedback(res.error, true)
                    } else if (res.skippedSame > 0) {
                        root.feedback("Already in " + transferProc.destLabel, false)
                    }
                } catch (e) {
                    root.feedback("File transfer failed", true)
                }
            }
        }
    }

    function undoMove(movedPairs) {
        if (!Array.isArray(movedPairs) || movedPairs.length === 0 || undoMoveProc.running)
            return false
        undoMoveProc.command = ["python3", "-c", `
import json, os, shutil, sys
pairs = json.loads(sys.argv[1])
restored = []
errors = []
for pair in reversed(pairs):
    src = pair.get("to", "")
    dst = pair.get("from", "")
    if not src or not dst or not os.path.exists(src):
        continue
    if os.path.exists(dst):
        errors.append(os.path.basename(dst) + " already exists")
        continue
    try:
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.move(src, dst)
        restored.append({"from": src, "to": dst})
    except Exception as e:
        errors.append(str(e))
print(json.dumps({"count": len(restored), "restored": restored, "error": errors[0] if errors else ""}))
`, JSON.stringify(movedPairs)]
        undoMoveProc.running = true
        return true
    }

    Process {
        id: undoMoveProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text)
                    if (res.count > 0) {
                        root._remapShelfPaths(res.restored || [])
                        Sounds.play("done")
                        const msg = "Undid move (" + res.count + (res.count === 1 ? " item)" : " items)")
                        PillState.flash(msg)
                        root.feedback(msg, false)
                        root.scanAll()
                        if (root.listedDir !== "")
                            root.listDir(root.listedDir)
                    } else if (res.error) {
                        root.feedback(res.error, true)
                    }
                } catch (e) {
                    root.feedback("Could not undo move", true)
                }
            }
        }
    }

    function dropOnAddSlot(urls) {
        const paths = normalizePaths(urls)
        if (paths.length === 0 || classifyDropProc.running)
            return
        classifyDropProc.command = ["python3", "-c", `
import json, os, sys
dirs, files = [], []
for p in sys.argv[1:]:
    if os.path.isdir(p):
        dirs.append(p)
    elif os.path.exists(p):
        files.append(p)
print(json.dumps({"dirs": dirs, "files": files}))
`].concat(paths)
        classifyDropProc.running = true
    }

    Process {
        id: classifyDropProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text)
                    for (const d of (res.dirs || []))
                        root.pinFolder(d, "")
                    if (res.files && res.files.length > 0)
                        root.addToDrops(res.files)
                } catch (e) {}
            }
        }
    }

    function trashFiles(paths) {
        const list = normalizePaths(paths)
        if (list.length === 0 || trashProc.running)
            return
        trashProc.count = list.length
        trashProc.command = ["sh", "-c",
            "if command -v gio >/dev/null 2>&1; then gio trash -- \"$@\"; else exit 127; fi",
            "sh"].concat(list)
        trashProc.running = true
    }

    Process {
        id: trashProc
        property int count: 0
        stderr: StdioCollector { id: trashErr }
        onExited: code => {
            if (code === 0) {
                Sounds.play("toggle")
                const msg = trashProc.count === 1 ? "Moved to Trash" : ("Moved " + trashProc.count + " items to Trash")
                PillState.flash(msg)
                root.feedback(msg, false)
                root.scanAll()
                if (root.listedDir !== "")
                    root.listDir(root.listedDir)
            } else if (code === 127) {
                root.feedback("gio not installed — cannot move to Trash", true)
            } else {
                const err = trashErr.text.trim()
                root.feedback(err !== "" ? err : "Could not move to Trash", true)
            }
        }
    }
}
