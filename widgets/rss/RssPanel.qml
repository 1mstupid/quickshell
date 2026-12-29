import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"
import "../common"

// Compact, keyboard-first, Feedly-inspired RSS reader overlay panel backed by Miniflux.
// Features Today / Read Later / Annotated / Timeline views, collapsible grouped feeds
// sidebar with unread counts & favicons, compact article cards, a vertical Timeline view
// (Day / Week / Month), an in-panel Reader & Annotation drawer, and multi-feed Add popover.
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "rss"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-rss"

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property bool isSideEdge: UserSettings.rssPos === "left" || UserSettings.rssPos === "right"
    readonly property real panelW: Math.min(screenW - 40, isSideEdge ? 520 : 840)
    readonly property real panelH: Math.min(screenH - 88, isSideEdge ? 660 : 530)

    // 0 = closed, 1 = open
    property real t: 0

    // Navigation & view state.
    property string activeView: "today"       // "today" | "readLater" | "annotated" | "timeline" | "feed" | "category"
    property string displayMode: "cards"      // "cards" | "timeline"
    property string timelineRange: "week"     // "day" | "week" | "month"
    property int activeFeedId: 0
    property int activeCategoryId: 0
    property string activeTitle: "Today"
    property bool unreadOnly: false
    property string searchQuery: ""
    property bool sidebarOpen: true
    property string focusedPane: "list"       // "sidebar" | "list"
    property int selectedIndex: 0
    property int selectedEntryId: 0
    property int readerEntryId: 0
    property var collapsedCategories: ({})
    property int armedMarkFeedId: 0
    property string armedMarkFeedTitle: ""

    readonly property bool anyTextInputActive:
        searchInput.activeFocus || readerDrawer.textInputActive || addFeedPopover.textInputActive

    readonly property string syncStatusText: {
        if (RssService.loading || RssService.refreshingFeeds || RssService.loadingScope)
            return "Syncing…"
        if (RssService.configured && !RssService.online && !RssService.loading)
            return "Offline"
        return ""
    }

    readonly property string emptyStateText: {
        if (RssService.loading || RssService.loadingScope)
            return "Syncing feeds…"
        if (searchQuery.trim() !== "")
            return "No matching entries"
        if (activeView === "readLater")
            return "No saved articles"
        if (activeView === "annotated")
            return "No annotated articles"
        return "All caught up"
    }

    readonly property string emptyStateGlyph: {
        if (RssService.loading || RssService.loadingScope)
            return "󰑐"
        if (searchQuery.trim() !== "")
            return "󰍉"
        if (activeView === "readLater")
            return "󰃃"
        if (activeView === "annotated")
            return "󰠮"
        return "󰄬"
    }

    readonly property var visibleEntries: {
        RssService.revision
        const baseView = (activeView === "timeline" || (displayMode === "timeline" && activeView === "today"))
            ? "all"
            : activeView
        return RssService.filteredEntries(
            baseView,
            activeView === "feed" ? activeFeedId : 0,
            activeView === "category" ? activeCategoryId : 0,
            unreadOnly,
            searchQuery
        )
    }

    readonly property var navigableEntries:
        displayMode === "timeline" ? timelineView.timelineEntries : visibleEntries

    readonly property var readerEntry: {
        RssService.revision
        return readerEntryId > 0 ? RssService.entryById(readerEntryId) : null
    }

    onFocusedPaneChanged: disarmMarkRead()
    onActiveViewChanged: disarmMarkRead()
    onActiveFeedIdChanged: disarmMarkRead()
    onActiveCategoryIdChanged: disarmMarkRead()
    onReaderEntryIdChanged: disarmMarkRead()

    onNavigableEntriesChanged: {
        const list = navigableEntries
        if (list.length === 0) {
            selectedIndex = 0
            selectedEntryId = 0
            return
        }
        if (selectedEntryId > 0) {
            for (let i = 0; i < list.length; i++) {
                if (Number(list[i].id) === selectedEntryId) {
                    if (selectedIndex !== i) {
                        selectedIndex = i
                        Qt.callLater(() => {
                            if (root.displayMode === "timeline")
                                timelineView.ensureVisible(root.selectedIndex)
                            else
                                cardList.ensureVisible(root.selectedIndex)
                        })
                    }
                    return
                }
            }
        }
        selectedIndex = Math.max(0, Math.min(list.length - 1, selectedIndex))
        selectedEntryId = Number(list[selectedIndex].id) || 0
    }

    function disarmMarkRead() {
        if (armedMarkFeedId === 0 && armedMarkFeedTitle === "")
            return
        armedMarkFeedId = 0
        armedMarkFeedTitle = ""
        markReadArmTimer.stop()
    }

    function markFeedReadTarget() {
        if (focusedPane === "sidebar" && readerEntryId === 0)
            return sidebar.focusedFeed()
        if (activeView === "feed" && activeFeedId > 0)
            return { id: activeFeedId, title: activeTitle }
        return null
    }

    function setSelectedIndex(idx) {
        const list = navigableEntries
        if (list.length === 0) {
            selectedIndex = 0
            selectedEntryId = 0
            return
        }
        const clamped = Math.max(0, Math.min(list.length - 1, idx))
        selectedIndex = clamped
        selectedEntryId = Number(list[clamped].id) || 0
    }

    function resetSelection() {
        selectedIndex = 0
        selectedEntryId = 0
    }

    function reclaimFocus() {
        keyHost.forceActiveFocus()
        Qt.callLater(() => keyHost.forceActiveFocus())
    }

    function currentEntry() {
        if (readerEntry)
            return readerEntry
        const list = navigableEntries
        if (selectedIndex >= 0 && selectedIndex < list.length)
            return list[selectedIndex]
        return null
    }

    function selectNavView(viewKey) {
        disarmMarkRead()
        resetSelection()
        readerEntryId = 0
        activeFeedId = 0
        activeCategoryId = 0
        focusedPane = "list"
        if (viewKey === "timeline") {
            activeView = "timeline"
            displayMode = "timeline"
            activeTitle = "Timeline"
        } else if (viewKey === "readLater" || viewKey === "readlater") {
            activeView = "readLater"
            displayMode = "cards"
            activeTitle = "Read Later"
        } else if (viewKey === "annotated") {
            activeView = "annotated"
            displayMode = "cards"
            activeTitle = "Annotated"
        } else {
            activeView = "today"
            displayMode = "cards"
            activeTitle = "Today"
        }
        Sounds.play("slide")
    }

    function selectFeedView(feedId, title) {
        disarmMarkRead()
        resetSelection()
        readerEntryId = 0
        activeView = "feed"
        activeFeedId = feedId
        activeCategoryId = 0
        activeTitle = title
        focusedPane = "list"
        RssService.fetchFeedEntries(feedId)
        Sounds.play("slide")
    }

    function selectCategoryView(categoryId, title) {
        disarmMarkRead()
        resetSelection()
        readerEntryId = 0
        activeView = "category"
        activeCategoryId = categoryId
        activeFeedId = 0
        activeTitle = title
        focusedPane = "list"
        RssService.fetchCategoryEntries(categoryId)
        Sounds.play("slide")
    }

    function toggleCategoryCollapse(categoryId) {
        const key = String(categoryId)
        const next = Object.assign({}, collapsedCategories)
        next[key] = !next[key]
        collapsedCategories = next
        Sounds.play("slide")
    }

    function openEntryReader(entry, openNoteImmediately) {
        if (!entry)
            return
        disarmMarkRead()
        selectedEntryId = Number(entry.id) || 0
        readerEntryId = entry.id
        if (entry.status !== "read")
            RssService.setEntryRead(entry.id, true)
        Sounds.play("page")
        if (openNoteImmediately)
            Qt.callLater(() => readerDrawer.openNoteEditor())
    }

    function moveListCursor(delta) {
        const list = navigableEntries
        if (list.length === 0)
            return
        setSelectedIndex(selectedIndex + delta)
        if (displayMode === "timeline")
            timelineView.ensureVisible(selectedIndex)
        else
            cardList.ensureVisible(selectedIndex)
        Sounds.play("slide")
    }

    function openPanel() {
        if (FocusMode.active)
            return
        if (!PillState.claim("rss"))
            return
        Sounds.play("open")
        visible = true
        reclaimFocus()
        if (RssService.configured && (RssService.lastSyncMs === 0 || (Date.now() - RssService.lastSyncMs) > 600000))
            RssService.refresh()
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closePanel(silent) {
        if (!visible)
            return
        disarmMarkRead()
        addFeedPopover.active = false
        searchInput.focus = false
        if (!silent)
            Sounds.play("close")
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    Timer {
        id: markReadArmTimer
        interval: 3000
        onTriggered: root.disarmMarkRead()
    }

    function togglePanel() {
        if (visible && t > 0.5)
            closePanel()
        else
            openPanel()
    }

    // qs ipc call rss toggle | openView <today|readLater|annotated|timeline> | refresh
    IpcHandler {
        target: "rss"
        function toggle(): void { root.togglePanel() }
        function openView(view: string): void {
            root.selectNavView(view)
            if (!root.visible || root.t < 0.5)
                root.openPanel()
        }
        function refresh(): void { RssService.refresh() }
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
                if (PillState.owner === "rss")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: RssService
        function onOpenRequested(view) {
            if (view)
                root.selectNavView(view)
            if (!root.visible || root.t < 0.5)
                root.openPanel()
            else
                root.reclaimFocus()
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "rss" && root.visible)
                root.closePanel()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                root.closePanel()
        }
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active && root.visible)
                root.closePanel()
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: root.closePanel()
    }

    PanelFrame {
        id: frame
        position: UserSettings.rssPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: event => {
                if (root.anyTextInputActive)
                    return
                if (root.armedMarkFeedId > 0) {
                    root.disarmMarkRead()
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (addFeedPopover.active) {
                    addFeedPopover.close()
                    event.accepted = true
                    return
                }
                if (root.readerEntryId > 0) {
                    root.readerEntryId = 0
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (root.searchQuery !== "") {
                    root.resetSelection()
                    root.searchQuery = ""
                    searchInput.text = ""
                    event.accepted = true
                    return
                }
                if (root.focusedPane === "sidebar") {
                    root.focusedPane = "list"
                    event.accepted = true
                    return
                }
                root.closePanel()
                event.accepted = true
            }

            Keys.onPressed: event => {
                if (root.anyTextInputActive)
                    return
                if (addFeedPopover.active)
                    return

                const k = event.key
                const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                const isBareModifier = k === Qt.Key_Shift || k === Qt.Key_Control
                    || k === Qt.Key_Alt || k === Qt.Key_Meta

                if (!isBareModifier && !(k === Qt.Key_M && shift && !ctrl) && root.armedMarkFeedId > 0)
                    root.disarmMarkRead()

                if (!shift && !ctrl) {
                    if (k === Qt.Key_1) { root.selectNavView("today"); event.accepted = true; return }
                    if (k === Qt.Key_2) { root.selectNavView("readLater"); event.accepted = true; return }
                    if (k === Qt.Key_3) { root.selectNavView("annotated"); event.accepted = true; return }
                    if (k === Qt.Key_4) { root.selectNavView("timeline"); event.accepted = true; return }
                }

                if (k === Qt.Key_Slash || (ctrl && k === Qt.Key_F)) {
                    root.readerEntryId = 0
                    searchInput.forceActiveFocus()
                    event.accepted = true
                    return
                }

                if (k === Qt.Key_A && !ctrl) {
                    addFeedPopover.open()
                    event.accepted = true
                    return
                }

                if (k === Qt.Key_R && !ctrl) {
                    if (shift)
                        RssService.refreshFeeds()
                    else
                        RssService.refresh()
                    Sounds.play("apply")
                    event.accepted = true
                    return
                }

                if (k === Qt.Key_B && !ctrl && !shift) {
                    root.sidebarOpen = !root.sidebarOpen
                    if (!root.sidebarOpen && root.focusedPane === "sidebar")
                        root.focusedPane = "list"
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }

                if (k === Qt.Key_V && !ctrl && !shift) {
                    root.readerEntryId = 0
                    root.resetSelection()
                    root.displayMode = root.displayMode === "timeline" ? "cards" : "timeline"
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }

                if (k === Qt.Key_U && !ctrl && !shift) {
                    root.resetSelection()
                    root.unreadOnly = !root.unreadOnly
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }

                if (root.displayMode === "timeline" && root.readerEntryId === 0 && !ctrl && !shift) {
                    if (k === Qt.Key_D) { root.resetSelection(); root.timelineRange = "day"; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_W) { root.resetSelection(); root.timelineRange = "week"; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_M) { root.resetSelection(); root.timelineRange = "month"; Sounds.play("slide"); event.accepted = true; return }
                }

                if (k === Qt.Key_M && shift && !ctrl) {
                    const target = root.markFeedReadTarget()
                    if (!target) {
                        root.disarmMarkRead()
                        event.accepted = true
                        return
                    }
                    if (root.armedMarkFeedId === target.id) {
                        root.disarmMarkRead()
                        RssService.markFeedRead(target.id)
                        Sounds.play("done")
                    } else {
                        root.armedMarkFeedId = target.id
                        root.armedMarkFeedTitle = target.title
                        markReadArmTimer.restart()
                        Sounds.play("slide")
                    }
                    event.accepted = true
                    return
                }

                const canActOnEntry = root.readerEntryId > 0 || root.focusedPane === "list"
                const cur = canActOnEntry ? root.currentEntry() : null
                if (k === Qt.Key_S && !ctrl && !shift && cur) {
                    RssService.toggleStarred(cur.id)
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_N && !ctrl && !shift && cur) {
                    if (root.readerEntryId > 0)
                        readerDrawer.openNoteEditor()
                    else
                        root.openEntryReader(cur, true)
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_O && !ctrl && !shift && cur && cur.url) {
                    RssService.openExternal(cur.url)
                    Sounds.play("launch")
                    root.closePanel(true)
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_P && !ctrl && !shift && cur && cur.url) {
                    RssService.playInMpv(cur.url)
                    Sounds.play("launch")
                    root.closePanel(true)
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_Y && !shift && cur) {
                    RssService.copyUrl(cur.url)
                    Sounds.play("apply")
                    event.accepted = true
                    return
                }

                if (root.readerEntryId > 0) {
                    if (k === Qt.Key_J || k === Qt.Key_Down) { readerDrawer.scrollBy(60); event.accepted = true; return }
                    if (k === Qt.Key_K || k === Qt.Key_Up) { readerDrawer.scrollBy(-60); event.accepted = true; return }
                    if (k === Qt.Key_PageDown) { readerDrawer.scrollBy(220); event.accepted = true; return }
                    if (k === Qt.Key_PageUp) { readerDrawer.scrollBy(-220); event.accepted = true; return }
                    if (k === Qt.Key_Space && cur) { RssService.toggleEntryRead(cur.id); Sounds.play("toggle"); event.accepted = true; return }
                    if (k === Qt.Key_Backspace || k === Qt.Key_H || k === Qt.Key_Left) {
                        root.readerEntryId = 0
                        Sounds.play("slide")
                        event.accepted = true
                        return
                    }
                    return
                }

                if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
                    if (!root.sidebarOpen)
                        root.sidebarOpen = true
                    root.focusedPane = root.focusedPane === "sidebar" ? "list" : "sidebar"
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_H || k === Qt.Key_Left) {
                    if (!root.sidebarOpen)
                        root.sidebarOpen = true
                    root.focusedPane = "sidebar"
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_L || k === Qt.Key_Right) {
                    root.focusedPane = "list"
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }

                if (root.focusedPane === "sidebar") {
                    if (k === Qt.Key_J || k === Qt.Key_Down) { sidebar.moveCursor(1); event.accepted = true; return }
                    if (k === Qt.Key_K || k === Qt.Key_Up) { sidebar.moveCursor(-1); event.accepted = true; return }
                    if (k === Qt.Key_Space) { sidebar.toggleCurrentCollapse(); event.accepted = true; return }
                    if (k === Qt.Key_Return || k === Qt.Key_Enter) { sidebar.activateCurrent(); event.accepted = true; return }
                    return
                }

                if (k === Qt.Key_J || k === Qt.Key_Down) { root.moveListCursor(1); event.accepted = true; return }
                if (k === Qt.Key_K || k === Qt.Key_Up) { root.moveListCursor(-1); event.accepted = true; return }
                if (k === Qt.Key_G && !shift) { root.setSelectedIndex(0); root.moveListCursor(0); event.accepted = true; return }
                if (k === Qt.Key_G && shift) {
                    root.setSelectedIndex(Math.max(0, root.navigableEntries.length - 1))
                    root.moveListCursor(0)
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_Space && cur) {
                    RssService.toggleEntryRead(cur.id)
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }
                if ((k === Qt.Key_Return || k === Qt.Key_Enter) && cur) {
                    root.openEntryReader(cur, false)
                    event.accepted = true
                    return
                }
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8

                // ── Collapsible Grouped Feeds Sidebar (182px) ───────────────
                RssSidebar {
                    id: sidebar
                    visible: root.sidebarOpen
                    Layout.preferredWidth: 182
                    Layout.fillHeight: true
                    focusedPane: root.focusedPane === "sidebar" && root.readerEntryId === 0
                    activeView: root.activeView
                    activeFeedId: root.activeFeedId
                    activeCategoryId: root.activeCategoryId
                    collapsedMap: root.collapsedCategories

                    onCursorIndexChanged: root.disarmMarkRead()
                    onSelectCategory: (cid, title) => root.selectCategoryView(cid, title)
                    onSelectFeed: (fid, title) => root.selectFeedView(fid, title)
                    onToggleCollapse: cid => root.toggleCategoryCollapse(cid)
                    onMarkFeedReadRequested: fid => RssService.markFeedRead(fid)
                    onAddFeedRequested: addFeedPopover.open()
                    onPaneActivated: root.focusedPane = "sidebar"
                }

                // ── Main Stage ──────────────────────────────────────────────
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 7

                        // Compact Header bar: Title + count + sync status + Unread indicator + Cards/Timeline switcher + Search.
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Text {
                                text: root.activeTitle
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                Layout.maximumWidth: root.isSideEdge ? 120 : 210
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Bold
                                color: Theme.fg
                            }

                            Text {
                                text: String(root.navigableEntries.length)
                                font.family: Theme.fontFamilyNum
                                font.features: ({ "tnum": 1 })
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                                color: Theme.fgFaint
                            }

                            Text {
                                visible: root.syncStatusText !== ""
                                text: root.syncStatusText
                                textFormat: Text.PlainText
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                                color: root.syncStatusText === "Offline" ? Theme.alert : Theme.fgFaint
                            }

                            Item { Layout.fillWidth: true }

                            // Compact Unread active indicator badge.
                            Rectangle {
                                visible: root.unreadOnly
                                width: unreadLbl.implicitWidth + 14
                                height: 22
                                radius: Theme.r(7)
                                color: Qt.alpha(Theme.accent, 0.18)
                                border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
                                border.color: Theme.accent

                                Text {
                                    id: unreadLbl
                                    anchors.centerIn: parent
                                    text: "Unread"
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                    color: Theme.accent
                                }

                                MouseArea {
                                    id: unreadMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.resetSelection()
                                        root.unreadOnly = false
                                    }
                                }
                            }

                            // Cards / Timeline switcher.
                            Rectangle {
                                width: modeRow.implicitWidth + 4
                                height: 24
                                radius: Theme.r(7)
                                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                                border.width: Theme.outlined ? Theme.bw(1) : 0
                                border.color: Theme.outlineColor

                                Row {
                                    id: modeRow
                                    anchors.centerIn: parent
                                    spacing: 2

                                    Repeater {
                                        model: [
                                            { key: "cards",    label: "Cards" },
                                            { key: "timeline", label: "Timeline" }
                                        ]

                                        Rectangle {
                                            required property var modelData
                                            readonly property bool active: root.displayMode === modelData.key
                                            width: mLbl.implicitWidth + 12
                                            height: 20
                                            radius: Theme.r(5)
                                            color: active ? Theme.accent : (mMa.containsMouse ? Theme.surfaceHover : "transparent")

                                            Text {
                                                id: mLbl
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                font.family: Theme.fontFamilySans
                                                font.pixelSize: Theme.fs(10)
                                                font.weight: active ? Font.DemiBold : Font.Medium
                                                color: active ? Theme.onAccent : Theme.fgMuted
                                            }

                                            MouseArea {
                                                id: mMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    root.disarmMarkRead()
                                                    root.resetSelection()
                                                    root.displayMode = modelData.key
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Compact search box.
                            Rectangle {
                                Layout.preferredWidth: root.isSideEdge ? 100 : 136
                                height: 24
                                radius: Theme.r(7)
                                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                                border.width: Theme.bw(1)
                                border.color: searchInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    spacing: 4

                                    Text {
                                        text: "󰍉"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        color: searchInput.activeFocus ? Theme.accent : Theme.fgFaint
                                    }

                                    Item {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true

                                        TextInput {
                                            id: searchInput
                                            anchors.fill: parent
                                            verticalAlignment: TextInput.AlignVCenter
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(10)
                                            color: Theme.fg
                                            selectionColor: Qt.alpha(Theme.accent, 0.35)
                                            selectedTextColor: Theme.fg
                                            clip: true
                                            onTextChanged: {
                                                root.resetSelection()
                                                root.searchQuery = text
                                            }

                                            Keys.onEscapePressed: event => {
                                                searchInput.focus = false
                                                root.reclaimFocus()
                                                event.accepted = true
                                            }

                                            Keys.onReturnPressed: event => {
                                                searchInput.focus = false
                                                root.reclaimFocus()
                                                event.accepted = true
                                            }

                                            Keys.onEnterPressed: event => {
                                                searchInput.focus = false
                                                root.reclaimFocus()
                                                event.accepted = true
                                            }
                                        }

                                        Text {
                                            visible: searchInput.text === ""
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "Search…"
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(10)
                                            color: Theme.fgFaint
                                        }
                                    }
                                }
                            }
                        }

                        // Main Content Area.
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            // Calm offline / setup state.
                            ColumnLayout {
                                visible: (!RssService.configured)
                                    || (!RssService.online && RssService.entries.length === 0 && !RssService.loading)
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 32, 340)
                                spacing: 8

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: RssService.configured ? "󰖪" : "󰑫"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(26)
                                    color: Theme.fgFaint
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: RssService.configured ? "Miniflux Offline" : "Connect Miniflux"
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: Font.DemiBold
                                    color: Theme.fg
                                }

                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    textFormat: Text.PlainText
                                    text: RssService.configured
                                        ? (RssService.error || ("Unable to reach " + RssService.baseUrl))
                                        : "Add your Miniflux API token to ~/.local/state/lumin/miniflux.json to start reading feeds."
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    color: Theme.fgMuted
                                }

                                Rectangle {
                                    visible: RssService.configured
                                    Layout.alignment: Qt.AlignHCenter
                                    width: retryTxt.implicitWidth + 20
                                    height: 26
                                    radius: Theme.r(7)
                                    color: Theme.accent

                                    Text {
                                        id: retryTxt
                                        anchors.centerIn: parent
                                        text: "Retry"
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: Font.DemiBold
                                        color: Theme.onAccent
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: RssService.refresh()
                                    }
                                }
                            }

                            // Empty filtered view state.
                            ColumnLayout {
                                visible: RssService.configured
                                    && (RssService.online || RssService.entries.length > 0)
                                    && root.navigableEntries.length === 0
                                anchors.centerIn: parent
                                spacing: 4

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: root.emptyStateGlyph
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(22)
                                    color: Theme.fgFaint
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: root.emptyStateText
                                    textFormat: Text.PlainText
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.Medium
                                    color: Theme.fgMuted
                                }
                            }

                            // Compact Feedly-inspired Cards view.
                            RssCardList {
                                id: cardList
                                visible: root.displayMode === "cards" && root.visibleEntries.length > 0
                                anchors.fill: parent
                                entries: root.visibleEntries
                                currentIndex: root.selectedIndex
                                focusedPane: root.focusedPane === "list" && root.readerEntryId === 0
                                onSelectIndex: idx => {
                                    root.focusedPane = "list"
                                    root.setSelectedIndex(idx)
                                }
                                onActivateEntry: entry => root.openEntryReader(entry, false)
                                onToggleRead: entry => RssService.toggleEntryRead(entry.id)
                            }

                            // Compact vertical Timeline view.
                            RssTimelineView {
                                id: timelineView
                                visible: root.displayMode === "timeline" && RssService.configured
                                    && (RssService.online || RssService.entries.length > 0)
                                anchors.fill: parent
                                entries: root.visibleEntries
                                range: root.timelineRange
                                currentEntryIndex: root.selectedIndex
                                focusedPane: root.focusedPane === "list" && root.readerEntryId === 0
                                onRangeSelected: r => {
                                    root.resetSelection()
                                    root.timelineRange = r
                                }
                                onSelectEntryIndex: idx => {
                                    root.focusedPane = "list"
                                    root.setSelectedIndex(idx)
                                }
                                onActivateEntry: entry => root.openEntryReader(entry, false)
                                onToggleRead: entry => RssService.toggleEntryRead(entry.id)
                            }
                        }
                    }

                    // Compact in-panel Reader & Annotation drawer.
                    RssReaderDrawer {
                        id: readerDrawer
                        visible: root.readerEntry !== null
                        anchors.fill: parent
                        entry: root.readerEntry
                        onCloseRequested: {
                            root.readerEntryId = 0
                            root.reclaimFocus()
                        }
                        onPanelCloseRequested: root.closePanel(true)
                        onReclaimFocus: root.reclaimFocus()
                    }
                }
            }

            // Subtle toast / confirmation pill.
            Rectangle {
                visible: root.armedMarkFeedId > 0 || RssService.toastMessage !== ""
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 14
                readonly property bool isArmed: root.armedMarkFeedId > 0
                width: Math.min(parent.width - 28, toastLbl.implicitWidth + 18)
                height: 24
                radius: Theme.full(24)
                color: isArmed ? Theme.alert : Theme.accent
                border.width: Theme.outlined ? Theme.outlineWidth : 0
                border.color: Theme.outlineColor

                Text {
                    id: toastLbl
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 9
                    anchors.rightMargin: 9
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideMiddle
                    textFormat: Text.PlainText
                    text: parent.isArmed
                        ? ('Press Shift+M again to mark "' + root.armedMarkFeedTitle + '" read')
                        : RssService.toastMessage
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.DemiBold
                    color: parent.isArmed ? Theme.onAlert : Theme.onAccent
                }
            }

            // Multi-feed Add popover.
            RssAddFeedPopover {
                id: addFeedPopover
                onReclaimFocus: root.reclaimFocus()
            }
        }
    }
}
