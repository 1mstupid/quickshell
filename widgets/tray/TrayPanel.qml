import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"
import "../focus_notch/TraySort.js" as TraySort
import "../wallpaper/Fuzzy.js" as Fuzzy

// Standalone edge-attached Tray panel (`qs ipc call tray toggle`), positioned via
// `UserSettings.trayPos` (default: "right"). Built for keyboard-first multi-file
// workflows: stylized folder pocket cards, virtual Drop shelves, merged RECENT strip,
// 2D multi-select drill-in grid, Yazi-style yank/cut/paste (`y`/`x`/`p`/`c`), quick
// clipboard copy (`^y`/`^c`, paths `Y`), Drops staging (`d`), quick target send (`m`),
// Taildrop handoff (`t`), Trash/Remove (`D`/`Del`), and non-blocking pin (`P`/`^p`).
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
    WlrLayershell.namespace: "quickshell-tray"
    WlrLayershell.keyboardFocus: (!root.visible || root.draggingOut)
        ? WlrKeyboardFocus.None
        : TrayService.pinned ? WlrKeyboardFocus.OnDemand
        : PillState.owner === "tray" ? WlrKeyboardFocus.Exclusive
        : WlrKeyboardFocus.None

    // Non-blocking mask while pinned or actively dragging files out so windows behind stay interactive
    readonly property bool nonBlocking: TrayService.pinned || root.draggingOut
    mask: Region {
        item: root.nonBlocking ? frame.bodyItem : root
    }

    // ── Geometry ───────────────────────────────────────────────────────────
    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property real panelW: Math.min(screenW - 24, Math.min(760, Math.max(580, Math.round(screenW * 0.44))))
    readonly property bool inView: activeCard !== null
    readonly property bool hasSelection: selectedList.length > 0
    readonly property real baseOverviewH: 286
    readonly property real baseGridH: Math.min(440, Math.max(350, Math.round(screenH * 0.44)))
    property real panelH: (inView ? baseGridH : baseOverviewH)
        + (hasSelection ? 44 : 0)
        + (TrayService.hasClipboard ? 36 : 0)
        + (undoEntry !== null ? 32 : 0)

    Behavior on panelH {
        enabled: root.visible
        NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
    }

    property real t: 0
    property bool draggingOut: false

    // ── Navigation, View & Selection State ─────────────────────────────────
    property string searchQuery: ""
    property bool mediaOnly: false
    // Sort index into TraySort.MODES (default 1 = "modified", newest first)
    property int sortIndex: 1
    readonly property string sortMode: TraySort.MODES[sortIndex].key

    // Overview focus: "folders" | "recent"
    property string zone: "folders"
    property int folderIndex: 0
    property int recentIndex: 0

    // Drill-in state: null on overview, or { kind: "folder"|"shelf", id, name, path }
    property var activeCard: null
    // Subdirectory stack inside a pinned real folder (e.g. ["/home/.../Shots", "/home/.../Shots/2026"])
    property var dirTrail: []
    property int gridIndex: 0

    // Multi-file selection (ordered array + O(1) lookup map) + range anchor
    property var selectedList: []
    property var selectedMap: ({})
    property int selectAnchor: -1

    // Inline popovers: "" | "add" | "send" | "sort"
    property string popover: ""
    property string addMode: "folder"      // "folder" | "shelf"
    property int addSuggestIndex: 0
    property bool addSuggestPicked: false
    property int sendTargetIndex: 0
    property bool sendMoveMode: false
    property int sortMenuIndex: 1

    // Two-tap destructive arming (trash real files / unpin folder / delete shelf)
    property string armedKind: ""          // "" | "trash" | "card"
    property string armedTarget: ""
    Timer {
        id: armTimer
        interval: 3000
        onTriggered: {
            root.armedKind = ""
            root.armedTarget = ""
        }
    }
    function disarm() {
        armedKind = ""
        armedTarget = ""
        armTimer.stop()
    }

    // Inline transient status banner in the toolbar
    property string statusText: ""
    property bool statusError: false
    Timer {
        id: statusTimer
        interval: 2400
        onTriggered: root.statusText = ""
    }
    function showStatus(msg, isErr) {
        statusText = msg
        statusError = !!isErr
        statusTimer.restart()
    }

    // 5-second undo buffer for virtual shelf removals / folder unpin / shelf delete
    property var undoEntry: null
    Timer {
        id: undoTimer
        interval: 5000
        onTriggered: root.undoEntry = null
    }
    function pushUndo(entry) {
        undoEntry = entry
        undoTimer.restart()
    }
    function performUndo(): bool {
        if (!undoEntry)
            return false
        const u = undoEntry
        undoEntry = null
        undoTimer.stop()
        if (u.kind === "shelfItems") {
            TrayService.restoreShelfItems(u.shelfId, u.items)
            showStatus("Restored " + u.items.length + (u.items.length === 1 ? " item" : " items"), false)
        } else if (u.kind === "folder") {
            TrayService.restoreFolder(u.folder, u.index)
            showStatus("Restored " + u.folder.name, false)
        } else if (u.kind === "shelf") {
            TrayService.restoreShelf(u.shelf, u.index)
            showStatus("Restored " + u.shelf.name, false)
        } else if (u.kind === "diskMove") {
            TrayService.undoMove(u.movedPairs)
        } else if (u.kind === "shelfPaste") {
            if (u.addedPaths && u.addedPaths.length > 0)
                TrayService.removeFromShelf(u.shelfId, u.addedPaths)
            if (u.fromShelfId && u.removedPaths && u.removedPaths.length > 0)
                TrayService.restoreShelfItems(u.fromShelfId, u.removedPaths)
            showStatus("Undid shelf paste", false)
        }
        return true
    }

    // ── Derived Models ─────────────────────────────────────────────────────
    readonly property var allCards: {
        const out = []
        for (const f of TrayService.folders) {
            const m = TrayService.folderMeta[f.id] || {}
            out.push({
                kind: "folder",
                id: f.id,
                name: f.name,
                path: f.path,
                count: m.count || 0,
                latestMtime: m.latestMtime || 0,
                missing: m.missing === true,
                previews: m.previews || []
            })
        }
        for (const s of TrayService.shelves) {
            const m = TrayService.shelfMeta[s.id] || {}
            out.push({
                kind: "shelf",
                id: s.id,
                name: s.name,
                path: "",
                count: m.count !== undefined ? m.count : (s.items ? s.items.length : 0),
                latestMtime: m.latestMtime || s.updatedAt || 0,
                missing: false,
                previews: m.previews || []
            })
        }
        return out
    }

    readonly property var shownCards: {
        const q = searchQuery.trim()
        if (q === "")
            return allCards
        return Fuzzy.rank(allCards, q, c => c.name)
    }

    readonly property var shownRecent: {
        let list = TrayService.recentFiles || []
        if (mediaOnly)
            list = list.filter(e => e.isImage || e.isMedia)
        const q = searchQuery.trim()
        if (q !== "")
            list = Fuzzy.rank(list, q, e => e.name)
        return list
    }

    readonly property var rawGridEntries: {
        if (!activeCard)
            return []
        if (activeCard.kind === "shelf") {
            const meta = TrayService.shelfMeta[activeCard.id]
            return (meta && Array.isArray(meta.entries)) ? meta.entries : []
        }
        return TrayService.dirEntries || []
    }

    readonly property var shownGridEntries: {
        let list = rawGridEntries
        if (mediaOnly)
            list = list.filter(e => e.dir || e.isImage || e.isMedia)
        const q = searchQuery.trim()
        if (q !== "")
            return Fuzzy.rank(list, q, e => e.name)
        const infoByPath = {}
        const paths = []
        for (const e of list) {
            infoByPath[e.path] = e
            paths.push(e.path)
        }
        const sortedPaths = TraySort.sort(paths, sortMode, p => infoByPath[p] || {}, p => (infoByPath[p] ? infoByPath[p].name : TrayService.nameOf(p)))
        return sortedPaths.map(p => infoByPath[p])
    }

    readonly property var unpinnedSuggestions: {
        const pinnedPaths = {}
        for (const f of TrayService.folders)
            pinnedPaths[f.path] = true
        return (TrayService.homeDirs || []).filter(d => !pinnedPaths[d.path])
    }

    // Clamp indices cleanly whenever models filter or refresh
    onShownCardsChanged: {
        const maxIdx = shownCards.length // index === shownCards.length is the dashed `+` slot
        if (folderIndex > maxIdx)
            folderIndex = Math.max(0, maxIdx)
    }
    onShownRecentChanged: {
        if (recentIndex >= shownRecent.length)
            recentIndex = Math.max(0, shownRecent.length - 1)
    }
    onShownGridEntriesChanged: {
        if (gridIndex >= shownGridEntries.length)
            gridIndex = Math.max(0, shownGridEntries.length - 1)
    }

    // Keep overview folder Flickable scrolled to focused card
    function ensureCardVisible(idx) {
        const cardStep = 148 + 10
        const x0 = idx * cardStep
        const x1 = x0 + (idx < shownCards.length ? 148 : 108)
        const pad = 12
        if (x0 < folderFlick.contentX + pad)
            folderFlick.contentX = Math.max(0, x0 - pad)
        else if (x1 > folderFlick.contentX + folderFlick.width - pad)
            folderFlick.contentX = Math.min(Math.max(0, folderFlick.contentWidth - folderFlick.width), x1 - folderFlick.width + pad)
    }
    onFolderIndexChanged: if (!inView && zone === "folders") ensureCardVisible(folderIndex)

    // ── Open / Close Lifecycle ─────────────────────────────────────────────
    function openPanel() {
        if (!TrayService.pinned) {
            PillState.claim("tray")
            activeCard = null
            dirTrail = []
            TrayService.listDir("")
            clearSelection()
            zone = "folders"
        }
        Sounds.play("open")
        disarm()
        popover = ""
        searchInput.text = ""
        searchQuery = ""
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
        Qt.callLater(() => keyHost.forceActiveFocus())
    }

    function closePanel() {
        if (!visible)
            return
        Sounds.play("close")
        disarm()
        popover = ""
        draggingOut = false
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
                if (PillState.owner === "tray")
                    PillState.owner = ""
            }
        }
    }

    onVisibleChanged: {
        if (visible)
            keyHost.forceActiveFocus()
    }

    Connections {
        target: TrayService
        function onOpenChanged() {
            if (TrayService.open)
                root.openPanel()
            else
                root.closePanel()
        }
        function onPinnedChanged() {
            if (!root.visible)
                return
            if (TrayService.pinned) {
                if (PillState.owner === "tray")
                    PillState.owner = ""
                root.showStatus("Pinned to edge", false)
            } else {
                PillState.claim("tray")
                keyHost.forceActiveFocus()
                root.showStatus("Unpinned", false)
            }
        }
        function onFeedback(msg, isErr) {
            root.showStatus(msg, isErr)
        }
        function onMoveCompleted(movedPairs, destLabel) {
            if (Array.isArray(movedPairs) && movedPairs.length > 0) {
                const n = movedPairs.length
                root.pushUndo({
                    kind: "diskMove",
                    movedPairs: movedPairs,
                    label: "Moved " + n + (n === 1 ? " item" : " items") + " to " + destLabel
                })
            }
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "tray" && root.visible && !TrayService.pinned)
                TrayService.hide()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                TrayService.hide()
        }
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active && root.visible)
                TrayService.hide()
        }
    }

    // ── Multi-File Selection Helpers ───────────────────────────────────────
    function setSelection(paths) {
        const list = []
        const map = {}
        for (const p of paths) {
            if (p && !map[p]) {
                map[p] = true
                list.push(p)
            }
        }
        selectedList = list
        selectedMap = map
    }

    function clearSelection() {
        selectedList = []
        selectedMap = ({})
        selectAnchor = -1
    }

    function toggleSelectPath(path) {
        if (!path)
            return
        if (selectedMap[path]) {
            const next = selectedList.filter(p => p !== path)
            setSelection(next)
        } else {
            setSelection(selectedList.concat([path]))
        }
        Sounds.play("toggle")
    }

    function selectRange(list, fromIdx, toIdx, keepExisting) {
        if (!list || list.length === 0)
            return
        const a = Math.max(0, Math.min(list.length - 1, fromIdx))
        const b = Math.max(0, Math.min(list.length - 1, toIdx))
        const lo = Math.min(a, b)
        const hi = Math.max(a, b)
        const next = keepExisting ? selectedList.slice() : []
        for (let i = lo; i <= hi; i++) {
            const e = list[i]
            if (e && !e.missing && next.indexOf(e.path) < 0)
                next.push(e.path)
        }
        setSelection(next)
        Sounds.play("toggle")
    }

    function selectAllVisible() {
        const list = inView ? shownGridEntries : shownRecent
        const paths = []
        for (const e of list) {
            if (e && !e.dir)
                paths.push(e.path)
        }
        if (paths.length === 0)
            return
        setSelection(paths)
        Sounds.play("toggle")
        showStatus("Selected " + paths.length + (paths.length === 1 ? " file" : " files"), false)
    }

    // Active target paths for keyboard actions (`y`, `Y`, `d`, `m`, `t`, `x`):
    // uses all marked files if any are selected, otherwise the currently focused file.
    function actionPaths() {
        if (selectedList.length > 0)
            return selectedList.slice()
        if (inView) {
            const e = shownGridEntries[gridIndex]
            return (e && !e.missing) ? [e.path] : []
        }
        if (zone === "recent") {
            const e = shownRecent[recentIndex]
            return e ? [e.path] : []
        }
        if (zone === "folders" && folderIndex < shownCards.length) {
            const c = shownCards[folderIndex]
            if (c.kind === "shelf") {
                const meta = TrayService.shelfMeta[c.id]
                const entries = (meta && meta.entries) ? meta.entries : []
                return entries.filter(e => !e.missing).map(e => e.path)
            }
            if (c.path)
                return [c.path]
        }
        return []
    }

    // ── View Navigation Helpers (preserve multi-select across folders!) ────
    function openCard(card) {
        if (!card)
            return
        disarm()
        popover = ""
        selectAnchor = -1
        searchInput.text = ""
        searchQuery = ""
        activeCard = card
        gridIndex = 0
        Sounds.play("open")
        if (card.kind === "folder") {
            dirTrail = [card.path]
            TrayService.listDir(card.path)
        } else {
            dirTrail = []
            TrayService.listDir("")
            TrayService.scanAll()
        }
        keyHost.forceActiveFocus()
    }

    function enterSubdir(path) {
        if (!activeCard || activeCard.kind !== "folder")
            return
        disarm()
        selectAnchor = -1
        searchInput.text = ""
        searchQuery = ""
        dirTrail = dirTrail.concat([path])
        gridIndex = 0
        Sounds.play("open")
        TrayService.listDir(path)
    }

    function goBack() {
        disarm()
        selectAnchor = -1
        searchInput.text = ""
        searchQuery = ""
        if (activeCard && activeCard.kind === "folder" && dirTrail.length > 1) {
            dirTrail = dirTrail.slice(0, -1)
            gridIndex = 0
            Sounds.play("page")
            TrayService.listDir(dirTrail[dirTrail.length - 1])
            return
        }
        activeCard = null
        dirTrail = []
        TrayService.listDir("")
        Sounds.play("page")
        keyHost.forceActiveFocus()
    }

    function jumpTrail(depth) {
        if (depth <= 0) {
            activeCard = null
            dirTrail = []
            selectAnchor = -1
            TrayService.listDir("")
            Sounds.play("page")
            return
        }
        if (depth >= dirTrail.length)
            return
        selectAnchor = -1
        dirTrail = dirTrail.slice(0, depth)
        gridIndex = 0
        Sounds.play("page")
        TrayService.listDir(dirTrail[dirTrail.length - 1])
    }

    function cycleCard(delta) {
        if (allCards.length === 0)
            return
        const cur = activeCard ? allCards.findIndex(c => c.id === activeCard.id) : -1
        const next = (cur + delta + allCards.length) % allCards.length
        openCard(allCards[next])
    }

    function secondaryActionForCard(card) {
        if (!card)
            return
        if (card.kind === "folder") {
            TrayService.openExternal(card.path)
            if (!TrayService.pinned)
                TrayService.hide()
        } else {
            const meta = TrayService.shelfMeta[card.id]
            const paths = (meta && meta.entries) ? meta.entries.filter(e => !e.missing).map(e => e.path) : []
            if (paths.length === 0) {
                showStatus(card.name + " is empty", false)
                return
            }
            TrayService.copyFiles(paths)
            if (!TrayService.pinned)
                TrayService.hide()
        }
    }

    function openAddPopover(initialMode) {
        disarm()
        addMode = initialMode || "folder"
        addSuggestIndex = 0
        addSuggestPicked = false
        TrayService.clearDirCompletions()
        addPathInput.text = ""
        addNameInput.text = ""
        popover = "add"
        Sounds.play("open")
        Qt.callLater(() => {
            if (addMode === "folder")
                addPathInput.forceActiveFocus()
            else
                addNameInput.forceActiveFocus()
        })
    }

    function openSendPopover() {
        const paths = actionPaths()
        if (paths.length === 0) {
            showStatus("Select or focus a file first", false)
            return
        }
        disarm()
        sendTargetIndex = 0
        sendMoveMode = false
        popover = "send"
        Sounds.play("open")
        Qt.callLater(() => sendKeyHost.forceActiveFocus())
    }

    function openSortPopover() {
        disarm()
        sortMenuIndex = sortIndex
        popover = (popover === "sort") ? "" : "sort"
        Sounds.play("toggle")
        if (popover === "sort")
            Qt.callLater(() => sortKeyHost.forceActiveFocus())
        else
            keyHost.forceActiveFocus()
    }

    function closePopover() {
        popover = ""
        TrayService.clearDirCompletions()
        keyHost.forceActiveFocus()
    }

    function executeSendToTarget(card, moveMode) {
        const paths = actionPaths()
        popover = ""
        keyHost.forceActiveFocus()
        if (!card || paths.length === 0)
            return
        if (card.kind === "shelf") {
            TrayService.addToShelf(card.id, paths)
        } else {
            TrayService.transferToFolder(card.path, paths, moveMode)
        }
        clearSelection()
    }

    function triggerCopy(asPlainPaths) {
        const paths = actionPaths()
        if (paths.length === 0) {
            showStatus("Nothing to copy", false)
            return
        }
        const ok = asPlainPaths ? TrayService.copyPaths(paths) : TrayService.copyFiles(paths)
        if (ok) {
            clearSelection()
            if (!TrayService.pinned)
                TrayService.hide()
        }
    }

    function pasteDestination() {
        if (inView && activeCard) {
            if (activeCard.kind === "shelf")
                return { kind: "shelf", id: activeCard.id, name: activeCard.name }
            if (dirTrail.length > 0) {
                const dir = dirTrail[dirTrail.length - 1]
                return { kind: "folder", path: dir, name: TrayService.nameOf(dir) || activeCard.name }
            }
            return null
        }
        if (zone === "folders" && folderIndex < shownCards.length) {
            const c = shownCards[folderIndex]
            if (c.kind === "shelf")
                return { kind: "shelf", id: c.id, name: c.name }
            if (c.path && !c.missing)
                return { kind: "folder", path: c.path, name: c.name }
        }
        return null
    }

    function triggerYankOrCut(mode) {
        disarm()
        let srcShelf = ""
        if (!inView && zone === "folders" && selectedList.length === 0) {
            if (folderIndex >= shownCards.length)
                return
            const c = shownCards[folderIndex]
            if (c.kind === "folder") {
                showStatus("Open folder to " + (mode === "cut" ? "cut" : "yank") + " files", false)
                return
            }
            srcShelf = c.id
        } else if (inView && activeCard && activeCard.kind === "shelf") {
            srcShelf = activeCard.id
        }

        const paths = actionPaths()
        if (paths.length === 0) {
            showStatus(mode === "cut" ? "Nothing to cut" : "Nothing to yank", false)
            return
        }
        if (TrayService.stageClipboard(mode, paths, srcShelf))
            clearSelection()
    }

    function triggerPaste() {
        disarm()
        if (!TrayService.hasClipboard) {
            showStatus("Nothing yanked or cut", false)
            return
        }
        const dest = pasteDestination()
        if (!dest) {
            showStatus("Open or focus a folder or shelf to paste", false)
            return
        }
        if (dest.kind === "shelf") {
            const res = TrayService.pasteToShelf(dest.id)
            if (res && (res.addedPaths.length > 0 || res.removedPaths.length > 0)) {
                pushUndo({
                    kind: "shelfPaste",
                    shelfId: res.shelfId,
                    addedPaths: res.addedPaths,
                    fromShelfId: res.fromShelfId,
                    removedPaths: res.removedPaths,
                    label: (res.removedPaths.length > 0 ? "Moved to " : "Pasted to ") + res.shelfName
                })
            }
        } else {
            TrayService.pasteToFolder(dest.path)
        }
    }

    function triggerStageDrops() {
        const paths = actionPaths()
        if (paths.length === 0) {
            showStatus("Nothing to add to Drops", false)
            return
        }
        TrayService.addToDrops(paths)
        clearSelection()
    }

    function triggerTaildrop() {
        const paths = actionPaths()
        if (paths.length === 0) {
            showStatus("Nothing to send to Taildrop", false)
            return
        }
        TrayService.sendToTaildrop(paths, true)
        clearSelection()
    }

    function triggerRemoveOrTrash() {
        // 1. Inside a virtual shelf: remove immediately + push 5s undo
        if (inView && activeCard.kind === "shelf") {
            const paths = actionPaths()
            if (paths.length === 0)
                return
            const removed = TrayService.removeFromShelf(activeCard.id, paths)
            if (removed.length > 0) {
                pushUndo({ kind: "shelfItems", shelfId: activeCard.id, items: removed, label: removed.length === 1 ? "Removed from " + activeCard.name : ("Removed " + removed.length + " from " + activeCard.name) })
                clearSelection()
            }
            return
        }
        // 2. Overview folder/shelf card: two-tap confirm unpin/delete (Drops cannot be deleted)
        if (!inView && zone === "folders" && selectedList.length === 0) {
            if (folderIndex >= shownCards.length)
                return
            const c = shownCards[folderIndex]
            if (c.id === "drops") {
                const count = c.count
                if (count === 0) {
                    showStatus("Drops is already empty", false)
                    return
                }
                if (armedKind === "card" && armedTarget === "drops") {
                    disarm()
                    const prev = TrayService.clearShelf("drops")
                    if (prev.length > 0)
                        pushUndo({ kind: "shelfItems", shelfId: "drops", items: prev, label: "Cleared Drops" })
                } else {
                    armedKind = "card"
                    armedTarget = "drops"
                    armTimer.restart()
                    showStatus("Press D or Del again to clear Drops", false)
                    Sounds.play("toggle")
                }
                return
            }
            if (armedKind === "card" && armedTarget === c.id) {
                disarm()
                if (c.kind === "folder") {
                    const res = TrayService.unpinFolder(c.id)
                    if (res)
                        pushUndo({ kind: "folder", folder: res.folder, index: res.index, label: "Unpinned " + res.folder.name })
                } else {
                    const res = TrayService.deleteShelf(c.id)
                    if (res)
                        pushUndo({ kind: "shelf", shelf: res.shelf, index: res.index, label: "Deleted " + res.shelf.name })
                }
            } else {
                armedKind = "card"
                armedTarget = c.id
                armTimer.restart()
                Sounds.play("toggle")
            }
            return
        }
        // 3. Real files (RECENT or pinned folder grid): two-tap armed gio trash
        const paths = actionPaths()
        if (paths.length === 0)
            return
        const sig = paths.join("|")
        if (armedKind === "trash" && armedTarget === sig) {
            disarm()
            TrayService.trashFiles(paths)
            clearSelection()
        } else {
            armedKind = "trash"
            armedTarget = sig
            armTimer.restart()
            const msg = paths.length === 1 ? ("Trash " + TrayService.nameOf(paths[0]) + "? Press D or Del again")
                : ("Trash " + paths.length + " items? Press D or Del again")
            showStatus(msg, true)
            Sounds.play("toggle")
        }
    }

    // ── Click Outside Catcher (active when unpinned & not dragging) ────────
    MouseArea {
        anchors.fill: parent
        enabled: !root.nonBlocking
        onClicked: TrayService.hide()
    }

    // ── Main Edge-Attached / Floating PanelFrame ───────────────────────────
    PanelFrame {
        id: frame
        position: UserSettings.trayPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        // Primary keyboard host: handles all Vim/Arrow/Space/1-9/action shortcuts
        Item {
            id: keyHost
            anchors.fill: parent
            focus: true

            Keys.onPressed: event => {
                if (searchInput.activeFocus || root.popover !== "")
                    return

                const key = event.key
                const mods = event.modifiers
                const ctrl = (mods & Qt.ControlModifier) !== 0
                const shift = (mods & Qt.ShiftModifier) !== 0
                const plain = mods === Qt.NoModifier

                // Undo (`^z`)
                if (ctrl && key === Qt.Key_Z) {
                    if (root.performUndo())
                        event.accepted = true
                    return
                }

                // Escape hierarchy: disarm -> clear search -> back (preserving selection) -> clear selection -> close
                if (key === Qt.Key_Escape) {
                    if (root.armedKind !== "") {
                        root.disarm()
                    } else if (root.searchQuery !== "") {
                        searchInput.text = ""
                        root.searchQuery = ""
                        Sounds.play("toggle")
                    } else if (root.inView) {
                        root.goBack()
                    } else if (root.hasSelection) {
                        root.clearSelection()
                        Sounds.play("toggle")
                    } else {
                        TrayService.hide()
                    }
                    event.accepted = true
                    return
                }

                // Search focus (`/` or `^f`)
                if ((plain && key === Qt.Key_Slash) || (ctrl && key === Qt.Key_F)) {
                    searchInput.forceActiveFocus()
                    searchInput.selectAll()
                    event.accepted = true
                    return
                }

                // Yazi-style Yank (`y`, stays open + syncs URI clipboard), quick copy & hide (`^y` / `^c`), plain paths (`Y` / `^⇧Y`)
                if (plain && key === Qt.Key_Y) {
                    root.triggerYankOrCut("copy")
                    event.accepted = true
                    return
                }
                if ((ctrl && !shift && key === Qt.Key_Y) || (ctrl && !shift && key === Qt.Key_C)) {
                    root.triggerCopy(false)
                    event.accepted = true
                    return
                }
                if (shift && key === Qt.Key_Y) {
                    root.triggerCopy(true)
                    event.accepted = true
                    return
                }

                // Yazi-style Cut (`x`), Paste (`p`), and Clear register (`c`)
                if (plain && key === Qt.Key_X) {
                    root.triggerYankOrCut("cut")
                    event.accepted = true
                    return
                }
                if (plain && key === Qt.Key_P) {
                    root.triggerPaste()
                    event.accepted = true
                    return
                }
                if (plain && key === Qt.Key_C) {
                    TrayService.clearClipboard(false)
                    event.accepted = true
                    return
                }

                // Stage to Drops (`d` or `^d`); Remove / Trash (`Shift+D` or `Delete`)
                if ((plain && key === Qt.Key_D) || (ctrl && !shift && key === Qt.Key_D)) {
                    root.triggerStageDrops()
                    event.accepted = true
                    return
                }
                if ((shift && !ctrl && key === Qt.Key_D) || key === Qt.Key_Delete) {
                    root.triggerRemoveOrTrash()
                    event.accepted = true
                    return
                }

                // Quick send-to-folder/shelf picker (`m`)
                if (plain && key === Qt.Key_M) {
                    root.openSendPopover()
                    event.accepted = true
                    return
                }

                // Send to Taildrop (`t`)
                if (plain && key === Qt.Key_T) {
                    root.triggerTaildrop()
                    event.accepted = true
                    return
                }

                // Select all (`a` or `^a`), clear selection (`u`)
                if ((plain && key === Qt.Key_A) || (ctrl && key === Qt.Key_A)) {
                    root.selectAllVisible()
                    event.accepted = true
                    return
                }
                if (plain && key === Qt.Key_U) {
                    if (root.hasSelection) {
                        root.clearSelection()
                        Sounds.play("toggle")
                    }
                    event.accepted = true
                    return
                }

                // Toggle Media-only filter (`f`), Cycle sort (`s`), Pin (`p`), Refresh (`r`), Add (`+` / `n`)
                if (plain && key === Qt.Key_F) {
                    root.mediaOnly = !root.mediaOnly
                    Sounds.play("toggle")
                    root.showStatus(root.mediaOnly ? "Media files only" : "All file types", false)
                    event.accepted = true
                    return
                }
                if (plain && key === Qt.Key_S) {
                    root.sortIndex = (root.sortIndex + 1) % TraySort.MODES.length
                    Sounds.play("slide")
                    root.showStatus("Sort: " + TraySort.MODES[root.sortIndex].label, false)
                    event.accepted = true
                    return
                }
                // Pin / unpin Tray panel (`Shift+P` or `Ctrl+P`)
                if ((shift && !ctrl && key === Qt.Key_P) || (ctrl && !shift && key === Qt.Key_P)) {
                    TrayService.togglePin()
                    event.accepted = true
                    return
                }
                if (plain && key === Qt.Key_R) {
                    TrayService.scanAll()
                    if (root.inView && root.activeCard.kind === "folder" && root.dirTrail.length > 0)
                        TrayService.listDir(root.dirTrail[root.dirTrail.length - 1])
                    Sounds.play("slide")
                    root.showStatus("Refreshed", false)
                    event.accepted = true
                    return
                }
                if ((plain && key === Qt.Key_N) || key === Qt.Key_Plus) {
                    root.openAddPopover("folder")
                    event.accepted = true
                    return
                }
                if (shift && !ctrl && key === Qt.Key_N) {
                    root.openAddPopover("shelf")
                    event.accepted = true
                    return
                }

                // Quick number jump `1`..`9` directly into Folder/Shelf #1..#9
                if (plain && key >= Qt.Key_1 && key <= Qt.Key_9) {
                    const idx = key - Qt.Key_1
                    if (idx < root.allCards.length) {
                        root.openCard(root.allCards[idx])
                        event.accepted = true
                    }
                    return
                }

                // Tab / Shift+Tab: cycle shelves in drill-in, or swap folders <-> recent on overview
                if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
                    const delta = (key === Qt.Key_Backtab || shift) ? -1 : 1
                    if (root.inView) {
                        root.cycleCard(delta)
                    } else {
                        root.zone = (root.zone === "folders" && root.shownRecent.length > 0) ? "recent" : "folders"
                        Sounds.play("slide")
                    }
                    event.accepted = true
                    return
                }

                // Space: toggle mark on focused item (file or folder) & advance cursor (`yazi`-style!)
                if (plain && key === Qt.Key_Space) {
                    root.disarm()
                    if (root.inView) {
                        const list = root.shownGridEntries
                        const cur = list[root.gridIndex]
                        if (cur && !cur.missing) {
                            root.toggleSelectPath(cur.path)
                            root.selectAnchor = root.gridIndex
                            if (root.gridIndex < list.length - 1)
                                root.gridIndex++
                        }
                    } else if (root.zone === "recent") {
                        const list = root.shownRecent
                        const cur = list[root.recentIndex]
                        if (cur) {
                            root.toggleSelectPath(cur.path)
                            root.selectAnchor = root.recentIndex
                            if (root.recentIndex < list.length - 1)
                                root.recentIndex++
                        }
                    } else if (root.zone === "folders" && root.folderIndex < root.shownCards.length) {
                        // On a shelf card, Space opens it; quick shortcut
                        root.openCard(root.shownCards[root.folderIndex])
                    }
                    event.accepted = true
                    return
                }

                // Backspace / `-`: go up a level
                if ((plain && (key === Qt.Key_Backspace || key === Qt.Key_Minus)) && root.inView) {
                    root.goBack()
                    event.accepted = true
                    return
                }

                // Open externally (`Shift+O`)
                if (shift && !ctrl && key === Qt.Key_O) {
                    if (root.inView) {
                        if (root.activeCard.kind === "folder" && root.dirTrail.length > 0)
                            TrayService.openExternal(root.dirTrail[root.dirTrail.length - 1])
                        else
                            root.secondaryActionForCard(root.activeCard)
                    } else if (root.zone === "folders" && root.folderIndex < root.shownCards.length) {
                        root.secondaryActionForCard(root.shownCards[root.folderIndex])
                    }
                    event.accepted = true
                    return
                }

                // Activate (`Enter` / `o`): always enter focused subdirectory even during multi-select
                if (key === Qt.Key_Return || key === Qt.Key_Enter || (plain && key === Qt.Key_O)) {
                    root.disarm()
                    if (root.inView) {
                        const cur = root.shownGridEntries[root.gridIndex]
                        if (cur && cur.dir) {
                            root.enterSubdir(cur.path)
                        } else if (root.hasSelection) {
                            TrayService.openFiles(root.selectedList)
                            if (!TrayService.pinned)
                                TrayService.hide()
                        } else if (cur) {
                            TrayService.openFiles([cur.path])
                            if (!TrayService.pinned)
                                TrayService.hide()
                        }
                    } else if (root.zone === "folders") {
                        if (root.folderIndex < root.shownCards.length)
                            root.openCard(root.shownCards[root.folderIndex])
                        else
                            root.openAddPopover("folder")
                    } else if (root.zone === "recent") {
                        const batch = root.hasSelection ? root.selectedList
                            : (root.shownRecent[root.recentIndex] ? [root.shownRecent[root.recentIndex].path] : [])
                        if (batch.length > 0) {
                            TrayService.openFiles(batch)
                            if (!TrayService.pinned)
                                TrayService.hide()
                        }
                    }
                    event.accepted = true
                    return
                }

                // ── Directional Navigation (Arrows + Vim h/j/k/l + Shift range select) ──
                const isLeft = key === Qt.Key_Left || (!ctrl && key === Qt.Key_H)
                const isRight = key === Qt.Key_Right || (!ctrl && key === Qt.Key_L)
                const isUp = key === Qt.Key_Up || (!ctrl && key === Qt.Key_K)
                const isDown = key === Qt.Key_Down || (!ctrl && key === Qt.Key_J)
                const isHome = key === Qt.Key_Home || (plain && key === Qt.Key_G)
                const isEnd = key === Qt.Key_End || (shift && !ctrl && key === Qt.Key_G)
                const isPgUp = key === Qt.Key_PageUp || (ctrl && key === Qt.Key_U)
                const isPgDn = key === Qt.Key_PageDown

                if (root.inView) {
                    const list = root.shownGridEntries
                    if (list.length === 0)
                        return
                    const cols = fileGrid.cols
                    let next = root.gridIndex
                    if (isLeft) next = Math.max(0, root.gridIndex - 1)
                    else if (isRight) next = Math.min(list.length - 1, root.gridIndex + 1)
                    else if (isUp) next = Math.max(0, root.gridIndex - cols)
                    else if (isDown) next = Math.min(list.length - 1, root.gridIndex + cols)
                    else if (isPgUp) next = Math.max(0, root.gridIndex - cols * 2)
                    else if (isPgDn) next = Math.min(list.length - 1, root.gridIndex + cols * 2)
                    else if (isHome) next = 0
                    else if (isEnd) next = list.length - 1
                    else return

                    if (shift && !isEnd) {
                        const anchor = root.selectAnchor >= 0 ? root.selectAnchor : root.gridIndex
                        root.selectAnchor = anchor
                        root.gridIndex = next
                        root.selectRange(list, anchor, next, false)
                    } else if (next !== root.gridIndex) {
                        root.disarm()
                        root.gridIndex = next
                        Sounds.play("slide")
                    }
                    event.accepted = true
                    return
                }

                // Overview navigation across Folders row + RECENT strip
                if (root.zone === "folders") {
                    const maxIdx = root.shownCards.length // includes dashed `+` card
                    if (isLeft && root.folderIndex > 0) {
                        root.disarm()
                        root.folderIndex--
                        Sounds.play("slide")
                        event.accepted = true
                    } else if (isRight && root.folderIndex < maxIdx) {
                        root.disarm()
                        root.folderIndex++
                        Sounds.play("slide")
                        event.accepted = true
                    } else if (isDown && root.shownRecent.length > 0) {
                        root.disarm()
                        root.zone = "recent"
                        root.recentIndex = Math.min(root.recentIndex, root.shownRecent.length - 1)
                        Sounds.play("slide")
                        event.accepted = true
                    } else if (isHome) {
                        root.folderIndex = 0
                        Sounds.play("slide")
                        event.accepted = true
                    } else if (isEnd) {
                        root.folderIndex = maxIdx
                        Sounds.play("slide")
                        event.accepted = true
                    }
                } else {
                    const list = root.shownRecent
                    if (isUp) {
                        root.disarm()
                        root.zone = "folders"
                        Sounds.play("slide")
                        event.accepted = true
                    } else if (list.length > 0 && (isLeft || isRight || isHome || isEnd)) {
                        let next = root.recentIndex
                        if (isLeft) next = Math.max(0, root.recentIndex - 1)
                        else if (isRight) next = Math.min(list.length - 1, root.recentIndex + 1)
                        else if (isHome) next = 0
                        else if (isEnd) next = list.length - 1

                        if (shift && !isEnd) {
                            const anchor = root.selectAnchor >= 0 ? root.selectAnchor : root.recentIndex
                            root.selectAnchor = anchor
                            root.recentIndex = next
                            root.selectRange(list, anchor, next, false)
                        } else if (next !== root.recentIndex) {
                            root.disarm()
                            root.recentIndex = next
                            Sounds.play("slide")
                        }
                        event.accepted = true
                    }
                }
            }

            // ── Panel Interior ─────────────────────────────────────────────
            Item {
                anchors.fill: parent
                anchors.margins: 14

                // ── 1. Top Toolbar ─────────────────────────────────────────
                Item {
                    id: topBar
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: 30

                    // Left: Pin handle + Tray emblem (or Back + Breadcrumbs) + live status flash
                    Row {
                        id: leftControls
                        anchors.left: parent.left
                        anchors.right: rightControls.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        // Pin / dock grip button (`⋮⋮`)
                        Rectangle {
                            id: pinBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            height: 24
                            radius: Theme.r(7)
                            color: TrayService.pinned
                                ? Qt.alpha(Theme.accent, 0.22)
                                : pinMa.containsMouse ? Qt.alpha(Theme.fg, 0.10) : "transparent"
                            border.width: TrayService.pinned ? Theme.bw(1) : 0
                            border.color: Qt.alpha(Theme.accent, 0.65)
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Accessible.role: Accessible.Button
                            Accessible.name: TrayService.pinned ? "Unpin Tray panel" : "Pin Tray panel to screen edge"

                            Text {
                                anchors.centerIn: parent
                                text: TrayService.pinned ? "󰐃" : "󰇙"
                                color: TrayService.pinned ? Theme.accent : (pinMa.containsMouse ? Theme.fg : Theme.fgMuted)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(14)
                            }

                            MouseArea {
                                id: pinMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: TrayService.togglePin()
                            }
                        }

                        // Overview tray emblem (matching mockup)
                        Rectangle {
                            visible: !root.inView
                            anchors.verticalCenter: parent.verticalCenter
                            width: 24
                            height: 24
                            radius: Theme.r(7)
                            color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.10)
                            border.width: Theme.bw(1)
                            border.color: Theme.surfaceBorder

                            Text {
                                anchors.centerIn: parent
                                text: "󰆓"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                            }
                        }

                        // Drill-in Back + Breadcrumbs
                        Row {
                            visible: root.inView
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 24
                                height: 24
                                radius: Theme.full(width)
                                color: backMa.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Qt.alpha(Theme.fg, 0.06)

                                Accessible.role: Accessible.Button
                                Accessible.name: "Back to Tray overview"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅁"
                                    color: Theme.fg
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(13)
                                }

                                MouseArea {
                                    id: backMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.goBack()
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.activeCard ? root.activeCard.name : ""
                                color: root.dirTrail.length <= 1 ? Theme.fg : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.DemiBold

                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -3
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.jumpTrail(1)
                                }
                            }

                            Repeater {
                                model: root.dirTrail.length > 1 ? root.dirTrail.slice(1) : []
                                delegate: Row {
                                    required property int index
                                    required property string modelData
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4

                                    Text {
                                        text: "›"
                                        color: Theme.fgFaint
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                    }
                                    Text {
                                        text: TrayService.nameOf(modelData)
                                        color: index === root.dirTrail.length - 2 ? Theme.fg : Theme.fgMuted
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: index === root.dirTrail.length - 2 ? Font.DemiBold : Font.Normal
                                        MouseArea {
                                            anchors.fill: parent
                                            anchors.margins: -3
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.jumpTrail(index + 2)
                                        }
                                    }
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "·  " + root.shownGridEntries.length
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                font.features: ({ "tnum": 1 })
                            }
                        }

                        // Subtle inline status feedback pill
                        Rectangle {
                            visible: root.statusText !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            height: 20
                            width: Math.min(200, statusLbl.implicitWidth + 14)
                            radius: Theme.full(height)
                            color: root.statusError ? Qt.alpha(Theme.alert, 0.22) : Qt.alpha(Theme.accent, 0.16)
                            border.width: Theme.bw(1)
                            border.color: root.statusError ? Qt.alpha(Theme.alert, 0.55) : Qt.alpha(Theme.accent, 0.35)

                            Text {
                                id: statusLbl
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, parent.width - 10)
                                elide: Text.ElideRight
                                text: root.statusText
                                color: root.statusError ? Theme.alert : Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                            }
                        }
                    }

                    // Right: Search pill + 4 compact action buttons (`+`, folder, media filter, sort/options)
                    Row {
                        id: rightControls
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        // Search pill
                        Rectangle {
                            id: searchPill
                            anchors.verticalCenter: parent.verticalCenter
                            width: 170
                            height: 26
                            radius: Theme.full(height)
                            color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                            border.width: Theme.bw(1)
                            border.color: searchInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                            Text {
                                id: searchIcon
                                anchors.left: parent.left
                                anchors.leftMargin: 9
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰍉"
                                color: searchInput.activeFocus ? Theme.accent : Theme.fgFaint
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                            }

                            TextInput {
                                id: searchInput
                                anchors.left: searchIcon.right
                                anchors.leftMargin: 6
                                anchors.right: clearSearchBtn.visible ? clearSearchBtn.left : parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                clip: true
                                selectByMouse: true
                                color: Theme.fg
                                selectionColor: Qt.alpha(Theme.accent, 0.35)
                                selectedTextColor: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)

                                onTextChanged: {
                                    root.searchQuery = text
                                    if (root.inView)
                                        root.gridIndex = 0
                                    else if (root.zone === "folders")
                                        root.folderIndex = 0
                                    else
                                        root.recentIndex = 0
                                }

                                Keys.onPressed: event => {
                                    const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                                    const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                                    if (ctrl && event.key === Qt.Key_Y) {
                                        root.triggerCopy(shift)
                                        event.accepted = true
                                    }
                                }
                                Keys.onReturnPressed: event => {
                                    searchInput.focus = false
                                    keyHost.forceActiveFocus()
                                    event.accepted = true
                                }
                                Keys.onEnterPressed: event => {
                                    searchInput.focus = false
                                    keyHost.forceActiveFocus()
                                    event.accepted = true
                                }
                                Keys.onDownPressed: event => {
                                    searchInput.focus = false
                                    keyHost.forceActiveFocus()
                                    event.accepted = true
                                }
                                Keys.onEscapePressed: event => {
                                    if (text !== "") {
                                        text = ""
                                        Sounds.play("toggle")
                                    } else {
                                        searchInput.focus = false
                                        keyHost.forceActiveFocus()
                                    }
                                    event.accepted = true
                                }
                            }

                            Text {
                                visible: searchInput.text === ""
                                anchors.left: searchIcon.right
                                anchors.leftMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Search"
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                            }

                            Text {
                                id: clearSearchBtn
                                visible: searchInput.text !== ""
                                anchors.right: parent.right
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰅖"
                                color: Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        searchInput.text = ""
                                        keyHost.forceActiveFocus()
                                    }
                                }
                            }
                        }

                        // Button 1: `+` Pin folder / New Drop shelf
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 26
                            height: 26
                            radius: Theme.full(width)
                            color: root.popover === "add" ? Theme.accent
                                : addBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                            border.width: Theme.bw(1)
                            border.color: root.popover === "add" ? Theme.accent : Theme.surfaceBorder
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Accessible.role: Accessible.Button
                            Accessible.name: "Pin folder or create Drop shelf"

                            Text {
                                anchors.centerIn: parent
                                text: "󰐕"
                                color: root.popover === "add" ? Theme.onAccent : Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                            }
                            MouseArea {
                                id: addBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.popover === "add" ? root.closePopover() : root.openAddPopover("folder")
                            }
                        }

                        // Button 2: Open current/focused folder externally
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 26
                            height: 26
                            radius: Theme.full(width)
                            color: dirBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                            border.width: Theme.bw(1)
                            border.color: Theme.surfaceBorder
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Accessible.role: Accessible.Button
                            Accessible.name: "Open folder in file manager"

                            Text {
                                anchors.centerIn: parent
                                text: "󰉋"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                            }
                            MouseArea {
                                id: dirBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.inView && root.activeCard.kind === "folder" && root.dirTrail.length > 0)
                                        TrayService.openExternal(root.dirTrail[root.dirTrail.length - 1])
                                    else if (!root.inView && root.folderIndex < root.shownCards.length)
                                        root.secondaryActionForCard(root.shownCards[root.folderIndex])
                                    else
                                        root.openAddPopover("folder")
                                }
                            }
                        }

                        // Button 3: Toggle Media-only filter (images & videos)
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 26
                            height: 26
                            radius: Theme.full(width)
                            color: root.mediaOnly ? Theme.accent
                                : mediaBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                            border.width: Theme.bw(1)
                            border.color: root.mediaOnly ? Theme.accent : Theme.surfaceBorder
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Accessible.role: Accessible.Button
                            Accessible.name: root.mediaOnly ? "Show all file types" : "Show media files only"

                            Text {
                                anchors.centerIn: parent
                                text: "󰋩"
                                color: root.mediaOnly ? Theme.onAccent : Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                            }
                            MouseArea {
                                id: mediaBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.mediaOnly = !root.mediaOnly
                                    Sounds.play("toggle")
                                    root.showStatus(root.mediaOnly ? "Media files only" : "All file types", false)
                                }
                            }
                        }

                        // Button 4: Sort & options popover
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 26
                            height: 26
                            radius: Theme.full(width)
                            color: root.popover === "sort" ? Theme.accent
                                : sortBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                            border.width: Theme.bw(1)
                            border.color: root.popover === "sort" ? Theme.accent : Theme.surfaceBorder
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Accessible.role: Accessible.Button
                            Accessible.name: "Sort and Tray options"

                            Text {
                                anchors.centerIn: parent
                                text: "󰒓"
                                color: root.popover === "sort" ? Theme.onAccent : Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                            }
                            MouseArea {
                                id: sortBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.openSortPopover()
                            }
                        }
                    }
                }

                // ── 2. Overview Mode: Folder Pocket Cards + RECENT Strip ───
                Item {
                    id: overviewArea
                    visible: !root.inView
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: topBar.bottom
                    anchors.topMargin: 12
                    anchors.bottom: bottomDock.top
                    anchors.bottomMargin: bottomDock.height > 0 ? 8 : 0

                    // Horizontal row of stylized FolderPocketCards + dashed `+` slot
                    Flickable {
                        id: folderFlick
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: 118
                        contentWidth: folderRow.implicitWidth + 4
                        contentHeight: height
                        clip: true
                        flickableDirection: Flickable.HorizontalFlick
                        boundsBehavior: Flickable.StopAtBounds

                        Behavior on contentX {
                            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                        }

                        WheelHandler {
                            onWheel: event => {
                                const delta = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y)
                                    ? event.angleDelta.x : event.angleDelta.y
                                const maxX = Math.max(0, folderFlick.contentWidth - folderFlick.width)
                                folderFlick.contentX = Math.max(0, Math.min(maxX, folderFlick.contentX - delta * 0.75))
                            }
                        }

                        Row {
                            id: folderRow
                            x: 2
                            y: 3
                            spacing: 10

                            Repeater {
                                model: root.shownCards

                                delegate: FolderPocketCard {
                                    required property int index
                                    required property var modelData

                                    cardId: modelData.id
                                    title: modelData.name
                                    kind: modelData.kind
                                    folderPath: modelData.path
                                    itemCount: modelData.count
                                    latestMtime: modelData.latestMtime
                                    missing: modelData.missing
                                    previews: modelData.previews
                                    slotNumber: root.searchQuery.trim() === "" ? (index + 1) : 0
                                    focused: !root.inView && root.zone === "folders" && root.folderIndex === index
                                    armedRemove: root.armedKind === "card" && root.armedTarget === modelData.id

                                    onActivated: {
                                        root.zone = "folders"
                                        root.folderIndex = index
                                        root.openCard(modelData)
                                    }
                                    onSecondaryAction: root.secondaryActionForCard(modelData)
                                    onFilesDropped: (urls, moveMode) => {
                                        if (modelData.kind === "shelf")
                                            TrayService.addToShelf(modelData.id, urls)
                                        else
                                            TrayService.transferToFolder(modelData.path, urls, moveMode)
                                    }
                                }
                            }

                            // Dashed `+` slot at the right end (matching the mockup)
                            Item {
                                id: addSlot
                                width: 108
                                height: 102
                                y: 10
                                readonly property bool focused: !root.inView && root.zone === "folders" && root.folderIndex === root.shownCards.length
                                readonly property bool hot: addSlotDrop.containsDrag || addSlotMa.containsMouse

                                Accessible.role: Accessible.Button
                                Accessible.name: "Pin folder or add Drop shelf"

                                Canvas {
                                    id: dashedBox
                                    anchors.fill: parent
                                    readonly property color col: (addSlot.focused || addSlotDrop.containsDrag) ? Theme.accent
                                        : addSlot.hot ? Theme.surfaceBorderStrong : Theme.surfaceBorder
                                    readonly property real rad: Theme.r(14)
                                    onColChanged: requestPaint()
                                    onRadChanged: requestPaint()
                                    onWidthChanged: requestPaint()
                                    onHeightChanged: requestPaint()
                                    onPaint: {
                                        const ctx = getContext("2d")
                                        ctx.reset()
                                        ctx.clearRect(0, 0, width, height)
                                        const pad = 1.5
                                        const w = width - 3
                                        const h = height - 3
                                        const r = Math.min(rad, 16)
                                        ctx.save()
                                        ctx.translate(pad, pad)
                                        ctx.beginPath()
                                        ctx.moveTo(r, 0)
                                        ctx.lineTo(w - r, 0)
                                        ctx.quadraticCurveTo(w, 0, w, r)
                                        ctx.lineTo(w, h - r)
                                        ctx.quadraticCurveTo(w, h, w - r, h)
                                        ctx.lineTo(r, h)
                                        ctx.quadraticCurveTo(0, h, 0, h - r)
                                        ctx.lineTo(0, r)
                                        ctx.quadraticCurveTo(0, 0, r, 0)
                                        ctx.closePath()
                                        ctx.setLineDash([5, 4])
                                        ctx.lineWidth = (addSlot.focused || addSlotDrop.containsDrag) ? 1.8 : 1.2
                                        ctx.strokeStyle = String(col)
                                        ctx.stroke()
                                        ctx.restore()
                                    }
                                }

                                Column {
                                    anchors.centerIn: parent
                                    spacing: 4
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: "󰐕"
                                        color: (addSlot.focused || addSlot.hot) ? Theme.accent : Theme.fgMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(18)
                                    }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: addSlotDrop.containsDrag ? "Drop to pin" : "Add shelf"
                                        color: (addSlot.focused || addSlot.hot) ? Theme.fg : Theme.fgFaint
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(10)
                                    }
                                }

                                MouseArea {
                                    id: addSlotMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openAddPopover("folder")
                                }

                                DropArea {
                                    id: addSlotDrop
                                    anchors.fill: parent
                                    keys: ["text/uri-list"]
                                    onDropped: drop => {
                                        TrayService.dropOnAddSlot(drop.urls)
                                        drop.accept(Qt.CopyAction)
                                    }
                                }
                            }
                        }
                    }

                    // Bottom RECENT thumbnail strip
                    RecentStrip {
                        id: recentStrip
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: folderFlick.bottom
                        anchors.topMargin: 10
                        items: root.shownRecent
                        selectedMap: root.selectedMap
                        selectedList: root.selectedList
                        zoneFocused: !root.inView && root.zone === "recent"
                        focusedIndex: root.recentIndex
                        mediaOnly: root.mediaOnly

                        onTileClicked: (idx, mods) => {
                            root.zone = "recent"
                            root.recentIndex = idx
                            const item = root.shownRecent[idx]
                            if (!item)
                                return
                            if ((mods & Qt.ShiftModifier) && root.selectAnchor >= 0) {
                                root.selectRange(root.shownRecent, root.selectAnchor, idx, (mods & Qt.ControlModifier) !== 0)
                            } else {
                                root.toggleSelectPath(item.path)
                                root.selectAnchor = idx
                            }
                            keyHost.forceActiveFocus()
                        }
                        onTileDoubleClicked: idx => {
                            const item = root.shownRecent[idx]
                            if (!item)
                                return
                            TrayService.openFiles([item.path])
                            if (!TrayService.pinned)
                                TrayService.hide()
                        }
                        onTileToggleSelect: idx => {
                            root.zone = "recent"
                            root.recentIndex = idx
                            const item = root.shownRecent[idx]
                            if (item) {
                                root.toggleSelectPath(item.path)
                                root.selectAnchor = idx
                            }
                        }
                        onTileToggleDrops: path => {
                            if (TrayService.inDrops(path)) {
                                const removed = TrayService.removeFromShelf("drops", [path])
                                if (removed.length > 0)
                                    root.pushUndo({ kind: "shelfItems", shelfId: "drops", items: removed, label: "Removed from Drops" })
                            } else {
                                TrayService.addToDrops([path])
                            }
                        }
                        onDragStateChanged: dragging => root.draggingOut = dragging
                    }
                }

                // ── 3. Folder / Shelf Drill-In Multi-Select Grid ───────────
                TrayFileGrid {
                    id: fileGrid
                    visible: root.inView
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: topBar.bottom
                    anchors.topMargin: 10
                    anchors.bottom: bottomDock.top
                    anchors.bottomMargin: bottomDock.height > 0 ? 8 : 0

                    entries: root.shownGridEntries
                    selectedMap: root.selectedMap
                    selectedList: root.selectedList
                    focusedIndex: root.gridIndex
                    isShelf: root.activeCard !== null && root.activeCard.kind === "shelf"
                    loading: root.activeCard !== null && root.activeCard.kind === "folder" && TrayService.dirLoading
                    emptyTitle: root.searchQuery.trim() !== "" ? "No matching files"
                        : root.mediaOnly ? "No media files here"
                        : (root.activeCard && root.activeCard.kind === "shelf") ? (root.activeCard.name + " is empty")
                        : "Empty folder"
                    emptySubtitle: (root.activeCard && root.activeCard.kind === "shelf" && root.searchQuery.trim() === "")
                        ? "Press d on files, use ^t in launcher, or drop files here" : ""

                    onItemClicked: (idx, mods) => {
                        root.gridIndex = idx
                        const entry = root.shownGridEntries[idx]
                        if (!entry)
                            return
                        if (entry.dir) {
                            root.enterSubdir(entry.path)
                            return
                        }
                        if ((mods & Qt.ShiftModifier) && root.selectAnchor >= 0) {
                            root.selectRange(root.shownGridEntries, root.selectAnchor, idx, (mods & Qt.ControlModifier) !== 0)
                        } else {
                            root.toggleSelectPath(entry.path)
                            root.selectAnchor = idx
                        }
                        keyHost.forceActiveFocus()
                    }
                    onItemDoubleClicked: idx => {
                        const entry = root.shownGridEntries[idx]
                        if (!entry)
                            return
                        if (entry.dir) {
                            root.enterSubdir(entry.path)
                        } else {
                            TrayService.openFiles([entry.path])
                            if (!TrayService.pinned)
                                TrayService.hide()
                        }
                    }
                    onItemToggleSelect: idx => {
                        root.gridIndex = idx
                        const entry = root.shownGridEntries[idx]
                        if (entry && !entry.missing) {
                            root.toggleSelectPath(entry.path)
                            root.selectAnchor = idx
                        }
                    }
                    onDragStateChanged: dragging => root.draggingOut = dragging
                    onFilesDropped: (urls, moveMode) => {
                        if (!root.activeCard)
                            return
                        if (root.activeCard.kind === "shelf")
                            TrayService.addToShelf(root.activeCard.id, urls)
                        else if (root.dirTrail.length > 0)
                            TrayService.transferToFolder(root.dirTrail[root.dirTrail.length - 1], urls, moveMode)
                    }
                }

                // ── 4. Bottom Dock: Selection Action Bar & 5s Undo Banner ──
                Column {
                    id: bottomDock
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    spacing: 6

                    // Selection Action Bar (appears only while >= 1 file is selected)
                    Rectangle {
                        visible: root.hasSelection
                        width: parent.width
                        height: 36
                        radius: Theme.r(12)
                        color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.08)
                        border.width: Theme.bw(1)
                        border.color: Qt.alpha(Theme.accent, 0.4)

                        // Left: count + All + Clear
                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 7

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 20
                                width: selCountLbl.implicitWidth + 12
                                radius: Theme.full(height)
                                color: Theme.accent

                                Text {
                                    id: selCountLbl
                                    anchors.centerIn: parent
                                    text: root.selectedList.length + " sel"
                                    color: Theme.onAccent
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "All"
                                color: allSelMa.containsMouse ? Theme.fg : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                MouseArea {
                                    id: allSelMa
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.selectAllVisible()
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰅖"
                                color: clrSelMa.containsMouse ? Theme.fg : Theme.fgFaint
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                MouseArea {
                                    id: clrSelMa
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.clearSelection()
                                }
                            }
                        }

                        // Right: Batch action pills (Drag handle, Copy, Drops, Send to, Taildrop, Remove/Trash)
                        Row {
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            // Multi-file drag handle pill (mouse convenience)
                            Rectangle {
                                id: batchDragPill
                                anchors.verticalCenter: parent.verticalCenter
                                height: 24
                                width: 26
                                radius: Theme.full(height)
                                color: batchDrag.active ? Theme.accent : Qt.alpha(Theme.fg, 0.09)
                                border.width: Theme.bw(1)
                                border.color: Theme.surfaceBorder

                                DragHandler {
                                    id: batchDrag
                                    target: null
                                    onActiveChanged: root.draggingOut = active
                                }
                                Drag.active: batchDrag.active
                                Drag.dragType: Drag.Automatic
                                Drag.supportedActions: Qt.CopyAction | Qt.MoveAction
                                Drag.mimeData: ({
                                    "text/uri-list": root.selectedList.map(TrayService.fileUrl).join("\r\n") + "\r\n"
                                })
                                Drag.hotSpot.x: width / 2
                                Drag.hotSpot.y: height / 2

                                Text {
                                    id: batchDragLbl
                                    anchors.centerIn: parent
                                    text: "󰇙"
                                    color: batchDrag.active ? Theme.onAccent : Theme.fgMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                }
                            }

                            // Primary action: Yank (`y`) — stages copy register + syncs URI clipboard
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 24
                                width: copyBtnLbl.implicitWidth + 16
                                radius: Theme.full(height)
                                color: copyBtnMa.containsMouse ? Qt.lighter(Theme.accent, 1.08) : Theme.accent

                                Accessible.role: Accessible.Button
                                Accessible.name: "Yank selected files"

                                Text {
                                    id: copyBtnLbl
                                    anchors.centerIn: parent
                                    text: "󰆏 Yank"
                                    color: Theme.onAccent
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                }
                                MouseArea {
                                    id: copyBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.triggerYankOrCut("copy")
                                }
                            }

                            // Cut (`x`) — stages move register
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 24
                                width: cutBtnLbl.implicitWidth + 14
                                radius: Theme.full(height)
                                color: cutBtnMa.containsMouse ? Qt.alpha(Theme.alert, 0.22) : Qt.alpha(Theme.fg, 0.09)
                                border.width: Theme.bw(1)
                                border.color: Theme.surfaceBorder

                                Accessible.role: Accessible.Button
                                Accessible.name: "Cut selected files to move"

                                Text {
                                    id: cutBtnLbl
                                    anchors.centerIn: parent
                                    text: "󰆐 Cut"
                                    color: Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                }
                                MouseArea {
                                    id: cutBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.triggerYankOrCut("cut")
                                }
                            }

                            // Stage to Drops (`d`) — hidden when already inside Drops
                            Rectangle {
                                visible: !(root.inView && root.activeCard && root.activeCard.id === "drops")
                                anchors.verticalCenter: parent.verticalCenter
                                height: 24
                                width: dropBtnLbl.implicitWidth + 14
                                radius: Theme.full(height)
                                color: dropBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.16) : Qt.alpha(Theme.fg, 0.09)
                                border.width: Theme.bw(1)
                                border.color: Theme.surfaceBorder

                                Accessible.role: Accessible.Button
                                Accessible.name: "Stage selected files in Drops"

                                Text {
                                    id: dropBtnLbl
                                    anchors.centerIn: parent
                                    text: "→ Drops"
                                    color: Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                }
                                MouseArea {
                                    id: dropBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.triggerStageDrops()
                                }
                            }

                            // Send to folder / shelf (`m`)
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 24
                                width: sendBtnLbl.implicitWidth + 14
                                radius: Theme.full(height)
                                color: sendBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.16) : Qt.alpha(Theme.fg, 0.09)
                                border.width: Theme.bw(1)
                                border.color: Theme.surfaceBorder

                                Accessible.role: Accessible.Button
                                Accessible.name: "Copy or move selected files to a folder or shelf"

                                Text {
                                    id: sendBtnLbl
                                    anchors.centerIn: parent
                                    text: "Send"
                                    color: Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                }
                                MouseArea {
                                    id: sendBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.openSendPopover()
                                }
                            }

                            // Taildrop (`t`)
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 24
                                width: tdBtnLbl.implicitWidth + 14
                                radius: Theme.full(height)
                                color: tdBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.16) : Qt.alpha(Theme.fg, 0.09)
                                border.width: Theme.bw(1)
                                border.color: Theme.surfaceBorder

                                Accessible.role: Accessible.Button
                                Accessible.name: "Send selected files via Taildrop"

                                Text {
                                    id: tdBtnLbl
                                    anchors.centerIn: parent
                                    text: "Taildrop"
                                    color: Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                }
                                MouseArea {
                                    id: tdBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.triggerTaildrop()
                                }
                            }

                            // Remove from shelf / Trash real files (`x`)
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 24
                                width: rmBtnLbl.implicitWidth + 14
                                radius: Theme.full(height)
                                readonly property bool isTrashArmed: root.armedKind === "trash"
                                color: isTrashArmed ? Theme.alert
                                    : rmBtnMa.containsMouse ? Qt.alpha(Theme.alert, 0.22) : Qt.alpha(Theme.fg, 0.09)
                                border.width: Theme.bw(1)
                                border.color: isTrashArmed ? Theme.alert : Theme.surfaceBorder

                                Accessible.role: Accessible.Button
                                Accessible.name: (root.inView && root.activeCard && root.activeCard.kind === "shelf")
                                    ? "Remove selected items from shelf" : "Move selected files to Trash"

                                Text {
                                    id: rmBtnLbl
                                    anchors.centerIn: parent
                                    text: parent.isTrashArmed ? "Confirm"
                                        : (root.inView && root.activeCard && root.activeCard.kind === "shelf") ? "Remove" : "Trash"
                                    color: parent.isTrashArmed ? Theme.onAlert : Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: parent.isTrashArmed ? Font.DemiBold : Font.Normal
                                }
                                MouseArea {
                                    id: rmBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.triggerRemoveOrTrash()
                                }
                            }
                        }
                    }

                    // Persistent Yazi-style Yank / Cut Register Bar (visible until pasted or cleared)
                    Rectangle {
                        id: clipBar
                        visible: TrayService.hasClipboard
                        width: parent.width
                        height: 30
                        radius: Theme.r(10)
                        readonly property bool isCut: TrayService.clipMode === "cut"
                        readonly property var dest: {
                            root.inView
                            root.activeCard
                            root.dirTrail
                            root.zone
                            root.folderIndex
                            root.shownCards
                            return root.pasteDestination()
                        }
                        color: isCut
                            ? Qt.alpha(Theme.alert, Theme.light ? 0.12 : 0.16)
                            : Qt.alpha(Theme.green, Theme.light ? 0.12 : 0.16)
                        border.width: Theme.bw(1)
                        border.color: isCut ? Qt.alpha(Theme.alert, 0.45) : Qt.alpha(Theme.green, 0.45)

                        Row {
                            anchors.left: parent.left
                            anchors.leftMargin: 8
                            anchors.right: clipBarRight.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 7

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 18
                                width: clipModeLbl.implicitWidth + 12
                                radius: Theme.full(height)
                                color: clipBar.isCut ? Theme.alert : Theme.green

                                Text {
                                    id: clipModeLbl
                                    anchors.centerIn: parent
                                    text: (clipBar.isCut ? "󰆐 " : "󰆏 ")
                                        + TrayService.clipPaths.length
                                        + (clipBar.isCut ? " cut" : " yanked")
                                    color: clipBar.isCut ? Theme.onAlert : Theme.onAccent
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(9.5)
                                    font.weight: Font.DemiBold
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(40, parent.width - clipModeLbl.implicitWidth - 20)
                                elide: Text.ElideMiddle
                                textFormat: Text.PlainText
                                text: {
                                    const list = TrayService.clipPaths
                                    if (!list || list.length === 0) return ""
                                    const first = TrayService.nameOf(list[0])
                                    return list.length === 1 ? first : (first + "  +" + (list.length - 1) + " more")
                                }
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10.5)
                            }
                        }

                        Row {
                            id: clipBarRight
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Rectangle {
                                visible: clipBar.dest !== null
                                anchors.verticalCenter: parent.verticalCenter
                                height: 22
                                width: pasteBtnLbl.implicitWidth + 14
                                radius: Theme.full(height)
                                color: clipBar.isCut
                                    ? (pasteBtnMa.containsMouse ? Qt.lighter(Theme.alert, 1.08) : Theme.alert)
                                    : (pasteBtnMa.containsMouse ? Qt.lighter(Theme.green, 1.08) : Theme.green)

                                Text {
                                    id: pasteBtnLbl
                                    anchors.centerIn: parent
                                    text: clipBar.dest
                                        ? ((clipBar.isCut ? "Move to " : "Paste in ") + clipBar.dest.name)
                                        : "Paste"
                                    color: clipBar.isCut ? Theme.onAlert : Theme.onAccent
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                }
                                MouseArea {
                                    id: pasteBtnMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.triggerPaste()
                                }
                            }

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 20
                                height: 20
                                radius: Theme.full(width)
                                color: clrClipMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : "transparent"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅖"
                                    color: clrClipMa.containsMouse ? Theme.fg : Theme.fgMuted
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(10)
                                }
                                MouseArea {
                                    id: clrClipMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: TrayService.clearClipboard(false)
                                }
                            }
                        }
                    }

                    // 5-second Undo pill
                    Rectangle {
                        visible: root.undoEntry !== null
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 26
                        width: undoRow.implicitWidth + 20
                        radius: Theme.full(height)
                        color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.12)
                        border.width: Theme.bw(1)
                        border.color: Theme.surfaceBorderStrong

                        Row {
                            id: undoRow
                            anchors.centerIn: parent
                            spacing: 8

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.undoEntry ? root.undoEntry.label : ""
                                color: Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Undo"
                                color: Theme.accent
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.DemiBold
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.performUndo()
                        }
                    }
                }

                // ── 5. Inline Popovers (Keyboard-Accessible) ───────────────
                // Dim scrim when a popover is open (matches flush edge square corners cleanly)
                Rectangle {
                    z: 20
                    visible: root.popover !== ""
                    anchors.fill: parent
                    anchors.margins: -14
                    readonly property real cr: Theme.r(UserSettings.cornerRadius)
                    topLeftRadius: frame.flush && (frame.position === "top" || frame.position === "left") ? 0 : cr
                    topRightRadius: frame.flush && (frame.position === "top" || frame.position === "right") ? 0 : cr
                    bottomLeftRadius: frame.flush && (frame.position === "bottom" || frame.position === "left") ? 0 : cr
                    bottomRightRadius: frame.flush && (frame.position === "bottom" || frame.position === "right") ? 0 : cr
                    color: Qt.alpha("#000000", Theme.light ? 0.18 : 0.42)

                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.closePopover()
                    }
                }

                // 5a. Add Folder / New Shelf Popover (`+` / `n`)
                Rectangle {
                    id: addPopover
                    z: 25
                    visible: root.popover === "add"
                    anchors.centerIn: parent
                    width: Math.min(360, parent.width - 24)
                    height: addCol.implicitHeight + 24
                    radius: Theme.r(16)
                    color: Theme.surfaceBg
                    border.width: Theme.bw(1)
                    border.color: Theme.surfaceBorderStrong

                    MouseArea { anchors.fill: parent }

                    Column {
                        id: addCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        spacing: 10

                        // Mode tabs: Pin Folder | New Shelf (`Tab` toggles)
                        Row {
                            spacing: 6

                            Repeater {
                                model: [{ id: "folder", label: "Pin Folder" }, { id: "shelf", label: "New Drop Shelf" }]
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool on: root.addMode === modelData.id
                                    height: 24
                                    width: modeLbl.implicitWidth + 20
                                    radius: Theme.full(height)
                                    color: on ? Theme.accent : Qt.alpha(Theme.fg, 0.08)

                                    Text {
                                        id: modeLbl
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: on ? Theme.onAccent : Theme.fgMuted
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: on ? Font.DemiBold : Font.Normal
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.addMode = modelData.id
                                            Qt.callLater(() => {
                                                if (modelData.id === "folder")
                                                    addPathInput.forceActiveFocus()
                                                else
                                                    addNameInput.forceActiveFocus()
                                            })
                                        }
                                    }
                                }
                            }
                        }

                        // Pin Folder body
                        Column {
                            visible: root.addMode === "folder"
                            width: parent.width
                            spacing: 8

                            Rectangle {
                                width: parent.width
                                height: 30
                                radius: Theme.r(8)
                                color: Theme.surfaceRecessed
                                border.width: Theme.bw(1)
                                border.color: addPathInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                                TextInput {
                                    id: addPathInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: Text.AlignVCenter
                                    clip: true
                                    color: Theme.fg
                                    selectionColor: Qt.alpha(Theme.accent, 0.35)
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)

                                    onTextChanged: {
                                        root.addSuggestIndex = 0
                                        root.addSuggestPicked = false
                                        TrayService.requestDirComplete(text)
                                    }

                                    function applyCompletion(item) {
                                        if (!item)
                                            return
                                        const filled = item.display + (item.display.endsWith("/") ? "" : "/")
                                        text = filled
                                        cursorPosition = text.length
                                        Sounds.play("slide")
                                    }

                                    Keys.onPressed: event => {
                                        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                                        const typing = text.trim() !== ""
                                        const comps = (TrayService.dirCompletions || []).slice(0, 6)
                                        const list = typing ? comps : root.unpinnedSuggestions

                                        if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (!typing || comps.length === 0))) {
                                            root.addMode = "shelf"
                                            Qt.callLater(() => addNameInput.forceActiveFocus())
                                            event.accepted = true
                                        } else if (event.key === Qt.Key_Tab && typing && comps.length > 0) {
                                            const item = comps[Math.min(root.addSuggestIndex, comps.length - 1)]
                                            applyCompletion(item)
                                            event.accepted = true
                                        } else if (ctrl && event.key === Qt.Key_Space && typing && comps.length > 0) {
                                            const item = comps[Math.min(root.addSuggestIndex, comps.length - 1)]
                                            applyCompletion(item)
                                            event.accepted = true
                                        } else if (event.key === Qt.Key_Escape) {
                                            root.closePopover()
                                            event.accepted = true
                                        } else if ((event.key === Qt.Key_Down || (ctrl && event.key === Qt.Key_J)) && list.length > 0) {
                                            root.addSuggestIndex = (root.addSuggestIndex + 1) % list.length
                                            root.addSuggestPicked = true
                                            Sounds.play("slide")
                                            event.accepted = true
                                        } else if ((event.key === Qt.Key_Up || (ctrl && event.key === Qt.Key_K)) && list.length > 0) {
                                            root.addSuggestIndex = (root.addSuggestIndex - 1 + list.length) % list.length
                                            root.addSuggestPicked = true
                                            Sounds.play("slide")
                                            event.accepted = true
                                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                            const raw = text.trim()
                                            if (typing) {
                                                if (comps.length > 0 && (root.addSuggestPicked || !raw.endsWith("/"))) {
                                                    const chosen = comps[Math.min(root.addSuggestIndex, comps.length - 1)]
                                                    TrayService.pinFolder(chosen.path, chosen.name)
                                                    root.closePopover()
                                                } else {
                                                    const resolved = (raw.startsWith("/") || raw.startsWith("~"))
                                                        ? raw : (TrayService.home + "/" + raw)
                                                    TrayService.pinFolder(resolved, "")
                                                    root.closePopover()
                                                }
                                            } else if (root.unpinnedSuggestions.length > 0) {
                                                const s = root.unpinnedSuggestions[Math.min(root.addSuggestIndex, root.unpinnedSuggestions.length - 1)]
                                                TrayService.pinFolder(s.path, s.name)
                                                root.closePopover()
                                            }
                                            event.accepted = true
                                        }
                                    }
                                }

                                Text {
                                    visible: addPathInput.text === ""
                                    anchors.left: parent.left
                                    anchors.leftMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Path (e.g. ~/Projects)"
                                    color: Theme.fgFaint
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                }
                            }

                            // Live directory autosuggestions while typing
                            Column {
                                visible: addPathInput.text.trim() !== "" && TrayService.dirCompletions.length > 0
                                width: parent.width
                                spacing: 2

                                Repeater {
                                    model: TrayService.dirCompletions.slice(0, 6)
                                    delegate: Rectangle {
                                        required property int index
                                        required property var modelData
                                        readonly property bool hi: root.addSuggestIndex === index
                                        width: parent.width
                                        height: 24
                                        radius: Theme.r(7)
                                        color: hi ? Qt.alpha(Theme.accent, 0.22)
                                            : compMa.containsMouse ? Qt.alpha(Theme.fg, 0.09) : "transparent"
                                        border.width: hi ? Theme.bw(1) : 0
                                        border.color: Theme.accent

                                        Row {
                                            anchors.left: parent.left
                                            anchors.leftMargin: 8
                                            anchors.right: pinnedBadge.visible ? pinnedBadge.left : parent.right
                                            anchors.rightMargin: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            spacing: 6

                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "󰉋"
                                                color: hi ? Theme.accent : Theme.fgMuted
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(11)
                                            }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: Math.min(implicitWidth, parent.width - 20)
                                                text: modelData.display
                                                elide: Text.ElideLeft
                                                color: Theme.fg
                                                font.family: Theme.fontFamilySans
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: hi ? Font.DemiBold : Font.Normal
                                            }
                                        }

                                        Text {
                                            id: pinnedBadge
                                            visible: modelData.pinned === true
                                            anchors.right: parent.right
                                            anchors.rightMargin: 8
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "pinned"
                                            color: Theme.fgFaint
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(9)
                                        }

                                        MouseArea {
                                            id: compMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                TrayService.pinFolder(modelData.path, modelData.name)
                                                root.closePopover()
                                            }
                                        }
                                    }
                                }
                            }

                            // Quick suggestions for unpinned standard directories (when input is empty)
                            Flow {
                                visible: addPathInput.text.trim() === "" && root.unpinnedSuggestions.length > 0
                                width: parent.width
                                spacing: 6

                                Repeater {
                                    model: root.unpinnedSuggestions
                                    delegate: Rectangle {
                                        required property int index
                                        required property var modelData
                                        readonly property bool hi: addPathInput.text.trim() === "" && root.addSuggestIndex === index
                                        height: 24
                                        width: sugLbl.implicitWidth + 16
                                        radius: Theme.full(height)
                                        color: hi ? Qt.alpha(Theme.accent, 0.22)
                                            : sugMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                                        border.width: Theme.bw(1)
                                        border.color: hi ? Theme.accent : Theme.surfaceBorder

                                        Text {
                                            id: sugLbl
                                            anchors.centerIn: parent
                                            text: "󰉋 " + modelData.name
                                            color: Theme.fg
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(10)
                                        }
                                        MouseArea {
                                            id: sugMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                TrayService.pinFolder(modelData.path, modelData.name)
                                                root.closePopover()
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // New Drop Shelf body
                        Column {
                            visible: root.addMode === "shelf"
                            width: parent.width
                            spacing: 8

                            Rectangle {
                                width: parent.width
                                height: 30
                                radius: Theme.r(8)
                                color: Theme.surfaceRecessed
                                border.width: Theme.bw(1)
                                border.color: addNameInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                                TextInput {
                                    id: addNameInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: Text.AlignVCenter
                                    clip: true
                                    color: Theme.fg
                                    selectionColor: Qt.alpha(Theme.accent, 0.35)
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)

                                    Keys.onPressed: event => {
                                        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                                            root.addMode = "folder"
                                            Qt.callLater(() => addPathInput.forceActiveFocus())
                                            event.accepted = true
                                        } else if (event.key === Qt.Key_Escape) {
                                            root.closePopover()
                                            event.accepted = true
                                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                            if (text.trim() !== "") {
                                                TrayService.createShelf(text.trim())
                                                root.closePopover()
                                            }
                                            event.accepted = true
                                        }
                                    }
                                }

                                Text {
                                    visible: addNameInput.text === ""
                                    anchors.left: parent.left
                                    anchors.leftMargin: 10
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Shelf name (e.g. References, Handoff)"
                                    color: Theme.fgFaint
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                }
                            }
                        }
                    }
                }

                // 5b. Send-to Target Picker Popover (`m`) — 1-keystroke keyboard transfer!
                Rectangle {
                    id: sendPopover
                    z: 25
                    visible: root.popover === "send"
                    anchors.centerIn: parent
                    width: Math.min(320, parent.width - 24)
                    height: sendCol.implicitHeight + 24
                    radius: Theme.r(16)
                    color: Theme.surfaceBg
                    border.width: Theme.bw(1)
                    border.color: Theme.surfaceBorderStrong

                    MouseArea { anchors.fill: parent }

                    Item {
                        id: sendKeyHost
                        Keys.onPressed: event => {
                            if (root.popover !== "send")
                                return
                            const k = event.key
                            const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                            const move = root.sendMoveMode || shift
                            if (k === Qt.Key_Escape) {
                                root.closePopover()
                                event.accepted = true
                            } else if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
                                root.sendMoveMode = !root.sendMoveMode
                                Sounds.play("toggle")
                                event.accepted = true
                            } else if (k === Qt.Key_Up || k === Qt.Key_K) {
                                root.sendTargetIndex = (root.sendTargetIndex - 1 + root.allCards.length) % Math.max(1, root.allCards.length)
                                Sounds.play("slide")
                                event.accepted = true
                            } else if (k === Qt.Key_Down || k === Qt.Key_J) {
                                root.sendTargetIndex = (root.sendTargetIndex + 1) % Math.max(1, root.allCards.length)
                                Sounds.play("slide")
                                event.accepted = true
                            } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                                root.executeSendToTarget(root.allCards[root.sendTargetIndex], move)
                                event.accepted = true
                            } else if (k >= Qt.Key_1 && k <= Qt.Key_9) {
                                const idx = k - Qt.Key_1
                                if (idx < root.allCards.length) {
                                    root.executeSendToTarget(root.allCards[idx], move)
                                    event.accepted = true
                                }
                            }
                        }
                    }

                    Column {
                        id: sendCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        spacing: 6

                        Text {
                            text: root.sendMoveMode
                                ? "Move to folder"
                                : "Copy / stage to…"
                            color: root.sendMoveMode ? Theme.accent : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: Font.DemiBold
                        }

                        Repeater {
                            model: root.allCards
                            delegate: Rectangle {
                                required property int index
                                required property var modelData
                                readonly property bool sel: root.sendTargetIndex === index
                                width: sendCol.width
                                height: 28
                                radius: Theme.r(8)
                                color: sel ? Qt.alpha(Theme.accent, 0.22)
                                    : sendRowMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent"
                                border.width: sel ? Theme.bw(1) : 0
                                border.color: Theme.accent

                                Row {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 8

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: index < 9 ? String(index + 1) : "·"
                                        color: sel ? Theme.accent : Theme.fgFaint
                                        font.family: Theme.fontFamilyNum
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.kind === "shelf" ? "󰆓" : "󰉋"
                                        color: modelData.kind === "shelf" ? Theme.accent : Theme.fgMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(12)
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.name
                                        color: Theme.fg
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: sel ? Font.DemiBold : Font.Normal
                                    }
                                }

                                MouseArea {
                                    id: sendRowMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: mouse => root.executeSendToTarget(modelData, (mouse.modifiers & Qt.ShiftModifier) !== 0)
                                }
                            }
                        }
                    }
                }

                // 5c. Sort & Options Popover (gear button)
                Rectangle {
                    id: sortPopover
                    z: 25
                    visible: root.popover === "sort"
                    anchors.right: parent.right
                    anchors.top: topBar.bottom
                    anchors.topMargin: 6
                    width: 190
                    height: sortCol.implicitHeight + 16
                    radius: Theme.r(12)
                    color: Theme.surfaceBg
                    border.width: Theme.bw(1)
                    border.color: Theme.surfaceBorderStrong

                    MouseArea { anchors.fill: parent }

                    Item {
                        id: sortKeyHost
                        Keys.onPressed: event => {
                            if (root.popover !== "sort")
                                return
                            if (event.key === Qt.Key_Escape) {
                                root.closePopover()
                                event.accepted = true
                            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) {
                                root.sortMenuIndex = (root.sortMenuIndex - 1 + TraySort.MODES.length) % TraySort.MODES.length
                                Sounds.play("slide")
                                event.accepted = true
                            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_J) {
                                root.sortMenuIndex = (root.sortMenuIndex + 1) % TraySort.MODES.length
                                Sounds.play("slide")
                                event.accepted = true
                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                root.sortIndex = root.sortMenuIndex
                                root.showStatus("Sort: " + TraySort.MODES[root.sortIndex].label, false)
                                root.closePopover()
                                event.accepted = true
                            } else if (event.key === Qt.Key_R && event.modifiers === Qt.NoModifier) {
                                TrayService.scanAll()
                                if (root.inView && root.activeCard.kind === "folder" && root.dirTrail.length > 0)
                                    TrayService.listDir(root.dirTrail[root.dirTrail.length - 1])
                                root.showStatus("Refreshed", false)
                                root.closePopover()
                                event.accepted = true
                            } else if (event.key === Qt.Key_C && event.modifiers === Qt.NoModifier && TrayService.dropsCount > 0) {
                                const prev = TrayService.clearShelf("drops")
                                if (prev.length > 0)
                                    root.pushUndo({ kind: "shelfItems", shelfId: "drops", items: prev, label: "Cleared Drops" })
                                root.closePopover()
                                event.accepted = true
                            }
                        }
                    }

                    Column {
                        id: sortCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 8
                        spacing: 3

                        Text {
                            leftPadding: 6
                            text: "Sort folder files by"
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }

                        Repeater {
                            model: TraySort.MODES
                            delegate: Rectangle {
                                required property int index
                                required property var modelData
                                readonly property bool active: root.sortIndex === index
                                readonly property bool focused: root.sortMenuIndex === index
                                width: sortCol.width
                                height: 24
                                radius: Theme.r(7)
                                color: focused ? Qt.alpha(Theme.accent, 0.20)
                                    : sortOptMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent"

                                Text {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label.charAt(0).toUpperCase() + modelData.label.slice(1)
                                    color: active ? Theme.accent : Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: active ? Font.DemiBold : Font.Normal
                                }
                                Text {
                                    visible: active
                                    anchors.right: parent.right
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "󰄬"
                                    color: Theme.accent
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                }
                                MouseArea {
                                    id: sortOptMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.sortIndex = index
                                        Sounds.play("toggle")
                                        root.showStatus("Sort: " + modelData.label, false)
                                        root.closePopover()
                                    }
                                }
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 1
                            color: Theme.surfaceBorder
                        }

                        Rectangle {
                            width: sortCol.width
                            height: 24
                            radius: Theme.r(7)
                            color: refreshOptMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent"
                            Text {
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰑐  Refresh folders"
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                            }
                            MouseArea {
                                id: refreshOptMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    TrayService.scanAll()
                                    if (root.inView && root.activeCard.kind === "folder" && root.dirTrail.length > 0)
                                        TrayService.listDir(root.dirTrail[root.dirTrail.length - 1])
                                    root.showStatus("Refreshed", false)
                                    root.closePopover()
                                }
                            }
                        }

                        Rectangle {
                            visible: TrayService.dropsCount > 0
                            width: sortCol.width
                            height: 24
                            radius: Theme.r(7)
                            color: clearDropsMa.containsMouse ? Qt.alpha(Theme.alert, 0.16) : "transparent"
                            Text {
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰆴  Clear Drops (" + TrayService.dropsCount + ")"
                                color: Theme.alert
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                            }
                            MouseArea {
                                id: clearDropsMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    const prev = TrayService.clearShelf("drops")
                                    if (prev.length > 0)
                                        root.pushUndo({ kind: "shelfItems", shelfId: "drops", items: prev, label: "Cleared Drops" })
                                    root.closePopover()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
