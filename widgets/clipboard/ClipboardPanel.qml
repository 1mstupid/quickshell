import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"
import "../../services/Format.js" as Format
import "../common"

// Clipboard history: standalone Overlay window positioned dynamically by
// `UserSettings.clipboardPos` (default: center). Toggled with `qs ipc call clipboard toggle`.
// Supports text, images, color swatches, links, and file URI lists with live thumbnails,
// an expanded preview pane, pinning (`^b`), Tray Drops handoff (`^t`), filter tabs
// (`Tab` / `^1`–`^4`), 5-second undo (`^z`), and live Wayland watcher health status.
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "clipboard" ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-clipboard"

    IpcHandler {
        target: "clipboard"
        function toggle(): void { ClipboardHistory.toggle() }
    }

    // ── Geometry ───────────────────────────────────────────────────────────
    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property int maxVisible: screenH < 760 ? 5 : 7
    readonly property int itemH: 46
    readonly property int panelW: Math.min(screenW - 24, 520)

    readonly property var currentEntry: shown.length > 0 && selectedIndex >= 0 && selectedIndex < shown.length
        ? shown[selectedIndex] : null
    readonly property bool showImagePreview: currentEntry !== null && currentEntry.kind === "image"
    readonly property bool showTextPreview: currentEntry !== null && !showImagePreview
        && (currentEntry.kind === "files" || (currentEntry.lines || 1) > 1 || (currentEntry.chars || 0) > 68)
    readonly property int previewH: showImagePreview ? 156 : showTextPreview ? 88 : 0
    readonly property int undoH: undoItems !== null ? 30 : 0

    // 12 top + 32 search + 6 + 24 tabs + 8 + list + optional preview + optional undo + 8 + 14 hint + 12 bottom
    readonly property int chromeH: 116
    readonly property int maxPanelH: chromeH + maxVisible * itemH + 164

    property real t: 0

    property real panelH: chromeH
        + Math.max(1, Math.min(shown.length, maxVisible)) * itemH
        + (previewH > 0 ? previewH + 8 : 0)
        + (undoH > 0 ? undoH + 6 : 0)
    Behavior on panelH {
        enabled: root.visible
        NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
    }

    // ── State ──────────────────────────────────────────────────────────────
    property string searchQuery: ""
    // "all" | "text" | "image" | "pinned"
    property string filterTab: "all"
    readonly property var filterTabs: [
        { key: "all", label: "All" },
        { key: "text", label: "Text" },
        { key: "image", label: "Images" },
        { key: "pinned", label: "Pinned" }
    ]
    property int selectedIndex: 0
    property var pointer: null

    // 5-second undo buffer for deleted / cleared clips
    property var undoItems: null
    property string undoLabel: ""
    Timer {
        id: undoTimer
        interval: 5000
        onTriggered: {
            root.undoItems = null
            root.undoLabel = ""
        }
    }
    function performUndo(): bool {
        if (!undoItems)
            return false
        const items = undoItems
        undoItems = null
        undoLabel = ""
        undoTimer.stop()
        Sounds.play("toggle")
        ClipboardHistory.restore(items)
        return true
    }

    // Two-tap arming for Clear Unpinned (`^⇧Del`)
    property bool clearArmed: false
    Timer {
        id: clearArmTimer
        interval: 3000
        onTriggered: root.clearArmed = false
    }

    readonly property int imageCount: ClipboardHistory.entries.filter(e => e.kind === "image").length
    readonly property int pinnedCount: ClipboardHistory.entries.filter(e => e.pinned === true).length

    readonly property var filteredByTab: {
        const all = ClipboardHistory.entries || []
        if (filterTab === "image")
            return all.filter(e => e.kind === "image")
        if (filterTab === "text")
            return all.filter(e => e.kind !== "image")
        if (filterTab === "pinned")
            return all.filter(e => e.pinned === true)
        return all
    }

    readonly property var shown: {
        const q = searchQuery.trim().toLowerCase()
        const base = filteredByTab
        if (q === "")
            return base
        return base.filter(e => {
            const p = (e.preview || "").toLowerCase()
            const s = (e.snippet || "").toLowerCase()
            const k = (e.kind || "").toLowerCase()
            return p.indexOf(q) !== -1 || s.indexOf(q) !== -1 || k.indexOf(q) !== -1
        })
    }

    onSearchQueryChanged: selectedIndex = 0
    onFilterTabChanged: {
        selectedIndex = 0
        Qt.callLater(reveal)
    }
    onShownChanged: {
        selectedIndex = Math.max(0, Math.min(selectedIndex, shown.length - 1))
        Qt.callLater(reveal)
    }

    readonly property color accentFill: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.18)

    function formatAge(ts) {
        if (!ts || ts <= 0)
            return ""
        const now = Math.floor(Date.now() / 1000)
        const diff = Math.max(0, now - ts)
        if (diff < 45)
            return "now"
        if (diff < 3600)
            return Math.floor(diff / 60) + "m"
        const d = new Date(ts * 1000)
        const today = new Date()
        if (d.toDateString() === today.toDateString())
            return Format.fmtDateTime(d, UserSettings.clock24)
        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return d.getDate() + " " + months[d.getMonth()]
    }

    function stepFilter(delta) {
        const cur = filterTabs.findIndex(f => f.key === filterTab)
        const next = (Math.max(0, cur) + delta + filterTabs.length) % filterTabs.length
        filterTab = filterTabs[next].key
        Sounds.play("slide")
    }

    // ── Open / close ───────────────────────────────────────────────────────
    function openPanel() {
        if (!PillState.claim("clipboard")) return
        Sounds.play("open")
        clearArmed = false
        clearArmTimer.stop()
        searchInput.text = ""
        searchQuery = ""
        filterTab = "all"
        selectedIndex = 0
        pointer = null
        ClipboardHistory.syncAndReload()
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function close() {
        if (!visible) return
        Sounds.play("close")
        clearArmed = false
        clearArmTimer.stop()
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
                if (PillState.owner === "clipboard") PillState.owner = ""
            }
        }
    }

    Connections {
        target: ClipboardHistory
        function onOpenChanged() {
            if (ClipboardHistory.open) root.openPanel()
            else root.close()
        }
        function onDeletedForUndo(items, label) {
            root.undoItems = items
            root.undoLabel = label
            undoTimer.restart()
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "clipboard" && root.visible)
                ClipboardHistory.hide()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                ClipboardHistory.hide()
        }
    }

    onVisibleChanged: {
        if (visible) searchInput.forceActiveFocus()
    }

    // ── Actions ────────────────────────────────────────────────────────────
    function copyEntry(entry, plainMode) {
        if (!entry) return
        Sounds.play("done")
        ClipboardHistory.copy(entry, !!plainMode)
        const label = entry.kind === "image" ? "Copied image"
            : entry.kind === "files" ? (plainMode ? "Copied paths" : "Copied files")
            : plainMode ? "Copied plain" : "Copied"
        PillState.flash(label)
        ClipboardHistory.hide()
    }

    function pinEntry(entry) {
        if (!entry) return
        Sounds.play("toggle")
        ClipboardHistory.togglePin(entry)
    }

    function sendToDrops(entry) {
        if (!entry) return
        if (entry.kind === "image" && entry.imagePath) {
            TrayService.addToDrops([entry.imagePath])
            ClipboardHistory.hide()
        } else if (entry.kind === "files" && entry.paths && entry.paths.length > 0) {
            TrayService.addToDrops(entry.paths)
            ClipboardHistory.hide()
        } else {
            PillState.flash("Only images & files stage to Drops")
        }
    }

    function openEntryExternal(entry) {
        if (!entry) return
        if (entry.kind === "image" && entry.imagePath) {
            Sounds.play("launch")
            Quickshell.execDetached(["xdg-open", entry.imagePath])
            ClipboardHistory.hide()
        } else if (entry.kind === "link" && entry.preview) {
            Sounds.play("launch")
            Quickshell.execDetached(["xdg-open", (entry.snippet || entry.preview).trim()])
            ClipboardHistory.hide()
        } else if (entry.kind === "files" && entry.paths && entry.paths.length > 0) {
            TrayService.openFiles(entry.paths)
            ClipboardHistory.hide()
        }
    }

    function forgetEntry(entry) {
        if (!entry) return
        Sounds.play("toggle")
        ClipboardHistory.remove(entry)
    }

    function triggerClearUnpinned() {
        if (clearArmed) {
            clearArmed = false
            clearArmTimer.stop()
            Sounds.play("toggle")
            ClipboardHistory.clearUnpinned()
        } else {
            clearArmed = true
            clearArmTimer.restart()
            Sounds.play("toggle")
        }
    }

    function reveal() {
        if (selectedIndex >= 0 && selectedIndex < shown.length)
            listView.positionViewAtIndex(selectedIndex, ListView.Contain)
    }

    function navigate(delta) {
        const next = Math.max(0, Math.min(shown.length - 1, selectedIndex + delta))
        if (shown.length === 0 || next === selectedIndex) return
        selectedIndex = next
        clearArmed = false
        Sounds.play("slide")
        reveal()
    }

    // Click outside closes the clipboard panel.
    MouseArea {
        anchors.fill: parent
        onClicked: ClipboardHistory.hide()
    }

    // ── Card ───────────────────────────────────────────────────────────────
    PanelFrame {
        id: frame
        position: UserSettings.clipboardPos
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
            spacing: 7

            // ── 1. Search line + live watcher status dot + count ───────────
            Item {
                width: parent.width
                height: 32

                // Clipboard glyph + live capture dot
                Item {
                    id: searchGlyph
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 22

                    Text {
                        anchors.centerIn: parent
                        text: "󰅍"
                        color: Theme.primary
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconLg
                    }

                    Rectangle {
                        width: 6
                        height: 6
                        radius: Theme.full(width)
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        color: ClipboardHistory.watcherActive ? Theme.green : Theme.alert
                        border.width: 1
                        border.color: Theme.notchBg
                    }
                }

                TextInput {
                    id: searchInput
                    anchors.left: searchGlyph.right
                    anchors.leftMargin: 10
                    anchors.right: countText.left
                    anchors.rightMargin: 10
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

                        if (event.key === Qt.Key_Up || (ctrl && (event.key === Qt.Key_P || event.key === Qt.Key_K))) {
                            root.navigate(-1)
                        } else if (event.key === Qt.Key_Down || (ctrl && (event.key === Qt.Key_N || event.key === Qt.Key_J))) {
                            root.navigate(1)
                        } else if (event.key === Qt.Key_Tab) {
                            root.stepFilter(shift ? -1 : 1)
                        } else if (event.key === Qt.Key_Backtab) {
                            root.stepFilter(-1)
                        } else if (ctrl && event.key >= Qt.Key_1 && event.key <= Qt.Key_4) {
                            root.filterTab = root.filterTabs[event.key - Qt.Key_1].key
                            Sounds.play("slide")
                        } else if (event.key === Qt.Key_PageUp) {
                            root.navigate(-root.maxVisible)
                        } else if (event.key === Qt.Key_PageDown || (ctrl && event.key === Qt.Key_D)) {
                            root.navigate(root.maxVisible)
                        } else if (ctrl && event.key === Qt.Key_U) {
                            if (searchInput.text !== "") {
                                searchInput.text = searchInput.text.slice(searchInput.cursorPosition)
                                searchInput.cursorPosition = 0
                            } else {
                                root.navigate(-root.maxVisible)
                            }
                        } else if (event.key === Qt.Key_Home && (ctrl || searchInput.text === "")) {
                            root.navigate(-root.shown.length)
                        } else if (event.key === Qt.Key_End && (ctrl || searchInput.text === "")) {
                            root.navigate(root.shown.length)
                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                            if (shift && root.currentEntry && root.currentEntry.kind === "image")
                                root.openEntryExternal(root.currentEntry)
                            else
                                root.copyEntry(root.currentEntry, shift)
                        } else if (ctrl && event.key === Qt.Key_B) {
                            root.pinEntry(root.currentEntry)
                        } else if (ctrl && event.key === Qt.Key_T) {
                            root.sendToDrops(root.currentEntry)
                        } else if (ctrl && event.key === Qt.Key_O) {
                            root.openEntryExternal(root.currentEntry)
                        } else if (ctrl && event.key === Qt.Key_R) {
                            ClipboardHistory.restartWatchers()
                            PillState.flash("Clipboard synced")
                        } else if (ctrl && event.key === Qt.Key_Z && (shift || searchInput.text === "")) {
                            if (!root.performUndo())
                                return
                        } else if (ctrl && shift && event.key === Qt.Key_Delete) {
                            root.triggerClearUnpinned()
                        } else if (ctrl && (event.key === Qt.Key_Delete
                                || (event.key === Qt.Key_Backspace && searchInput.text === ""))) {
                            root.forgetEntry(root.currentEntry)
                        } else if (event.key === Qt.Key_Escape) {
                            if (root.clearArmed) {
                                root.clearArmed = false
                                clearArmTimer.stop()
                            } else if (searchInput.text !== "") {
                                searchInput.text = ""
                                Sounds.play("toggle")
                            } else {
                                ClipboardHistory.hide()
                            }
                        } else {
                            return
                        }
                        event.accepted = true
                    }
                }

                Text {
                    visible: searchInput.text === ""
                    anchors.left: searchGlyph.right
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Search clipboard…"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                }

                Text {
                    id: countText
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.shown.length + " / " + ClipboardHistory.entries.length
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyAlt
                    font.pixelSize: Theme.fs(11)
                    font.features: ({ "tnum": 1 })
                }
            }

            // ── 2. Filter Tabs + Watcher Health / Clear Armed Banner ───────
            Item {
                width: parent.width
                height: 24

                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    Repeater {
                        model: root.filterTabs

                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            readonly property bool on: root.filterTab === modelData.key
                            readonly property int badge: modelData.key === "image" ? root.imageCount
                                : modelData.key === "pinned" ? root.pinnedCount : 0

                            height: 22
                            width: tabLbl.implicitWidth + 16
                            radius: Theme.full(height)
                            color: on ? Theme.accent
                                : tabMa.containsMouse ? Qt.alpha(Theme.fg, 0.12) : Qt.alpha(Theme.fg, 0.06)
                            border.width: on ? 0 : Theme.bw(1)
                            border.color: Theme.surfaceBorder
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.label + " filter"

                            Text {
                                id: tabLbl
                                anchors.centerIn: parent
                                text: badge > 0 ? (modelData.label + " " + badge) : modelData.label
                                color: on ? Theme.onAccent : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: on ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                id: tabMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.filterTab = modelData.key
                                    Sounds.play("slide")
                                    searchInput.forceActiveFocus()
                                }
                            }
                        }
                    }
                }

                // Only shown when watcher needs attention or Clear Unpinned is armed
                Rectangle {
                    visible: root.clearArmed || !ClipboardHistory.watcherActive
                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    height: 22
                    width: warnLbl.implicitWidth + 14
                    radius: Theme.full(height)
                    color: Qt.alpha(Theme.alert, 0.20)
                    border.width: Theme.bw(1)
                    border.color: Qt.alpha(Theme.alert, 0.6)

                    Text {
                        id: warnLbl
                        anchors.centerIn: parent
                        text: root.clearArmed
                            ? "Clear unpinned? (^⇧Del)"
                            : (ClipboardHistory.watcherError !== "" ? ClipboardHistory.watcherError + " · ^r" : "Watcher paused · ^r")
                        color: Theme.alert
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.clearArmed)
                                root.triggerClearUnpinned()
                            else
                                ClipboardHistory.restartWatchers()
                        }
                    }
                }
            }

            // ── 3. History Rows ────────────────────────────────────────────
            ListView {
                id: listView
                width: parent.width
                height: Math.max(1, Math.min(root.shown.length, root.maxVisible)) * root.itemH
                model: root.shown
                clip: true
                interactive: false

                Text {
                    anchors.centerIn: parent
                    visible: root.shown.length === 0
                    text: ClipboardHistory.entries.length === 0 ? "Nothing copied yet"
                        : root.filterTab === "image" && root.searchQuery === "" ? "No copied images yet"
                        : root.filterTab === "pinned" && root.searchQuery === "" ? "No pinned clips (^b to pin)"
                        : "No matches"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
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

                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool sel: root.selectedIndex === row.index
                    readonly property string kind: modelData.kind || "text"
                    readonly property bool isImage: kind === "image"
                    readonly property bool isColor: kind === "color"
                    readonly property bool isFiles: kind === "files"
                    readonly property bool isLink: kind === "link"
                    readonly property bool isPinned: modelData.pinned === true

                    width: listView.width
                    height: root.itemH
                    radius: Theme.r(10)
                    color: sel ? root.accentFill : "transparent"

                    Accessible.role: Accessible.Button
                    Accessible.name: (modelData.preview || "Clipboard item") + (isPinned ? ", pinned" : "")

                    // Left visual slot: Image thumbnail / Color swatch / Kind icon
                    Item {
                        id: leftSlot
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: row.isImage ? 54 : (row.isColor || row.isFiles || row.isLink) ? 24 : 0
                        height: row.isImage ? 34 : 24
                        visible: width > 0

                        // Image thumbnail
                        Rectangle {
                            visible: row.isImage
                            anchors.fill: parent
                            radius: Theme.r(6)
                            color: Theme.surfaceRecessed
                            border.width: Theme.bw(1)
                            border.color: Theme.surfaceBorder

                            Item {
                                id: rowThumbMask
                                anchors.fill: parent
                                visible: false
                                layer.enabled: true
                                Rectangle { anchors.fill: parent; radius: Theme.r(6); color: "white" }
                            }

                            Image {
                                anchors.fill: parent
                                source: row.isImage && row.modelData.imagePath ? ("file://" + row.modelData.imagePath) : ""
                                sourceSize.width: 108
                                sourceSize.height: 68
                                fillMode: Image.PreserveAspectCrop
                                autoTransform: true
                                asynchronous: true
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    maskEnabled: true
                                    maskSource: rowThumbMask
                                    maskThresholdMin: 0.5
                                    maskSpreadAtMin: 1.0
                                }
                            }
                        }

                        // Live color swatch dot
                        Rectangle {
                            visible: row.isColor
                            anchors.centerIn: parent
                            width: 18
                            height: 18
                            radius: Theme.full(width)
                            color: row.isColor ? row.modelData.color : "transparent"
                            border.width: Theme.bw(1.5)
                            border.color: Theme.surfaceBorderStrong
                        }

                        // Link / Files icon pill
                        Rectangle {
                            visible: row.isFiles || row.isLink
                            anchors.fill: parent
                            radius: Theme.r(7)
                            color: Qt.alpha(Theme.fg, 0.08)

                            Text {
                                anchors.centerIn: parent
                                text: row.isFiles ? "󰉋" : "󰌷"
                                color: row.sel ? Theme.accent : Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                            }
                        }
                    }

                    // Middle: Preview text
                    Column {
                        anchors.left: leftSlot.visible ? leftSlot.right : parent.left
                        anchors.leftMargin: leftSlot.visible ? 10 : 12
                        anchors.right: rightMeta.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            width: parent.width
                            text: row.modelData.preview || ""
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            color: Theme.fg
                            opacity: row.sel ? 1 : 0.85
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12.5)
                            font.weight: row.sel ? Font.Medium : Font.Normal
                        }

                        Text {
                            visible: !row.isImage && (row.modelData.lines || 1) > 1
                            width: parent.width
                            text: (row.modelData.lines || 1) + " lines"
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(9.5)
                            font.features: ({ "tnum": 1 })
                        }
                    }

                    // Right: Pin glyph + Age timestamp + Enter hint
                    Row {
                        id: rightMeta
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        Text {
                            visible: row.isPinned
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰐃"
                            color: Theme.accent
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.formatAge(row.modelData.ts)
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(10)
                            font.features: ({ "tnum": 1 })
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "↵"
                            visible: row.sel
                            color: Theme.fg
                            opacity: 0.75
                            font.family: Theme.fontFamilyAlt
                            font.pixelSize: Theme.fs(12)
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onPositionChanged: mouse => {
                            const p = mapToItem(null, mouse.x, mouse.y)
                            const last = root.pointer
                            root.pointer = p
                            if (last !== null && (last.x !== p.x || last.y !== p.y))
                                root.selectedIndex = row.index
                        }
                        onClicked: root.copyEntry(row.modelData, false)
                    }
                }
            }

            // ── 4. Live Expanded Preview Pane (Images, Multiline Text, Files) ──
            Rectangle {
                visible: root.previewH > 0
                width: parent.width
                height: root.previewH
                radius: Theme.r(12)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.05)
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder
                clip: true

                // Large crisp image preview
                Item {
                    visible: root.showImagePreview
                    anchors.fill: parent
                    anchors.margins: 6

                    Image {
                        anchors.fill: parent
                        source: (root.showImagePreview && root.currentEntry && root.currentEntry.imagePath)
                            ? ("file://" + root.currentEntry.imagePath) : ""
                        sourceSize.width: 960
                        sourceSize.height: 360
                        fillMode: Image.PreserveAspectFit
                        autoTransform: true
                        asynchronous: true
                    }

                    // Subtle bottom-right badge with dimensions & size
                    Rectangle {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 20
                        width: imgMetaLbl.implicitWidth + 14
                        radius: Theme.full(height)
                        color: Qt.rgba(0.04, 0.04, 0.06, 0.78)
                        border.width: 1
                        border.color: Qt.alpha("#ffffff", 0.14)

                        Text {
                            id: imgMetaLbl
                            anchors.centerIn: parent
                            text: root.currentEntry ? root.currentEntry.preview.replace(/^Image · /, "") : ""
                            color: "#f0f2f5"
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(9.5)
                            font.features: ({ "tnum": 1 })
                        }
                    }
                }

                // Multi-line text or files list preview
                Text {
                    visible: root.showTextPreview
                    anchors.fill: parent
                    anchors.margins: 10
                    text: root.currentEntry ? (root.currentEntry.snippet || root.currentEntry.preview || "") : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAnywhere
                    elide: Text.ElideRight
                    maximumLineCount: 4
                    color: Theme.fgMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(11)
                    lineHeight: 1.25
                }
            }

            // ── 5. 5-Second Undo Pill ──────────────────────────────────────
            Rectangle {
                visible: root.undoItems !== null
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
                        text: root.undoLabel
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Undo (^z)"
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

            // ── 6. Compact Hint Line ───────────────────────────────────────
            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: root.currentEntry && root.currentEntry.kind === "image"
                    ? "↵ copy image   ^b pin   ^t drops   ^o open   ^⌫ del   tab filter"
                    : "↵ copy   ^b pin   ^⌫ del   ^⇧del clear   tab filter   esc close"
                color: Theme.fgFaint
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(10)
            }
        }
    }
}
