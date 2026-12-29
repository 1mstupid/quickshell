pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../../services"
import "Query.js" as Query

// Shared App Launcher state: visibility, persistent frecency & command history
// (~/.local/state/lumin/launcher-state.json), and live-watched custom web bangs
// & command aliases (~/.local/xdg/config/launcher-bangs.json).
Singleton {
    id: root

    property bool launcherVisible: false
    property var recentIds: []
    // Persistent frecency map: { [key]: { count, last, queries: { [q]: n } } }
    property var frecency: ({})
    // Recent `>` shell commands, newest first (max 16).
    property var cmdHistory: []
    // Recently opened direct URLs (`{ url, title, domain, last }`), newest first (max 64).
    property var recentUrls: []
    // Browser bookmarks parsed live from Helium/Chromium Bookmarks JSON.
    property var bookmarks: []
    // Per-session query -> desktop entry id map (legacy compatibility).
    property var queryPicks: ({})
    // Pre-filled query applied the next time the launcher opens (e.g. "?" from Ophelia).
    property string initialQuery: ""

    // User-defined custom web bangs and shell command aliases.
    property var userBangs: []
    property var userAliases: []

    // Emitted when a caller wants to switch an already-open launcher to a prefix.
    signal queryRequested(string text)

    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/lumin"
    readonly property string statePath: stateDir + "/launcher-state.json"
    readonly property string legacyRecentsPath: stateDir + "/app-launcher-recents"
    readonly property string configDir: Quickshell.env("HOME") + "/.local/xdg/config"
    readonly property string bangsPath: configDir + "/launcher-bangs.json"
    readonly property string heliumBookmarksPath: Quickshell.env("HOME") + "/.config/net.imput.helium/Default/Bookmarks"

    property bool _stateLoaded: false

    function _defaultBangsTemplate() {
        const term = String(UserSettings.terminal || "ghostty").trim() || "ghostty"
        const base = term.split(/\s+/)[0].split("/").pop().toLowerCase()
        const editCmd = base === "ghostty"
            ? (term + (/\s\+/.test(term) ? "" : " +new-window") + ' --working-directory="$HOME/Projects/quickshell" -e /usr/bin/env "PATH=$PATH" "$(command -v nvim || echo nvim)"')
            : ('cd "$HOME/Projects/quickshell" && ' + UserSettings.terminalCommand("", ["nvim"]).join(" "))
        return JSON.stringify({
            bangs: [
                { key: "ytm", name: "YouTube Music", glyph: "󰎆", url: "https://music.youtube.com/search?q=%s" },
                { key: "aur", name: "Arch AUR", glyph: "󰣇", url: "https://aur.archlinux.org/packages?K=%s" }
            ],
            aliases: [
                { name: "Edit Quickshell", desc: "Open quickshell repo in nvim", glyph: "󰏫", keywords: "qs config edit", cmd: editCmd }
            ]
        }, null, 2) + "\n"
    }

    function _saveState() {
        // Prune frecency to top 200 most recently used keys so the state file stays tiny.
        const keys = Object.keys(frecency || {})
        let pruned = frecency || ({})
        if (keys.length > 200) {
            keys.sort((a, b) => ((pruned[b]?.last || 0) - (pruned[a]?.last || 0)))
            const next = {}
            for (let i = 0; i < 200; i++)
                next[keys[i]] = pruned[keys[i]]
            pruned = next
            frecency = next
        }
        stateFile.setText(JSON.stringify({
            version: 1,
            recentIds: recentIds,
            frecency: pruned,
            cmdHistory: cmdHistory,
            recentUrls: recentUrls
        }, null, 2) + "\n")
    }

    FileView {
        id: stateFile
        path: root.statePath
        atomicWrites: true
        onLoaded: {
            root._stateLoaded = true
            try {
                const doc = JSON.parse(text())
                root.recentIds = Array.isArray(doc.recentIds) ? doc.recentIds : []
                root.frecency = (doc.frecency && typeof doc.frecency === "object" && !Array.isArray(doc.frecency))
                    ? doc.frecency : ({})
                root.cmdHistory = Array.isArray(doc.cmdHistory) ? doc.cmdHistory : []
                root.recentUrls = Array.isArray(doc.recentUrls) ? doc.recentUrls : []
            } catch (e) {
                root.recentIds = []
                root.frecency = ({})
                root.cmdHistory = []
                root.recentUrls = []
            }
        }
        onLoadFailed: {
            // Migrate legacy app-launcher-recents once if available.
            legacyRecentsFile.reload()
        }
    }

    FileView {
        id: legacyRecentsFile
        path: root.legacyRecentsPath
        onLoaded: {
            if (root._stateLoaded)
                return
            root._stateLoaded = true
            try {
                const v = JSON.parse(text())
                if (Array.isArray(v)) {
                    root.recentIds = v
                    root._saveState()
                }
            } catch (e) {}
        }
        onLoadFailed: root._stateLoaded = true
    }

    FileView {
        id: bangsFile
        path: root.bangsPath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const doc = JSON.parse(text())
                root.userBangs = Array.isArray(doc.bangs) ? doc.bangs : []
                root.userAliases = Array.isArray(doc.aliases) ? doc.aliases : []
            } catch (e) {
                root.userBangs = []
                root.userAliases = []
            }
        }
        onLoadFailed: {
            root.userBangs = []
            root.userAliases = []
        }
    }

    FileView {
        id: bookmarksFile
        path: root.heliumBookmarksPath
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.bookmarks = Query.parseChromiumBookmarks(text())
        onLoadFailed: root.bookmarks = []
    }

    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", stateDir, configDir])
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active)
                root.launcherVisible = false
        }
    }

    function toggle() {
        if (FocusMode.active) {
            launcherVisible = false
            return
        }
        launcherVisible = !launcherVisible
    }
    function show()   { if (!FocusMode.active) launcherVisible = true }
    function hide()   { launcherVisible = false }

    // Opens the launcher pre-filled with `q` (or updates the box if already open).
    function openWith(q) {
        if (FocusMode.active)
            return
        if (launcherVisible) {
            queryRequested(q)
        } else {
            initialQuery = q
            launcherVisible = true
        }
    }

    // Records any selected launcher item into persistent frecency (respecting launcherFrecency).
    function recordPick(key, query) {
        if (!key || !UserSettings.launcherFrecency)
            return
        const nowSec = Math.floor(Date.now() / 1000)
        const next = Object.assign({}, frecency)
        const prev = next[key] || { count: 0, last: 0, queries: {} }
        const qMap = Object.assign({}, prev.queries || {})
        const q = String(query ?? "").trim().toLowerCase()
        if (q !== "" && q.length <= 40) {
            qMap[q] = (qMap[q] || 0) + 1
            // Cap per-entry query map to 12 entries so it never grows unbounded.
            const qKeys = Object.keys(qMap)
            if (qKeys.length > 12) {
                qKeys.sort((a, b) => qMap[b] - qMap[a])
                for (let i = 12; i < qKeys.length; i++)
                    delete qMap[qKeys[i]]
            }
        }
        next[key] = { count: (prev.count || 0) + 1, last: nowSec, queries: qMap }
        frecency = next
        _saveState()
    }

    function recordLaunch(id, query) {
        var list = recentIds.slice()
        var idx  = list.indexOf(id)
        if (idx !== -1) list.splice(idx, 1)
        list.unshift(id)
        if (list.length > 16) list = list.slice(0, 16)
        recentIds = list

        const q = (query ?? "").trim().toLowerCase()
        if (q !== "") {
            const nextPicks = Object.assign({}, queryPicks)
            nextPicks[q] = id
            queryPicks = nextPicks
        }
        recordPick("app:" + id, query)
        if (!UserSettings.launcherFrecency)
            _saveState()
    }

    function recordCommand(cmd) {
        const clean = String(cmd ?? "").trim()
        if (clean === "")
            return
        let list = cmdHistory.filter(c => c !== clean)
        list.unshift(clean)
        if (list.length > 16) list = list.slice(0, 16)
        cmdHistory = list
        _saveState()
    }

    function recordUrl(url, title) {
        const clean = String(url ?? "").trim()
        if (clean === "" || !/^https?:\/\//i.test(clean))
            return
        const domain = Query.domainOf(clean)
        const nowSec = Math.floor(Date.now() / 1000)
        const list = (recentUrls || []).filter(u => u && u.url !== clean)
        list.unshift({
            url: clean,
            title: String(title || domain),
            domain: domain,
            last: nowSec
        })
        if (list.length > 64) list.length = 64
        recentUrls = list
        _saveState()
    }

    function clearRecents() {
        recentIds = []
        frecency = ({})
        cmdHistory = []
        recentUrls = []
        queryPicks = ({})
        _saveState()
    }

    // Seeds a valid starter bangs/aliases JSON file if absent and opens it in nvim.
    function openBangsConfig() {
        UserSettings.openInEditor(bangsPath, _defaultBangsTemplate())
    }
}
