import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"
import "../common"

// Standalone keyboard-first, Feedly-inspired RSS reader overlay panel backed by Miniflux.
// Features a thin icon rail, Today / Read Later / Annotated / Timeline views, collapsible
// grouped feeds sidebar with unread counts & favicons, rich article cards, a vertical
// Timeline view (Day / Week / Month), an in-panel Reader & Annotation drawer, and Add Feed popover.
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
    readonly property real panelW: Math.min(screenW - 40, isSideEdge ? 600 : 980)
    readonly property real panelH: Math.min(screenH - 88, isSideEdge ? 740 : 620)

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
    property int readerEntryId: 0
    property var collapsedCategories: ({})

    readonly property bool anyTextInputActive:
        searchInput.activeFocus || readerDrawer.textInputActive || addFeedPopover.textInputActive

    readonly property var visibleEntries: {
        RssService.revision
        const baseView = activeView === "timeline" ? "all" : activeView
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

    onNavigableEntriesChanged: {
        if (selectedIndex >= navigableEntries.length)
            selectedIndex = Math.max(0, navigableEntries.length - 1)
    }

    function reclaimFocus() {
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
        readerEntryId = 0
        activeFeedId = 0
        activeCategoryId = 0
        selectedIndex = 0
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
        readerEntryId = 0
        activeView = "feed"
        activeFeedId = feedId
        activeCategoryId = 0
        activeTitle = title
        selectedIndex = 0
        focusedPane = "list"
        Sounds.play("slide")
    }

    function selectCategoryView(categoryId, title) {
        readerEntryId = 0
        activeView = "category"
        activeCategoryId = categoryId
        activeFeedId = 0
        activeTitle = title
        selectedIndex = 0
        focusedPane = "list"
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
        selectedIndex = Math.max(0, Math.min(list.length - 1, selectedIndex + delta))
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
        if (RssService.configured && RssService.lastSyncMs === 0)
            RssService.refresh()
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closePanel() {
        if (!visible)
            return
        addFeedPopover.active = false
        searchInput.focus = false
        Sounds.play("close")
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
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

    // Click outside closes the overlay.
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

                // Global view switches (1-4).
                if (!shift && !ctrl) {
                    if (k === Qt.Key_1) { root.selectNavView("today"); event.accepted = true; return }
                    if (k === Qt.Key_2) { root.selectNavView("readLater"); event.accepted = true; return }
                    if (k === Qt.Key_3) { root.selectNavView("annotated"); event.accepted = true; return }
                    if (k === Qt.Key_4) { root.selectNavView("timeline"); event.accepted = true; return }
                }

                // Search focus.
                if (k === Qt.Key_Slash || (ctrl && k === Qt.Key_F)) {
                    root.readerEntryId = 0
                    searchInput.forceActiveFocus()
                    event.accepted = true
                    return
                }

                // Add Feed popover.
                if (k === Qt.Key_A && !ctrl) {
                    addFeedPopover.open()
                    event.accepted = true
                    return
                }

                // Refresh (r = sync entries/feeds, Shift+R = trigger Miniflux feed refresh).
                if (k === Qt.Key_R && !ctrl) {
                    if (shift)
                        RssService.refreshFeeds()
                    else
                        RssService.refresh()
                    Sounds.play("apply")
                    event.accepted = true
                    return
                }

                // Toggle sidebar.
                if (k === Qt.Key_B && !ctrl && !shift) {
                    root.sidebarOpen = !root.sidebarOpen
                    if (!root.sidebarOpen && root.focusedPane === "sidebar")
                        root.focusedPane = "list"
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }

                // Toggle Cards <-> Timeline display mode.
                if (k === Qt.Key_V && !ctrl && !shift) {
                    root.readerEntryId = 0
                    root.displayMode = root.displayMode === "timeline" ? "cards" : "timeline"
                    root.selectedIndex = 0
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }

                // Toggle Unread-only filter.
                if (k === Qt.Key_U && !ctrl && !shift) {
                    root.unreadOnly = !root.unreadOnly
                    root.selectedIndex = 0
                    Sounds.play("toggle")
                    event.accepted = true
                    return
                }

                // Timeline range shortcuts (d / w / m).
                if (root.displayMode === "timeline" && root.readerEntryId === 0 && !ctrl && !shift) {
                    if (k === Qt.Key_D) { root.timelineRange = "day"; root.selectedIndex = 0; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_W) { root.timelineRange = "week"; root.selectedIndex = 0; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_M) { root.timelineRange = "month"; root.selectedIndex = 0; Sounds.play("slide"); event.accepted = true; return }
                }

                // Mark active/focused feed as read (Shift+M).
                if (k === Qt.Key_M && shift && !ctrl) {
                    const targetFid = root.focusedPane === "sidebar"
                        ? sidebar.focusedFeedId()
                        : (root.activeView === "feed" ? root.activeFeedId : (root.currentEntry() ? root.currentEntry().feedId : 0))
                    if (targetFid > 0) {
                        RssService.markFeedRead(targetFid)
                        Sounds.play("done")
                    }
                    event.accepted = true
                    return
                }

                // Actions on current/open entry (Space, s, n, o, p, y).
                const cur = root.currentEntry()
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
                if (k === Qt.Key_O && !ctrl && !shift && cur) {
                    RssService.openExternal(cur.url)
                    Sounds.play("launch")
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_P && !ctrl && !shift && cur && cur.isYouTube) {
                    RssService.playInMpv(cur.url)
                    Sounds.play("launch")
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_Y && !shift && cur) {
                    RssService.copyUrl(cur.url)
                    Sounds.play("apply")
                    event.accepted = true
                    return
                }

                // Reader-open scrolling & Backspace close.
                if (root.readerEntryId > 0) {
                    if (k === Qt.Key_J || k === Qt.Key_Down) { readerDrawer.scrollBy(64); event.accepted = true; return }
                    if (k === Qt.Key_K || k === Qt.Key_Up) { readerDrawer.scrollBy(-64); event.accepted = true; return }
                    if (k === Qt.Key_PageDown) { readerDrawer.scrollBy(260); event.accepted = true; return }
                    if (k === Qt.Key_PageUp) { readerDrawer.scrollBy(-260); event.accepted = true; return }
                    if (k === Qt.Key_Space && cur) { RssService.toggleEntryRead(cur.id); Sounds.play("toggle"); event.accepted = true; return }
                    if (k === Qt.Key_Backspace || k === Qt.Key_H || k === Qt.Key_Left) {
                        root.readerEntryId = 0
                        Sounds.play("slide")
                        event.accepted = true
                        return
                    }
                    return
                }

                // Pane switching between sidebar and main list (h/l, Left/Right, Tab/Shift+Tab).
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

                // Sidebar navigation.
                if (root.focusedPane === "sidebar") {
                    if (k === Qt.Key_J || k === Qt.Key_Down) { sidebar.moveCursor(1); event.accepted = true; return }
                    if (k === Qt.Key_K || k === Qt.Key_Up) { sidebar.moveCursor(-1); event.accepted = true; return }
                    if (k === Qt.Key_Space) { sidebar.toggleCurrentCollapse(); event.accepted = true; return }
                    if (k === Qt.Key_Return || k === Qt.Key_Enter) { sidebar.activateCurrent(); event.accepted = true; return }
                    return
                }

                // Main list navigation.
                if (k === Qt.Key_J || k === Qt.Key_Down) { root.moveListCursor(1); event.accepted = true; return }
                if (k === Qt.Key_K || k === Qt.Key_Up) { root.moveListCursor(-1); event.accepted = true; return }
                if (k === Qt.Key_G && !shift) { root.selectedIndex = 0; root.moveListCursor(0); event.accepted = true; return }
                if (k === Qt.Key_G && shift) {
                    root.selectedIndex = Math.max(0, root.navigableEntries.length - 1)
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
                anchors.margins: 12
                spacing: 10

                // ── Left Thin Icon Rail (~44px) ─────────────────────────────
                Rectangle {
                    Layout.preferredWidth: 44
                    Layout.fillHeight: true
                    radius: Theme.r(12)
                    color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.05)
                    border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
                    border.color: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.topMargin: 8
                        anchors.bottomMargin: 8
                        spacing: 6

                        Repeater {
                            model: [
                                { key: "today",     glyph: "󰃭", label: "Today" },
                                { key: "readLater", glyph: "󰃀", label: "Read Later" },
                                { key: "annotated", glyph: "󰠮", label: "Annotated" },
                                { key: "timeline",  glyph: "󰔚", label: "Timeline" }
                            ]

                            Item {
                                required property var modelData
                                readonly property bool active: root.activeView === modelData.key
                                Layout.alignment: Qt.AlignHCenter
                                width: 34
                                height: 34

                                Rectangle {
                                    anchors.fill: parent
                                    radius: Theme.r(9)
                                    color: active ? Theme.accent : (railMa.containsMouse ? Theme.surfaceHover : "transparent")
                                }

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.glyph
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(16)
                                    color: active ? Theme.onAccent : (railMa.containsMouse ? Theme.fg : Theme.fgMuted)
                                }

                                MouseArea {
                                    id: railMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.selectNavView(modelData.key)
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }

                        // Toggle sidebar visibility.
                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            width: 34
                            height: 34
                            radius: Theme.r(9)
                            color: root.sidebarOpen
                                ? Qt.alpha(Theme.accent, 0.14)
                                : (sbToggleMa.containsMouse ? Theme.surfaceHover : "transparent")

                            Text {
                                anchors.centerIn: parent
                                text: "󰙀"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(15)
                                color: root.sidebarOpen ? Theme.accent : Theme.fgMuted
                            }

                            MouseArea {
                                id: sbToggleMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.sidebarOpen = !root.sidebarOpen
                            }
                        }

                        // Refresh feeds.
                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            width: 34
                            height: 34
                            radius: Theme.r(9)
                            color: refMa.containsMouse ? Theme.surfaceHover : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "󰑐"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(15)
                                color: RssService.loading || RssService.refreshingFeeds ? Theme.accent : Theme.fgMuted
                            }

                            MouseArea {
                                id: refMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: RssService.refresh()
                            }
                        }

                        // Add Feed.
                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            width: 34
                            height: 34
                            radius: Theme.r(9)
                            color: addMa.containsMouse ? Qt.alpha(Theme.accent, 0.18) : Theme.surfaceElevated

                            Text {
                                anchors.centerIn: parent
                                text: "󰐕"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(16)
                                color: Theme.accent
                            }

                            MouseArea {
                                id: addMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: addFeedPopover.open()
                            }
                        }
                    }
                }

                // ── Collapsible Grouped Feeds Sidebar (~210px) ──────────────
                RssSidebar {
                    id: sidebar
                    visible: root.sidebarOpen
                    Layout.preferredWidth: 210
                    Layout.fillHeight: true
                    focusedPane: root.focusedPane === "sidebar" && root.readerEntryId === 0
                    activeView: root.activeView
                    activeFeedId: root.activeFeedId
                    activeCategoryId: root.activeCategoryId
                    collapsedMap: root.collapsedCategories

                    onSelectCategory: (cid, title) => root.selectCategoryView(cid, title)
                    onSelectFeed: (fid, title) => root.selectFeedView(fid, title)
                    onToggleCollapse: cid => root.toggleCategoryCollapse(cid)
                    onMarkFeedReadRequested: fid => RssService.markFeedRead(fid)
                    onPaneActivated: root.focusedPane = "sidebar"
                }

                // ── Main Stage ──────────────────────────────────────────────
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 10

                        // Header bar: Title + count + Unread pill + Cards/Timeline switcher + Search input.
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                text: root.activeTitle
                                elide: Text.ElideRight
                                Layout.maximumWidth: 210
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(15)
                                font.weight: Font.Bold
                                color: Theme.fg
                            }

                            Rectangle {
                                implicitWidth: Math.max(22, hdrCount.implicitWidth + 10)
                                height: 19
                                radius: Theme.full(19)
                                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)

                                Text {
                                    id: hdrCount
                                    anchors.centerIn: parent
                                    text: String(root.navigableEntries.length)
                                    font.family: Theme.fontFamilyNum
                                    font.features: ({ "tnum": 1 })
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                    color: Theme.fgMuted
                                }
                            }

                            Item { Layout.fillWidth: true }

                            // Unread filter pill.
                            Rectangle {
                                width: unreadLbl.implicitWidth + 18
                                height: 28
                                radius: Theme.r(8)
                                color: root.unreadOnly
                                    ? Qt.alpha(Theme.accent, 0.18)
                                    : (unreadMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed)
                                border.width: root.unreadOnly ? Theme.bw(1) : (Theme.outlined ? Theme.bw(1) : 0)
                                border.color: root.unreadOnly ? Theme.accent : Theme.outlineColor

                                Text {
                                    id: unreadLbl
                                    anchors.centerIn: parent
                                    text: "Unread"
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: root.unreadOnly ? Font.DemiBold : Font.Medium
                                    color: root.unreadOnly ? Theme.accent : Theme.fgMuted
                                }

                                MouseArea {
                                    id: unreadMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.unreadOnly = !root.unreadOnly
                                        root.selectedIndex = 0
                                    }
                                }
                            }

                            // Cards / Timeline segmented switcher.
                            Rectangle {
                                width: modeRow.implicitWidth + 6
                                height: 28
                                radius: Theme.r(8)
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
                                            width: mLbl.implicitWidth + 16
                                            height: 22
                                            radius: Theme.r(6)
                                            color: active ? Theme.accent : (mMa.containsMouse ? Theme.surfaceHover : "transparent")

                                            Text {
                                                id: mLbl
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                font.family: Theme.fontFamilySans
                                                font.pixelSize: Theme.fs(11)
                                                font.weight: active ? Font.DemiBold : Font.Medium
                                                color: active ? Theme.onAccent : Theme.fgMuted
                                            }

                                            MouseArea {
                                                id: mMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    root.displayMode = modelData.key
                                                    root.selectedIndex = 0
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Live search box.
                            Rectangle {
                                Layout.preferredWidth: root.isSideEdge ? 120 : 170
                                height: 28
                                radius: Theme.r(8)
                                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                                border.width: Theme.bw(1)
                                border.color: searchInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    spacing: 5

                                    Text {
                                        text: "󰍉"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(12)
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
                                            font.pixelSize: Theme.fs(11)
                                            color: Theme.fg
                                            selectionColor: Qt.alpha(Theme.accent, 0.35)
                                            selectedTextColor: Theme.fg
                                            clip: true
                                            onTextChanged: {
                                                root.searchQuery = text
                                                root.selectedIndex = 0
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
                                            font.pixelSize: Theme.fs(11)
                                            color: Theme.fgFaint
                                        }
                                    }
                                }
                            }
                        }

                        // Main Content Area (Cards, Timeline, or calm offline/empty state).
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            // Calm offline / setup state.
                            ColumnLayout {
                                visible: (!RssService.configured)
                                    || (!RssService.online && RssService.entries.length === 0 && !RssService.loading)
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 40, 380)
                                spacing: 10

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: RssService.configured ? "󰖪" : "󰑫"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(32)
                                    color: Theme.fgFaint
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: RssService.configured ? "Miniflux Offline" : "Connect Miniflux"
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(15)
                                    font.weight: Font.DemiBold
                                    color: Theme.fg
                                }

                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    text: RssService.configured
                                        ? (RssService.error || ("Unable to reach " + RssService.baseUrl))
                                        : "Add your Miniflux API token to ~/.local/state/lumin/miniflux.json to start reading feeds."
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.fgMuted
                                }

                                Rectangle {
                                    visible: RssService.configured
                                    Layout.alignment: Qt.AlignHCenter
                                    width: retryTxt.implicitWidth + 24
                                    height: 30
                                    radius: Theme.r(8)
                                    color: Theme.accent

                                    Text {
                                        id: retryTxt
                                        anchors.centerIn: parent
                                        text: "Retry"
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(12)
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

                            // Empty filtered view state (when connected).
                            ColumnLayout {
                                visible: RssService.configured
                                    && (RssService.online || RssService.entries.length > 0)
                                    && root.navigableEntries.length === 0
                                anchors.centerIn: parent
                                spacing: 6

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: RssService.loading ? "󰑐" : "󰄬"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(26)
                                    color: Theme.fgFaint
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: RssService.loading ? "Syncing feeds…" : "All caught up"
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(13)
                                    font.weight: Font.Medium
                                    color: Theme.fgMuted
                                }
                            }

                            // Feedly-inspired Cards view.
                            RssCardList {
                                id: cardList
                                visible: root.displayMode === "cards" && root.visibleEntries.length > 0
                                anchors.fill: parent
                                entries: root.visibleEntries
                                currentIndex: root.selectedIndex
                                focusedPane: root.focusedPane === "list" && root.readerEntryId === 0
                                onSelectIndex: idx => {
                                    root.focusedPane = "list"
                                    root.selectedIndex = idx
                                }
                                onActivateEntry: entry => root.openEntryReader(entry, false)
                                onToggleStar: entry => RssService.toggleStarred(entry.id)
                                onToggleRead: entry => RssService.toggleEntryRead(entry.id)
                            }

                            // Clean vertical Timeline view.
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
                                    root.timelineRange = r
                                    root.selectedIndex = 0
                                }
                                onSelectEntryIndex: idx => {
                                    root.focusedPane = "list"
                                    root.selectedIndex = idx
                                }
                                onActivateEntry: entry => root.openEntryReader(entry, false)
                                onToggleStar: entry => RssService.toggleStarred(entry.id)
                                onToggleRead: entry => RssService.toggleEntryRead(entry.id)
                            }
                        }
                    }

                    // In-panel Reader & Annotation drawer.
                    RssReaderDrawer {
                        id: readerDrawer
                        visible: root.readerEntry !== null
                        anchors.fill: parent
                        entry: root.readerEntry
                        onCloseRequested: {
                            root.readerEntryId = 0
                            root.reclaimFocus()
                        }
                        onReclaimFocus: root.reclaimFocus()
                    }
                }
            }

            // Subtle toast pill.
            Rectangle {
                visible: RssService.toastMessage !== ""
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 18
                width: toastLbl.implicitWidth + 22
                height: 28
                radius: Theme.full(28)
                color: Theme.accent

                Text {
                    id: toastLbl
                    anchors.centerIn: parent
                    text: RssService.toastMessage
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.DemiBold
                    color: Theme.onAccent
                }
            }

            // Add Feed modal popover.
            RssAddFeedPopover {
                id: addFeedPopover
                onReclaimFocus: root.reclaimFocus()
            }
        }
    }
}
