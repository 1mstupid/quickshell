.pragma library

// Pure JS core for Lumin's Feedly-inspired RSS reader backed by Miniflux.
// Zero QML imports so every helper runs directly under Node (`node tests/rss_core.test.mjs`).

const MONTHS_SHORT = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

const NAMED_ENTITIES = {
    amp: "&",
    lt: "<",
    gt: ">",
    quot: '"',
    apos: "'",
    nbsp: " ",
    mdash: "—",
    ndash: "–",
    hellip: "…",
    lsquo: "‘",
    rsquo: "’",
    ldquo: "“",
    rdquo: "”",
    bull: "•",
    middot: "·",
    copy: "©",
    reg: "®",
    trade: "™"
}

function decodeHtmlEntities(str) {
    if (!str)
        return ""
    return String(str).replace(/&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);/g, function (match, body) {
        if (body.charAt(0) === "#") {
            const code = body.charAt(1) === "x" || body.charAt(1) === "X"
                ? parseInt(body.slice(2), 16)
                : parseInt(body.slice(1), 10)
            if (!isNaN(code) && code > 0 && code <= 0x10FFFF) {
                try {
                    return String.fromCodePoint(code)
                } catch (e) {
                    return match
                }
            }
            return match
        }
        const key = body.toLowerCase()
        return NAMED_ENTITIES[key] !== undefined ? NAMED_ENTITIES[key] : match
    })
}

function stripHtml(html) {
    if (!html)
        return ""
    let s = String(html)
    s = s.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, " ")
    s = s.replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, " ")
    s = s.replace(/<!--[\s\S]*?-->/g, " ")
    s = s.replace(/<[^>]+>/g, " ")
    s = decodeHtmlEntities(s)
    return s.replace(/\s+/g, " ").trim()
}

function htmlToPlainParagraphs(html) {
    if (!html)
        return ""
    let s = String(html)
    s = s.replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi, "")
    s = s.replace(/<style\b[^>]*>[\s\S]*?<\/style>/gi, "")
    s = s.replace(/<!--[\s\S]*?-->/g, "")
    s = s.replace(/<br\s*\/?>/gi, "\n")
    s = s.replace(/<li\b[^>]*>/gi, "\n• ")
    s = s.replace(/<\/(?:p|div|section|article|blockquote|h[1-6]|ul|ol|tr|pre)>/gi, "\n\n")
    s = s.replace(/<[^>]+>/g, "")
    s = decodeHtmlEntities(s)
    const lines = s.split("\n").map(function (ln) {
        return ln.replace(/[ \t\r]+/g, " ").trim()
    })
    const out = []
    let prevBlank = true
    for (let i = 0; i < lines.length; i++) {
        const ln = lines[i]
        if (ln === "") {
            if (!prevBlank) {
                out.push("")
                prevBlank = true
            }
        } else {
            out.push(ln)
            prevBlank = false
        }
    }
    while (out.length > 0 && out[out.length - 1] === "")
        out.pop()
    return out.join("\n")
}

function makeExcerpt(text, maxLen) {
    const limit = maxLen && maxLen > 20 ? maxLen : 190
    const clean = String(text || "").replace(/\s+/g, " ").trim()
    if (clean.length <= limit)
        return clean
    const slice = clean.slice(0, limit)
    const lastSpace = slice.lastIndexOf(" ")
    const cut = lastSpace > limit * 0.65 ? slice.slice(0, lastSpace) : slice
    return cut.replace(/[,;:\-–—]+$/, "").trim() + "…"
}

