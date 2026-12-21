.pragma library

// Pure JS parser for `mpc` queue & status output used by `services/MpcQueue.qml`.
// Free of QML types so it can be inspected and tested with plain `node`.

// Extracts a clean fallback track title from a file path when ID3/Vorbis title is missing.
function titleFromPath(path) {
    if (typeof path !== "string" || path.trim() === "")
        return "Untitled"
    const clean = path.trim().replace(/\/+$/, "")
    const slash = clean.lastIndexOf("/")
    const base = slash >= 0 ? clean.slice(slash + 1) : clean
    return base.replace(/\.[^.]+$/, "") || base
}

// Parses combined stdout from:
//   CUR\t<position>
//   STATUS_START
//   <mpc status lines>
//   PLAYLIST_START
//   <position>\t<title>\t<artist>\t<time>\t<file>
// Returns `{ ok, currentPos, state, repeat, random, single, consume, tracks, error }`.
function parse(stdout) {
    const empty = {
        ok: false, currentPos: -1, state: "stopped",
        repeat: false, random: false, single: false, consume: false,
        tracks: [], error: ""
    }
    if (typeof stdout !== "string" || stdout.trim() === "")
        return Object.assign({}, empty, { error: "MPD unavailable" })

    const lines = stdout.split("\n")
    let section = ""
    let currentPos = -1
    let state = "stopped"
    let repeat = false
    let random = false
    let single = false
    let consume = false
    let sawStatus = false
    const tracks = []

    for (const raw of lines) {
        if (raw.startsWith("CUR\t")) {
            const n = parseInt(raw.slice(4).trim(), 10)
            if (isFinite(n) && n > 0)
                currentPos = n
            continue
        }
        if (raw === "STATUS_START") {
            section = "status"
            continue
        }
        if (raw === "PLAYLIST_START") {
            section = "playlist"
            continue
        }

        if (section === "status") {
            const s = raw.trim()
            if (!s) continue
            sawStatus = true
            if (/^\[playing\]/i.test(s)) state = "playing"
            else if (/^\[paused\]/i.test(s)) state = "paused"
            // Parse mode line: "volume: 80%   repeat: on   random: off   single: off   consume: off"
            const rep = s.match(/\brepeat:\s*(on|off)/i)
            const rnd = s.match(/\brandom:\s*(on|off)/i)
            const sng = s.match(/\bsingle:\s*(on|off|oneshot)/i)
            const cns = s.match(/\bconsume:\s*(on|off)/i)
            if (rep) repeat = rep[1].toLowerCase() === "on"
            if (rnd) random = rnd[1].toLowerCase() === "on"
            if (sng) single = sng[1].toLowerCase() !== "off"
            if (cns) consume = cns[1].toLowerCase() === "on"
            // Fallback current position from "#3/24" when `mpc current` returned empty (e.g. stopped)
            if (currentPos < 0) {
                const posM = s.match(/#(\d+)\/\d+/)
                if (posM) currentPos = parseInt(posM[1], 10)
            }
        } else if (section === "playlist") {
            if (raw.trim() === "") continue
            const p = raw.split("\t")
            const pos = parseInt(p[0], 10)
            if (!isFinite(pos) || pos <= 0) continue
            const rawTitle = (p[1] || "").trim()
            const artist = (p[2] || "").trim()
            const duration = (p[3] || "").trim()
            const file = (p[4] || "").trim()
            tracks.push({
                pos: pos,
                title: rawTitle !== "" ? rawTitle : titleFromPath(file),
                artist: artist,
                duration: duration,
                file: file
            })
        }
    }

    if (!sawStatus && tracks.length === 0)
        return Object.assign({}, empty, { error: "MPD unavailable" })

    return {
        ok: true,
        currentPos: currentPos,
        state: state,
        repeat: repeat,
        random: random,
        single: single,
        consume: consume,
        tracks: tracks,
        error: ""
    }
}
