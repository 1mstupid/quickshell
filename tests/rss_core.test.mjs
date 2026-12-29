import assert from "node:assert/strict"
import fs from "node:fs"
import path from "node:path"
import vm from "node:vm"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const ROOT = path.resolve(__dirname, "..")

function loadPragmaLib(relPath) {
    const abs = path.join(ROOT, relPath)
    const src = fs.readFileSync(abs, "utf8").replace(/^\s*\.pragma\s+library\s*\n/, "")
    const ctx = vm.createContext({
        Math, Date, Number, String, Array, Object, JSON, RegExp,
        parseInt, parseFloat, isNaN, isFinite
    })
    vm.runInContext(src, ctx, { filename: abs })
    return ctx
}

const RssCore = loadPragmaLib("services/RssCore.js")

let passed = 0
function test(name, fn) {
    fn()
    passed++
    console.log("  ✓", name)
}

console.log("RssCore tests:")

test("decodeHtmlEntities and stripHtml clean tags, scripts, styles, and entities", () => {
    const html = '<style>body{color:red}</style><p>Hello &amp; <b>world</b> &mdash; &#8220;test&#8221; &#x27;</p><script>alert(1)</script>'
    assert.equal(RssCore.stripHtml(html), "Hello & world — “test” '")
    const para = RssCore.htmlToPlainParagraphs("<p>First paragraph.</p><ul><li>Item one</li><li>Item two</li></ul><p>Second paragraph.</p>")
    assert.ok(para.includes("First paragraph."))
    assert.ok(para.includes("• Item one"))
    assert.ok(para.includes("• Item two"))
    assert.ok(para.includes("Second paragraph."))
})

test("extractYouTubeId and isYouTubeInput recognize standard URLs, shorts, and @handles", () => {
    assert.equal(RssCore.extractYouTubeId("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=12"), "dQw4w9WgXcQ")
    assert.equal(RssCore.extractYouTubeId("https://youtu.be/dQw4w9WgXcQ"), "dQw4w9WgXcQ")
    assert.equal(RssCore.extractYouTubeId("https://www.youtube.com/shorts/abcDEF12345"), "abcDEF12345")
    assert.equal(RssCore.extractYouTubeId("https://example.com/blog/post"), "")
    assert.equal(RssCore.isYouTubeInput("@veritasium"), true)
    assert.equal(RssCore.isYouTubeInput("https://youtube.com/@veritasium"), true)
    assert.equal(RssCore.isYouTubeInput("https://nixos.org/blog/announcements-rss.xml"), false)
})

test("normalizeEntry extracts thumbnail from enclosure, HTML img, and YouTube fallback", () => {
    const fromEnc = RssCore.normalizeEntry({
        id: 101,
        title: "NixOS &amp; Flakes",
        url: "https://nixos.org/blog/1",
        published_at: "2026-12-28T10:00:00Z",
        status: "unread",
        starred: true,
        reading_time: 4,
        content: "<p>A guide to reproducible builds.</p>",
        enclosures: [{ url: "https://nixos.org/img/hero.png", mime_type: "image/png" }],
        feed: { id: 1, title: "NixOS Blog", category: { id: 10, title: "Tech" } }
    })
    assert.equal(fromEnc.title, "NixOS & Flakes")
    assert.equal(fromEnc.thumbnailUrl, "https://nixos.org/img/hero.png")
    assert.equal(fromEnc.starred, true)
    assert.equal(fromEnc.readingTime, 4)
    assert.equal(fromEnc.isYouTube, false)

    const fromImg = RssCore.normalizeEntry({
        id: 102,
        title: "Design Notes",
        url: "https://example.com/design",
        published_at: "2026-12-28T09:00:00Z",
        status: "read",
        content: '<p><img src="https://example.com/pixel.gif"><img src="https://example.com/cover.jpg">Body copy here.</p>',
        feed: { id: 2, title: "Design", category: { id: 11, title: "UI" } }
    })
    assert.equal(fromImg.thumbnailUrl, "https://example.com/cover.jpg")
    assert.equal(fromImg.status, "read")

    const fromYt = RssCore.normalizeEntry({
        id: 103,
        title: "Compiler Deep Dive",
        url: "https://www.youtube.com/watch?v=abcDEF12345",
        published_at: "2026-12-28T08:00:00Z",
        status: "unread",
        content: "<p>Watch the video.</p>",
        feed: { id: 3, title: "Systems YT", site_url: "https://www.youtube.com/channel/UC123", category: { id: 12, title: "YouTube" } }
    })
    assert.equal(fromYt.isYouTube, true)
    assert.equal(fromYt.youtubeId, "abcDEF12345")
    assert.equal(fromYt.thumbnailUrl, "https://i.ytimg.com/vi/abcDEF12345/hqdefault.jpg")
})

