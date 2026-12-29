import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import QtQuick.Effects
import "../../services"
import "../../services/data"
import "../common"
import "Query.js" as Query
import "FileSearch.js" as FileSearch
import "../../services/OpheliaParse.js" as OpheliaParse
import "../tray/TrayGlyphs.js" as TrayGlyphs
import "EmojiData.js" as EmojiData

// Adaptive Spotlight/Raycast-style App Launcher positioned via `UserSettings.launcherPos`.
// Unifies toggleable providers (Apps, Windows, Files, Calculator, MPD Music, Clipboard,
// Tray folders/Drops, Shell Actions, Web Bangs/URLs, Emojis, Shell Runner, Ophelia AI) with
// fuzzy matching, persistent frecency, section headers, and an optional split preview pane.
PanelWindow {
    id: root

    screen: PillState.originScreen
    visible: false

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.visible && AppLauncherState.launcherVisible && PillState.owner === "applauncher"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-launcher"

    IpcHandler {
        target: "applauncher"
        function toggle(): void { AppLauncherState.toggle() }
    }

    // ── Responsive Geometry & Density ──────────────────────────────────────
    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property bool isVerticalEdge: UserSettings.launcherPos === "left" || UserSettings.launcherPos === "right"
    readonly property int maxVisible: Math.max(4, Math.round(UserSettings.launcherMaxRows))
    readonly property int itemH: UserSettings.launcherDensity === "compact" ? 38
        : UserSettings.launcherDensity === "comfortable" ? 50 : 44
    readonly property int headerH: 20
    readonly property int pathH: 22
    readonly property int emptyH: 60
    readonly property int chromeH: 68

    readonly property int baseW: Math.min(screenW - 32, Math.max(360, Math.round(UserSettings.launcherWidth)))
    readonly property int previewW: 276
    readonly property int splitGap: 10
    readonly property bool canSplit: UserSettings.launcherPreview
        && active && current !== null
        && (baseW + previewW + splitGap <= screenW - 32)
        && (!isVerticalEdge || (baseW + previewW + splitGap <= screenW * 0.56))

    property real panelW: canSplit ? (baseW + previewW + splitGap) : baseW
    Behavior on panelW {
        enabled: root.visible
        NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
    }

    // Exact pixel height of up to `maxVisible` rows including section headers.
    readonly property real visibleRowsH: {
        const n = Math.min(results.length, maxVisible)
        if (n <= 0)
            return itemH
        let h = 0
        for (let i = 0; i < n; i++)
            h += itemH + (results[i].sectionLabel ? headerH : 0)
        return h
    }
    readonly property real listH: canSplit ? Math.max(236, visibleRowsH) : visibleRowsH
    readonly property real maxPanelH: chromeH + maxVisible * itemH + (UserSettings.launcherHeaders ? 3 * headerH : 0)

    property real t: 0
    property real panelH: active ? (chromeH + (browsing ? pathH : 0) + listH) : emptyH
    Behavior on panelH {
        enabled: root.visible
        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
    }

    // ── Query & Mode Routing ───────────────────────────────────────────────
    property string searchQuery: ""
    readonly property string query: searchQuery.trim()
    readonly property bool hasQuery: query !== ""
    readonly property bool browsing: Files.dir !== ""
    property string browseText: ""

    readonly property bool active: hasQuery || browsing || UserSettings.launcherEmptyView !== "compact"

    // Dedicated prefix modes (each gated by its own toggle in Settings -> Launcher)
    readonly property bool isEmoji: !browsing && UserSettings.launcherEmoji && query.startsWith(":")
    readonly property bool isRun: !browsing && UserSettings.launcherShell && query.startsWith(">")
    readonly property bool isOphelia: !browsing && UserSettings.launcherOphelia && query.startsWith("?")
    readonly property bool isTaskCapture: !browsing && UserSettings.launcherPlanner && query.startsWith("+") && !/^\+\d/.test(query)
    readonly property bool isActionMode: !browsing && UserSettings.launcherActions && query.startsWith("!")
    readonly property bool isWindowMode: !browsing && UserSettings.launcherWindows && query.startsWith("@")
    readonly property bool isTabMode: !browsing && UserSettings.launcherTabs && /^\s*t\s/i.test(searchQuery)
    readonly property bool isMusicMode: !browsing && UserSettings.launcherMusic && query.startsWith("#")
    readonly property bool isClipMode: !browsing && UserSettings.launcherClipboard && query.startsWith("%")
    readonly property bool isFileMode: !browsing && UserSettings.launcherFiles && /^\s*f\s/i.test(searchQuery)
    readonly property bool isPathQuery: !browsing && UserSettings.launcherFiles
        && (query === "~" || query.startsWith("~/") || query.startsWith("/"))
    readonly property var pathSplit: isPathQuery ? FileSearch.splitPathQuery(query, Files.home) : ({ dir: "", filter: "", trailingSlash: false })
    readonly property bool isExclusiveMode: isEmoji || isRun || isOphelia || isTaskCapture || isActionMode
        || isWindowMode || isTabMode || isMusicMode || isClipMode || isFileMode || isPathQuery

    readonly property string fileQueryText: isFileMode ? searchQuery.replace(/^\s*f\s+/i, "").trim() : query
    readonly property string tabQueryText: isTabMode ? searchQuery.replace(/^\s*t\s+/i, "").trim() : query
    readonly property bool isMath: !browsing && !isExclusiveMode && UserSettings.launcherCalc && Query.looksLikeMath(query)

    readonly property var emojis: Query.parseEmoji(EmojiData.lines)
    readonly property var webParsed: (!browsing && !isExclusiveMode && !isMath && UserSettings.launcherWeb && hasQuery)
        ? Query.webResults(searchQuery, AppLauncherState.userBangs, UserSettings.launcherWebEngine, UserSettings.launcherWebFallback)
        : ({ direct: [], fallback: [], bang: null })

    onPathSplitChanged: {
        if (isPathQuery && pathSplit.dir !== "")
            Files.ensurePathDir(pathSplit.dir)
        else
            Files.ensurePathDir("")
    }

    // Active mode badge text shown inside the right side of the search well
    readonly property string modeBadge: {
        if (browsing) return "Browse"
        if (isOphelia) return "Ophelia"
        if (isTaskCapture) return "Task"
        if (isRun) return "Shell"
        if (isEmoji) return "Emoji"
        if (isActionMode) return "Actions"
        if (isWindowMode) return "Windows"
        if (isTabMode) return "Tabs"
        if (isMusicMode) return "Music"
        if (isClipMode) return "Clips"
        if (isFileMode || isPathQuery) return "Files"
        if (webParsed.bang) return webParsed.bang.name
        if (isMath) return "Calc"
        return ""
    }

    // Active search glyph inside the left of the search well
    readonly property string modeGlyph: {
        if (browsing || isFileMode || isPathQuery) return "󰉋"
        if (isTaskCapture) return "󰐕"
        if (isRun) return "󰆍"
        if (isEmoji) return "󰇵"
        if (isActionMode) return "󰘮"
        if (isWindowMode) return "󰖯"
        if (isTabMode) return "󰖟"
        if (isMusicMode) return "󰎆"
        if (isClipMode) return "󰅍"
        if (isMath) return "󰃬"
        if (webParsed.direct.length > 0) return webParsed.direct[0].glyph || "󰖟"
        return "󰍉"
    }

    // Unified provider results list, stamped with optional `sectionLabel` headers.
    readonly property var results: {
        const nowSec = Math.floor(Date.now() / 1000)
        const fuzzy = UserSettings.launcherFuzzy
        const frec = UserSettings.launcherFrecency

        if (browsing)
            return browseResults(query, fuzzy)

        if (!hasQuery) {
            if (UserSettings.launcherEmptyView === "compact")
                return []
            return Query.withSections(emptyHomeResults(nowSec, frec), UserSettings.launcherHeaders)
        }

        if (isOphelia) return opheliaResults(query)
        if (isTaskCapture) return plannerAddResults(query)
        if (isRun) return runResults(query)
        if (isEmoji) return emojiResults(query)
        if (isActionMode)
            return Query.rankActions(query.slice(1), AppLauncherState.userAliases, AppLauncherState.frecency, nowSec, fuzzy, frec, true)
        if (isWindowMode) {
            let winOut = windowResults(query.slice(1), fuzzy)
            if (UserSettings.launcherTabs && HeliumTabs.tabs.length > 0)
                winOut = winOut.concat(Query.rankTabs(HeliumTabs.tabs, query.slice(1), AppLauncherState.frecency, nowSec, fuzzy, frec, 24, true))
            return Query.withSections(winOut, UserSettings.launcherHeaders)
        }
        if (isTabMode)
            return Query.withSections(Query.rankTabs(HeliumTabs.tabs, tabQueryText, AppLauncherState.frecency, nowSec, fuzzy, frec, 40, true), UserSettings.launcherHeaders)
        if (isMusicMode)
            return musicResults(query.slice(1), nowSec, fuzzy, frec, 40)
        if (isClipMode)
            return clipboardResults(query.slice(1), fuzzy, 25)
        if (isPathQuery)
            return Query.withSections(pathJumpResults(fuzzy), UserSettings.launcherHeaders)
        if (isFileMode)
            return Query.withSections(fileModeResults(fileQueryText, nowSec, fuzzy, frec), UserSettings.launcherHeaders)

        let out = []
        if (webParsed.direct.length > 0)
            out = out.concat(webParsed.direct)
        if (UserSettings.launcherCalc)
            out = out.concat(calcResults(query))
        if (UserSettings.launcherWindows)
            out = out.concat(windowResults(query, fuzzy))
        if (UserSettings.launcherApps)
            out = out.concat(appResults(query, nowSec, fuzzy, frec))
        if (UserSettings.launcherTabs && query.length >= 2 && HeliumTabs.tabs.length > 0)
            out = out.concat(Query.rankTabs(HeliumTabs.tabs, query, AppLauncherState.frecency, nowSec, fuzzy, frec, 5, false))
        if (UserSettings.launcherWeb && query.length >= 2) {
            const directUrls = {}
            for (const d of webParsed.direct) if (d.url) directUrls[d.url] = true
            const links = Query.rankLinks(AppLauncherState.bookmarks, AppLauncherState.recentUrls, query,
                AppLauncherState.frecency, nowSec, fuzzy, frec, 5).filter(l => !directUrls[l.url])
            out = out.concat(links)
        }
        if (UserSettings.launcherTray)
            out = out.concat(Query.rankTray(TrayService.folders, TrayService.shelves, TrayService.folderMeta,
                TrayService.shelfMeta, query, AppLauncherState.frecency, nowSec, fuzzy, frec, 4))
        if (UserSettings.launcherActions)
            out = out.concat(Query.rankActions(query, AppLauncherState.userAliases, AppLauncherState.frecency, nowSec, fuzzy, frec, false))
        if (UserSettings.launcherFiles && query.length >= Math.round(UserSettings.launcherFileMinChars))
            out = out.concat(fileResults(query, nowSec, fuzzy, frec, Math.min(10, Math.round(UserSettings.launcherFileMaxResults))))
        if (UserSettings.launcherMusic && query.length >= 2)
            out = out.concat(musicResults(query, nowSec, fuzzy, frec, 6))
        if (UserSettings.launcherClipboard && query.length >= 2)
            out = out.concat(clipboardResults(query, fuzzy, 4))
        if (webParsed.fallback.length > 0)
            out = out.concat(webParsed.fallback)

        return Query.withSections(out, UserSettings.launcherHeaders)
    }

    // Selection tracks stable item key so async late-arriving rows (qalc/fd) never hijack focus.
    property string selectedKey: ""
    readonly property int selectedIndex: Math.max(0, results.findIndex(r => r.key === selectedKey))
    readonly property var current: results[selectedIndex] ?? null
    onQueryChanged: selectedKey = ""
    onResultsChanged: Qt.callLater(reveal)

    // Lazy-index MPD library once the user searches music (when `launcherMusic` is enabled).
    onVisibleChanged: {
        if (visible) {
            searchInput.forceActiveFocus()
            if (UserSettings.launcherMusic && !MusicService.loaded && !MusicService.loading)
                MusicService.refreshLibrary()
            if (UserSettings.launcherClipboard && ClipboardHistory.entries.length === 0)
                ClipboardHistory.syncAndReload()
            if (UserSettings.launcherTray && TrayService.folders.length === 0 && !TrayService.scanning)
                TrayService.scanAll()
            if (UserSettings.launcherTabs)
                HeliumTabs.refresh()
        } else {
            Files.clearPreview()
            if (pendingFocus !== "" && PillState.owner === "applauncher")
                focusDelay.start()
        }
    }

    property var pointer: null
    property var recentWindowAddresses: []

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            if (Hyprland.activeToplevel) {
                const addr = Hyprland.activeToplevel.address
                let list = recentWindowAddresses.slice()
                const idx = list.indexOf(addr)
                if (idx >= 0) list.splice(idx, 1)
                list.unshift(addr)
                recentWindowAddresses = list
            }
        }
    }

    // ── Provider Builders ──────────────────────────────────────────────────
    function emptyHomeResults(nowSec, useFrec) {
        let out = []
        if (UserSettings.launcherApps) {
            const vals = availableDesktopEntries()
            const ranked = vals.map(e => {
                const recIdx = AppLauncherState.recentIds.indexOf(e.id)
                const recScore = recIdx >= 0 ? (200 - recIdx * 10) : 0
                const fScore = Query.frecencyBonus(AppLauncherState.frecency, "app:" + e.id, "", nowSec, useFrec)
                return { e: e, score: recScore + fScore }
            }).sort((a, b) => b.score - a.score || a.e.name.localeCompare(b.e.name))

            const limit = UserSettings.launcherEmptyView === "actions" ? 4 : maxVisible
            for (let i = 0; i < Math.min(limit, ranked.length); i++) {
                const e = ranked[i].e
                out.push({
                    kind: "app",
                    section: "Recent Apps",
                    key: "app:" + e.id,
                    title: e.name,
                    subtitle: subtitleOf(e),
                    icon: e.icon,
                    glyph: "",
                    entry: e
                })
            }
        }
        if (UserSettings.launcherEmptyView === "actions" && UserSettings.launcherActions) {
            const picks = ["theme", "settings", "drawer", "tray", "music", "screenshot"]
            for (const id of picks) {
                const a = Query.SHELL_ACTIONS.find(x => x.id === id)
                if (a) {
                    out.push({
                        kind: "action",
                        section: "Quick Actions",
                        key: "action:" + a.id,
                        actionId: a.id,
                        title: a.title,
                        subtitle: a.subtitle,
                        icon: "",
                        glyph: a.glyph,
                        value: a.id
                    })
                }
            }
        }
        return out
    }

    function calcResults(q) {
        if (!isMath) return []
        const ready = Calc.resultFor === q
        if (ready ? Calc.result === "" : !Calc.busy) return []
        return [{
            kind: "calc",
            section: "Calculator",
            key: "calc",
            title: ready ? Calc.result : "…",
            subtitle: q,
            icon: "",
            glyph: "󰃬",
            value: ready ? Calc.result : ""
        }]
    }

    function runResults(q) {
        const command = q.slice(1).trim()
        const out = []
        if (command !== "") {
            out.push({
                kind: "run",
                section: "Shell",
                key: "run:cur",
                title: command,
                subtitle: "Run with sh",
                icon: "",
                glyph: "󰆍",
                value: command
            })
        }
        const hist = AppLauncherState.cmdHistory || []
        const low = command.toLowerCase()
        for (let i = 0; i < hist.length; i++) {
            const h = hist[i]
            if (h === command)
                continue
            if (low === "" || h.toLowerCase().indexOf(low) >= 0) {
                out.push({
                    kind: "run",
                    section: "Recent Commands",
                    key: "run:hist:" + h,
                    title: h,
                    subtitle: "Shell history",
                    icon: "",
                    glyph: "󰋚",
                    value: h
                })
            }
        }
        return Query.withSections(out, UserSettings.launcherHeaders)
    }

    function opheliaResults(q) {
        const prompt = OpheliaParse.stripPrefix(q)
        if (prompt === "") {
            const sub = Ophelia.busy ? "Thinking…" : (Ophelia.result?.summary || "Open Ophelia panel")
            return [{
                kind: "ophelia",
                section: "Ophelia",
                key: "ophelia:open",
                title: "Open Ophelia panel",
                subtitle: sub,
                icon: "",
                glyph: "󱜙",
                value: ""
            }]
        }
        const tags = []
        if (UserSettings.opheliaScreenVision && OpheliaParse.needsScreen(prompt)) tags.push("+ screen")
        if (OpheliaParse.needsClipboard(prompt)) tags.push("+ @clip")
        if (UserSettings.opheliaFileTree && OpheliaParse.needsFiles(prompt)) tags.push("+ file tree")
        if (OpheliaParse.needsWindows(prompt)) tags.push("+ windows")
        const sub = tags.length > 0 ? ("Ask Ophelia  ·  " + tags.join(" ")) : "Ask Ophelia"
        return [{
            kind: "ophelia",
            section: "Ophelia",
            key: "ophelia:ask",
            title: prompt,
            subtitle: sub,
            icon: "",
            glyph: "󱜙",
            value: prompt
        }]
    }

    function plannerAddResults(q) {
        const raw = q.slice(1).trim()
        if (raw === "") {
            return [{
                kind: "plannerAdd",
                section: "Planner",
                key: "planner:open",
                title: "Open Planner",
                subtitle: "Type a task after + (@14:00 p1 =45m #project +tag ^tom every:daily)",
                icon: "",
                glyph: "󰸗",
                rawText: ""
            }]
        }
        const parsed = Planner.parseInput(raw, Planner.today)
        const bits = []
        if (parsed.due === "") bits.push("Inbox")
        else if (parsed.due === Planner.today) bits.push("Today")
        else bits.push(parsed.due)
        if (parsed.time !== "")
            bits.push(parsed.endTime !== "" ? (parsed.time + "–" + parsed.endTime) : parsed.time)
        if (parsed.priority > 0) bits.push("p" + parsed.priority)
        if (parsed.estimate > 0) bits.push(parsed.estimate + "m")
        if (parsed.projectId !== "") {
            const p = Planner.projectById(parsed.projectId)
            if (p) bits.push("#" + p.name)
        }
        if (parsed.tags && parsed.tags.length > 0)
            bits.push(parsed.tags.map(t => "+" + t).join(" "))
        if (parsed.recurrence)
            bits.push("↻ " + Planner.formatRecurrence(parsed.recurrence))
        return [{
            kind: "plannerAdd",
            section: "Quick Capture",
            key: "planner:add:" + raw,
            title: parsed.title || raw,
            subtitle: bits.join("  ·  "),
            icon: "",
            glyph: "󰐕",
            rawText: raw
        }]
    }

    function emojiResults(q) {
        return Query.rankEmoji(emojis, Query.emojiTerm(q), 50).map(e => ({
            kind: "emoji",
            section: "Emoji",
            key: "emoji:" + e.emoji,
            title: ":" + e.names[0] + ":",
            subtitle: e.names[e.names.length - 1].replace(/_/g, " "),
            icon: "",
            glyph: e.emoji,
            value: e.emoji
        }))
    }

    function pathJumpResults(useFuzzy) {
        const split = pathSplit
        const dir = split.dir || Files.home
        const filter = split.filter || ""
        const rows = Files.pathListing || []
        const matched = filter === ""
            ? rows
            : FileSearch.rankFiles(rows, filter, useFuzzy, Query.scoreText, null, 60)
        const out = matched.map(fileRow)
        if (out.length === 0 && !Files.pathBusy) {
            out.push({
                kind: "pathJump",
                section: "Browse Path",
                key: "path:" + dir,
                title: FileSearch.tilde(dir, Files.home),
                subtitle: filter !== "" ? ('No match for "' + filter + '" — Enter to browse folder') : "Browse folder in launcher",
                icon: "",
                glyph: "󰉋",
                value: dir
            })
        }
        return out
    }

    function fileHomeResults() {
        const out = []
        const seen = {}
        const addDir = (path, label, sec) => {
            if (!path || seen[path]) return
            seen[path] = true
            out.push({
                kind: "file",
                section: sec,
                key: "file:" + path,
                title: label,
                subtitle: "Folder  ·  " + FileSearch.tilde(path, Files.home),
                icon: "",
                glyph: FileSearch.FOLDER_GLYPH,
                value: path,
                media: false,
                clip: false,
                dir: true
            })
        }
        for (const f of (TrayService.folders || []))
            addDir(f.path, f.name, "Pinned Folders")
        const h = Files.home
        addDir(h + "/Downloads", "Downloads", "Places")
        addDir(h + "/Documents", "Documents", "Places")
        addDir(h + "/Projects", "Projects", "Places")
        addDir(h + "/Pictures", "Pictures", "Places")
        addDir(h + "/Videos", "Videos", "Places")
        addDir(h + "/.config", ".config", "Places")
        addDir(h, "Home (~)", "Places")
        return out
    }

    function fileModeResults(q, nowSec, useFuzzy, useFrec) {
        if (q === "")
            return fileHomeResults()
        return fileResults(q, nowSec, useFuzzy, useFrec, Math.round(UserSettings.launcherFileMaxResults))
    }

    function placed(toplevels) { return toplevels.filter(t => t.workspace) }

    function availableDesktopEntries() {
        const toplevels = placed(Hyprland.toplevels ? (Hyprland.toplevels.values || []) : [])
        const runningAppIds = new Set()
        if (UserSettings.launcherHideRunning && UserSettings.launcherWindows) {
            for (const t of toplevels) {
                const appId = (t.wayland?.appId || t.lastIpcObject?.class || "").toLowerCase()
                if (appId) runningAppIds.add(appId)
            }
        }
        return DesktopEntries.applications.values.filter(e => {
            if (AppUsage.blockedNow(e.startupClass) || AppUsage.blockedNow(e.id))
                return false
            if (runningAppIds.size > 0) {
                const eId = (e.id || "").toLowerCase()
                const eClass = (e.startupClass || "").toLowerCase()
                if (runningAppIds.has(eId) || (eClass && runningAppIds.has(eClass)))
                    return false
            }
            return true
        })
    }

    function appResults(q, nowSec, useFuzzy, useFrec) {
        const vals = availableDesktopEntries()
        return Query.rankApps(vals, q, AppLauncherState.recentIds, AppLauncherState.frecency, nowSec, useFuzzy, useFrec).map(e => ({
            kind: "app",
            section: "Apps",
            key: "app:" + e.id,
            title: e.name,
            subtitle: subtitleOf(e),
            icon: e.icon,
            glyph: "",
            entry: e
        }))
    }

    function windowResults(q, useFuzzy) {
        if (typeof Hyprland === "undefined" || !Hyprland.toplevels) return []
        const toplevels = placed(Hyprland.toplevels.values || [])
        const desktopEntries = DesktopEntries.applications.values || []
        const focusedAddress = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : ""

        const ranked = Query.rankWindows(toplevels, q, recentWindowAddresses, focusedAddress, useFuzzy)
        return ranked.map(t => {
            const title = t.title || "Untitled Window"
            const appId = t.wayland?.appId || t.lastIpcObject?.class || ""
            const matchedApp = desktopEntries.find(e =>
                e.id.toLowerCase() === appId.toLowerCase() || e.startupClass?.toLowerCase() === appId.toLowerCase())
            return {
                kind: "window",
                section: "Windows",
                key: "window:" + t.address,
                title: title,
                subtitle: Query.formatWorkspaceSubtitle(t, focusedAddress),
                icon: matchedApp ? matchedApp.icon : "",
                glyph: "󰖯",
                window: t,
                matchedApp: matchedApp
            }
        })
    }

    function fileResults(q, nowSec, useFuzzy, useFrec, limit) {
        if (q.length < Math.round(UserSettings.launcherFileMinChars)) return []
        const ranked = FileSearch.rankFiles(
            Files.entries,
            q,
            useFuzzy,
            Query.scoreText,
            (key, term) => Query.frecencyBonus(AppLauncherState.frecency, key, term, nowSec, useFrec),
            limit || Math.round(UserSettings.launcherFileMaxResults)
        )
        return ranked.map(fileRow)
    }

    function browseResults(q, useFuzzy) {
        const t = q.trim()
        if (t === "")
            return Files.listing.map(fileRow)
        return FileSearch.rankFiles(Files.listing, t, useFuzzy, Query.scoreText, null, 200).map(fileRow)
    }

    function fileRow(e) {
        const thumbsOn = UserSettings.launcherFileThumbs
        const clip = !e.dir && TrayGlyphs.isThumbable(e.path)
        const media = thumbsOn && (clip || (!e.dir && /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(e.path)))
        return {
            kind: "file",
            section: "Files",
            key: "file:" + e.path,
            title: e.name,
            subtitle: FileSearch.describe(e, Files.meta[e.path], Date.now(), UserSettings.clock24),
            icon: "",
            glyph: e.glyph,
            value: e.path,
            media: media,
            clip: clip,
            dir: e.dir
        }
    }

    function musicResults(q, nowSec, useFuzzy, useFrec, limit) {
        const tracks = Query.rankMusic(MusicService.library, q, AppLauncherState.frecency, nowSec, useFuzzy, useFrec, limit)
        return tracks.map(tr => ({
            kind: "music",
            section: "Music",
            key: "music:" + tr.file,
            title: tr.title,
            subtitle: [tr.artist || tr.album || "", tr.duration || ""].filter(Boolean).join("  ·  "),
            artist: tr.artist || "",
            album: tr.album || "",
            duration: tr.duration || "",
            file: tr.file,
            icon: "",
            glyph: "󰎆",
            value: tr.file
        }))
    }

    function clipboardResults(q, useFuzzy, limit) {
        const clips = Query.rankClipboard(ClipboardHistory.entries, q, useFuzzy, limit)
        return clips.map(e => ({
            kind: "clipboard",
            section: "Clipboard",
            key: "clip:" + e.id,
            title: e.preview || "(empty)",
            subtitle: (e.kind === "image" ? "Image" : e.kind === "color" ? "Color" : e.kind === "files" ? "Files" : e.kind === "link" ? "Link" : "Clip")
                + (e.pinned ? "  ·  Pinned" : ""),
            icon: "",
            glyph: e.kind === "image" ? "󰋩" : e.kind === "files" ? "󰉋" : e.kind === "link" ? "󰌷" : "󰅍",
            entry: e,
            value: e.snippet || e.preview || ""
        }))
    }

    readonly property string emptyText: isRun ? "Type a shell command"
        : isTabMode ? (HeliumTabs.busy ? "" : !HeliumTabs.available ? "Helium CDP unavailable (rebuild & restart Helium)" : "No open Helium tabs")
        : isMusicMode && MusicService.loading ? "Indexing MPD library…"
        : isMusicMode && MusicService.error !== "" ? MusicService.error
        : isPathQuery && Files.pathBusy ? ""
        : browsing ? (Files.listBusy ? "" : hasQuery ? "Nothing found" : "Empty folder")
        : Files.busy || Calc.busy ? "" : "Nothing found"

    function subtitleOf(entry) {
        if (entry.genericName && entry.genericName !== "") return entry.genericName
        if (entry.categories && entry.categories.length > 0) return entry.categories[0]
        return ""
    }

    // ── Open / Close Lifecycle ─────────────────────────────────────────────
    function openLauncher() {
        if (!PillState.claim("applauncher")) return
        Sounds.play("open")
        focusDelay.stop()
        pendingFocus = ""
        const init = AppLauncherState.initialQuery
        AppLauncherState.initialQuery = ""
        searchInput.text = init
        searchInput.cursorPosition = init.length
        selectedKey = ""
        pointer = null
        Files.leave()
        Files.clearPreview()
        browseText = ""
        Thumbs.forget()
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function close() {
        if (!visible) return
        Sounds.play("close")
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
        easing.type: to > 0.5 ? (frame.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                if (PillState.owner === "applauncher") PillState.owner = ""
            }
        }
    }

    Connections {
        target: AppLauncherState
        function onLauncherVisibleChanged() {
            if (AppLauncherState.launcherVisible) root.openLauncher()
            else root.close()
        }
        function onQueryRequested(text) {
            Files.leave()
            browseText = ""
            searchInput.text = text
            searchInput.cursorPosition = text.length
            searchInput.forceActiveFocus()
        }
    }

    Connections {
        target: Ophelia
        function onRunCommandRequested(cmd) {
            AppLauncherState.openWith("> " + cmd)
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "applauncher" && root.visible)
                AppLauncherState.launcherVisible = false
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                AppLauncherState.launcherVisible = false
        }
    }

    property string pendingFocus: ""
    Timer {
        id: focusDelay
        interval: 50
        onTriggered: {
            Hyprland.dispatch('hl.dsp.focus({ window = "address:0x' + root.pendingFocus + '" })')
            root.pendingFocus = ""
        }
    }

    // ── Unified Action Execution ───────────────────────────────────────────
    function runShellAction(id) {
        const qs = ["quickshell", "-p", Quickshell.shellDir, "ipc", "call"]
        if (id === "theme") {
            Quickshell.execDetached(qs.concat(["colorschemes", "toggleMode"]))
        } else if (id === "settings") {
            Quickshell.execDetached(qs.concat(["settings", "toggle"]))
        } else if (id === "drawer") {
            DrawerState.toggle()
        } else if (id === "wallpapers") {
            Quickshell.execDetached(qs.concat(["wallpapers", "toggle"]))
        } else if (id === "randomwall") {
            Quickshell.execDetached(qs.concat(["wallpapers", "random"]))
        } else if (id === "colors") {
            Quickshell.execDetached(qs.concat(["colorschemes", "toggle"]))
        } else if (id === "tray") {
            TrayService.show()
        } else if (id === "planner") {
            Planner.show("today", "")
        } else if (id === "rss") {
            RssService.show("today")
        } else if (id === "music") {
            MusicService.show("crate")
        } else if (id === "musicqueue") {
            MusicService.show("queue")
        } else if (id === "clipboard") {
            ClipboardHistory.show()
        } else if (id === "ophelia") {
            Ophelia.openPanel()
        } else if (id === "screenshot") {
            Quickshell.execDetached(qs.concat(["screenshot", "capture"]))
        } else if (id === "record") {
            Recorder.toggle()
        } else if (id === "recordpanel") {
            Recorder.openPanel()
        } else if (id === "notifications") {
            Notifications.showPanel()
        } else if (id === "overview") {
            Overview.show()
        } else if (id === "layout") {
            Quickshell.execDetached(qs.concat(["layout", "toggle"]))
        } else if (id === "focusmode") {
            FocusMode.toggle()
        } else if (id === "nightlight") {
            Power.setNightLight(!Power.nightLight)
            PillState.flash(Power.nightLight ? "Night light on" : "Night light off")
        } else if (id === "caffeine") {
            Power.setCaffeine(!Power.caffeine)
            PillState.flash(Power.caffeine ? "Keep awake on" : "Keep awake off")
        } else if (id === "mute" && Volume.audio) {
            Volume.audio.muted = !Volume.audio.muted
        } else if (id === "bar") {
            PillState.toggleBar()
        } else if (id === "barstyle") {
            Quickshell.execDetached(qs.concat(["pill", "toggle"]))
        } else if (id === "quota") {
            Quota.inspectRequested()
        } else if (id === "lock") {
            Quickshell.execDetached(qs.concat(["lock", "lock"]))
        } else if (id === "powermenu") {
            Quickshell.execDetached(qs.concat(["powermenu", "toggle"]))
        } else if (id === "clearfrec") {
            AppLauncherState.clearRecents()
            PillState.flash("Launcher history cleared")
        }
    }

    function activate(r, shiftPressed, ctrlPressed) {
        if (!r) return

        if (r.kind === "pathJump") {
            browse(r.value, "")
            return
        }

        // Pressing Enter on any folder (search, `f `, path query, or browse) drills right in.
        // Shift+Enter opens in terminal; Ctrl+Enter opens in the external file manager.
        if (r.kind === "file" && r.dir && !shiftPressed && !ctrlPressed) {
            browse(r.value, "")
            return
        }

        if (r.kind === "app") {
            Sounds.play("launch")
            AppLauncherState.recordLaunch(r.entry.id, root.query)
            r.entry.execute()
        } else if (r.kind === "window") {
            Sounds.play("launch")
            if (shiftPressed && r.matchedApp) {
                AppLauncherState.recordLaunch(r.matchedApp.id, root.query)
                r.matchedApp.execute()
            } else if (r.window) {
                pendingFocus = r.window.address
            }
        } else if (r.kind === "tab") {
            Sounds.play("launch")
            AppLauncherState.recordPick("tab:" + r.url, root.query)
            HeliumTabs.activateTab(r.tabId)
            focusHeliumWindow(r.title)
        } else if (r.kind === "calc" || r.kind === "emoji") {
            if (r.value === "") return
            Sounds.play("done")
            Quickshell.execDetached(["wl-copy", "--", r.value])
            PillState.flash("Copied")
        } else if (r.kind === "web") {
            Sounds.play("launch")
            if (shiftPressed && r.rawQuery) {
                const eng = Query.WEB_ENGINES[UserSettings.launcherWebEngine] || Query.WEB_ENGINES.google
                openUrl(Query.formatBangUrl(eng.url, r.rawQuery))
            } else {
                AppLauncherState.recordPick(r.key, root.query)
                if (r.bangName === "Open URL" || r.bangName === "Bookmark" || r.bangName === "Recent URL")
                    AppLauncherState.recordUrl(r.url, r.title)
                openUrl(r.url)
            }
        } else if (r.kind === "action") {
            Sounds.play("launch")
            AppLauncherState.recordPick(r.key, root.query)
            AppLauncherState.hide()
            runShellAction(r.actionId)
            return
        } else if (r.kind === "alias") {
            Sounds.play("launch")
            AppLauncherState.recordPick(r.key, root.query)
            Quickshell.execDetached({ command: ["sh", "-c", r.cmd], workingDirectory: Files.home })
        } else if (r.kind === "music") {
            AppLauncherState.recordPick(r.key, root.query)
            if (ctrlPressed) MusicService.queueAdd([r.file])
            else if (shiftPressed) MusicService.queueNext([r.file])
            else MusicService.playTracks([r.file])
        } else if (r.kind === "clipboard") {
            if (ctrlPressed) {
                openClipExternal(r.entry)
            } else {
                Sounds.play("done")
                ClipboardHistory.copy(r.entry, !!shiftPressed)
                PillState.flash(shiftPressed ? "Copied plain" : "Copied")
            }
        } else if (r.kind === "tray") {
            AppLauncherState.recordPick(r.key, root.query)
            if (r.trayKind === "folder" && !shiftPressed) {
                browse(r.value, "")
                return
            }
            AppLauncherState.hide()
            TrayService.show()
            return
        } else if (r.kind === "ophelia") {
            Sounds.play("launch")
            AppLauncherState.hide()
            if (r.value !== "") {
                Ophelia.ask(r.value)
                if (!shiftPressed)
                    Ophelia.openPanel()
            } else {
                Ophelia.openPanel()
            }
            return
        } else if (r.kind === "plannerAdd") {
            AppLauncherState.hide()
            if (r.rawText && r.rawText !== "") {
                const created = Planner.addTaskFromText(r.rawText, Planner.today)
                if (created) {
                    Sounds.play("done")
                    PillState.flash("Added: " + created.title)
                    if (shiftPressed)
                        Planner.show(created.due === "" ? "inbox" : "today", "")
                }
            } else {
                Planner.show("today", "")
            }
            return
        } else if (r.kind === "run") {
            Sounds.play("launch")
            AppLauncherState.recordCommand(r.value)
            Quickshell.execDetached({ command: ["sh", "-c", r.value], workingDirectory: Files.home })
        } else if (r.kind === "file") {
            if (shiftPressed) {
                openInTerminal(r)
                return
            }
            Sounds.play("launch")
            AppLauncherState.recordPick(r.key, root.query)
            Quickshell.execDetached(["xdg-open", r.value])
        }
        AppLauncherState.hide()
    }

    // Opens a URL via xdg-open and hands Hyprland focus to an open Helium window for http(s) links.
    function openUrl(url) {
        const clean = String(url ?? "").trim()
        if (clean === "")
            return
        Quickshell.execDetached(["xdg-open", clean])
        focusHeliumForUrl(clean)
    }

    // Finds an open Helium toplevel (preferring one whose window title matches `hintTitle`,
    // then most recently focused) and queues focus right after Launcher closes.
    function focusHeliumWindow(hintTitle) {
        if (typeof Hyprland === "undefined" || !Hyprland.toplevels)
            return
        const toplevels = placed(Hyprland.toplevels.values || [])
        const matches = toplevels.filter(t => {
            const cls = (t.wayland?.appId || t.lastIpcObject?.class || "").toLowerCase()
            return cls === "helium" || cls === "net.imput.helium" || cls.indexOf("helium") >= 0
        })
        if (matches.length === 0)
            return
        const needle = String(hintTitle ?? "").trim().toLowerCase()
        matches.sort((a, b) => {
            const aHit = needle !== "" && String(a.title || "").toLowerCase().indexOf(needle) >= 0 ? 0 : 1
            const bHit = needle !== "" && String(b.title || "").toLowerCase().indexOf(needle) >= 0 ? 0 : 1
            if (aHit !== bHit) return aHit - bHit
            const ai = recentWindowAddresses.indexOf(a.address)
            const bi = recentWindowAddresses.indexOf(b.address)
            return (ai === -1 ? Infinity : ai) - (bi === -1 ? Infinity : bi)
        })
        pendingFocus = String(matches[0].address).replace(/^0x/i, "")
    }

    function focusHeliumForUrl(url) {
        if (!/^https?:\/\//i.test(String(url ?? "").trim()))
            return
        focusHeliumWindow("")
    }

    function openClipExternal(entry) {
        if (!entry) return
        if (entry.kind === "image" && entry.imagePath)
            Quickshell.execDetached(["xdg-open", entry.imagePath])
        else if (entry.kind === "link")
            openUrl((entry.snippet || entry.preview || "").trim())
        else if (entry.kind === "files" && entry.paths && entry.paths.length > 0)
            TrayService.openFiles(entry.paths)
    }

    // Unified `Ctrl+y` / `Ctrl+Shift+Y` copy handler matching Tray's `y` / `Y` convention.
    function copyItem(r, asPlainPath) {
        if (!r) return
        if (r.kind === "file") {
            if (asPlainPath) TrayService.copyPaths([r.value])
            else TrayService.copyFiles([r.value])
            AppLauncherState.hide()
        } else if (r.kind === "tray") {
            if (r.trayKind === "folder") {
                if (asPlainPath) TrayService.copyPaths([r.value])
                else TrayService.copyFiles([r.value])
            } else if (r.items && r.items.length > 0) {
                if (asPlainPath) TrayService.copyPaths(r.items)
                else TrayService.copyFiles(r.items)
            }
            AppLauncherState.hide()
        } else if (r.kind === "clipboard") {
            Sounds.play("done")
            ClipboardHistory.copy(r.entry, !!asPlainPath)
            PillState.flash(asPlainPath ? "Copied plain" : "Copied")
            AppLauncherState.hide()
        } else if ((r.kind === "web" || r.kind === "tab") && r.url) {
            Sounds.play("done")
            Quickshell.execDetached(["wl-copy", "--", r.url])
            PillState.flash("Copied URL")
            AppLauncherState.hide()
        } else if ((r.kind === "calc" || r.kind === "emoji" || r.kind === "run" || r.kind === "alias") && r.value !== "") {
            Sounds.play("done")
            Quickshell.execDetached(["wl-copy", "--", r.value])
            PillState.flash("Copied")
            AppLauncherState.hide()
        }
    }

    function openInEditor(r) {
        if (!r || r.kind !== "file" || r.dir) return
        Sounds.play("launch")
        AppLauncherState.recordPick(r.key, root.query)
        UserSettings.openInEditor(r.value)
        AppLauncherState.hide()
    }

    function openInTerminal(r) {
        if (!r || r.kind !== "file") return
        const dir = r.dir ? r.value : FileSearch.parentOf(r.value)
        Sounds.play("launch")
        UserSettings.openTerminal(dir)
        AppLauncherState.hide()
    }

    function browse(path, pick) {
        if (!browsing) browseText = searchInput.text
        searchInput.text = ""
        Files.browse(path)
        selectedKey = pick
        Sounds.play("slide")
    }

    function browseFrom(r) {
        if (!r) return
        if (r.kind === "tray" && r.trayKind === "folder") {
            browse(r.value, "")
            return
        }
        if (r.kind !== "file") return
        if (r.dir) browse(r.value, "")
        else if (!browsing || FileSearch.parentOf(r.value) !== Files.dir) browse(FileSearch.parentOf(r.value), r.key)
    }

    function browseUp() {
        if (Files.dir === "/") return
        browse(FileSearch.parentOf(Files.dir), "file:" + Files.dir)
    }

    function leaveBrowse() {
        Files.leave()
        searchInput.text = browseText
        browseText = ""
        Sounds.play("close")
    }

    function addToTray(r) {
        if (!r) return
        if (r.kind === "file" && !TrayService.inDrops(r.value)) {
            TrayService.addToDrops([r.value])
        } else if (r.kind === "clipboard" && r.entry) {
            if (r.entry.kind === "image" && r.entry.imagePath)
                TrayService.addToDrops([r.entry.imagePath])
            else if (r.entry.kind === "files" && r.entry.paths && r.entry.paths.length > 0)
                TrayService.addToDrops(r.entry.paths)
        }
    }

    function handlePreviewAction(act) {
        const r = root.current
        if (!r) return
        if (act === "primary") activate(r, false, false)
        else if (act === "copy") copyItem(r, false)
        else if (act === "copyPath") copyItem(r, true)
        else if (act === "drops") addToTray(r)
        else if (act === "browse") browseFrom(r)
        else if (act === "edit") openInEditor(r)
        else if (act === "term") openInTerminal(r)
        else if (act === "queueNext" && r.kind === "music") { MusicService.queueNext([r.file]); AppLauncherState.hide() }
        else if (act === "queueAdd" && r.kind === "music") { MusicService.queueAdd([r.file]); AppLauncherState.hide() }
    }

    function reveal() {
        if (selectedIndex >= 0 && selectedIndex < results.length)
            listView.positionViewAtIndex(selectedIndex, ListView.Contain)
    }

    function navigate(delta) {
        const next = Math.max(0, Math.min(results.length - 1, selectedIndex + delta))
        if (results.length === 0 || next === selectedIndex) return
        selectedKey = results[next].key
        Sounds.play("slide")
        reveal()
    }

    readonly property color accentFill: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.18)
    readonly property string accentHex: String(Theme.primary)

    Binding {
        target: Calc
        property: "expression"
        value: root.isMath ? root.query : ""
    }

    Binding {
        target: Files
        property: "query"
        value: {
            if (!UserSettings.launcherFiles || root.browsing)
                return ""
            if (root.isFileMode)
                return root.fileQueryText.length >= Math.round(UserSettings.launcherFileMinChars) ? root.fileQueryText : ""
            if (root.isExclusiveMode || root.isMath)
                return ""
            return root.query.length >= Math.round(UserSettings.launcherFileMinChars) ? root.query : ""
        }
    }

    // Click outside closes the launcher.
    MouseArea {
        anchors.fill: parent
        onClicked: AppLauncherState.hide()
    }

    PanelFrame {
        id: frame
        position: UserSettings.launcherPos
        contentW: root.panelW
        contentH: root.panelH
        anchorH: root.maxPanelH
        progress: root.t

        Column {
            anchors {
                top: parent.top
                topMargin: 12
                left: parent.left
                leftMargin: 12
                right: parent.right
                rightMargin: 12
            }
            spacing: 8

            // ── 1. Recessed Search Well (matching Tray & Music visual chrome) ──
            Rectangle {
                id: searchWell
                width: parent.width
                height: 36
                radius: Theme.r(12)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                border.width: Theme.bw(1)
                border.color: searchInput.activeFocus ? Qt.alpha(Theme.accent, 0.65) : Theme.surfaceBorder
                Behavior on border.color { ColorAnimation { duration: 110 } }

                Item {
                    id: searchGlyph
                    anchors.left: parent.left
                    anchors.leftMargin: 11
                    anchors.verticalCenter: parent.verticalCenter
                    width: 20
                    height: 20

                    Text {
                        anchors.centerIn: parent
                        visible: !root.isOphelia || root.browsing
                        text: root.modeGlyph
                        color: root.modeBadge !== "" ? Theme.accent : Theme.fgFaint
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconMd
                        Behavior on color { ColorAnimation { duration: 110 } }
                    }

                    OpheliaSpark {
                        anchors.centerIn: parent
                        visible: root.isOphelia && !root.browsing
                        size: 14
                        thinking: Ophelia.busy
                        ready: !Ophelia.busy && Ophelia.result !== null && Ophelia.error === ""
                        errored: !Ophelia.busy && Ophelia.error !== ""
                    }
                }

                TextInput {
                    id: searchInput
                    anchors.left: searchGlyph.right
                    anchors.leftMargin: 8
                    anchors.right: rightMetaRow.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.fg
                    selectionColor: root.accentFill
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                    clip: true

                    onTextChanged: root.searchQuery = text

                    Keys.onPressed: function (event) {
                        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

                        if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab
                                || (ctrl && (event.key === Qt.Key_P || event.key === Qt.Key_K))) {
                            if (ctrl && event.key === Qt.Key_P && shift) {
                                UserSettings.set("launcherPreview", !UserSettings.launcherPreview)
                                Sounds.play("toggle")
                            } else {
                                root.navigate(-1)
                            }
                        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab
                                || (ctrl && (event.key === Qt.Key_N || event.key === Qt.Key_J))) {
                            root.navigate(1)
                        } else if (event.key === Qt.Key_PageDown || (ctrl && event.key === Qt.Key_D)) {
                            root.navigate(root.maxVisible)
                        } else if (event.key === Qt.Key_PageUp) {
                            root.navigate(-root.maxVisible)
                        } else if (ctrl && event.key === Qt.Key_U) {
                            if (searchInput.text !== "") {
                                const rest = searchInput.text.slice(searchInput.cursorPosition)
                                searchInput.text = rest
                                searchInput.cursorPosition = 0
                            } else {
                                root.navigate(-root.maxVisible)
                            }
                        } else if (ctrl && event.key === Qt.Key_Y && root.current !== null) {
                            root.copyItem(root.current, shift)
                        } else if (ctrl && event.key === Qt.Key_C && searchInput.selectedText === ""
                                && root.current !== null
                                && (root.current.kind === "file" || root.current.kind === "web"
                                    || root.current.kind === "tab" || root.current.kind === "calc"
                                    || root.current.kind === "emoji")) {
                            root.copyItem(root.current, false)
                        } else if (ctrl && event.key === Qt.Key_X && root.current?.kind === "tab") {
                            if (!event.isAutoRepeat) {
                                Sounds.play("close")
                                HeliumTabs.closeTab(root.current.tabId)
                            }
                        } else if (ctrl && event.key === Qt.Key_E && root.current?.kind === "file" && !root.current.dir) {
                            root.openInEditor(root.current)
                        } else if (ctrl && event.key === Qt.Key_O && root.current?.kind === "file") {
                            root.openInTerminal(root.current)
                        } else if (ctrl && event.key === Qt.Key_T) {
                            root.addToTray(root.current)
                        } else if (event.key === Qt.Key_Home && (ctrl || searchInput.text === "")) {
                            root.navigate(-root.results.length)
                        } else if (event.key === Qt.Key_End && (ctrl || searchInput.text === "")) {
                            root.navigate(root.results.length)
                        } else if (ctrl && event.key === Qt.Key_L && root.current !== null
                                && (root.current.kind === "file" || root.current.kind === "tray")) {
                            root.browseFrom(root.current)
                        } else if (ctrl && event.key === Qt.Key_H && root.browsing) {
                            root.browseUp()
                        } else if (event.key === Qt.Key_Backspace && root.browsing && searchInput.text === "") {
                            root.browseUp()
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            if (ctrl && root.current?.kind === "file" && !root.current.dir)
                                root.browseFrom(root.current)
                            else if (ctrl && root.current?.kind === "tray")
                                root.browseFrom(root.current)
                            else
                                root.activate(root.current, shift, ctrl)
                        } else if (event.key === Qt.Key_Escape) {
                            if (root.browsing) root.leaveBrowse()
                            else AppLauncherState.hide()
                        } else {
                            return
                        }
                        event.accepted = true
                    }
                }

                // Clean placeholder text
                Text {
                    visible: searchInput.text === ""
                    anchors.left: searchGlyph.right
                    anchors.leftMargin: 8
                    anchors.right: rightMetaRow.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.browsing ? "Filter folder…" : "Search…"
                    elide: Text.ElideRight
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12.5)
                }

                // Right-side active mode badge + tabular count
                Row {
                    id: rightMetaRow
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Rectangle {
                        visible: root.modeBadge !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        height: 20
                        width: modeBadgeLbl.implicitWidth + 12
                        radius: Theme.full(height)
                        color: Qt.alpha(Theme.accent, 0.18)

                        Text {
                            id: modeBadgeLbl
                            anchors.centerIn: parent
                            text: root.modeBadge
                            color: Theme.accent
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(9.5)
                            font.weight: Font.DemiBold
                        }
                    }

                    Text {
                        visible: root.active && root.results.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(root.results.length)
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10.5)
                        font.features: ({ "tnum": 1 })
                    }
                }
            }

            // ── 2. Folder Browse Breadcrumb Line ───────────────────────────
            Text {
                visible: root.browsing
                width: parent.width - 16
                x: 8
                height: root.pathH - parent.spacing
                verticalAlignment: Text.AlignVCenter
                text: FileSearch.tilde(Files.dir, Files.home)
                elide: Text.ElideLeft
                textFormat: Text.PlainText
                color: Theme.fgFaint
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }

            // ── 3. Main Body: Results List + Adaptive Split Preview Pane ──
            Item {
                visible: root.active
                width: parent.width
                height: root.listH

                ListView {
                    id: listView
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: root.canSplit ? (parent.width - root.previewW - root.splitGap) : parent.width
                    model: root.results
                    clip: true
                    interactive: false

                    Text {
                        anchors.centerIn: parent
                        visible: root.results.length === 0
                        text: root.emptyText
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12.5)
                    }

                    MouseArea {
                        anchors.fill: parent
                        property real wheelSum: 0
                        onWheel: wheel => {
                            wheelSum += wheel.angleDelta.y
                            while (Math.abs(wheelSum) >= 120) {
                                root.navigate(wheelSum < 0 ? 1 : -1)
                                wheelSum += wheelSum < 0 ? 120 : -120
                            }
                        }
                    }

                    delegate: Item {
                        id: slot
                        required property var modelData
                        required property int index
                        readonly property bool hasHeader: !!modelData.sectionLabel && modelData.sectionLabel !== ""
                        readonly property bool sel: root.selectedIndex === index

                        width: listView.width
                        height: root.itemH + (hasHeader ? root.headerH : 0)

                        // Optional subtle uppercase section divider (matching Tray's RECENT label)
                        Text {
                            visible: slot.hasHeader
                            x: 10
                            y: 4
                            height: root.headerH - 4
                            verticalAlignment: Text.AlignVCenter
                            text: (slot.modelData.sectionLabel || "").toUpperCase()
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(9)
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.7
                        }

                        Rectangle {
                            id: appRow
                            y: slot.hasHeader ? root.headerH : 0
                            width: parent.width
                            height: root.itemH
                            radius: Theme.r(10)
                            color: slot.sel ? root.accentFill : "transparent"
                            opacity: dragHandler.active ? 0.4 : 1
                            Behavior on opacity { NumberAnimation { duration: 100 } }

                            Row {
                                anchors {
                                    left: parent.left
                                    right: parent.right
                                    verticalCenter: parent.verticalCenter
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                spacing: 11

                                // Leading icon / album cover / clipboard swatch / file thumbnail
                                Item {
                                    width: 28
                                    height: 28
                                    anchors.verticalCenter: parent.verticalCenter

                                    Image {
                                        id: appIcon
                                        anchors.centerIn: parent
                                        width: 26
                                        height: 26
                                        source: slot.modelData.icon && slot.modelData.icon !== ""
                                            ? "image://icon/" + slot.modelData.icon : ""
                                        smooth: true
                                        mipmap: true
                                    }

                                    // File image/media thumbnail
                                    Loader {
                                        id: thumb
                                        anchors.centerIn: parent
                                        width: 34
                                        height: 28
                                        active: slot.modelData.media === true
                                        sourceComponent: Thumbnail {
                                            path: slot.modelData.value
                                            clip: slot.modelData.clip
                                        }
                                    }

                                    // MPD track cover art thumbnail
                                    Rectangle {
                                        id: musicCover
                                        visible: slot.modelData.kind === "music"
                                        anchors.fill: parent
                                        radius: Theme.r(6)
                                        color: Theme.surfaceRecessed
                                        readonly property string src: visible && slot.modelData.file
                                            ? MusicService.artFor(slot.modelData.file) : ""
                                        Component.onCompleted: {
                                            if (visible && slot.modelData.file && MusicService.artMap[slot.modelData.file] === undefined)
                                                MusicService.requestArt([slot.modelData.file])
                                        }

                                        Item {
                                            id: mcMask
                                            anchors.fill: parent
                                            visible: false
                                            layer.enabled: true
                                            Rectangle { anchors.fill: parent; radius: musicCover.radius; color: "white" }
                                        }
                                        Image {
                                            id: mcImg
                                            anchors.fill: parent
                                            source: musicCover.src
                                            sourceSize.width: 56
                                            sourceSize.height: 56
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            visible: status === Image.Ready
                                            layer.enabled: visible
                                            layer.effect: MultiEffect {
                                                maskEnabled: true
                                                maskSource: mcMask
                                                maskThresholdMin: 0.5
                                                maskSpreadAtMin: 1.0
                                            }
                                        }
                                    }

                                    // Clipboard image thumbnail / color swatch
                                    Rectangle {
                                        visible: slot.modelData.kind === "clipboard" && slot.modelData.entry?.kind === "color"
                                        anchors.centerIn: parent
                                        width: 18
                                        height: 18
                                        radius: Theme.full(width)
                                        color: visible ? slot.modelData.entry.color : "transparent"
                                        border.width: Theme.bw(1.5)
                                        border.color: Theme.surfaceBorderStrong
                                    }

                                    Rectangle {
                                        id: clipImgTile
                                        visible: slot.modelData.kind === "clipboard"
                                            && slot.modelData.entry?.kind === "image"
                                            && !!slot.modelData.entry?.imagePath
                                        anchors.fill: parent
                                        radius: Theme.r(6)
                                        color: Theme.surfaceRecessed

                                        Item {
                                            id: ciMask
                                            anchors.fill: parent
                                            visible: false
                                            layer.enabled: true
                                            Rectangle { anchors.fill: parent; radius: clipImgTile.radius; color: "white" }
                                        }
                                        Image {
                                            id: ciImg
                                            anchors.fill: parent
                                            source: clipImgTile.visible ? ("file://" + slot.modelData.entry.imagePath) : ""
                                            sourceSize.width: 56
                                            sourceSize.height: 56
                                            fillMode: Image.PreserveAspectCrop
                                            autoTransform: true
                                            asynchronous: true
                                            visible: status === Image.Ready
                                            layer.enabled: visible
                                            layer.effect: MultiEffect {
                                                maskEnabled: true
                                                maskSource: ciMask
                                                maskThresholdMin: 0.5
                                                maskSpreadAtMin: 1.0
                                            }
                                        }
                                    }

                                    // Fallback glyph / initial
                                    Text {
                                        anchors.centerIn: parent
                                        visible: appIcon.status !== Image.Ready
                                            && thumb.item?.ready !== true
                                            && !(musicCover.visible && mcImg.status === Image.Ready)
                                            && !(clipImgTile.visible && ciImg.status === Image.Ready)
                                            && !(slot.modelData.kind === "clipboard" && slot.modelData.entry?.kind === "color")
                                        readonly property string g: slot.modelData.glyph || ""
                                        text: g !== "" ? g : (slot.modelData.title || "").charAt(0).toUpperCase()
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(g !== "" ? 16 : 14)
                                        font.weight: g !== "" ? Font.Normal : Font.Bold
                                        color: slot.sel ? Theme.primary : Theme.fg
                                    }
                                }

                                // Title + Subtitle column
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 28 - parent.spacing
                                    spacing: UserSettings.launcherDensity === "compact" ? 0 : 2

                                    Text {
                                        width: parent.width
                                        text: {
                                            const k = slot.modelData.kind
                                            const term = k === "emoji" ? Query.emojiTerm(root.query)
                                                : root.isFileMode ? root.fileQueryText
                                                : (root.isActionMode || root.isWindowMode || root.isMusicMode || root.isClipMode) ? root.query.slice(1)
                                                : (k === "app" || k === "window" || k === "file" || k === "music"
                                                    || k === "action" || k === "alias" || k === "tray" || k === "clipboard") ? root.query
                                                : ""
                                            return Query.highlightMatch(slot.modelData.title, term,
                                                UserSettings.launcherFuzzy, UserSettings.launcherHighlights, root.accentHex)
                                        }
                                        textFormat: Text.StyledText
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(UserSettings.launcherDensity === "compact" ? 12 : 13)
                                        font.weight: slot.sel ? Font.Medium : Font.Normal
                                        color: Theme.fg
                                        opacity: slot.sel ? 1 : 0.84
                                    }

                                    Text {
                                        width: parent.width
                                        visible: text !== ""
                                        text: slot.modelData.subtitle
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(10)
                                        color: Theme.fgMuted
                                    }
                                }
                            }

                            DragHandler {
                                id: dragHandler
                                enabled: slot.modelData.kind === "file"
                                target: null
                            }
                            Drag.active: dragHandler.active
                            Drag.dragType: Drag.Automatic
                            Drag.supportedActions: Qt.CopyAction
                            Drag.mimeData: slot.modelData.kind === "file"
                                ? ({ "text/uri-list": ShareService.fileUrl(slot.modelData.value) + "\r\n" })
                                : ({})
                            Drag.hotSpot.x: dragHandler.centroid.position.x
                            Drag.hotSpot.y: dragHandler.centroid.position.y

                            HoverHandler {
                                onPointChanged: {
                                    if (!hovered) return
                                    const p = point.scenePosition
                                    const last = root.pointer
                                    root.pointer = Qt.point(p.x, p.y)
                                    if (last !== null && (last.x !== p.x || last.y !== p.y))
                                        root.selectedKey = slot.modelData.key
                                }
                            }

                            TapHandler {
                                onTapped: root.activate(slot.modelData, false, false)
                            }
                        }
                    }
                }

                // Adaptive right-hand split preview pane
                LauncherPreview {
                    id: previewPane
                    visible: root.canSplit
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: root.previewW
                    item: root.canSplit ? root.current : null
                    useCount: (root.current && AppLauncherState.frecency[root.current.key])
                        ? (AppLauncherState.frecency[root.current.key].count || 0) : 0
                    onActionTriggered: act => root.handlePreviewAction(act)
                }
            }
        }
    }
}
