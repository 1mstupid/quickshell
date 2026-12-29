.pragma library

const FILE_GLYPH = "󰈔"
const FOLDER_GLYPH = "󰉋"

function tilde(path, home) {
    if (home !== "" && path === home)
        return "~"
    if (home !== "" && path.indexOf(home + "/") === 0)
        return "~" + path.slice(home.length)
    return path
}

function parentOf(path) {
    const clean = path.replace(/\/+$/, "")
    const i = clean.lastIndexOf("/")
    return i <= 0 ? "/" : clean.slice(0, i)
}

function expandHome(path, home) {
    const t = String(path ?? "").trim()
    if (t === "~") return home || "/"
    if (t.indexOf("~/") === 0) return (home || "") + t.slice(1)
    return t
}

// Splits a path-style query (`~`, `~/`, `~/Doc`, `~/Projects/qui`, `/etc/nix`) into
// the concrete directory to list (`dir`) and the live filter text inside it (`filter`).
function splitPathQuery(rawQuery, home) {
    const expanded = expandHome(rawQuery, home)
    if (expanded === "" || expanded === "/")
        return { dir: "/", filter: "", trailingSlash: true }
    if (expanded === home && String(rawQuery ?? "").trim() === "~")
        return { dir: home || "/", filter: "", trailingSlash: true }
    if (expanded.charAt(expanded.length - 1) === "/") {
        const clean = expanded.replace(/\/+$/, "")
        return { dir: clean === "" ? "/" : clean, filter: "", trailingSlash: true }
    }
    const idx = expanded.lastIndexOf("/")
    if (idx <= 0)
        return { dir: "/", filter: expanded.slice(1), trailingSlash: false }
    return {
        dir: expanded.slice(0, idx),
        filter: expanded.slice(idx + 1),
        trailingSlash: false
    }
}

function escapeRegex(s) {
    return String(s).replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
}

// Builds an `fd` regex pattern from a user query:
//   - Multi-word queries (`katsu curry`) match any separator (`katsu.*curry`)
//   - Queries containing `/` enable `--full-path` so `proj/shell` matches across folders
function buildFdPattern(rawQuery) {
    const q = String(rawQuery ?? "").trim()
    if (q === "")
        return { pattern: "", fullPath: false }
    const fullPath = q.indexOf("/") >= 0
    const tokens = q.split(/\s+/).filter(Boolean)
    const pattern = tokens.map(escapeRegex).join(".*")
    return { pattern: pattern, fullPath: fullPath }
}

// "4.2 MB": whole numbers from 10 up, one decimal below
function fmtSize(bytes) {
    const units = ["B", "KB", "MB", "GB", "TB"]
    let v = bytes
    let i = 0
    while (v >= 1024 && i < units.length - 1) {
        v /= 1024
        i++
    }
    if (i === 0)
        return v + " B"
    return (v < 10 ? v.toFixed(1) : Math.round(v)) + " " + units[i]
}

// the time of today's files, the date of older ones; seconds since the epoch in, text out
function fmtDate(epochSec, nowMs, clock24) {
    const d = new Date(epochSec * 1000)
    const n = new Date(nowMs)
    if (d.toDateString() === n.toDateString()) {
        const h = d.getHours()
        const min = String(d.getMinutes()).padStart(2, "0")
        if (clock24 !== false)
            return String(h).padStart(2, "0") + ":" + min
        const ap = h >= 12 ? "PM" : "AM"
        const h12 = h % 12 === 0 ? 12 : h % 12
        return h12 + ":" + min + " " + ap
    }
    const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    return d.getDate() + " " + months[d.getMonth()] + " " + d.getFullYear()
}

// the entries of one folder, as fd lists them with a depth of one: folders first, then by name
function parseBrowse(out, dir, home) {
    return parseFd(out, home)
        .filter(e => parentOf(e.path) === dir)
        .sort((a, b) => (a.dir === b.dir ? 0 : a.dir ? -1 : 1)
            || a.name.toLowerCase().localeCompare(b.name.toLowerCase())
            || a.name.localeCompare(b.name))
}

// the row's second line: where it lives, then a file's size and when it changed.
// meta is the stat of the path, or undefined while it is still being read.
function describe(e, meta, nowMs, clock24) {
    const parts = e.dir ? ["Folder", e.sub] : [e.sub]
    if (meta) {
        if (!e.dir)
            parts.push(fmtSize(meta.size))
        parts.push(fmtDate(meta.mtime, nowMs, clock24))
    }
    return parts.join("  ·  ")
}