test("makeExcerpt truncates cleanly on word boundary", () => {
    const longText = "Lumin Quickshell is a keyboard-first desktop shell built with QtQuick and Wayland layer shell, designed for zero reload regressions and fast daily workflows across planning, music, and reading."
    const ex = RssCore.makeExcerpt(longText, 90)
    assert.ok(ex.endsWith("…"))
    assert.ok(ex.length <= 92)
    assert.equal(RssCore.makeExcerpt("Short text", 90), "Short text")
})

test("groupFeedsByCategory sorts groups and feeds and rolls up unread counts", () => {
    const categories = [
        { id: 2, title: "YouTube" },
        { id: 1, title: "Engineering" }
    ]
    const feeds = [
        { id: 20, title: "Veritasium", site_url: "https://youtube.com/@veritasium", category: { id: 2, title: "YouTube" }, icon: { icon_id: 7 } },
        { id: 11, title: "Lobsters", site_url: "https://lobste.rs", category: { id: 1, title: "Engineering" }, icon: { icon_id: 5 } },
        { id: 10, title: "Arch News", site_url: "https://archlinux.org", category: { id: 1, title: "Engineering" }, icon: { icon_id: 4 } }
    ]
    const counters = { unreads: { "10": 3, "11": 7, "20": 2 }, reads: { "10": 5 } }
    const groups = RssCore.groupFeedsByCategory(categories, feeds, counters)

    assert.equal(groups.length, 2)
    assert.equal(groups[0].title, "Engineering")
    assert.equal(groups[0].unreadCount, 10)
    assert.equal(groups[0].feeds[0].title, "Arch News")
    assert.equal(groups[0].feeds[0].unreadCount, 3)
    assert.equal(groups[0].feeds[1].title, "Lobsters")
    assert.equal(groups[0].feeds[1].unreadCount, 7)
    assert.equal(groups[1].title, "YouTube")
    assert.equal(groups[1].unreadCount, 2)
    assert.equal(groups[1].feeds[0].isYouTube, true)
    assert.equal(groups[1].feeds[0].iconId, 7)
})

test("filterEntries handles today, readLater, annotated, feed/category, unreadOnly, and search", () => {
    const now = new Date(2026, 11, 28, 12, 0, 0).getTime()
    const entries = [
        { id: 1, title: "Wayland Compositor", feedId: 10, feedTitle: "Blog A", categoryId: 1, categoryTitle: "Tech", publishedAt: now - 3600000, status: "unread", starred: false, excerpt: "Deep dive into Hyprland", author: "Alice" },
        { id: 2, title: "Saved Essay", feedId: 11, feedTitle: "Blog B", categoryId: 1, categoryTitle: "Tech", publishedAt: now - 5 * 86400000, status: "read", starred: true, excerpt: "Long form essay", author: "Bob" },
        { id: 3, title: "Annotated Paper", feedId: 20, feedTitle: "Research", categoryId: 2, categoryTitle: "Science", publishedAt: now - 10 * 86400000, status: "unread", starred: false, excerpt: "Quantum optics", author: "Carol" }
    ]
    const annotations = { "3": "Check section 4 about interferometry" }

    assert.deepEqual(Array.from(RssCore.filterEntries(entries, { view: "today", nowMs: now }).map(e => e.id)), [1])
    assert.deepEqual(Array.from(RssCore.filterEntries(entries, { view: "readLater", nowMs: now }).map(e => e.id)), [2])
    assert.deepEqual(Array.from(RssCore.filterEntries(entries, { view: "annotated", annotationsMap: annotations, nowMs: now }).map(e => e.id)), [3])
    assert.deepEqual(Array.from(RssCore.filterEntries(entries, { view: "feed", feedId: 11, nowMs: now }).map(e => e.id)), [2])
    assert.deepEqual(Array.from(RssCore.filterEntries(entries, { view: "category", categoryId: 1, unreadOnly: true, nowMs: now }).map(e => e.id)), [1])
    assert.deepEqual(Array.from(RssCore.filterEntries(entries, { view: "all", query: "interferometry", annotationsMap: annotations, nowMs: now }).map(e => e.id)), [3])
    assert.deepEqual(Array.from(RssCore.filterEntries(entries, { view: "all", query: "hyprland", nowMs: now }).map(e => e.id)), [1])
})

