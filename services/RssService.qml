pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "RssCore.js" as RssCore

// Miniflux RSS backend & local annotations store for the RSS reader panel.
// Reads ~/.local/state/lumin/miniflux.json ({ "url": "...", "token": "..." })
// and persists per-entry notes atomically in ~/.local/state/lumin/rss-annotations.json.
Singleton {
    id: root

    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/lumin"
    readonly property string configPath: stateDir + "/miniflux.json"
    readonly property string annotationsPath: stateDir + "/rss-annotations.json"

    property string configUrl: ""
    property string apiToken: ""
    readonly property string baseUrl: {
        const raw = configUrl !== "" ? configUrl : UserSettings.rssUrl
        return String(raw || "http://127.0.0.1:8085").replace(/\/+$/, "")
    }
    readonly property bool configured: apiToken !== ""

    property bool online: false
    property bool loading: false
    property bool refreshingFeeds: false
    property bool addingFeed: false
    property string error: ""
    property string toastMessage: ""
    property int revision: 0
    property real lastSyncMs: 0
    property int totalUnread: 0

    property var categories: []
    property var feeds: []
    property var counters: ({ reads: {}, unreads: {} })
    property var feedGroups: []
    property var entries: []
    property var annotations: ({})
    property var feedIcons: ({})

    property var _iconQueue: []
    property int _currentIconFeedId: 0
    property bool _configLoaded: false
    property var _addQueue: []
    property string _addCategory: ""
    property int _addOk: 0
    property int _addFail: 0
    property int _addTotal: 0
    property string _addLastErr: ""
    property int addProgressDone: 0
    property int addProgressTotal: 0

    signal openRequested(string view)
    signal feedAdded(bool ok, string message)

    function show(view) {
        openRequested(view || "today")
    }

    function parseFeedTargets(rawText) {
        return RssCore.parseFeedTargets(rawText)
    }

    function showToast(msg) {
        toastMessage = String(msg || "")
        if (toastMessage !== "")
            toastTimer.restart()
    }

    function _recomputeGroups() {
        feedGroups = RssCore.groupFeedsByCategory(categories, feeds, counters)
        let total = 0
        for (let i = 0; i < feedGroups.length; i++)
            total += feedGroups[i].unreadCount
        totalUnread = total
    }

    function _bump() {
        revision += 1
    }

    function annotationFor(entryId) {
        const key = String(entryId)
        return annotations[key] !== undefined ? String(annotations[key]) : ""
    }

    function iconForFeed(feedId) {
        const key = String(feedId)
        return feedIcons[key] !== undefined ? String(feedIcons[key]) : ""
    }

    function entryById(entryId) {
        const target = Number(entryId)
        for (let i = 0; i < entries.length; i++) {
            if (entries[i].id === target)
                return entries[i]
        }
        return null
    }

    function filteredEntries(view, feedId, categoryId, unreadOnly, query) {
        return RssCore.filterEntries(entries, {
            view: view,
            feedId: feedId,
            categoryId: categoryId,
            unreadOnly: unreadOnly,
            query: query,
            annotationsMap: annotations,
            nowMs: Date.now()
        })
    }

    function timelineGroups(entriesList, range) {
        return RssCore.buildTimelineGroups(entriesList, range, Date.now(), UserSettings.clock24)
    }

    function flatTimeline(entriesList, range) {
        return RssCore.flattenTimelineGroups(timelineGroups(entriesList, range))
    }

    function relativeTime(ms) {
        return RssCore.formatRelativeTime(ms, Date.now())
    }

    function _parseConfig(text) {
        _configLoaded = true
        const raw = String(text || "").trim()
        if (raw === "") {
            configUrl = ""
            apiToken = ""
            online = false
            error = ""
            _bump()
            return
        }
        try {
            const obj = JSON.parse(raw)
            configUrl = typeof obj.url === "string" ? obj.url.trim() : ""
            apiToken = typeof obj.token === "string" ? obj.token.trim() : ""
            error = ""
        } catch (e) {
            configUrl = ""
            apiToken = ""
            online = false
            error = "Invalid miniflux.json"
        }
        _bump()
    }

    function _parseAnnotations(text) {
        const raw = String(text || "").trim()
        if (raw === "") {
            annotations = ({})
            _bump()
            return
        }
        try {
            const obj = JSON.parse(raw)
            if (obj && typeof obj === "object" && !Array.isArray(obj))
                annotations = obj
            else
                annotations = ({})
        } catch (e) {
            annotations = ({})
        }
        _bump()
    }

    function refresh() {
        if (!configured) {
            online = false
            loading = false
            error = ""
            return
        }
        if (syncProc.running)
            return
        loading = true
        error = ""
        syncProc._stdout = ""
        syncProc.command = [
            "sh", "-c",
            'u="$1"; t="$2"; ' +
            'c=$(curl -fsS --max-time 10 -H "X-Auth-Token: $t" "$u/v1/categories") || exit 11; ' +
            'f=$(curl -fsS --max-time 10 -H "X-Auth-Token: $t" "$u/v1/feeds") || exit 12; ' +
            'k=$(curl -fsS --max-time 10 -H "X-Auth-Token: $t" "$u/v1/feeds/counters") || exit 13; ' +
            'e=$(curl -fsS --max-time 12 -H "X-Auth-Token: $t" "$u/v1/entries?order=published_at&direction=desc&limit=200") || exit 14; ' +
            'printf "{\\"categories\\":%s,\\"feeds\\":%s,\\"counters\\":%s,\\"entries\\":%s}" "$c" "$f" "$k" "$e"',
            "sh", root.baseUrl, root.apiToken
        ]
        syncProc.running = true
    }

    function refreshFeeds() {
        if (!configured || feedRefreshProc.running)
            return
        refreshingFeeds = true
        feedRefreshProc.command = [
            "curl", "-fsS", "--max-time", "20",
            "-X", "PUT",
            "-H", "X-Auth-Token: " + root.apiToken,
            root.baseUrl + "/v1/feeds/refresh"
        ]
        feedRefreshProc.running = true
    }

    function _enqueueIcons() {
        const q = []
        for (let i = 0; i < feeds.length; i++) {
            const f = feeds[i]
            if (!f || !f.id)
                continue
            const fid = Number(f.id)
            const hasIcon = f.icon && f.icon.icon_id && Number(f.icon.icon_id) > 0
            if (hasIcon && feedIcons[String(fid)] === undefined)
                q.push(fid)
        }
        _iconQueue = q
        _pumpIconQueue()
    }

    function _pumpIconQueue() {
        if (iconProc.running || !configured || _iconQueue.length === 0)
            return
        const next = _iconQueue.shift()
        _currentIconFeedId = next
        iconProc.command = [
            "curl", "-fsS", "--max-time", "6",
            "-H", "X-Auth-Token: " + root.apiToken,
            root.baseUrl + "/v1/feeds/" + next + "/icon"
        ]
        iconProc.running = true
    }

    function _adjustFeedUnread(feedId, delta) {
        const key = String(feedId)
        const unreads = Object.assign({}, counters.unreads || {})
        const cur = Number(unreads[key] || 0)
        unreads[key] = Math.max(0, cur + delta)
        counters = { reads: counters.reads || {}, unreads: unreads }
        _recomputeGroups()
    }

    function setEntryRead(entryId, read) {
        const target = Number(entryId)
        const newStatus = read ? "read" : "unread"
        let feedId = 0
        let changed = false
        const next = entries.slice()
        for (let i = 0; i < next.length; i++) {
            if (next[i].id === target) {
                if (next[i].status !== newStatus) {
                    feedId = next[i].feedId
                    next[i] = Object.assign({}, next[i], { status: newStatus })
                    changed = true
                }
                break
            }
        }
        if (changed) {
            entries = next
            if (feedId > 0)
                _adjustFeedUnread(feedId, read ? -1 : 1)
            _bump()
        }
        if (!configured)
            return
        const payload = JSON.stringify({ entry_ids: [target], status: newStatus })
        Quickshell.execDetached([
            "curl", "-fsS", "--max-time", "10",
            "-X", "PUT",
            "-H", "X-Auth-Token: " + root.apiToken,
            "-H", "Content-Type: application/json",
            "-d", payload,
            root.baseUrl + "/v1/entries"
        ])
    }

    function toggleEntryRead(entryId) {
        const e = entryById(entryId)
        if (!e)
            return
        setEntryRead(entryId, e.status !== "read")
    }

    function toggleStarred(entryId) {
        const target = Number(entryId)
        const next = entries.slice()
        let nowStarred = false
        for (let i = 0; i < next.length; i++) {
            if (next[i].id === target) {
                nowStarred = !next[i].starred
                next[i] = Object.assign({}, next[i], { starred: nowStarred })
                break
            }
        }
        entries = next
        _bump()
        showToast(nowStarred ? "Saved to Read Later" : "Removed from Read Later")
        if (!configured)
            return
        Quickshell.execDetached([
            "curl", "-fsS", "--max-time", "10",
            "-X", "PUT",
            "-H", "X-Auth-Token: " + root.apiToken,
            root.baseUrl + "/v1/entries/" + target + "/bookmark"
        ])
    }

    function markFeedRead(feedId) {
        const fid = Number(feedId)
        if (fid <= 0)
            return
        const next = entries.slice()
        for (let i = 0; i < next.length; i++) {
            if (next[i].feedId === fid && next[i].status !== "read")
                next[i] = Object.assign({}, next[i], { status: "read" })
        }
        entries = next
        const unreads = Object.assign({}, counters.unreads || {})
        unreads[String(fid)] = 0
        counters = { reads: counters.reads || {}, unreads: unreads }
        _recomputeGroups()
        _bump()
        showToast("Marked feed as read")
        if (!configured)
            return
        Quickshell.execDetached([
            "curl", "-fsS", "--max-time", "10",
            "-X", "PUT",
            "-H", "X-Auth-Token: " + root.apiToken,
            root.baseUrl + "/v1/feeds/" + fid + "/mark-all-as-read"
        ])
    }

    function setAnnotation(entryId, text) {
        const key = String(entryId)
        const clean = String(text || "").trim()
        const next = Object.assign({}, annotations)
        if (clean === "")
            delete next[key]
        else
            next[key] = clean
        annotations = next
        _bump()
        const serialized = JSON.stringify(next, null, 2) + "\n"
        Quickshell.execDetached(["mkdir", "-p", root.stateDir])
        annotationsFile.setText(serialized)
        showToast(clean === "" ? "Annotation cleared" : "Annotation saved")
    }

    function addFeed(input, categoryTitle) {
        addFeeds(input, categoryTitle)
    }

    function addFeeds(rawText, categoryTitle) {
        if (addingFeed)
            return
        const targets = RssCore.parseFeedTargets(rawText)
        if (targets.length === 0) {
            feedAdded(false, "Enter at least one feed URL or YouTube @handle")
            return
        }
        if (!configured) {
            feedAdded(false, "Miniflux is not configured")
            return
        }
        _addQueue = targets.slice()
        _addCategory = String(categoryTitle || "")
        _addOk = 0
        _addFail = 0
        _addTotal = targets.length
        _addLastErr = ""
        addProgressDone = 0
        addProgressTotal = targets.length
        addingFeed = true
        _pumpAddQueue()
    }

    function _resolveCategoryId(categoryTitle) {
        let catId = 0
        const wanted = String(categoryTitle || "").trim().toLowerCase()
        if (wanted !== "") {
            for (let i = 0; i < categories.length; i++) {
                if (String(categories[i].title || "").toLowerCase() === wanted) {
                    catId = Number(categories[i].id)
                    break
                }
            }
        }
        if (catId === 0 && categories.length > 0)
            catId = Number(categories[0].id)
        return catId
    }

    function _pumpAddQueue() {
        if (_addQueue.length === 0) {
            const ok = _addOk
            const fail = _addFail
            const total = _addTotal
            const lastErr = _addLastErr
            addingFeed = false
            addProgressDone = 0
            addProgressTotal = 0
            if (total === 1 && fail === 1) {
                feedAdded(false, lastErr || "Failed to add feed")
                return
            }
            if (fail === 0) {
                const msg = ok === 1 ? "Feed added" : ("Added " + ok + " feeds")
                showToast(msg)
                feedAdded(true, msg)
                refresh()
            } else if (ok > 0) {
                const msg = "Added " + ok + ", " + fail + " failed"
                showToast(msg)
                feedAdded(true, msg)
                refresh()
            } else {
                const msg = "Failed to add " + fail + " feeds"
                feedAdded(false, lastErr !== "" ? (msg + " (" + lastErr + ")") : msg)
            }
            return
        }

        const nextTarget = _addQueue.shift()
        addFeedProc._out = ""
        addFeedProc._err = ""

        if (RssCore.isYouTubeInput(nextTarget)) {
            addFeedProc.command = [
                "sh", "-c",
                'if command -v miniflux-yt >/dev/null 2>&1; then ' +
                    'miniflux-yt add "$1"; ' +
                'else ' +
                    'echo "miniflux-yt not found on PATH" >&2; exit 127; ' +
                'fi',
                "sh", nextTarget
            ]
            addFeedProc.running = true
            return
        }

        const catId = _resolveCategoryId(_addCategory)
        const body = catId > 0
            ? JSON.stringify({ feed_url: nextTarget, category_id: catId })
            : JSON.stringify({ feed_url: nextTarget })

        addFeedProc.command = [
            "curl", "-sS", "--max-time", "15",
            "-w", "\n%{http_code}",
            "-X", "POST",
            "-H", "X-Auth-Token: " + root.apiToken,
            "-H", "Content-Type: application/json",
            "-d", body,
            root.baseUrl + "/v1/feeds"
        ]
        addFeedProc.running = true
    }

    function openExternal(url) {
        const u = String(url || "").trim()
        if (u === "")
            return
        Quickshell.execDetached(["xdg-open", u])
    }

    function playInMpv(url) {
        const u = String(url || "").trim()
        if (u === "")
            return
        Quickshell.execDetached(["mpv", u])
        showToast("Opening in MPV")
    }

    function copyUrl(url) {
        const u = String(url || "").trim()
        if (u === "")
            return
        Quickshell.execDetached(["sh", "-c", 'printf "%s" "$1" | wl-copy', "sh", u])
        showToast("Copied URL")
    }

    Timer {
        id: toastTimer
        interval: 3200
        onTriggered: root.toastMessage = ""
    }

    FileView {
        id: configFile
        path: root.configPath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root._parseConfig(text())
        onLoadFailed: root._parseConfig("")
    }

    FileView {
        id: annotationsFile
        path: root.annotationsPath
        atomicWrites: true
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root._parseAnnotations(text())
        onLoadFailed: root._parseAnnotations("")
    }

    Process {
        id: syncProc
        property string _stdout: ""
        stdout: StdioCollector {
            onStreamFinished: syncProc._stdout = text
        }
        onExited: (code, status) => {
            root.loading = false
            if (code !== 0) {
                root.online = false
                root.error = "Miniflux unreachable at " + root.baseUrl
                root._bump()
                return
            }
            try {
                const payload = JSON.parse(syncProc._stdout)
                const cats = Array.isArray(payload.categories) ? payload.categories : []
                const fds = Array.isArray(payload.feeds) ? payload.feeds : []
                const cnts = payload.counters || { reads: {}, unreads: {} }
                const rawEntries = payload.entries && Array.isArray(payload.entries.entries)
                    ? payload.entries.entries
                    : (Array.isArray(payload.entries) ? payload.entries : [])

                root.categories = cats
                root.feeds = fds
                root.counters = cnts
                root.entries = RssCore.normalizeEntries(rawEntries, fds, cats)
                root._recomputeGroups()
                root.online = true
                root.error = ""
                root.lastSyncMs = Date.now()
                root._bump()
                root._enqueueIcons()
            } catch (e) {
                root.online = false
                root.error = "Failed to parse Miniflux response"
                root._bump()
            }
        }
    }

    Process {
        id: feedRefreshProc
        onExited: (code, status) => {
            root.refreshingFeeds = false
            if (code === 0)
                root.showToast("Feeds refreshed")
            root.refresh()
        }
    }

    Process {
        id: iconProc
        property string _out: ""
        stdout: StdioCollector {
            onStreamFinished: iconProc._out = text
        }
        onExited: (code, status) => {
            const fid = root._currentIconFeedId
            if (code === 0 && iconProc._out.trim() !== "") {
                try {
                    const obj = JSON.parse(iconProc._out)
                    if (obj && obj.data) {
                        const raw = String(obj.data)
                        const uri = raw.indexOf("data:") === 0
                            ? raw
                            : (raw.indexOf(";base64,") >= 0
                                ? "data:" + raw
                                : "data:" + (obj.mime_type || "image/png") + ";base64," + raw)
                        const nextIcons = Object.assign({}, root.feedIcons)
                        nextIcons[String(fid)] = uri
                        root.feedIcons = nextIcons
                        root._bump()
                    }
                } catch (e) {
                    // Ignore malformed icon payloads gracefully.
                }
            }
            iconProc._out = ""
            root._pumpIconQueue()
        }
    }

    Process {
        id: addFeedProc
        property string _out: ""
        property string _err: ""
        stdout: StdioCollector {
            onStreamFinished: addFeedProc._out = text
        }
        stderr: StdioCollector {
            onStreamFinished: addFeedProc._err = text
        }
        onExited: (code, status) => {
            const outText = addFeedProc._out.trim()
            const errText = addFeedProc._err.trim()
            let failed = false
            let errMsg = ""
            if (code !== 0) {
                failed = true
                errMsg = errText !== "" ? errText : (outText !== "" ? outText : "Failed to add feed")
            } else {
                // For curl POST /v1/feeds, last line is HTTP status code.
                const lines = outText.split("\n")
                const lastLine = lines.length > 0 ? lines[lines.length - 1].trim() : ""
                if (/^\d{3}$/.test(lastLine)) {
                    const httpCode = parseInt(lastLine, 10)
                    if (httpCode >= 400) {
                        failed = true
                        errMsg = "HTTP " + httpCode
                        try {
                            const body = JSON.parse(lines.slice(0, -1).join("\n"))
                            if (body && body.error_message)
                                errMsg = String(body.error_message)
                        } catch (e) {}
                    }
                }
            }
            if (failed) {
                root._addFail += 1
                root._addLastErr = errMsg
            } else {
                root._addOk += 1
            }
            root.addProgressDone += 1
            root._pumpAddQueue()
        }
    }
}
