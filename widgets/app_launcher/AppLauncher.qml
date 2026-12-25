import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import "../../services"
import "../common"
import "Query.js" as Query
import "FileSearch.js" as FileSearch
import "../../services/LumaParse.js" as LumaParse
import "../focus_notch/TrayGlyphs.js" as TrayGlyphs
import "EmojiData.js" as EmojiData

// App launcher: standalone Overlay window positioned dynamically by
// `UserSettings.launcherPos` (default: center). Supports apps, open windows,
// calculator (`qalc`), files, emojis (`:`), shell commands (`>`), and Luma (`?`).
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "applauncher" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-launcher"

    IpcHandler {
        target: "applauncher"
        function toggle(): void { AppLauncherState.toggle() }
    }

    // ── Geometry ───────────────────────────────────────────────────────────
    readonly property int maxVisible: 7
    readonly property int itemH: 44
    readonly property int panelW: 400
    // the panel around the rows, and the panel with only the search box
    readonly property int chromeH: 90
    readonly property int emptyH: 58
    readonly property int maxPanelH: chromeH + maxVisible * itemH
    // the line with the folder's path above the rows of the browse view
    readonly property int pathH: 22

    property real t: 0

    property real panelH: active
        ? chromeH + (browsing ? pathH : 0) + Math.max(1, Math.min(results.length, maxVisible)) * itemH : emptyH
    // not while hidden, so a launcher reopened starts at the box's height
    Behavior on panelH {
        enabled: root.visible
        NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
    }

    // ── State ──────────────────────────────────────────────────────────────
    property string searchQuery: ""
    readonly property string query: searchQuery.trim()
    readonly property bool hasQuery: query !== ""
    // the browse view lists one folder, and the box narrows it
    readonly property bool browsing: Files.dir !== ""
    // what the search had in the box, to give back when the view is left
    property string browseText: ""
    // something to show rows for
    readonly property bool active: hasQuery || browsing
    readonly property bool isMath: Query.looksLikeMath(query)
    // a leading ":" asks for an emoji, and for nothing else
    readonly property bool isEmoji: query.startsWith(":")
    readonly property var emojis: Query.parseEmoji(EmojiData.lines)
    // a leading ">" is a command to run, and nothing else
    readonly property bool isRun: query.startsWith(">")
    // a leading "?" hands off cleanly to Luma (dedicated side panel + notch activity)
    readonly property bool isLuma: query.startsWith("?")

    // The calculator's answer, then windows, then apps, then files. Nothing until something is typed.
    readonly property var results: browsing ? browseResults(query) : !hasQuery ? [] : isLuma ? lumaResults(query) : isRun ? runResults(query) : isEmoji ? emojiResults(query)
        : calcResults(query).concat(windowResults(query.toLowerCase()), appResults(query.toLowerCase()), fileResults(query))

    // The selection is the row picked, not its place: rows that arrive late (the answer, the
    // files) never move it. With nothing picked it is the top row, and new text picks nothing.
    property string selectedKey: ""
    readonly property int selectedIndex: Math.max(0, results.findIndex(r => r.key === selectedKey))
    readonly property var current: results[selectedIndex] ?? null
    onQueryChanged: selectedKey = ""
    onResultsChanged: Qt.callLater(reveal)

    // where the pointer was last seen: rows that appear under a still pointer do not take the
    // selection, only a pointer that moves does
    property var pointer: null

    // Track window focus recency for ranking
    property var recentWindowAddresses: []

    Connections {
        target: Hyprland
        function onActiveToplevelChanged() {
            if (Hyprland.activeToplevel) {
                const addr = Hyprland.activeToplevel.address;
                let list = recentWindowAddresses.slice();
                const idx = list.indexOf(addr);
                if (idx >= 0) list.splice(idx, 1);
                list.unshift(addr);
                recentWindowAddresses = list;
            }
        }
    }

    // the answer row holds its place with "…" while qalc works, so the rows below do not jump
    function calcResults(q) {
        if (!isMath) return []
        const ready = Calc.resultFor === q
        if (ready ? Calc.result === "" : !Calc.busy) return []
        return [{ kind: "calc", key: "calc", title: ready ? Calc.result : "…", subtitle: q,
                  icon: "", glyph: "󰃬", value: ready ? Calc.result : "" }]
    }

    function runResults(q) {
        const command = q.slice(1).trim()
        if (command === "") return []
        return [{ kind: "run", key: "run", title: command, subtitle: "Run with sh",
                  icon: "", glyph: "󰆍", value: command }]
    }

    // Single lightweight handoff row so the launcher stays crisp at 400 px.
    function lumaResults(q) {
        const prompt = LumaParse.stripPrefix(q)
        if (prompt === "") {
            const sub = Luma.busy ? "Thinking…"
                : (Luma.result?.summary || "Open Luma panel")
            return [{ kind: "luma", key: "luma:open", title: "Open Luma panel", subtitle: sub,
                      icon: "", glyph: "󱜙", value: "" }]
        }
        const tags = []
        if (UserSettings.lumaScreenVision && LumaParse.needsScreen(prompt)) tags.push("+ screen")
        if (LumaParse.needsClipboard(prompt)) tags.push("+ @clip")
        if (UserSettings.lumaFileTree && LumaParse.needsFiles(prompt)) tags.push("+ file tree")
        if (LumaParse.needsWindows(prompt)) tags.push("+ windows")
        const sub = tags.length > 0 ? ("Ask Luma  ·  " + tags.join(" ")) : "Ask Luma (⇧↵ background)"
        return [{ kind: "luma", key: "luma:ask", title: prompt, subtitle: sub,
                  icon: "", glyph: "󱜙", value: prompt }]
    }

    // far more match a letter or two than anyone would step through
    function emojiResults(q) {
        return Query.rankEmoji(emojis, Query.emojiTerm(q), 50).map(function (e) {
            return { kind: "emoji", key: "emoji:" + e.emoji, title: ":" + e.names[0] + ":",
                     subtitle: e.names[e.names.length - 1].replace(/_/g, " "), icon: "", glyph: e.emoji, value: e.emoji }
        })
    }

    // A window Hyprland reports with no workspace is not one to switch to (the row only said
    // "Workspace unknown"), so it is left out of both lists below, and does not hide its app
    function placed(toplevels) { return toplevels.filter(t => t.workspace) }

    function appResults(q) {
        const toplevels = placed(Hyprland.toplevels ? (Hyprland.toplevels.values || []) : [])
        const runningAppIds = new Set()
        for (const t of toplevels) {
            const appId = (t.wayland?.appId || t.lastIpcObject?.class || "").toLowerCase()
            if (appId) runningAppIds.add(appId)
        }

        // an entry is hidden if it's blocked OR if an open window already exists for it
        const vals = DesktopEntries.applications.values.filter(function (e) {
            if (AppUsage.blockedNow(e.startupClass) || AppUsage.blockedNow(e.id))
                return false
            const eId = (e.id || "").toLowerCase()
            const eClass = (e.startupClass || "").toLowerCase()
            if (runningAppIds.has(eId) || (eClass && runningAppIds.has(eClass)))
                return false
            return true
        })
        return Query.rankApps(vals, q, AppLauncherState.recentIds, AppLauncherState.queryPicks).map(function (e) {
            return { kind: "app", key: "app:" + e.id, title: e.name, subtitle: subtitleOf(e), icon: e.icon, glyph: "", entry: e }
        })
    }

    function windowResults(q) {
        if (typeof Hyprland === "undefined" || !Hyprland.toplevels) return []
        const toplevels = placed(Hyprland.toplevels.values || [])
        const desktopEntries = DesktopEntries.applications.values || []
        const focusedAddress = Hyprland.activeToplevel ? Hyprland.activeToplevel.address : ""

        const ranked = Query.rankWindows(toplevels, q, recentWindowAddresses, focusedAddress)

        return ranked.map(t => {
            const title = t.title || "Untitled Window"
            const appId = t.wayland?.appId || t.lastIpcObject?.class || ""
            const matchedApp = desktopEntries.find(e => e.id.toLowerCase() === appId.toLowerCase() || e.startupClass?.toLowerCase() === appId.toLowerCase())

            return {
                kind: "window",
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

    // one letter finds too much to be worth listing. While fd is still looking, its last
    // answer is narrowed to what still matches, so rows do not blink out between keys.
    function fileResults(q) {
        if (q.length < 2) return []
        const f = q.toLowerCase()
        return Files.entries.filter(e => e.name.toLowerCase().indexOf(f) !== -1).map(fileRow)
    }

    // the folder being browsed, narrowed by what is typed
    function browseResults(q) {
        const f = q.toLowerCase()
        return Files.listing.filter(e => e.name.toLowerCase().indexOf(f) !== -1).map(fileRow)
    }

    function fileRow(e) {
        // pictures, videos, audio covers, PDFs, office/ebook docs, and fonts show thumbnails
        const clip = !e.dir && TrayGlyphs.isThumbable(e.path)
        const media = clip || (!e.dir && /\.(png|jpe?g|webp|gif|bmp|svg)$/i.test(e.path))
        return { kind: "file", key: "file:" + e.path, title: e.name, subtitle: FileSearch.describe(e, Files.meta[e.path], Date.now(), UserSettings.clock24), icon: "", glyph: e.glyph, value: e.path, media: media, clip: clip, dir: e.dir }
    }

    readonly property string emptyText: isRun ? "Type a command"
        : browsing ? (Files.listBusy ? "" : hasQuery ? "Nothing found" : "Empty folder")
        : Files.busy || Calc.busy ? "" : "Nothing found"

    readonly property string hintText: {
        if (!current) return browsing ? "⌫ up    esc back" : "esc close"
        if (current.kind === "luma") return current.value === "" ? "↵ open Luma    esc close" : "↵ ask & open    ⇧↵ background    esc close"
        if (current.kind === "calc") return "↵ copy    esc close"
        if (current.kind === "run") return "↵ run    esc close"
        if (current.kind === "emoji") return "↑↓ move    ↵ copy    esc close"
        if (current.kind === "app") return "↑↓ move    ↵ launch    esc close"
        if (current.kind === "window") {
            const canShift = !!current.matchedApp
            return "↵ focus window" + (canShift ? "    ⇧↵ open new instance" : "") + "    esc close"
        }
        if (browsing)
            return (current.dir ? "↵ open folder" : "↵ open") + "    ⌫ up    ^c copy    ^t tray    esc back"
        const kept = TrayService.inDrops(current.value)
        return "↵ open    ^↵ browse    ^c copy    " + (kept ? "✓ in tray" : "^t add to tray") + "    esc close"
    }

    function subtitleOf(entry) {
        if (entry.genericName && entry.genericName !== "") return entry.genericName;
        if (entry.categories && entry.categories.length > 0) return entry.categories[0];
        return "";
    }

    function openLauncher() {
        if (!PillState.claim("applauncher")) return;
        Sounds.play("open");
        focusDelay.stop();
        pendingFocus = "";
        const init = AppLauncherState.initialQuery;
        AppLauncherState.initialQuery = "";
        searchInput.text = init;
        searchInput.cursorPosition = init.length;
        selectedKey = "";
        pointer = null;
        Files.leave();
        browseText = "";
        Thumbs.forget();
        visible = true;
        morph.stop();
        morph.from = root.t;
        morph.to = 1;
        morph.start();
    }

    function close() {
        if (!visible) return;
        Sounds.play("close");
        morph.stop();
        morph.from = root.t;
        morph.to = 0;
        morph.start();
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
                root.visible = false;
                if (PillState.owner === "applauncher") PillState.owner = "";
            }
        }
    }

    Connections {
        target: AppLauncherState
        function onLauncherVisibleChanged() {
            if (AppLauncherState.launcherVisible) root.openLauncher();
            else root.close();
        }
        function onQueryRequested(text) {
            Files.leave();
            browseText = "";
            searchInput.text = text;
            searchInput.cursorPosition = text.length;
            searchInput.forceActiveFocus();
        }
    }

    Connections {
        target: Luma
        function onRunCommandRequested(cmd) {
            AppLauncherState.openWith("> " + cmd);
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "applauncher" && root.visible)
                AppLauncherState.launcherVisible = false;
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                AppLauncherState.launcherVisible = false;
        }
    }

    onVisibleChanged: {
        if (visible) searchInput.forceActiveFocus();
        // not when another panel took the pill: it holds the keyboard now
        else if (pendingFocus !== "" && PillState.owner === "applauncher") focusDelay.start();
    }

    // The address of the window picked, focused once the launcher is gone: Hyprland gives no
    // window the keyboard while the bar holds it.
    property string pendingFocus: ""

    Timer {
        id: focusDelay
        // a few frames, for the bar's release of the keyboard to reach Hyprland first
        interval: 50
        onTriggered: {
            Hyprland.dispatch('hl.dsp.focus({ window = "address:0x' + root.pendingFocus + '" })');
            root.pendingFocus = "";
        }
    }

    function activate(r, shiftPressed) {
        if (!r) return;

        // a folder of the browse view is gone into, not opened in the file manager
        if (browsing && r.kind === "file" && r.dir) {
            browse(r.value, "");
            return;
        }

        if (r.kind === "app") {
            Sounds.play("launch");
            AppLauncherState.recordLaunch(r.entry.id, root.query);
            r.entry.execute();
        } else if (r.kind === "window") {
            Sounds.play("launch");
            if (shiftPressed && r.matchedApp) {
                AppLauncherState.recordLaunch(r.matchedApp.id, root.query);
                r.matchedApp.execute();
            } else if (r.window) {
                pendingFocus = r.window.address;
            }
        } else if (r.kind === "calc" || r.kind === "emoji") {
            if (r.value === "") return;
            Quickshell.execDetached(["wl-copy", "--", r.value]);
            PillState.flash("Copied");
        } else if (r.kind === "luma") {
            Sounds.play("launch");
            AppLauncherState.hide();
            if (r.value !== "") {
                Luma.ask(r.value);
                if (!shiftPressed)
                    Luma.openPanel();
            } else {
                Luma.openPanel();
            }
            return;
        } else if (r.kind === "run") {
            Sounds.play("launch");
            // detached, so it outlives the shell; its output goes nowhere to be seen
            Quickshell.execDetached({ command: ["sh", "-c", r.value], workingDirectory: Files.home });
        } else {
            Sounds.play("launch");
            Quickshell.execDetached(["xdg-open", r.value]);
        }
        AppLauncherState.hide();
    }

    // the file itself, as a drag gives it, so a file manager pastes a copy. No line end: the
    // same text lands in a terminal, where it would press Enter.
    function copyFile(r) {
        Quickshell.execDetached(["wl-copy", "--type", "text/uri-list", "--", ShareService.fileUrl(r.value)]);
        PillState.flash("Copied");
        AppLauncherState.hide();
    }

    // Lists a folder in the launcher: the box is for narrowing it, and holds what was in it
    // before until the view is left. `pick` is the key of the row to select, or "".
    function browse(path, pick) {
        if (!browsing) browseText = searchInput.text;
        // first, as new text clears the selection
        searchInput.text = "";
        Files.browse(path);
        selectedKey = pick;
        Sounds.play("slide");
    }

    // a file's folder with the file picked, or a folder's own entries
    function browseFrom(r) {
        if (!r || r.kind !== "file") return;
        if (r.dir) browse(r.value, "");
        else if (!browsing || FileSearch.parentOf(r.value) !== Files.dir) browse(FileSearch.parentOf(r.value), r.key);
    }

    function browseUp() {
        if (Files.dir === "/") return;
        browse(FileSearch.parentOf(Files.dir), "file:" + Files.dir);
    }

    function leaveBrowse() {
        Files.leave();
        searchInput.text = browseText;
        browseText = "";
        Sounds.play("close");
    }

    // keeps a found file or folder in the Tray panel's Drops shelf
    function addToTray(r) {
        if (!r || r.kind !== "file" || TrayService.inDrops(r.value)) return;
        TrayService.addToDrops([r.value]);
    }

    function reveal() {
        listView.positionViewAtIndex(selectedIndex, ListView.Contain);
    }

    function navigate(delta) {
        const next = Math.max(0, Math.min(results.length - 1, selectedIndex + delta));
        if (results.length === 0 || next === selectedIndex) return;

        selectedKey = results[next].key;
        Sounds.play("slide");
        reveal();
    }

    readonly property color accentFill: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.18)

    Binding {
        target: Calc
        property: "expression"
        value: root.isMath && !root.browsing && !root.isLuma ? root.query : ""
    }

    Binding {
        target: Files
        property: "query"
        value: root.query.length >= 2 && !root.isEmoji && !root.isRun && !root.isLuma && !root.browsing ? root.query : ""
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

            Item {
                width: parent.width
                height: 34

                Item {
                    id: searchGlyph
                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.iconLg
                    height: Theme.iconLg

                    Text {
                        anchors.centerIn: parent
                        visible: !root.isLuma || root.browsing
                        text: "󰍉"
                        color: Theme.fgFaint
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconLg
                    }

                    LumaSpark {
                        anchors.centerIn: parent
                        visible: root.isLuma && !root.browsing
                        size: 14
                        thinking: Luma.busy
                        ready: !Luma.busy && Luma.result !== null && Luma.error === ""
                        errored: !Luma.busy && Luma.error !== ""
                    }
                }

                TextInput {
                    id: searchInput
                    anchors.left: searchGlyph.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    color: Theme.fg
                    selectionColor: root.accentFill
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                    clip: true

                    onTextChanged: root.searchQuery = text

                    Keys.onPressed: function (event) {
                        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
                        const shift = (event.modifiers & Qt.ShiftModifier) !== 0;

                        if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab
                                || (ctrl && (event.key === Qt.Key_P || event.key === Qt.Key_K))) {
                            root.navigate(-1);
                        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab
                                || (ctrl && (event.key === Qt.Key_N || event.key === Qt.Key_J))) {
                            root.navigate(1);
                        } else if (event.key === Qt.Key_PageDown || (ctrl && event.key === Qt.Key_D)) {
                            root.navigate(root.maxVisible);
                        } else if (event.key === Qt.Key_PageUp) {
                            root.navigate(-root.maxVisible);
                        } else if (ctrl && event.key === Qt.Key_U) {
                            if (searchInput.text !== "") {
                                const rest = searchInput.text.slice(searchInput.cursorPosition);
                                searchInput.text = rest;
                                searchInput.cursorPosition = 0;
                            } else {
                                root.navigate(-root.maxVisible);
                            }
                        } else if (ctrl && event.key === Qt.Key_C && searchInput.selectedText === ""
                                && root.current?.kind === "file") {
                            // with text selected, ^c stays the box's own copy
                            root.copyFile(root.current);
                        } else if (event.key === Qt.Key_Home && (ctrl || searchInput.text === "")) {
                            root.navigate(-root.results.length);
                        } else if (event.key === Qt.Key_End && (ctrl || searchInput.text === "")) {
                            root.navigate(root.results.length);
                        } else if (ctrl && event.key === Qt.Key_T) {
                            root.addToTray(root.current);
                        } else if (event.key === Qt.Key_Backspace && root.browsing && searchInput.text === "") {
                            root.browseUp();
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            if (ctrl) root.browseFrom(root.current);
                            else root.activate(root.current, shift);
                        } else if (event.key === Qt.Key_Escape) {
                            if (root.browsing) root.leaveBrowse();
                            else AppLauncherState.hide();
                        } else {
                            return;
                        }
                        event.accepted = true;
                    }
                }
            }

            // where the browse view is
            Text {
                visible: root.browsing
                width: parent.width - 28
                x: 14
                height: root.pathH - parent.spacing
                verticalAlignment: Text.AlignVCenter
                text: FileSearch.tilde(Files.dir, Files.home)
                elide: Text.ElideLeft
                textFormat: Text.PlainText
                color: Theme.fgFaint
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }

            ListView {
                id: listView
                visible: root.active
                width: parent.width
                height: Math.max(1, Math.min(root.results.length, root.maxVisible)) * root.itemH
                model: root.results
                clip: true
                interactive: false

                Text {
                    anchors.centerIn: parent
                    visible: root.results.length === 0
                    text: root.emptyText
                    color: Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                }

                MouseArea {
                    anchors.fill: parent
                    property real wheelSum: 0
                    onWheel: wheel => {
                        wheelSum += wheel.angleDelta.y;
                        while (Math.abs(wheelSum) >= 120) {
                            root.navigate(wheelSum < 0 ? 1 : -1);
                            wheelSum += wheelSum < 0 ? 120 : -120;
                        }
                    }
                }

                delegate: Rectangle {
                    id: appRow
                    required property var modelData
                    required property int index

                    width: listView.width
                    height: root.itemH
                    radius: Theme.r(10)
                    readonly property bool sel: root.selectedIndex === index
                    color: sel ? root.accentFill : "transparent"
                    opacity: dragHandler.active ? 0.4 : 1
                    Behavior on opacity { NumberAnimation { duration: 100 } }

                    Row {
                        anchors {
                            left: parent.left
                            right: returnHint.left
                            verticalCenter: parent.verticalCenter
                            leftMargin: 10
                            rightMargin: 8
                        }
                        spacing: 12

                        Item {
                            width: 26
                            height: 26
                            anchors.verticalCenter: parent.verticalCenter

                            Image {
                                id: appIcon
                                anchors.fill: parent
                                source: appRow.modelData.icon && appRow.modelData.icon !== "" ? "image://icon/" + appRow.modelData.icon : ""
                                smooth: true
                                mipmap: true
                            }

                            // wider than the icons, so a picture can be told apart; the
                            // text stays where it is on every row
                            Loader {
                                id: thumb
                                anchors.centerIn: parent
                                width: 36
                                height: 32
                                active: appRow.modelData.media === true
                                sourceComponent: Thumbnail {
                                    path: appRow.modelData.value
                                    clip: appRow.modelData.clip
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: appIcon.status !== Image.Ready && thumb.item?.ready !== true
                                text: appRow.modelData.glyph !== "" ? appRow.modelData.glyph : appRow.modelData.title.charAt(0).toUpperCase()
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(appRow.modelData.glyph !== "" ? 17 : 14)
                                font.weight: appRow.modelData.glyph !== "" ? Font.Normal : Font.Bold
                                color: appRow.sel ? Theme.primary : Theme.fg
                            }
                        }

                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 26 - parent.spacing
                            spacing: 2

                            Text {
                                width: parent.width
                                text: {
                                    const k = appRow.modelData.kind;
                                    const term = k === "emoji" ? Query.emojiTerm(root.query)
                                        : (k === "app" || k === "window" || k === "file") ? root.query
                                        : "";
                                    return Query.highlightMatch(appRow.modelData.title, term);
                                }
                                textFormat: Text.StyledText
                                elide: Text.ElideRight
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                font.weight: appRow.sel ? Font.Medium : Font.Normal
                                color: Theme.fg
                                opacity: appRow.sel ? 1 : 0.8
                            }

                            Text {
                                width: parent.width
                                visible: text !== ""
                                text: appRow.modelData.subtitle
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Theme.fgMuted
                            }
                        }
                    }

                    Text {
                        id: returnHint
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: "↵"
                        visible: appRow.sel
                        color: Theme.fg
                        opacity: 0.7
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: Theme.fs(12)
                    }

                    DragHandler {
                        id: dragHandler
                        enabled: appRow.modelData.kind === "file"
                        target: null
                    }

                    Drag.active: dragHandler.active
                    Drag.dragType: Drag.Automatic
                    Drag.supportedActions: Qt.CopyAction
                    Drag.mimeData: appRow.modelData.kind === "file"
                        ? ({ "text/uri-list": ShareService.fileUrl(appRow.modelData.value) + "\r\n" })
                        : ({})
                    Drag.hotSpot.x: dragHandler.centroid.position.x
                    Drag.hotSpot.y: dragHandler.centroid.position.y

                    HoverHandler {
                        onPointChanged: {
                            if (!hovered) return;
                            const p = point.scenePosition;
                            const last = root.pointer;
                            root.pointer = Qt.point(p.x, p.y);
                            if (last !== null && (last.x !== p.x || last.y !== p.y))
                                root.selectedKey = appRow.modelData.key;
                        }
                    }

                    TapHandler {
                        onTapped: root.activate(appRow.modelData, false)
                    }
                }
            }

            Text {
                visible: root.active
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.hintText
                color: Theme.fgFaint
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(10)
            }
        }
    }
}