function extractYouTubeId(url) {
    if (!url)
        return ""
    const s = String(url).trim()
    let m = s.match(/(?:youtube\.com\/watch\?(?:[^#]*&)?v=|youtu\.be\/|youtube\.com\/shorts\/|youtube\.com\/embed\/|youtube\.com\/live\/)([A-Za-z0-9_-]{11})(?:[?&#/]|$)/i)
    return m ? m[1] : ""
}

function isYouTubeUrl(url) {
    if (!url)
        return false
    return /(?:^|\/\/)(?:www\.|m\.)?(?:youtube\.com|youtu\.be)(?:\/|$)/i.test(String(url).trim())
}

function isYouTubeInput(input) {
    const s = String(input || "").trim()
    if (!s)
        return false
    if (s.charAt(0) === "@")
        return true
    return isYouTubeUrl(s)
}

function parseFeedTargets(rawText) {
    const lines = String(rawText || "").split(/\r?\n/)
    const seen = {}
    const out = []
    for (let i = 0; i < lines.length; i++) {
        const t = lines[i].trim()
        if (t === "" || t.charAt(0) === "#")
            continue
        if (seen[t])
            continue
        seen[t] = true
        out.push(t)
    }
    return out
}

function isImageUrl(url) {
    if (!url)
        return false
    const clean = String(url).split("?")[0].split("#")[0].toLowerCase()
    return /\.(?:jpg|jpeg|png|webp|gif|avif)$/.test(clean) || /i\.ytimg\.com\/vi\//.test(clean)
}

function extractThumbnailUrl(rawEntry, ytId) {
    if (rawEntry && Array.isArray(rawEntry.enclosures)) {
        for (let i = 0; i < rawEntry.enclosures.length; i++) {
            const enc = rawEntry.enclosures[i]
            if (!enc || !enc.url)
                continue
            const mime = String(enc.mime_type || "").toLowerCase()
            if (mime.indexOf("image/") === 0 || isImageUrl(enc.url))
                return String(enc.url)
        }
    }
    if (rawEntry && rawEntry.thumbnail_url)
        return String(rawEntry.thumbnail_url)
    if (rawEntry && rawEntry.content) {
        const html = String(rawEntry.content)
        const re = /<img\b[^>]*\bsrc\s*=\s*(?:"([^"]+)"|'([^']+)')/gi
        let m
        while ((m = re.exec(html)) !== null) {
            const candidate = decodeHtmlEntities(m[1] || m[2] || "").trim()
            if (!candidate || candidate.indexOf("data:image/gif") === 0)
                continue
            if (/\/(?:pixel|spacer|blank|1x1)\b/i.test(candidate))
                continue
            return candidate
        }
    }
    if (ytId)
        return "https://i.ytimg.com/vi/" + ytId + "/hqdefault.jpg"
    return ""
}

function parseTimestampMs(iso) {
    if (typeof iso === "number" && isFinite(iso))
        return iso
    if (!iso)
        return 0
    const ms = Date.parse(String(iso))
    return isNaN(ms) ? 0 : ms
}

function normalizeEntry(raw, feedsById, categoriesById) {
    const r = raw || {}
    const fMap = feedsById || {}
    const cMap = categoriesById || {}
    const feedObj = r.feed || {}
    const feedId = r.feed_id !== undefined ? Number(r.feed_id) : (feedObj.id !== undefined ? Number(feedObj.id) : 0)
    const feedMeta = fMap[String(feedId)] || fMap[feedId] || {}
    const catObj = feedObj.category || {}
    const categoryId = catObj.id !== undefined ? Number(catObj.id) : (feedMeta.categoryId !== undefined ? Number(feedMeta.categoryId) : 0)
    const catMeta = cMap[String(categoryId)] || cMap[categoryId] || {}

    const url = String(r.url || "")
    const ytId = extractYouTubeId(url)
    const isYt = Boolean(ytId) || isYouTubeUrl(url) || isYouTubeUrl(feedObj.site_url || feedMeta.siteUrl || "")
    const plainContent = htmlToPlainParagraphs(r.content || "")
    const excerpt = makeExcerpt(plainContent || stripHtml(r.content || ""), 190)

    let readingTime = Number(r.reading_time) || 0
    if (readingTime <= 0 && plainContent.length > 0) {
        const words = plainContent.split(/\s+/).filter(Boolean).length
        readingTime = Math.max(1, Math.round(words / 220))
    }

    return {
        id: r.id !== undefined ? Number(r.id) : 0,
        title: decodeHtmlEntities(String(r.title || "")).trim() || "Untitled",
        url: url,
        author: decodeHtmlEntities(String(r.author || "")).trim(),
        feedId: feedId,
        feedTitle: decodeHtmlEntities(String(feedObj.title || feedMeta.title || "Unknown Feed")).trim(),
        categoryId: categoryId,
        categoryTitle: decodeHtmlEntities(String(catObj.title || catMeta.title || "Uncategorized")).trim(),
        publishedAt: parseTimestampMs(r.published_at || r.created_at),
        status: r.status === "read" ? "read" : "unread",
        starred: Boolean(r.starred),
        readingTime: readingTime,
        thumbnailUrl: extractThumbnailUrl(r, ytId),
        excerpt: excerpt,
        plainContent: plainContent,
        isYouTube: isYt,
        youtubeId: ytId
    }
}

function normalizeEntries(rawList, feeds, categories) {
    const fMap = {}
    const cMap = {}
    if (Array.isArray(categories)) {
        for (let i = 0; i < categories.length; i++) {
            const c = categories[i]
            if (c && c.id !== undefined)
                cMap[String(c.id)] = { id: Number(c.id), title: String(c.title || "") }
        }
    }
    if (Array.isArray(feeds)) {
        for (let i = 0; i < feeds.length; i++) {
            const f = feeds[i]
            if (f && f.id !== undefined) {
                const cid = f.category && f.category.id !== undefined ? Number(f.category.id) : Number(f.category_id || 0)
                fMap[String(f.id)] = {
                    id: Number(f.id),
                    title: String(f.title || ""),
                    categoryId: cid,
                    siteUrl: String(f.site_url || "")
                }
            }
        }
    }
    const list = Array.isArray(rawList) ? rawList : []
    const out = []
    for (let i = 0; i < list.length; i++)
        out.push(normalizeEntry(list[i], fMap, cMap))
    out.sort(function (a, b) {
        if (b.publishedAt !== a.publishedAt)
            return b.publishedAt - a.publishedAt
        return b.id - a.id
    })
    return out
}

function _entryPublishedMs(e) {
    if (!e)
        return 0
    if (typeof e.publishedAt === "number" && isFinite(e.publishedAt))
        return e.publishedAt
    if (typeof e.publishedMs === "number" && isFinite(e.publishedMs))
        return e.publishedMs
    return parseTimestampMs(e.published_at || e.created_at)
}

function mergeEntries(existing, incoming) {
    const byId = {}
    const existingList = Array.isArray(existing) ? existing : []
    const incomingList = Array.isArray(incoming) ? incoming : []

    for (let i = 0; i < existingList.length; i++) {
        const e = existingList[i]
        if (!e || e.id === undefined || e.id === null)
            continue
        const id = Number(e.id)
        if (!isFinite(id))
            continue
        byId[String(id)] = e
    }
    for (let i = 0; i < incomingList.length; i++) {
        const e = incomingList[i]
        if (!e || e.id === undefined || e.id === null)
            continue
        const id = Number(e.id)
        if (!isFinite(id))
            continue
        byId[String(id)] = e
    }

    const out = Object.keys(byId).map(function (k) {
        return byId[k]
    })
    out.sort(function (a, b) {
        const pa = _entryPublishedMs(a)
        const pb = _entryPublishedMs(b)
        if (pb !== pa)
            return pb - pa
        return Number(b.id) - Number(a.id)
    })
    return out
}

function groupFeedsByCategory(categories, feeds, counters) {
    const unreadMap = (counters && counters.unreads) ? counters.unreads : (counters || {})
    const groupsById = {}

    if (Array.isArray(categories)) {
        for (let i = 0; i < categories.length; i++) {
            const c = categories[i]
            if (!c || c.id === undefined)
                continue
            const id = Number(c.id)
            groupsById[String(id)] = {
                id: id,
                title: decodeHtmlEntities(String(c.title || "Uncategorized")).trim(),
                unreadCount: 0,
                feeds: []
            }
        }
    }

    const feedList = Array.isArray(feeds) ? feeds : []
    for (let i = 0; i < feedList.length; i++) {
        const f = feedList[i]
        if (!f || f.id === undefined)
            continue
        const fid = Number(f.id)
        const cid = f.category && f.category.id !== undefined ? Number(f.category.id) : Number(f.category_id || 0)
        const cTitle = f.category && f.category.title ? decodeHtmlEntities(String(f.category.title)).trim() : "Uncategorized"
        if (!groupsById[String(cid)]) {
            groupsById[String(cid)] = {
                id: cid,
                title: cTitle,
                unreadCount: 0,
                feeds: []
            }
        }
        const unread = Number(unreadMap[String(fid)] || 0)
        const iconId = f.icon && f.icon.icon_id !== undefined ? Number(f.icon.icon_id) : 0
        groupsById[String(cid)].feeds.push({
            id: fid,
            title: decodeHtmlEntities(String(f.title || "Untitled Feed")).trim(),
            categoryId: cid,
            categoryTitle: groupsById[String(cid)].title,
            siteUrl: String(f.site_url || ""),
            feedUrl: String(f.feed_url || ""),
            iconId: iconId,
            unreadCount: unread,
            isYouTube: isYouTubeUrl(f.site_url || "") || isYouTubeUrl(f.feed_url || "")
        })
        groupsById[String(cid)].unreadCount += unread
    }

    const groups = Object.keys(groupsById).map(function (k) {
        const g = groupsById[k]
        g.feeds.sort(function (a, b) {
            return a.title.localeCompare(b.title)
        })
        return g
    })
    groups.sort(function (a, b) {
        return a.title.localeCompare(b.title)
    })
    return groups
}

function localDayKey(ms) {
    const d = new Date(ms)
    const y = d.getFullYear()
    const m = String(d.getMonth() + 1).padStart(2, "0")
    const day = String(d.getDate()).padStart(2, "0")
    return y + "-" + m + "-" + day
}

function isSameLocalDay(msA, msB) {
    return localDayKey(msA) === localDayKey(msB)
}

function filterEntries(entries, opts) {
    const list = Array.isArray(entries) ? entries : []
    const o = opts || {}
    const view = o.view || "today"
    const feedId = Number(o.feedId || 0)
    const categoryId = Number(o.categoryId || 0)
    const unreadOnly = Boolean(o.unreadOnly)
    const query = String(o.query || "").trim().toLowerCase()
    const annotations = o.annotationsMap || {}
    const nowMs = typeof o.nowMs === "number" ? o.nowMs : Date.now()
    const dayMs = 86400000

    const out = []
    for (let i = 0; i < list.length; i++) {
        const e = list[i]
        if (!e)
            continue

        if (view === "today") {
            const age = nowMs - e.publishedAt
            if (age > dayMs && !isSameLocalDay(e.publishedAt, nowMs))
                continue
        } else if (view === "readLater") {
            if (!e.starred)
                continue
        } else if (view === "annotated") {
            const note = String(annotations[String(e.id)] || "").trim()
            if (note === "")
                continue
        } else if (view === "feed" && feedId > 0) {
            if (e.feedId !== feedId)
                continue
        } else if (view === "category" && categoryId > 0) {
            if (e.categoryId !== categoryId)
                continue
        }

        if (view !== "feed" && feedId > 0 && e.feedId !== feedId)
            continue
        if (view !== "category" && categoryId > 0 && e.categoryId !== categoryId)
            continue
        if (unreadOnly && e.status !== "unread")
            continue

        if (query !== "") {
            const noteText = String(annotations[String(e.id)] || "")
            const hay = (e.title + " " + e.feedTitle + " " + e.categoryTitle + " " + e.excerpt + " " + e.author + " " + noteText).toLowerCase()
            if (hay.indexOf(query) === -1)
                continue
        }
        out.push(e)
    }
    return out
}

function formatClockTime(ms, clock24) {
    if (!ms)
        return "--:--"
    const d = new Date(ms)
    const h = d.getHours()
    const m = String(d.getMinutes()).padStart(2, "0")
    if (clock24 === false) {
        const suffix = h >= 12 ? "PM" : "AM"
        const h12 = h % 12 === 0 ? 12 : h % 12
        return h12 + ":" + m + " " + suffix
    }
    return String(h).padStart(2, "0") + ":" + m
}

function formatDateBucketLabel(ms, nowMs) {
    const nowDate = new Date(nowMs)
    const todayStart = new Date(nowDate.getFullYear(), nowDate.getMonth(), nowDate.getDate()).getTime()
    const yesterdayStart = todayStart - 86400000
    const targetDate = new Date(ms)
    const targetStart = new Date(targetDate.getFullYear(), targetDate.getMonth(), targetDate.getDate()).getTime()

    if (targetStart >= todayStart)
        return "Today"
    if (targetStart >= yesterdayStart)
        return "Yesterday"
    const base = MONTHS_SHORT[targetDate.getMonth()] + " " + targetDate.getDate()
    if (targetDate.getFullYear() !== nowDate.getFullYear())
        return base + ", " + targetDate.getFullYear()
    return base
}

function formatRelativeTime(ms, nowMs) {
    if (!ms)
        return ""
    const now = typeof nowMs === "number" ? nowMs : Date.now()
    const diff = now - ms
    if (diff < 60000)
        return "just now"
    const mins = Math.floor(diff / 60000)
    if (mins < 60)
        return mins + "m ago"
    const hours = Math.floor(mins / 60)
    if (hours < 24 && isSameLocalDay(ms, now))
        return hours + "h ago"
    const lbl = formatDateBucketLabel(ms, now)
    if (lbl === "Yesterday")
        return "Yesterday"
    const days = Math.floor(diff / 86400000)
    if (days > 0 && days < 7)
        return days + "d ago"
    return lbl
}

function buildTimelineGroups(entries, range, nowMs, clock24) {
    const now = typeof nowMs === "number" ? nowMs : Date.now()
    const r = range === "day" || range === "week" || range === "month" ? range : "week"
    const days = r === "day" ? 1 : (r === "week" ? 7 : 30)
    const cutoff = now - days * 86400000
    const list = Array.isArray(entries) ? entries.slice() : []

    const filtered = list.filter(function (e) {
        return e && e.publishedAt >= cutoff && e.publishedAt <= now + 86400000
    })
    filtered.sort(function (a, b) {
        if (b.publishedAt !== a.publishedAt)
            return b.publishedAt - a.publishedAt
        return b.id - a.id
    })

    const groups = []
    const byKey = {}
    for (let i = 0; i < filtered.length; i++) {
        const e = filtered[i]
        const key = localDayKey(e.publishedAt)
        let grp = byKey[key]
        if (!grp) {
            grp = {
                key: key,
                label: formatDateBucketLabel(e.publishedAt, now),
                count: 0,
                items: []
            }
            byKey[key] = grp
            groups.push(grp)
        }
        grp.items.push({
            id: e.id,
            title: e.title,
            url: e.url,
            author: e.author,
            feedId: e.feedId,
            feedTitle: e.feedTitle,
            categoryId: e.categoryId,
            categoryTitle: e.categoryTitle,
            publishedAt: e.publishedAt,
            status: e.status,
            starred: e.starred,
            readingTime: e.readingTime,
            thumbnailUrl: e.thumbnailUrl,
            excerpt: e.excerpt,
            plainContent: e.plainContent,
            isYouTube: e.isYouTube,
            youtubeId: e.youtubeId,
            timeLabel: formatClockTime(e.publishedAt, clock24 !== false),
            dateLabel: grp.label
        })
        grp.count = grp.items.length
    }
    return groups
}

function flattenTimelineGroups(groups) {
    const out = []
    const list = Array.isArray(groups) ? groups : []
    for (let g = 0; g < list.length; g++) {
        const grp = list[g]
        out.push({
            kind: "header",
            key: grp.key,
            label: grp.label,
            count: grp.count
        })
        const items = Array.isArray(grp.items) ? grp.items : []
        for (let i = 0; i < items.length; i++) {
            out.push({
                kind: "entry",
                groupKey: grp.key,
                isFirstInGroup: i === 0,
                isLastInGroup: i === items.length - 1,
                timeLabel: items[i].timeLabel,
                entry: items[i]
            })
        }
    }
    return out
}