// fd's lines as rows, the shallowest first; a folder's line ends in "/"
function parseFd(out, home) {
    const rows = []

    for (const line of String(out ?? "").split("\n")) {
        if (line === "")
            continue

        const isDir = line.length > 1 && line.charAt(line.length - 1) === "/"
        rows.push({
            path: isDir ? line.slice(0, -1) : line,
            dir: isDir
        })
    }

    const depth = p => p.split("/").length

    rows.sort((a, b) =>
        depth(a.path) - depth(b.path)
        || a.path.localeCompare(b.path)
    )

    return rows.map(r => ({
        path: r.path,
        name: r.path.slice(r.path.lastIndexOf("/") + 1),
        dir: r.dir,
        glyph: r.dir ? FOLDER_GLYPH : FILE_GLYPH,
        sub: tilde(parentOf(r.path), home)
    }))
}

function stemOf(name) {
    const dot = name.lastIndexOf(".")
    return dot > 0 ? name.slice(0, dot) : name
}

function isHiddenSegment(relPath) {
    const segs = String(relPath ?? "").split("/")
    for (let i = 0; i < segs.length; i++) {
        if (segs[i].length > 1 && segs[i].charAt(0) === ".")
            return true
    }
    return false
}

// Relevance ranker for file search results: prioritizes exact filename / exact stem /
// prefix / multi-token matches and user directories over deep hidden paths, plus frecency.
function rankFiles(entries, query, useFuzzy, scoreFn, frecencyFn, limit) {
    const list = Array.isArray(entries) ? entries : []
    const q = String(query ?? "").trim()
    if (q === "")
        return list.slice(0, limit || list.length)

    const low = q.toLowerCase()
    const tokens = low.split(/\s+/).filter(Boolean)
    const hasSlash = low.indexOf("/") >= 0
    const scored = []

    for (let i = 0; i < list.length; i++) {
        const e = list[i]
        const name = e.name || ""
        const nameLow = name.toLowerCase()
        const stemLow = stemOf(name).toLowerCase()
        const fullRel = (e.sub ? (e.sub + "/") : "") + name
        const fullLow = fullRel.toLowerCase()

        let best = -1

        if (!hasSlash) {
            if (nameLow === low) {
                best = 1400
            } else if (stemLow === low) {
                best = 1280
            } else {
                const nm = scoreFn(name, q, useFuzzy)
                if (nm) best = Math.max(best, nm.score)

                // Multi-word filename match (`katsu curry` -> `katsu_curry.pdf`)
                if (tokens.length > 1) {
                    let allHit = true
                    let sum = 0
                    for (let t = 0; t < tokens.length; t++) {
                        const tm = scoreFn(name, tokens[t], useFuzzy)
                        if (!tm) { allHit = false; break }
                        sum += tm.score
                    }
                    if (allHit)
                        best = Math.max(best, 760 + Math.round(sum / tokens.length * 0.25))
                }
            }
        }

        // Fall back to full relative path match (needed for `proj/file` or parent-folder queries)
        if (best < 0 || hasSlash) {
            const pm = scoreFn(fullRel, q, useFuzzy)
            if (pm) {
                best = Math.max(best, hasSlash ? pm.score + 120 : Math.round(pm.score * 0.72))
            } else if (tokens.length > 1) {
                let allPath = true
                for (let t = 0; t < tokens.length; t++) {
                    if (fullLow.indexOf(tokens[t]) < 0) { allPath = false; break }
                }
                if (allPath)
                    best = Math.max(best, 440)
            }
        }

        if (best < 0)
            continue

        const depth = (e.path || "").split("/").length
        const hiddenPen = isHiddenSegment(e.sub) ? -140 : 0
        const depthPen = Math.min(90, Math.max(0, depth - 3) * 14)
        const dirBoost = e.dir && nameLow === low ? 40 : 0
        const frec = frecencyFn ? frecencyFn("file:" + e.path, low) : 0

        scored.push({
            entry: e,
            score: best + dirBoost + frec + hiddenPen - depthPen,
            depth: depth
        })
    }

    scored.sort((a, b) =>
        b.score - a.score
        || a.depth - b.depth
        || a.entry.name.toLowerCase().localeCompare(b.entry.name.toLowerCase())
    )

    const cap = limit && limit > 0 ? limit : scored.length
    return scored.slice(0, cap).map(x => x.entry)
}
