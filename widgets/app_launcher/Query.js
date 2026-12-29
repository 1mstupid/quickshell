.pragma library

// Launcher query brain: fuzzy/exact scoring, frecency ranking, math detection,
// web bangs & direct URLs, shell actions catalog, emoji matching, and unified
// rankers for apps, windows, music, clipboard, and Tray items.
// Kept free of QML types so every pure function can be tested with plain node.

// ── Math (`qalc`) ────────────────────────────────────────────────────────────
const MATH_START = /^(?:[\d(.+\-]|(?:sqrt|cbrt|sin|cos|tan|ln|log|exp|abs)\s*\()/i

const OPERATIONS = [
    /[\d)]\s*[+\-*\/^×÷]\s*[\d(.\-]/,   // 12*7, 2^-3
    /\s[+\-*\/^×÷]\s+\S/,               // 5 km + 3 m
    /[\d)]\s*[*\/^×]\s*[a-z(]/i,        // 2*pi
    /\d\s*(?:!|%$|%\s*of\s)/i,          // 5!, 15% of 80
    /\sto\s+\S/i,                       // 10 km to mi
    /^[a-z]+\s*\(.*\d.*\)/i             // sqrt(16)
]

function looksLikeMath(text) {
    const t = text.trim()
    if (!/\d/.test(t) || !MATH_START.test(t))
        return false
    if (/^\d{4}-\d{2}(?:-\d{2})?$/.test(t))
        return false
    return OPERATIONS.some(re => re.test(t))
}

function answer(out, expr) {
    const lines = out.split("\n").map(s => s.trim()).filter(s => s !== "")
    for (const l of lines)
        if (/^error/i.test(l))
            return ""
    const ok = lines.filter(l => !/^warning/i.test(l))
    if (ok.length === 0)
        return ""
    const last = ok[ok.length - 1]
    return last.toLowerCase() === expr.trim().toLowerCase() ? "" : last
}

// ── Fuzzy & Exact Scoring ────────────────────────────────────────────────────
function isBoundary(str, idx) {
    if (idx === 0)
        return true
    const prev = str.charAt(idx - 1)
    const cur = str.charAt(idx)
    if (prev === " " || prev === "-" || prev === "_" || prev === "/" || prev === "." || prev === ":")
        return true
    return prev >= "a" && prev <= "z" && cur >= "A" && cur <= "Z"
}

// Scores how well `text` matches `query`. Returns `{ score, indices }` or `null`.
function scoreText(text, query, useFuzzy) {
    const s = String(text ?? "")
    const q = String(query ?? "").trim().toLowerCase()
    if (q === "")
        return { score: 1, indices: [] }
    if (s === "")
        return null

    const low = s.toLowerCase()
    if (low === q) {
        const idxs = []
        for (let i = 0; i < q.length; i++) idxs.push(i)
        return { score: 1000, indices: idxs }
    }

    const pos = low.indexOf(q)
    if (pos >= 0) {
        const idxs = []
        for (let i = 0; i < q.length; i++) idxs.push(pos + i)
        if (pos === 0)
            return { score: 820 - Math.min(120, (s.length - q.length) * 0.6), indices: idxs }
        if (isBoundary(s, pos))
            return { score: 660 - Math.min(140, pos * 2), indices: idxs }
        return { score: 500 - Math.min(160, pos * 2), indices: idxs }
    }

    if (!useFuzzy || q.length < 2)
        return null

    // Ordered subsequence fuzzy match with acronym, word-boundary, and consecutive run bonuses.
    const idxs = []
    let qi = 0
    let score = 260
    let run = 0
    let boundaries = 0
    let lastPos = -2

    for (let si = 0; si < low.length && qi < q.length; si++) {
        if (low.charAt(si) !== q.charAt(qi))
            continue
        idxs.push(si)
        const b = isBoundary(s, si)
        if (b) {
            boundaries++
            score += (si === 0 ? 36 : 26)
        }
        if (si === lastPos + 1) {
            run++
            score += 18 + Math.min(16, run * 4)
        } else {
            run = 0
            if (lastPos >= 0)
                score -= Math.min(28, (si - lastPos - 1) * 2.5)
        }
        lastPos = si
        qi++
    }

    if (qi < q.length)
        return null

    const span = idxs[idxs.length - 1] - idxs[0] + 1
    // Guard against overly noisy fuzzy hits scattered wildly across long strings.
    if (q.length >= 3 && span > q.length * 4 + 6 && boundaries < 2 && run === 0)
        return null

    score -= Math.min(100, (span - q.length) * 1.5)
    score -= Math.min(50, idxs[0] * 0.8)
    return { score: Math.max(40, score), indices: idxs }
}

// ── Frecency Scoring ─────────────────────────────────────────────────────────
// `frecencyMap[key]` = `{ count, last, queries: { [q]: n } }`
function frecencyBonus(frecencyMap, key, query, nowSec, enabled) {
    if (!enabled || !frecencyMap || !key)
        return 0
    const rec = frecencyMap[key]
    if (!rec)
        return 0
    const ageDays = Math.max(0, (nowSec - (rec.last || 0)) / 86400)
    let bonus = Math.min(240, (rec.count || 1) * (42 / (1 + ageDays / 7)))
    const q = String(query ?? "").trim().toLowerCase()
    if (q !== "" && rec.queries && rec.queries[q])
        bonus += 520 + Math.min(220, rec.queries[q] * 45)
    return bonus
}

// ── StyledText Match Highlighting ────────────────────────────────────────────
function escapeHtml(s) {
    return String(s)
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;")
}

// Escapes `title` for Qt StyledText and highlights matched characters (exact or fuzzy).
function highlightMatch(title, term, useFuzzy, enabled, accentHex) {
    const s = String(title ?? "")
    const q = String(term ?? "").trim()
    if (enabled === false || q === "")
        return escapeHtml(s)

    const m = scoreText(s, q, useFuzzy !== false)
    if (!m || !m.indices || m.indices.length === 0)
        return escapeHtml(s)

    const openTag = accentHex ? ('<b><font color="' + accentHex + '">') : "<b>"
    const closeTag = accentHex ? "</font></b>" : "</b>"

    const mark = {}
    for (let i = 0; i < m.indices.length; i++)
        mark[m.indices[i]] = true

    let out = ""
    let inSpan = false
    for (let i = 0; i < s.length; i++) {
        const hit = !!mark[i]
        if (hit && !inSpan) {
            out += openTag
            inSpan = true
        } else if (!hit && inSpan) {
            out += closeTag
            inSpan = false
        }
        out += escapeHtml(s.charAt(i))
    }
    if (inSpan)
        out += closeTag
    return out
}

// ── Web Bangs & Direct URLs ──────────────────────────────────────────────────
const WEB_ENGINES = {
    google: { name: "Google", glyph: "󰊭", url: "https://www.google.com/search?q=%s" },
    ddg:    { name: "DuckDuckGo", glyph: "󰇥", url: "https://duckduckgo.com/?q=%s" },
    kagi:   { name: "Kagi", glyph: "󰖟", url: "https://kagi.com/search?q=%s" },
    brave:  { name: "Brave", glyph: "󰖟", url: "https://search.brave.com/search?q=%s" }
}

const DEFAULT_BANGS = [
    { key: "g",    name: "Google",       glyph: "󰊭", url: "https://www.google.com/search?q=%s" },
    { key: "ddg",  name: "DuckDuckGo",   glyph: "󰇥", url: "https://duckduckgo.com/?q=%s" },
    { key: "k",    name: "Kagi",         glyph: "󰖟", url: "https://kagi.com/search?q=%s" },
    { key: "br",   name: "Brave Search", glyph: "󰖟", url: "https://search.brave.com/search?q=%s" },
    { key: "yt",   name: "YouTube",      glyph: "󰗃", url: "https://www.youtube.com/results?search_query=%s" },
    { key: "gh",   name: "GitHub",       glyph: "󰊤", url: "https://github.com/search?q=%s" },
    { key: "nix",  name: "NixOS Packages", glyph: "󱄅", url: "https://search.nixos.org/packages?query=%s" },
    { key: "no",   name: "NixOS Options", glyph: "󱄅", url: "https://search.nixos.org/options?query=%s" },
    { key: "hm",   name: "Home Manager", glyph: "󱄅", url: "https://home-manager-options.extranix.com/?query=%s" },
    { key: "aw",   name: "Arch Wiki",    glyph: "󰣇", url: "https://wiki.archlinux.org/index.php?search=%s" },
    { key: "w",    name: "Wikipedia",    glyph: "󰖬", url: "https://en.wikipedia.org/w/index.php?search=%s" },
    { key: "r",    name: "Reddit",       glyph: "󰑍", url: "https://www.reddit.com/search/?q=%s" },
    { key: "mdn",  name: "MDN Docs",     glyph: "󰖟", url: "https://developer.mozilla.org/en-US/search?q=%s" },
    { key: "cr",   name: "Crates.io",    glyph: "󱘗", url: "https://crates.io/search?q=%s" },
    { key: "npm",  name: "npm",          glyph: "󰋘", url: "https://www.npmjs.com/search?q=%s" },
    { key: "maps", name: "Google Maps",  glyph: "󰍎", url: "https://www.google.com/maps/search/%s" },
    { key: "tr",   name: "Translate",    glyph: "󰗊", url: "https://translate.google.com/?text=%s" }
]

const URL_EXPLICIT = /^https?:\/\/\S+$/i
const URL_LOCAL = /^(?:localhost|127\.0\.0\.1|\[::1\])(?::\d{1,5})?(?:\/\S*)?$/i
const URL_DOMAIN = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)+\.(?:com|org|net|io|dev|app|ai|gg|co|edu|gov|rs|sh|tv|me|xyz|uk|de|fr|jp|br|ca|au|nl|se|ch|info|wiki|cloud|site|page)(?::\d{1,5})?(?:\/\S*)?$/i

function looksLikeUrl(text) {
    const t = String(text ?? "").trim()
    if (t === "" || /\s/.test(t))
        return false
    return URL_EXPLICIT.test(t) || URL_LOCAL.test(t) || URL_DOMAIN.test(t)
}

function normalizeUrl(text) {
    const t = String(text ?? "").trim()
    if (/^https?:\/\//i.test(t))
        return t
    if (URL_LOCAL.test(t))
        return "http://" + t
    return "https://" + t
}

function domainOf(url) {
    return String(url ?? "").replace(/^https?:\/\//i, "").split("/")[0]
}

function mergedBangs(userBangs) {
    const byKey = {}
    const out = []
    for (const b of DEFAULT_BANGS) {
        byKey[b.key.toLowerCase()] = b
        out.push(b)
    }
    if (Array.isArray(userBangs)) {
        for (const ub of userBangs) {
            if (!ub || !ub.key || !ub.url)
                continue
            const k = String(ub.key).trim().toLowerCase()
            if (!k) continue
            const entry = {
                key: k,
                name: String(ub.name || k.toUpperCase()),
                glyph: String(ub.glyph || "󰖟"),
                url: String(ub.url)
            }
            if (byKey[k]) {
                const idx = out.findIndex(x => x.key === k)
                if (idx >= 0) out[idx] = entry
            } else {
                out.push(entry)
            }
            byKey[k] = entry
        }
    }
    return { list: out, map: byKey }
}

function formatBangUrl(template, term) {
    const enc = encodeURIComponent(term)
    return template.indexOf("%s") >= 0 ? template.replace(/%s/g, enc) : (template + enc)
}

// Parses direct URLs, `<bang> <term>`, and optional fallback web search.
function webResults(rawQuery, userBangs, defaultEngine, allowFallback) {
    const q = String(rawQuery ?? "").trim()
    if (q === "")
        return { direct: [], fallback: [], bang: null }

    const direct = []
    const fallback = []
    let matchedBang = null

    if (looksLikeUrl(q)) {
        const url = normalizeUrl(q)
        direct.push({
            kind: "web",
            section: "Web",
            key: "url:" + url,
            title: domainOf(url),
            subtitle: url,
            icon: "",
            glyph: "󰖟",
            url: url,
            bangName: "Open URL",
            value: url
        })
        return { direct: direct, fallback: fallback, bang: null }
    }

    const sp = q.indexOf(" ")
    if (sp > 0) {
        const prefix = q.slice(0, sp).toLowerCase()
        const rest = q.slice(sp + 1).trim()
        const bangs = mergedBangs(userBangs)
        const b = bangs.map[prefix]
        if (b && rest !== "") {
            matchedBang = b
            const url = formatBangUrl(b.url, rest)
            direct.push({
                kind: "web",
                section: "Web",
                key: "bang:" + b.key + ":" + rest,
                title: rest,
                subtitle: "Search " + b.name,
                icon: "",
                glyph: b.glyph,
                url: url,
                bangName: b.name,
                value: url
            })
            return { direct: direct, fallback: fallback, bang: matchedBang }
        }
    }

    if (allowFallback && q.length >= 2) {
        const eng = WEB_ENGINES[defaultEngine] || WEB_ENGINES.google
        const url = formatBangUrl(eng.url, q)
        fallback.push({
            kind: "web",
            section: "Web",
            key: "web:" + defaultEngine + ":" + q,
            title: q,
            subtitle: "Search " + eng.name,
            icon: "",
            glyph: eng.glyph,
            url: url,
            bangName: eng.name,
            value: url
        })
    }

    return { direct: direct, fallback: fallback, bang: matchedBang }
}

// ── Built-in Shell & System Actions Palette (`!` or inline) ──────────────────
const SHELL_ACTIONS = [
    { id: "theme",       title: "Toggle Light / Dark theme", subtitle: "Switch active colorscheme mode", glyph: "󰔎", keywords: "light dark mode appearance color" },
    { id: "settings",    title: "Open Settings",             subtitle: "Shell configuration window",     glyph: "󰒓", keywords: "config preferences options" },
    { id: "drawer",      title: "Control Center",            subtitle: "Wi-Fi, Bluetooth, sliders & focus", glyph: "󰘮", keywords: "wifi bluetooth volume brightness quick settings" },
    { id: "wallpapers",  title: "Wallpaper Picker",          subtitle: "Browse & preview wallpapers",    glyph: "󰸉", keywords: "background image theme" },
    { id: "randomwall",  title: "Random Wallpaper",          subtitle: "Apply random wallpaper from pool", glyph: "󰒝", keywords: "shuffle background" },
    { id: "colors",      title: "Colorscheme Picker",        subtitle: "Browse & preview color palettes", glyph: "󰏘", keywords: "palette theme scheme" },
    { id: "tray",        title: "Open Tray Panel",           subtitle: "Pinned folders, Recent & Drops", glyph: "󰆓", keywords: "files drops shelf stash" },
    { id: "planner",     title: "Open Planner",              subtitle: "Today, Schedule, Projects & Inbox", glyph: "󰸗", keywords: "todo tasks projects plan schedule inbox" },
    { id: "rss",         title: "Open RSS Reader",           subtitle: "Miniflux feeds, Read Later & Timeline", glyph: "󰑫", keywords: "rss feed miniflux reader news youtube timeline" },
    { id: "music",       title: "Open Music Crate",          subtitle: "MPD library, crate roll & queue", glyph: "󰎆", keywords: "mpd songs playlist audio" },
    { id: "musicqueue",  title: "Open Music Queue",          subtitle: "Live MPD playback queue",        glyph: "󰲸", keywords: "mpd playlist songs" },
    { id: "clipboard",   title: "Clipboard History",         subtitle: "Text, images, colors & files",   glyph: "󰅍", keywords: "paste copy history" },
    { id: "ophelia",        title: "Open Ophelia Assistant",       subtitle: "AI chat, vision & shell skills", glyph: "󰓎", keywords: "ai chat assistant" },
    { id: "screenshot",  title: "Take Screenshot",           subtitle: "Region, window, screen & Study Lens", glyph: "󰄀", keywords: "capture snip lens" },
    { id: "record",      title: "Toggle Screen Recording",   subtitle: "Start or stop gpu-screen-recorder", glyph: "󰑊", keywords: "video capture gsr" },
    { id: "recordpanel", title: "Open Screen Recorder",      subtitle: "Targets, audio & recent clips",  glyph: "󰑊", keywords: "record video capture clips gsr" },
    { id: "notifications", title: "Open Notifications",      subtitle: "Notification history & DND mute", glyph: "󰂚", keywords: "notifications alerts history dnd" },
    { id: "layout",      title: "Edit Widget Layout",        subtitle: "Move desktop & edge widgets",    glyph: "󰕮", keywords: "widgets arrange position" },
    { id: "focusmode",   title: "Toggle Focus Mode",         subtitle: "Distraction-free lock & backdrop", glyph: "󰤄", keywords: "dnd zen deep work" },
    { id: "nightlight",  title: "Toggle Night Light",        subtitle: "Warm screen color temperature",  glyph: "󰖔", keywords: "wlsunset redshift warm" },
    { id: "caffeine",    title: "Toggle Keep Awake",         subtitle: "Prevent idle sleep / screen off", glyph: "󰅶", keywords: "awake sleep inhibit" },
    { id: "mute",        title: "Toggle Mute Audio",         subtitle: "Mute or unmute default sink",    glyph: "󰝟", keywords: "sound volume silence" },
    { id: "bar",         title: "Toggle Top Bar",            subtitle: "Show or hide the status bar",    glyph: "󰍜", keywords: "hide panel strip" },
    { id: "barstyle",    title: "Switch Bar Style (Notch / Pill)", subtitle: "Toggle between notch and floating pill", glyph: "󰀻", keywords: "notch pill islands" },
    { id: "quota",       title: "Inspect AI Quota",          subtitle: "Open AI usage callout",          glyph: "󱜙", keywords: "usage limits claude gemini" },
    { id: "lock",        title: "Lock Screen",               subtitle: "Lock current session",           glyph: "󰌾", keywords: "sleep away secure" },
    { id: "powermenu",   title: "Power Menu",                subtitle: "Suspend, Lock, Reboot, Power off", glyph: "󰐥", keywords: "shutdown reboot suspend logout" },
    { id: "clearfrec",   title: "Clear Launcher History",    subtitle: "Reset frecency & recent launches", glyph: "󰃢", keywords: "reset recents cache" }
]

function rankActions(q, userAliases, frecency, nowSec, useFuzzy, useFrecency, explicitMode) {
    const term = String(q ?? "").trim().toLowerCase()
    const pool = SHELL_ACTIONS.map(a => ({
        kind: "action",
        section: "Actions",
        key: "action:" + a.id,
        actionId: a.id,
        title: a.title,
        subtitle: a.subtitle,
        icon: "",
        glyph: a.glyph,
        keywords: a.keywords,
        value: a.id
    }))

    if (Array.isArray(userAliases)) {
        for (let i = 0; i < userAliases.length; i++) {
            const al = userAliases[i]
            if (!al || !al.name || !al.cmd)
                continue
            pool.push({
                kind: "alias",
                section: "Actions",
                key: "alias:" + al.name,
                title: String(al.name),
                subtitle: String(al.desc || al.cmd),
                icon: "",
                glyph: String(al.glyph || "󰆍"),
                keywords: String(al.keywords || al.cmd),
                cmd: String(al.cmd),
                value: String(al.cmd)
            })
        }
    }

    if (explicitMode && term === "")
        return pool

    if (!explicitMode && term.length < 2)
        return []

    const scored = []
    for (const item of pool) {
        const tm = scoreText(item.title, term, useFuzzy)
        const sm = scoreText(item.subtitle, term, false)
        const km = scoreText(item.keywords, term, useFuzzy)
        const best = Math.max(tm ? tm.score : -1, sm ? sm.score * 0.72 : -1, km ? km.score * 0.80 : -1)
        if (best < 0)
            continue
        if (!explicitMode && best < 480)
            continue
        const total = best + frecencyBonus(frecency, item.key, term, nowSec, useFrecency)
        scored.push({ item: item, score: total })
    }

    scored.sort((a, b) => b.score - a.score || a.item.title.localeCompare(b.item.title))
    return scored.slice(0, explicitMode ? 40 : 4).map(x => x.item)
}

// ── Applications ─────────────────────────────────────────────────────────────
function rankApps(entries, q, recent, frecency, nowSec, useFuzzy, useFrecency) {
    const term = String(q ?? "").trim().toLowerCase()
    const scored = []

    for (const e of entries) {
        const nm = scoreText(e.name, term, useFuzzy)
        const gm = e.genericName ? scoreText(e.genericName, term, useFuzzy) : null
        let kwBest = -1
        if (e.keywords && e.keywords.length > 0) {
            for (let i = 0; i < e.keywords.length; i++) {
                const km = scoreText(e.keywords[i], term, useFuzzy)
                if (km && km.score > kwBest) kwBest = km.score
            }
        }
        const best = Math.max(nm ? nm.score : -1, gm ? gm.score * 0.76 : -1, kwBest >= 0 ? kwBest * 0.74 : -1)
        if (best < 0)
            continue
        const recIdx = recent ? recent.indexOf(e.id) : -1
        const recBoost = recIdx >= 0 ? Math.max(10, 90 - recIdx * 6) : 0
        const frec = frecencyBonus(frecency, "app:" + e.id, term, nowSec, useFrecency)
        scored.push({ entry: e, score: best + recBoost + frec })
    }

    scored.sort((a, b) => b.score - a.score || a.entry.name.localeCompare(b.entry.name))
    return scored.map(x => x.entry)
}

// ── Emoji ────────────────────────────────────────────────────────────────────
function parseEmoji(lines) {
    return lines.trim().split("\n").map(l => {
        const f = l.split("\t")
        return { emoji: f[0], names: f[1].split(" "), tags: f[2] ? f[2].split(" ") : [] }
    })
}

function emojiTerm(text) {
    return text.slice(1).replace(/:$/, "").trim().toLowerCase().replace(/\s+/g, "_")
}

function rankEmoji(list, term, limit) {
    if (term === "")
        return list.slice(0, limit)
    const tier = e => {
        if (e.names.indexOf(term) >= 0)
            return 0
        if (e.names.some(n => n.startsWith(term)))
            return 1
        const words = e.names.concat(e.tags)
        if (words.some(w => w.startsWith(term) || w.indexOf("_" + term) >= 0))
            return 2
        return words.some(w => w.indexOf(term) >= 0) ? 3 : -1
    }
    const found = [[], [], [], []]
    for (const e of list) {
        const t = tier(e)
        if (t >= 0)
            found[t].push(e)
    }
    return found[0].concat(found[1], found[2], found[3]).slice(0, limit)
}

// ── Hyprland Windows ─────────────────────────────────────────────────────────
function rankWindows(windows, q, recentWindowAddresses, focusedAddress, useFuzzy) {
    const query = String(q ?? "").trim().toLowerCase()
    const scored = []

    for (const win of windows) {
        const idFields = [
            win.class,
            win.initialClass,
            win.wayland?.appId,
            win.lastIpcObject?.class,
            win.lastIpcObject?.initialClass
        ]
        const titleFields = [win.title, win.initialTitle, win.lastIpcObject?.title]

        if (query === "") {
            scored.push({ win: win, score: 500 })
            continue
        }

        let best = -1
        for (const v of idFields) {
            if (typeof v !== "string" || v === "") continue
            const m = scoreText(v, query, useFuzzy)
            if (m && m.score * 1.1 > best) best = m.score * 1.1
        }
        for (const v of titleFields) {
            if (typeof v !== "string" || v === "") continue
            const m = scoreText(v, query, useFuzzy)
            if (m && m.score * 0.9 > best) best = m.score * 0.9
        }
        if (best >= 0)
            scored.push({ win: win, score: best })
    }

    scored.sort((a, b) => {
        const aIsFocused = (a.win.address === focusedAddress) ? 1 : 0
        const bIsFocused = (b.win.address === focusedAddress) ? 1 : 0
        if (aIsFocused !== bIsFocused)
            return aIsFocused - bIsFocused
        if (Math.abs(b.score - a.score) > 15)
            return b.score - a.score
        const aAge = recentWindowAddresses.indexOf(a.win.address)
        const bAge = recentWindowAddresses.indexOf(b.win.address)
        const aIdx = aAge === -1 ? Infinity : aAge
        const bIdx = bAge === -1 ? Infinity : bAge
        if (aIdx !== bIdx)
            return aIdx - bIdx
        return (a.win.title || "").localeCompare(b.win.title || "")
    })

    return scored.map(x => x.win)
}

function formatWorkspaceSubtitle(win, focusedAddress) {
    let sub = `Workspace ${win.workspace ? win.workspace.name : "unknown"}`
    if (win.address === focusedAddress)
        sub += " · current"
    return sub
}

// ── MPD Music Tracks (`#` or inline) ─────────────────────────────────────────
function rankMusic(library, q, frecency, nowSec, useFuzzy, useFrecency, limit) {
    const term = String(q ?? "").trim().toLowerCase()
    const list = library || []
    if (list.length === 0)
        return []
    if (term === "")
        return list.slice(0, limit)

    const scored = []
    for (let i = 0; i < list.length; i++) {
        const tr = list[i]
        const tm = scoreText(tr.title, term, useFuzzy)
        const am = tr.artist ? scoreText(tr.artist, term, useFuzzy) : null
        const alm = tr.album ? scoreText(tr.album, term, false) : null
        const best = Math.max(tm ? tm.score : -1, am ? am.score * 0.92 : -1, alm ? alm.score * 0.75 : -1)
        if (best < 0)
            continue
        const frec = frecencyBonus(frecency, "music:" + tr.file, term, nowSec, useFrecency)
        scored.push({ track: tr, score: best + frec })
    }

    scored.sort((a, b) => b.score - a.score || a.track.title.localeCompare(b.track.title))
    return scored.slice(0, limit).map(x => x.track)
}

// ── Clipboard History (`%` or inline) ────────────────────────────────────────
function rankClipboard(entries, q, useFuzzy, limit) {
    const term = String(q ?? "").trim().toLowerCase()
    const list = entries || []
    if (list.length === 0)
        return []
    if (term === "")
        return list.slice(0, limit)

    const scored = []
    for (let i = 0; i < list.length; i++) {
        const e = list[i]
        const pm = scoreText(e.preview || "", term, useFuzzy)
        const sm = e.snippet ? scoreText(e.snippet.slice(0, 160), term, false) : null
        const km = scoreText(e.kind || "", term, false)
        const best = Math.max(pm ? pm.score : -1, sm ? sm.score * 0.85 : -1, km ? km.score * 0.65 : -1)
        if (best < 0)
            continue
        const pinBoost = e.pinned ? 45 : 0
        const recBoost = Math.max(0, 30 - i)
        scored.push({ entry: e, score: best + pinBoost + recBoost })
    }

    scored.sort((a, b) => b.score - a.score)
    return scored.slice(0, limit).map(x => x.entry)
}

// ── Tray Folders & Drops ─────────────────────────────────────────────────────
function rankTray(folders, shelves, folderMeta, shelfMeta, q, frecency, nowSec, useFuzzy, useFrecency, limit) {
    const term = String(q ?? "").trim().toLowerCase()
    if (term.length < 2)
        return []

    const items = []
    for (const f of (folders || [])) {
        const m = (folderMeta && folderMeta[f.id]) || {}
        items.push({
            kind: "tray",
            trayKind: "folder",
            section: "Tray",
            key: "tray:folder:" + f.id,
            id: f.id,
            title: f.name,
            subtitle: "Tray folder  ·  " + (m.count || 0) + (m.count === 1 ? " file" : " files"),
            icon: "",
            glyph: "󰉋",
            value: f.path,
            count: m.count || 0,
            previews: m.previews || []
        })
    }
    for (const s of (shelves || [])) {
        const m = (shelfMeta && shelfMeta[s.id]) || {}
        const cnt = m.count !== undefined ? m.count : (s.items ? s.items.length : 0)
        items.push({
            kind: "tray",
            trayKind: "shelf",
            section: "Tray",
            key: "tray:shelf:" + s.id,
            id: s.id,
            title: s.name,
            subtitle: "Tray shelf  ·  " + cnt + (cnt === 1 ? " item" : " items"),
            icon: "",
            glyph: "󰆓",
            value: s.id,
            items: s.items || [],
            count: cnt,
            previews: m.previews || []
        })
    }

    const scored = []
    for (const it of items) {
        const nm = scoreText(it.title, term, useFuzzy)
        const pm = it.trayKind === "folder" ? scoreText(it.value, term, false) : null
        const best = Math.max(nm ? nm.score : -1, pm ? pm.score * 0.72 : -1)
        if (best < 420)
            continue
        scored.push({ item: it, score: best + frecencyBonus(frecency, it.key, term, nowSec, useFrecency) })
    }
    scored.sort((a, b) => b.score - a.score || a.item.title.localeCompare(b.item.title))
    return scored.slice(0, limit).map(x => x.item)
}

// ── Section Labeling Helper ──────────────────────────────────────────────────
// Stamps `sectionLabel` onto the first item of each contiguous category when enabled,
// keeping `results` strictly 1:1 with selectable items.
function withSections(rows, enabled) {
    if (!enabled)
        return rows
    let last = ""
    return rows.map(r => {
        const sec = r.section || ""
        const label = (sec !== "" && sec !== last) ? sec : ""
        if (sec !== "")
            last = sec
        if (label === "" && !r.sectionLabel)
            return r
        return Object.assign({}, r, { sectionLabel: label })
    })
}
