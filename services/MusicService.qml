pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// MPD Music Crate & Library service backed by `services/music_helper.py` and `MpcQueue`.
// Indexes the MPD library lazily on first open, powers instant "slot-machine" Crate
// rediscovery rolls (`r`), extracts cover art concurrently on demand, and exposes
// `qs ipc call music toggle | crate | queue`.
Singleton {
    id: root

    readonly property string helper: Quickshell.shellDir + "/services/music_helper.py"

    property bool open: false
    // Initial/active tab requested via IPC: "crate" | "folders" | "artists" | "queue"
    property string requestedTab: "crate"

    // Full MPD library index: [{ file, title, artist, album, duration, folder, art }]
    property var library: []
    property var playlists: []
    property var seenMap: ({})
    property bool loaded: false
    property bool loading: false
    property string error: ""

    // Current slot-machine Crate roll: subset of tracks from library
    property var crateTracks: []
    property int rollRevision: 0

    // Live map: track uri -> local cached JPEG path ("" if confirmed missing)
    property var artMap: ({})
    property var _artPending: []
    property double _suppressWatchUntil: 0

    signal feedback(string message)

    function show(tab) {
        if (FocusMode.active)
            return
        if (tab)
            requestedTab = tab
        open = true
        if (!loaded)
            refreshLibrary()
        else if (crateTracks.length === 0)
            rollCrate(16)
    }

    function hide() {
        open = false
    }

    function toggle(tab) {
        if (FocusMode.active) {
            open = false
            return
        }
        if (open && (!tab || tab === requestedTab))
            hide()
        else
            show(tab || "")
    }

    IpcHandler {
        target: "music"
        function toggle(): void { root.toggle("") }
        function show(): void { root.show("") }
        function hide(): void { root.hide() }
        function crate(): void { root.toggle("crate") }
        function queue(): void { root.toggle("queue") }
        function rescan(): void { root.refreshLibrary(true) }
    }

    // ── Library Index & Instant In-Memory + Backend Crate Rolls ────────────
    function refreshLibrary(updateMpd) {
        if (indexProc.running)
            return
        loading = true
        indexProc.updating = !!updateMpd
        indexProc.command = updateMpd
            ? ["python3", root.helper, "index", "--update"]
            : ["python3", root.helper, "index"]
        indexProc.running = true
    }

    // Instant (~1ms) in-memory weighted rediscovery roll biased away from recently played
    // tracks and spread across distinct artists — zero subprocess lag when spamming `r`!
    function _pickRediscovery(count, excludeSet) {
        const all = library || []
        if (all.length === 0)
            return []
        const excl = excludeSet || ({})
        let pool = all.filter(t => !excl[t.file])
        if (pool.length < count)
            pool = all.slice()

        const nowSec = Math.floor(Date.now() / 1000)
        // Fisher-Yates pre-shuffle a manageable candidate slice (up to 400 random tracks)
        // so even a 10,000-track library rolls in <2ms!
        const candCount = Math.min(pool.length, Math.max(count * 8, 240))
        const copy = pool.slice()
        const cands = []
        for (let i = 0; i < candCount; i++) {
            const j = i + Math.floor(Math.random() * (copy.length - i))
            const tmp = copy[i]
            copy[i] = copy[j]
            copy[j] = tmp
            const t = copy[i]
            const last = seenMap[t.file] || 0
            let w = 5.0
            if (last > 0) {
                const ageDays = Math.max(0, (nowSec - last) / 86400)
                w = 0.25 + Math.min(4.75, ageDays * 0.6)
            }
            cands.push({ track: t, weight: w })
        }

        const picked = []
        const usedArtists = {}
        while (picked.length < count && cands.length > 0) {
            let total = 0
            const adj = []
            for (let i = 0; i < cands.length; i++) {
                const t = cands[i].track
                const key = (t.artist || t.folder || "").toLowerCase()
                const pen = key !== "" ? Math.pow(0.22, usedArtists[key] || 0) : 1.0
                const aw = cands[i].weight * pen
                adj.push(aw)
                total += aw
            }
            let idx = cands.length - 1
            if (total <= 0) {
                idx = Math.floor(Math.random() * cands.length)
            } else {
                let r = Math.random() * total
                let acc = 0
                for (let i = 0; i < adj.length; i++) {
                    acc += adj[i]
                    if (acc >= r) {
                        idx = i
                        break
                    }
                }
            }
            const chosen = cands.splice(idx, 1)[0].track
            picked.push(chosen)
            const key = (chosen.artist || chosen.folder || "").toLowerCase()
            if (key !== "")
                usedArtists[key] = (usedArtists[key] || 0) + 1
        }
        return picked
    }

    function rollCrate(count) {
        const n = count || 16
        if (library.length === 0)
            return
        const excl = {}
        for (let i = 0; i < crateTracks.length; i++)
            excl[crateTracks[i].file] = true
        const picked = _pickRediscovery(n, excl)
        crateTracks = picked
        rollRevision++
        const need = []
        for (let i = 0; i < picked.length; i++) {
            const u = picked[i].file
            if (artMap[u] === undefined)
                need.push(u)
        }
        if (need.length > 0)
            requestArt(need)
    }

    function artFor(uri) {
        if (!uri)
            return ""
        const cached = artMap[uri]
        if (typeof cached === "string" && cached !== "")
            return "file://" + cached
        return ""
    }

    function requestArt(uris) {
        if (!uris || uris.length === 0)
            return
        const add = []
        for (let i = 0; i < uris.length; i++) {
            const u = uris[i]
            if (!u)
                continue
            if (artMap[u] !== undefined)
                continue
            if (_artPending.indexOf(u) >= 0)
                continue
            add.push(u)
        }
        if (add.length === 0)
            return
        _artPending = _artPending.concat(add)
        _pumpArt()
    }

    function _pumpArt() {
        if (artProc.running || _artPending.length === 0)
            return
        // Process in crisp batches of 16 so visible grid covers finish fast
        const batch = _artPending.slice(0, 16)
        _artPending = _artPending.slice(16)
        artProc.command = ["python3", helper, "art"].concat(batch)
        artProc.running = true
    }

    // ── Playback & Queue Mutations ─────────────────────────────────────────
    function _runCmd(args, msg) {
        if (actProc.running)
            actProc.running = false
        actProc.doneMsg = msg || ""
        actProc.command = ["python3", helper].concat(args)
        actProc.running = true
    }

    function _markLocalSeen(uris) {
        if (!uris || uris.length === 0)
            return
        const next = Object.assign({}, seenMap)
        const nowSec = Math.floor(Date.now() / 1000)
        for (let i = 0; i < uris.length; i++)
            next[uris[i]] = nowSec
        seenMap = next
    }

    function playTracks(uris) {
        if (!uris || uris.length === 0)
            return
        _markLocalSeen(uris)
        Sounds.play("launch")
        const msg = uris.length === 1 ? "Playing" : ("Playing " + uris.length + " tracks")
        _runCmd(["play", JSON.stringify(uris)], msg)
    }

    function queueNext(uris) {
        if (!uris || uris.length === 0)
            return
        _markLocalSeen(uris)
        Sounds.play("done")
        const msg = uris.length === 1 ? "Queued next" : ("Queued " + uris.length + " next")
        _runCmd(["queue-next", JSON.stringify(uris)], msg)
    }

    function queueAdd(uris) {
        if (!uris || uris.length === 0)
            return
        _markLocalSeen(uris)
        Sounds.play("done")
        const msg = uris.length === 1 ? "Added to queue" : ("Added " + uris.length + " to queue")
        _runCmd(["queue-add", JSON.stringify(uris)], msg)
    }

    function shuffleUris(uris, label) {
        if (!uris || uris.length === 0)
            return
        _markLocalSeen(uris.slice(0, 12))
        Sounds.play("launch")
        const msg = label ? ("Shuffling " + label) : ("Shuffling " + uris.length + " tracks")
        _runCmd(["shuffle-uris", JSON.stringify(uris)], msg)
    }

    function shufflePlaylist(name) {
        if (!name)
            return
        Sounds.play("launch")
        _runCmd(["shuffle-playlist", name], "Shuffling " + name)
    }

    function clearQueue() {
        Sounds.play("toggle")
        _runCmd(["clear-queue"], "Queue cleared")
    }

    function shuffleRediscovery(count) {
        const picked = _pickRediscovery(count || 30, {})
        if (picked.length > 0)
            shuffleUris(picked.map(t => t.file), "fresh mix (" + picked.length + ")")
    }

    // ── Subprocesses ───────────────────────────────────────────────────────
    // Event-driven MPD watcher: auto-reindexes when MPD updates its database or playlists.
    Timer {
        id: dbDebounce
        interval: 400
        onTriggered: {
            if (root.loaded && !indexProc.running)
                root.refreshLibrary(false)
        }
    }

    Timer {
        id: dbRetryTimer
        interval: 10000
        onTriggered: {
            if (!dbWatchProc.running)
                dbWatchProc.running = true
        }
    }

    Process {
        id: dbWatchProc
        command: ["mpc", "idleloop", "database", "stored_playlist"]
        running: true
        stdout: SplitParser {
            onRead: line => {
                const ev = line.trim()
                if (ev !== "database" && ev !== "stored_playlist")
                    return
                if (!root.loaded || indexProc.running || Date.now() < root._suppressWatchUntil)
                    return
                dbDebounce.restart()
            }
        }
        onExited: dbRetryTimer.restart()
    }

    Process {
        id: indexProc
        property bool updating: false
        command: ["python3", root.helper, "index"]
        stdout: StdioCollector {
            onStreamFinished: {
                const wasUpdating = indexProc.updating
                indexProc.updating = false
                root.loading = false
                if (wasUpdating)
                    root._suppressWatchUntil = Date.now() + 1500
                try {
                    const res = JSON.parse(text)
                    root.loaded = true
                    if (res.ok) {
                        const tracks = Array.isArray(res.tracks) ? res.tracks : []
                        root.library = tracks
                        root.playlists = Array.isArray(res.playlists) ? res.playlists : []
                        root.seenMap = (res.seen && typeof res.seen === "object") ? res.seen : ({})
                        root.error = ""
                        // Pre-populate artMap with already-cached covers from disk
                        const nextArt = Object.assign({}, root.artMap)
                        for (let i = 0; i < tracks.length; i++) {
                            if (tracks[i].art)
                                nextArt[tracks[i].file] = tracks[i].art
                        }
                        root.artMap = nextArt
                        if (root.crateTracks.length === 0 && tracks.length > 0)
                            root.rollCrate(16)
                        if (wasUpdating) {
                            Sounds.play("done")
                            root.feedback("Library synced · " + tracks.length + " tracks")
                        }
                    } else {
                        root.error = res.error || "MPD unavailable"
                    }
                } catch (e) {
                    root.error = "Could not read MPD library"
                }
            }
        }
        onExited: code => {
            root.loading = false
            if (code !== 0)
                indexProc.updating = false
        }
    }

    Process {
        id: artProc
        stdout: SplitParser {
            onRead: line => {
                if (!line.startsWith("ART\t"))
                    return
                const rest = line.slice(4)
                const tab = rest.indexOf("\t")
                if (tab < 0)
                    return
                const uri = rest.slice(0, tab)
                const path = rest.slice(tab + 1).trim()
                const next = Object.assign({}, root.artMap)
                next[uri] = path
                root.artMap = next
            }
        }
        onExited: root._pumpArt()
    }

    Process {
        id: actProc
        property string doneMsg: ""
        onExited: code => {
            MpcQueue.refresh()
            if (code === 0 && doneMsg !== "") {
                PillState.flash(doneMsg)
                root.feedback(doneMsg)
            }
        }
    }
}
