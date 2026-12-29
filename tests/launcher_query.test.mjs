import test from "node:test"
import assert from "node:assert/strict"
import fs from "node:fs"
import path from "node:path"
import vm from "node:vm"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const loadLib = (relPath, names) => {
    const raw = fs.readFileSync(path.join(__dirname, "..", relPath), "utf8").replace(/^\.pragma\s+library\s*\n/, "")
    const ctx = vm.createContext({})
    vm.runInContext(raw + `\n;globalThis.__exports = { ${names.join(", ")} };`, ctx)
    return ctx.__exports
}

const Query = loadLib("widgets/app_launcher/Query.js", [
    "scoreText", "looksLikeUrl", "normalizeUrl", "domainOf",
    "webResults", "parseChromiumBookmarks", "rankLinks",
    "decodeHtmlEntities", "parseHeliumTabs", "rankTabs"
])
const FileSearch = loadLib("widgets/app_launcher/FileSearch.js", [
    "splitPathQuery", "buildFdPattern", "parseFd", "rankFiles"
])

test("looksLikeUrl and webResults recognize 1-dot domains, IPv4:port, Tailscale, magnets, and shorthands", () => {
    const shouldMatch = [
        "github.com",
        "reddit.com",
        "youtube.com/watch?v=dQw4w9WgXcQ",
        "docs.rs/tokio",
        "nixos.org",
        "localhost:8085",
        "127.0.0.1:8085/unread",
        "100.117.26.7:8085",
        "box.tail123.ts.net:3000",
        "https://example.com/a?b=1#c",
        "magnet:?xt=urn:btih:abcdef123456",
        "r/nixos",
        "gh/1mstupid/quickshell"
    ]
    for (const s of shouldMatch)
        assert.equal(Query.looksLikeUrl(s), true, `expected URL match for ${s}`)

    const shouldNotMatch = [
        "firefox",
        "notes.txt",
        "shell.qml",
        "config.toml",
        "hello world.com",
        "foo"
    ]
    for (const s of shouldNotMatch)
        assert.equal(Query.looksLikeUrl(s), false, `expected non-URL for ${s}`)

    assert.equal(Query.normalizeUrl("github.com"), "https://github.com")
    assert.equal(Query.normalizeUrl("100.117.26.7:8085"), "http://100.117.26.7:8085")
    assert.equal(Query.normalizeUrl("r/nixos"), "https://www.reddit.com/r/nixos")
    assert.equal(Query.normalizeUrl("gh/1mstupid/quickshell"), "https://github.com/1mstupid/quickshell")

    // Direct URL also emits a fallback web search so Shift+Enter / arrow-down can search instead
    const w = Query.webResults("github.com", [], "ddg", true)
    assert.equal(w.direct.length, 1)
    assert.equal(w.direct[0].url, "https://github.com")
    assert.equal(w.fallback.length, 1)

    // Trailing-space bang (`yt `) immediately activates bang feedback
    const bangReady = Query.webResults("yt ", [], "ddg", true)
    assert.equal(bangReady.bang.key, "yt")
    assert.equal(bangReady.direct.length, 1)
    assert.equal(bangReady.direct[0].url, "https://www.youtube.com")
})

test("parseChromiumBookmarks and rankLinks merge bookmarks and recent URLs cleanly", () => {
    const sample = JSON.stringify({
        roots: {
            bookmark_bar: {
                type: "folder",
                name: "Bookmarks Bar",
                children: [
                    { type: "url", name: "NixOS Search", url: "https://search.nixos.org/packages" },
                    {
                        type: "folder",
                        name: "Study",
                        children: [
                            { type: "url", name: "ITA Physics Archive", url: "https://ita.example.org/fis" }
                        ]
                    }
                ]
            }
        }
    })
    const bms = Query.parseChromiumBookmarks(sample)
    assert.equal(bms.length, 2)
    assert.equal(bms[1].folder, "Study")

    const recent = [
        { url: "https://search.nixos.org/packages", title: "search.nixos.org", domain: "search.nixos.org", last: 100 },
        { url: "http://127.0.0.1:8085/unread", title: "Miniflux", domain: "127.0.0.1:8085", last: 200 }
    ]
    const hitNix = Query.rankLinks(bms, recent, "nixos", {}, 300, true, true, 5)
    assert.equal(hitNix.length, 1)
    assert.equal(hitNix[0].title, "NixOS Search")

    const hitPort = Query.rankLinks(bms, recent, "8085", {}, 300, true, true, 5)
    assert.equal(hitPort.length, 1)
    assert.equal(hitPort[0].url, "http://127.0.0.1:8085/unread")
})