test("buildTimelineGroups buckets into Today, Yesterday, and formatted dates across day/week/month", () => {
    const now = new Date(2026, 11, 28, 15, 0, 0).getTime()
    const todayMorning = new Date(2026, 11, 28, 9, 30, 0).getTime()
    const yesterdayEve = new Date(2026, 11, 27, 20, 15, 0).getTime()
    const threeDaysAgo = new Date(2026, 11, 25, 11, 5, 0).getTime()
    const twentyDaysAgo = new Date(2026, 11, 8, 14, 0, 0).getTime()
    const fortyDaysAgo = new Date(2026, 10, 18, 14, 0, 0).getTime()

    const entries = [
        { id: 1, title: "Today item", publishedAt: todayMorning, status: "unread", feedTitle: "A" },
        { id: 2, title: "Yesterday item", publishedAt: yesterdayEve, status: "unread", feedTitle: "B" },
        { id: 3, title: "Dec 25 item", publishedAt: threeDaysAgo, status: "read", feedTitle: "C" },
        { id: 4, title: "Dec 8 item", publishedAt: twentyDaysAgo, status: "read", feedTitle: "D" },
        { id: 5, title: "Too old item", publishedAt: fortyDaysAgo, status: "read", feedTitle: "E" }
    ]

    const dayGroups = RssCore.buildTimelineGroups(entries, "day", now, true)
    assert.equal(dayGroups.length, 2) // todayMorning (5.5h ago) and yesterdayEve (18.75h ago) are both within 24h
    assert.equal(dayGroups[0].label, "Today")
    assert.equal(dayGroups[0].items[0].timeLabel, "09:30")
    assert.equal(dayGroups[1].label, "Yesterday")
    assert.equal(dayGroups[1].items[0].timeLabel, "20:15")

    const weekGroups = RssCore.buildTimelineGroups(entries, "week", now, true)
    assert.deepEqual(Array.from(weekGroups.map(g => g.label)), ["Today", "Yesterday", "Dec 25"])

    const monthGroups = RssCore.buildTimelineGroups(entries, "month", now, true)
    assert.deepEqual(Array.from(monthGroups.map(g => g.label)), ["Today", "Yesterday", "Dec 25", "Dec 8"])

    const flat = RssCore.flattenTimelineGroups(weekGroups)
    assert.equal(flat.length, 6)
    assert.equal(flat[0].kind, "header")
    assert.equal(flat[1].kind, "entry")
    assert.equal(flat[1].isFirstInGroup, true)
    assert.equal(flat[1].isLastInGroup, true)
})

test("parseFeedTargets trims lines, skips blanks and comments, and deduplicates", () => {
    const raw = [
        "",
        "  # YouTube channels",
        "  @veritasium  ",
        "https://nixos.org/blog/announcements-rss.xml",
        "# duplicate below",
        "@veritasium",
        "   ",
        "https://www.youtube.com/@3blue1brown"
    ].join("\n")
    assert.deepEqual(Array.from(RssCore.parseFeedTargets(raw)), [
        "@veritasium",
        "https://nixos.org/blog/announcements-rss.xml",
        "https://www.youtube.com/@3blue1brown"
    ])
    assert.deepEqual(Array.from(RssCore.parseFeedTargets("  \n# only comment\n")), [])
})

test("mergeEntries deduplicates by numeric id, prefers incoming, and sorts newest first", () => {
    const existing = [
        { id: 10, title: "Older", status: "unread", starred: false, publishedAt: 1000 },
        { id: 20, title: "Existing Version", status: "unread", starred: false, publishedAt: 3000 },
        { id: 30, title: "Preserved", status: "read", starred: true, publishedAt: 2000 }
    ]
    const incoming = [
        { id: "20", title: "Incoming Version", status: "read", starred: true, publishedAt: 3000 },
        { id: 40, title: "Newest", status: "unread", starred: false, publishedAt: 5000 },
        { id: 25, title: "Same Time Higher Id", status: "unread", starred: false, publishedAt: 2000 }
    ]

    const merged = RssCore.mergeEntries(existing, incoming)
    assert.deepEqual(Array.from(merged.map(e => Number(e.id))), [40, 20, 30, 25, 10])
    const updated = merged.find(e => Number(e.id) === 20)
    assert.equal(updated.title, "Incoming Version")
    assert.equal(updated.status, "read")
    assert.equal(updated.starred, true)
    // Non-mutating
    assert.equal(existing.length, 3)
    assert.equal(incoming.length, 3)
    assert.equal(existing[1].title, "Existing Version")

    // Supports publishedMs field as well and skips invalid entries
    const byPublishedMs = RssCore.mergeEntries(
        [{ id: 1, title: "A", publishedMs: 100 }, null, { title: "NoId", publishedMs: 999 }],
        [{ id: 2, title: "B", publishedMs: 200 }, { id: 1, title: "A2", publishedMs: 150 }]
    )
    assert.deepEqual(Array.from(byPublishedMs.map(e => e.id)), [2, 1])
    assert.equal(byPublishedMs[1].title, "A2")
    assert.deepEqual(Array.from(RssCore.mergeEntries(null, undefined)), [])
})

console.log(`All ${passed} RssCore tests passed.`)