test("splitPathQuery splits home, root, trailing slash, and partial prefixes cleanly", () => {
    assert.deepEqual({ ...FileSearch.splitPathQuery("~", "/home/waltz") }, { dir: "/home/waltz", filter: "", trailingSlash: true })
    assert.deepEqual({ ...FileSearch.splitPathQuery("~/", "/home/waltz") }, { dir: "/home/waltz", filter: "", trailingSlash: true })
    assert.deepEqual({ ...FileSearch.splitPathQuery("~/Projects/qui", "/home/waltz") }, { dir: "/home/waltz/Projects", filter: "qui", trailingSlash: false })
    assert.deepEqual({ ...FileSearch.splitPathQuery("~/Projects/", "/home/waltz") }, { dir: "/home/waltz/Projects", filter: "", trailingSlash: true })
    assert.deepEqual({ ...FileSearch.splitPathQuery("/etc/nix", "/home/waltz") }, { dir: "/etc", filter: "nix", trailingSlash: false })
})

test("buildFdPattern and rankFiles handle multi-word, exact stem, path queries, and deprioritize hidden paths", () => {
    assert.deepEqual({ ...FileSearch.buildFdPattern("katsu curry") }, { pattern: "katsu.*curry", fullPath: false })
    assert.deepEqual({ ...FileSearch.buildFdPattern("quickshell/shell.qml") }, { pattern: "quickshell/shell\\.qml", fullPath: true })

    const parsed = FileSearch.parseFd([
        "/home/waltz/.config/foo/notes.txt",
        "/home/waltz/Documents/notes.pdf",
        "/home/waltz/Documents/my_katsu_curry_recipe.md",
        "/home/waltz/Projects/quickshell/shell.qml"
    ].join("\n"), "/home/waltz")

    // Exact stem in user folder beats hidden dotdir match
    const rNotes = FileSearch.rankFiles(parsed, "notes", true, Query.scoreText, null, 10)
    assert.equal(rNotes[0].path, "/home/waltz/Documents/notes.pdf")

    // Multi-word matches underscore-separated filename
    const rCurry = FileSearch.rankFiles(parsed, "katsu curry", true, Query.scoreText, null, 10)
    assert.equal(rCurry.length, 1)
    assert.equal(rCurry[0].name, "my_katsu_curry_recipe.md")

    // Path-fragment query (`quickshell/shell`) matches across parent + filename
    const rPath = FileSearch.rankFiles(parsed, "quickshell/shell", true, Query.scoreText, null, 10)
    assert.equal(rPath.length, 1)
    assert.equal(rPath[0].path, "/home/waltz/Projects/quickshell/shell.qml")
})

test("parseHeliumTabs and rankTabs decode entities, filter non-page targets, and rank cleanly", () => {
    const cdp = JSON.stringify([
        { id: "A1", type: "page", title: "NixOS &amp; Flakes — Guide", url: "https://nixos.org/guides/flakes" },
        { id: "A2", type: "page", title: "Reddit &quot;r/hyprland&quot;", url: "https://www.reddit.com/r/hyprland/" },
        { id: "BG", type: "service_worker", title: "uBlock", url: "chrome-extension://abc/bg.js" },
        { id: "DT", type: "page", title: "DevTools", url: "devtools://devtools/bundled/inspector.html" }
    ])
    const tabs = Query.parseHeliumTabs(cdp)
    assert.equal(tabs.length, 2)
    assert.equal(tabs[0].title, "NixOS & Flakes — Guide")
    assert.equal(tabs[1].title, 'Reddit "r/hyprland"')

    // Empty query in dedicated `t ` mode lists all open tabs
    const all = Query.rankTabs(tabs, "", {}, 100, true, true, 20, true)
    assert.equal(all.length, 2)
    assert.equal(all[0].kind, "tab")

    // Empty query in mixed mode returns nothing
    assert.equal(Query.rankTabs(tabs, "", {}, 100, true, true, 5, false).length, 0)

    // Query matches title/domain cleanly
    const hit = Query.rankTabs(tabs, "hyprland", {}, 100, true, true, 5, false)
    assert.equal(hit.length, 1)
    assert.equal(hit[0].tabId, "A2")
})
