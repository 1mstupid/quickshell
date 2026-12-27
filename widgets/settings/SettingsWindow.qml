import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../../services"
import "../../services/Settings.js" as Schema
import "../app_launcher"

// The settings panel: a window of its own, in the middle of the screen, with a sidebar of
// pages and the settings of the page beside it. `qs ipc call settings toggle` opens and closes
// it; Escape and a click outside close it too, and Tab and Shift+Tab step through the pages.
// What it shows is the list in Settings.js: a page for each group, a row for each setting in
// it. A setting is changed in UserSettings, which writes config.toml, so the file and the panel
// never disagree.
PanelWindow {
    id: root

    property var activeScreen: null
    screen: root.activeScreen ?? PillState.focusedScreen
    visible: false

    // the whole screen, so a click outside the window can close it
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-settings"

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property int panelW: Math.min(720, Math.max(480, screenW - 32))
    readonly property int panelH: Math.min(520, Math.max(360, screenH - 48))
    readonly property int sideW: 200

    // the page in view: an id from Schema.GROUPS
    property string group: Schema.GROUPS[0].id
    readonly property var rows: Schema.SETTINGS.filter(s => s.group === root.group && !s.inline)
    // Currently visible rows on the active page (for keyboard navigation).
    readonly property var visibleRows: rows.filter(s =>
        Schema.appliesTo(s, UserSettings.barStyle)
        && Schema.requirementsMet(s, UserSettings)
    )
    readonly property var wmActions: root.group === "wm" ? [
        { key: "__wm_reset", label: "Reset defaults", glyph: "󰑓" },
        { key: "__wm_open",  label: "Open hypr-overrides.lua", glyph: "󰏫" }
    ] : []
    readonly property int totalRows: visibleRows.length + wmActions.length
    property int selectedRow: 0
    // Start with visible keyboard focus on open so the first Enter/Space/Left/Right acts immediately.
    property bool keyboardFocus: true
    // True while keyboard focus sits inside the Bar & Island page's Module order (`BarOrder`) editor.
    property bool orderFocused: false
    readonly property string selectedKey: {
        if (!keyboardFocus || orderFocused || totalRows === 0)
            return ""
        const idx = Math.max(0, Math.min(selectedRow, totalRows - 1))
        if (idx < visibleRows.length)
            return visibleRows[idx].key
        return wmActions[idx - visibleRows.length].key
    }

    // Two-press confirmation state for Window Manager "Reset defaults".
    property bool wmResetArmed: false
    Timer {
        id: wmResetArmTimer
        interval: 3000
        onTriggered: root.wmResetArmed = false
    }
    function disarmWmReset() {
        wmResetArmed = false
        wmResetArmTimer.stop()
    }
    function triggerWmAction(actionKey) {
        if (actionKey === "__wm_reset") {
            if (wmResetArmed) {
                disarmWmReset()
                HyprOverrides.resetDefaults()
                PillState.flash("Window Manager defaults restored")
            } else {
                wmResetArmed = true
                wmResetArmTimer.restart()
                Sounds.play("toggle")
            }
        } else if (actionKey === "__wm_open") {
            disarmWmReset()
            Sounds.play("launch")
            HyprOverrides.openFile()
        }
    }

    // Undo buffer for keyboard `R` resets (5s window).
    property var resetUndo: null
    Timer {
        id: resetUndoTimer
        interval: 5000
        onTriggered: root.resetUndo = null
    }

    function undoReset(): bool {
        if (!resetUndo)
            return false
        const u = resetUndo
        resetUndo = null
        resetUndoTimer.stop()
        Sounds.play("toggle")
        if (u.layout) {
            if (WidgetLayout.shown(u.layout) !== u.prev)
                WidgetLayout.toggle(u.layout)
        } else {
            UserSettings.set(u.key, u.prev)
        }
        return true
    }

    onTotalRowsChanged: {
        if (selectedRow >= totalRows)
            selectedRow = Math.max(0, totalRows - 1)
    }
    onSelectedRowChanged: {
        if (selectedKey !== "__wm_reset")
            disarmWmReset()
    }

    // Scrolls the Flickable smoothly so the currently focused row stays in view.
    function ensureRowVisible() {
        for (let i = 0; i < rowRepeater.count; i++) {
            const it = rowRepeater.itemAt(i)
            if (it && it.visible && it.modelData.key === selectedKey) {
                const top = listBox.y + it.y
                const bottom = top + it.height
                const pad = 24
                if (top < content.contentY + pad)
                    content.contentY = Math.max(0, top - pad)
                else if (bottom > content.contentY + content.height - pad)
                    content.contentY = Math.min(Math.max(0, content.contentHeight - content.height),
                        bottom - content.height + pad)
                return
            }
        }
        if (root.group === "wm") {
            for (let i = 0; i < wmActionRepeater.count; i++) {
                const it = wmActionRepeater.itemAt(i)
                if (it && it.modelData.key === selectedKey) {
                    const top = wmActionsBox.y + it.y
                    const bottom = top + it.height
                    const pad = 24
                    if (top < content.contentY + pad)
                        content.contentY = Math.max(0, top - pad)
                    else if (bottom > content.contentY + content.height - pad)
                        content.contentY = Math.min(Math.max(0, content.contentHeight - content.height),
                            bottom - content.height + pad)
                    return
                }
            }
        }
    }

    // Scrolls the Flickable so the active lane inside `BarOrder` stays comfortably in view.
    function ensureBarOrderVisible() {
        if (root.group !== "bar")
            return
        const b = barOrder.focusedBounds()
        const top = barOrder.y + b.top
        const bottom = barOrder.y + b.bottom
        const pad = 20
        if (top < content.contentY + pad)
            content.contentY = Math.max(0, top - pad)
        else if (bottom > content.contentY + content.height - pad)
            content.contentY = Math.min(Math.max(0, content.contentHeight - content.height),
                bottom - content.height + pad)
    }

    // Steps or toggles the keyboard-focused setting row.
    function adjustSelected(delta, big) {
        if (selectedRow >= visibleRows.length) {
            if (delta === 0) {
                const act = wmActions[selectedRow - visibleRows.length]
                if (act)
                    triggerWmAction(act.key)
            }
            return
        }
        const def = visibleRows[selectedRow]
        if (!def)
            return
        const alwaysOn = (def.alwaysOn ?? []).includes(UserSettings.barStyle)
        if (def.type === "bool" && !alwaysOn) {
            const cur = def.layout ? WidgetLayout.shown(def.layout) : UserSettings[def.key]
            const target = delta === 0 ? !cur : delta > 0
            if (target !== cur) {
                Sounds.play("toggle")
                if (def.layout) WidgetLayout.toggle(def.layout)
                else UserSettings.set(def.key, target)
            }
        } else if (def.type === "choice") {
            const opts = def.options ?? []
            if (opts.length === 0)
                return
            const cur = opts.findIndex(o => o.value === UserSettings[def.key])
            const step = delta === 0 ? 1 : delta
            const next = (Math.max(0, cur) + step + opts.length) % opts.length
            Sounds.play("toggle")
            UserSettings.set(def.key, opts[next].value)
        } else if (def.type === "number" && delta !== 0) {
            const mult = big ? 5 : 1
            const raw = UserSettings[def.key] + delta * def.step * mult
            const clamped = Number(Math.max(def.min, Math.min(def.max, raw)).toFixed(3))
            if (clamped !== UserSettings[def.key]) {
                Sounds.play("slide")
                UserSettings.set(def.key, clamped)
            }
        } else if (def.type === "text" && delta === 0) {
            for (let i = 0; i < rowRepeater.count; i++) {
                const it = rowRepeater.itemAt(i)
                if (it && it.visible && it.modelData.key === def.key) {
                    it.focusField()
                    return
                }
            }
        }
    }

    function resetSelected() {
        const def = visibleRows[selectedRow]
        if (!def)
            return
        const prev = def.layout ? WidgetLayout.shown(def.layout) : UserSettings[def.key]
        for (let i = 0; i < rowRepeater.count; i++) {
            const it = rowRepeater.itemAt(i)
            if (it && it.visible && it.modelData.key === def.key) {
                if (it.resetToDefault()) {
                    resetUndo = { key: def.key, layout: def.layout || "", prev: prev, label: def.label }
                    resetUndoTimer.restart()
                }
                return
            }
        }
    }

    // 0 = closed, 1 = open
    property real t: 0

    function open() {
        if (FocusMode.active)
            return
        if (!visible) {
            activeScreen = PillState.focusedScreen
            Sounds.play("open-settings")
        }
        visible = true
        fade.stop()
        fade.from = root.t
        fade.to = 1
        fade.start()
    }

    function close() {
        if (fade.to === 1)
            Sounds.play("close-settings")
        fade.stop()
        fade.from = root.t
        fade.to = 0
        fade.start()
    }

    function toggle() {
        if (visible && fade.to === 1)
            close()
        else
            open()
    }

    onVisibleChanged: {
        if (visible) {
            selectedRow = 0
            keyboardFocus = true
            orderFocused = false
            resetUndo = null
            resetUndoTimer.stop()
            disarmWmReset()
            content.contentY = 0
            keys.forceActiveFocus()
        } else {
            orderFocused = false
            disarmWmReset()
        }
    }

    function showPage(id) {
        // first, so a text being edited is written before its page goes
        keys.forceActiveFocus()
        if (id !== root.group)
            Sounds.play("page")
        root.group = id
        root.selectedRow = 0
        root.orderFocused = false
        disarmWmReset()
        content.contentY = 0
        ensurePageVisible(id)
    }

    // Scrolls the sidebar so the active page button always stays cleanly inside its margins.
    function ensurePageVisible(id) {
        const idx = Schema.GROUPS.findIndex(g => g.id === id)
        if (idx < 0)
            return
        const top = idx * 44
        const bottom = top + 40
        if (top < sideFlick.contentY)
            sideFlick.contentY = top
        else if (bottom > sideFlick.contentY + sideFlick.height)
            sideFlick.contentY = Math.min(Math.max(0, sideFlick.contentHeight - sideFlick.height),
                bottom - sideFlick.height)
    }

    // the next or previous page, round from either end
    function stepPage(delta) {
        const n = Schema.GROUPS.length
        const i = Schema.GROUPS.findIndex(g => g.id === root.group)
        showPage(Schema.GROUPS[(i + delta + n) % n].id)
    }

    // the lock is about to take the screen: the settings close back first
    Connections {
        target: PillState
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                root.close()
        }
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active && root.visible)
                root.close()
        }
    }

    NumberAnimation {
        id: fade
        target: root
        property: "t"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
        easing.type: to > 0.5 ? Easing.OutCubic : PillState.closeEase
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                root.activeScreen = null
            }
        }
    }

    // qs ipc call settings toggle | show | hide
    IpcHandler {
        target: "settings"
        function toggle(): void { root.toggle() }
        function show(): void { root.open() }
        function hide(): void { root.close() }
    }

    // a click outside the window closes it
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    // Backdrop silhouette rendered once by MultiEffect so UI hover/scroll never re-blurs.
    Rectangle {
        id: panelBg
        anchors.centerIn: parent
        width: root.panelW
        height: root.panelH
        radius: Theme.r(UserSettings.cornerRadius)
        color: Qt.alpha(Theme.notchBg, Theme.barAlpha)
        border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: Theme.outlined ? Theme.outlineColor : Theme.glass ? Qt.alpha("#ffffff", Theme.light ? 0.55 : 0.22) : Theme.surfaceBorder
        visible: root.t > 0.001 && !panelShadow.active
        opacity: panelShadow.active ? 1 : root.t
        scale: panelShadow.active ? 1 : 0.97 + 0.03 * root.t
    }

    MultiEffect {
        id: panelShadow
        readonly property bool active: Theme.shadow && root.t > 0.001
        visible: active
        source: active ? panelBg : null
        anchors.centerIn: parent
        width: root.panelW
        height: root.panelH
        opacity: root.t
        scale: 0.97 + 0.03 * root.t
        autoPaddingEnabled: true
        shadowEnabled: true
        shadowColor: "#000000"
        shadowOpacity: Theme.shadowOpacity
        shadowBlur: Theme.shadowBlur
        blurMax: 32
        shadowVerticalOffset: Theme.shadowOffset
    }

    Item {
        id: panel
        anchors.centerIn: parent
        width: root.panelW
        height: root.panelH
        opacity: root.t
        scale: 0.97 + 0.03 * root.t

        // here, not on `keys`, so Tab from a text field gets this far too
        Keys.onTabPressed: root.stepPage(1)
        Keys.onBacktabPressed: root.stepPage(-1)

        // clicks on the window stay on it, not on the catcher behind; one that is not on a field
        // takes the focus back, which ends the editing of a text
        MouseArea {
            anchors.fill: parent
            onPressed: keys.forceActiveFocus()
        }

        Item {
            id: keys
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: {
                if (root.wmResetArmed) {
                    root.disarmWmReset()
                    Sounds.play("toggle")
                    return
                }
                if (root.group === "bar" && root.orderFocused && barOrder.kbGrabbed) {
                    barOrder.kbGrabbed = false
                    Sounds.play("toggle")
                    return
                }
                root.close()
            }
            Keys.onPressed: event => {
                const k = event.key
                const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                if (ctrl && k === Qt.Key_Z && root.resetUndo !== null) {
                    root.undoReset()
                    event.accepted = true
                    return
                }
                if (root.group === "bar" && k === Qt.Key_M) {
                    if (root.orderFocused) {
                        root.orderFocused = false
                        root.keyboardFocus = true
                        Sounds.play("slide")
                        Qt.callLater(() => root.ensureRowVisible())
                    } else if (barOrder.hasChips()) {
                        root.keyboardFocus = true
                        root.orderFocused = true
                        barOrder.ensureSelection()
                        Sounds.play("slide")
                        Qt.callLater(() => root.ensureBarOrderVisible())
                    }
                    event.accepted = true
                    return
                }
                if (root.group === "bar" && root.orderFocused) {
                    if (barOrder.handleKey(event))
                        event.accepted = true
                    return
                }
                if (k === Qt.Key_Down || k === Qt.Key_J) {
                    if (root.totalRows > 0) {
                        if (!root.keyboardFocus) {
                            root.keyboardFocus = true
                            root.selectedRow = 0
                            root.ensureRowVisible()
                        } else if (root.selectedRow >= root.totalRows - 1
                                && root.group === "bar" && barOrder.hasChips()) {
                            root.orderFocused = true
                            barOrder.enterFromTop()
                            Sounds.play("slide")
                            Qt.callLater(() => root.ensureBarOrderVisible())
                        } else {
                            root.selectedRow = Math.min(root.totalRows - 1, root.selectedRow + 1)
                            root.ensureRowVisible()
                        }
                    }
                    event.accepted = true
                } else if (k === Qt.Key_Up || k === Qt.Key_K) {
                    if (root.totalRows > 0) {
                        if (!root.keyboardFocus) {
                            root.keyboardFocus = true
                            root.selectedRow = root.totalRows - 1
                        } else {
                            root.selectedRow = Math.max(0, root.selectedRow - 1)
                        }
                        root.ensureRowVisible()
                    }
                    event.accepted = true
                } else if (k === Qt.Key_Left || k === Qt.Key_H) {
                    if (!root.keyboardFocus) root.keyboardFocus = true
                    else root.adjustSelected(-1, shift)
                    event.accepted = true
                } else if (k === Qt.Key_Right || k === Qt.Key_L) {
                    if (!root.keyboardFocus) root.keyboardFocus = true
                    else root.adjustSelected(1, shift)
                    event.accepted = true
                } else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
                    if (!root.keyboardFocus) {
                        root.keyboardFocus = true
                    } else if (root.selectedRow >= root.visibleRows.length) {
                        if (!event.isAutoRepeat)
                            root.adjustSelected(0, false)
                    } else {
                        root.adjustSelected(0, false)
                    }
                    event.accepted = true
                } else if (k === Qt.Key_R) {
                    if (root.keyboardFocus)
                        root.resetSelected()
                    event.accepted = true
                }
            }
        }

        // the pages (scrollable so 10+ groups never clip against the bottom corner)
        Flickable {
            id: sideFlick
            x: 14
            y: 18
            width: root.sideW - 28
            height: parent.height - 36
            contentWidth: width
            contentHeight: sideCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: sideCol
                width: sideFlick.width
                spacing: 4

                Repeater {
                    model: Schema.GROUPS

                    Rectangle {
                        id: page
                        required property var modelData
                        readonly property bool on: root.group === modelData.id

                        width: parent.width
                        height: 40
                        radius: Theme.softSkin ? Theme.r(12) : Theme.full(height)
                        color: Theme.softSkin
                             ? (on ? Theme.surfaceElevated : pageMouse.containsMouse ? Qt.alpha(Theme.fg, 0.05) : "transparent")
                             : (on ? Qt.alpha(Theme.fg, 0.10) : pageMouse.containsMouse ? Qt.alpha(Theme.fg, 0.05) : "transparent")
                        border.width: Theme.softSkin && on ? Theme.bw(1) : 0
                        border.color: Theme.surfaceBorder
                        Behavior on color { ColorAnimation { duration: 120 } }

                        // keyboard hint tools find a target by its role
                        Accessible.role: Accessible.Button
                        Accessible.name: page.modelData.title

                        Rectangle {
                            id: badge
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            width: 28
                            height: 28
                            radius: Theme.r(14)
                            color: page.on ? Theme.accent : Qt.alpha(Theme.fg, 0.10)
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: page.modelData.glyph
                                color: page.on ? Theme.onAccent : Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.iconMd
                            }
                        }
                        Text {
                            anchors.left: badge.right
                            anchors.leftMargin: 10
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: page.modelData.title
                            elide: Text.ElideRight
                            color: Theme.fg
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(13)
                        }
                        MouseArea {
                            id: pageMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.showPage(page.modelData.id)
                        }
                    }
                }
            }
        }

        // Subtle scrollbar indicator when the sidebar overflows on shorter displays.
        Rectangle {
            visible: sideFlick.contentHeight > sideFlick.height + 1
            x: root.sideW - 6
            y: sideFlick.y + (sideFlick.contentY / Math.max(1, sideFlick.contentHeight)) * sideFlick.height
            width: 2
            height: Math.max(24, (sideFlick.height / Math.max(1, sideFlick.contentHeight)) * sideFlick.height)
            radius: 1
            color: Qt.alpha(Theme.fg, 0.25)
        }

        // the rule between the pages and the settings
        Rectangle {
            x: root.sideW
            y: 18
            width: 1
            height: parent.height - 36
            color: Qt.alpha(Theme.fg, 0.08)
        }

        // Pinned page header: stays fixed above the scroll region so scrolled rows
        // never crash into or clip against the window's top rounded corners.
        Text {
            id: pageTitle
            x: root.sideW + 21
            y: 18
            width: parent.width - x - (undoResetPill.visible ? undoResetPill.width + 28 : 20)
            text: Schema.GROUPS.find(g => g.id === root.group).title
            elide: Text.ElideRight
            color: Theme.fg
            font.family: Theme.fontFamilySans
            font.pixelSize: Theme.fs(16)
            font.weight: Font.DemiBold
        }

        // Brief undo pill shown after resetting a setting with `R`.
        Rectangle {
            id: undoResetPill
            visible: root.resetUndo !== null
            anchors.right: parent.right
            anchors.rightMargin: 20
            anchors.verticalCenter: pageTitle.verticalCenter
            width: undoResetLabel.implicitWidth + 16
            height: 22
            radius: Theme.full(height)
            color: Qt.alpha(Theme.accent, 0.16)
            border.width: Theme.bw(1)
            border.color: Theme.accent
            Accessible.role: Accessible.Button
            Accessible.name: "Undo setting reset"

            Text {
                id: undoResetLabel
                anchors.centerIn: parent
                text: "Reset · Undo"
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                font.weight: Font.Medium
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.undoReset()
            }
        }

        // the settings of the page; inset below the header and above the bottom
        // radius so clipping stays cleanly inside the pane's margins
        Flickable {
            id: content
            x: root.sideW + 1
            y: pageTitle.y + pageTitle.height + 12
            width: parent.width - x
            height: parent.height - y - 16
            contentWidth: width
            contentHeight: body.implicitHeight + 4
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: body
                x: 20
                y: 0
                width: content.width - 40
                spacing: 12

                Rectangle {
                    id: listBox
                    width: parent.width
                    height: list.implicitHeight
                    radius: Theme.r(16)
                    color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.05)
                    border.width: Theme.softSkin ? Theme.bw(1) : 0
                    border.color: Theme.surfaceBorder

                    Column {
                        id: list
                        width: parent.width

                        Repeater {
                            id: rowRepeater
                            model: root.rows

                            Column {
                                id: item
                                required property var modelData
                                required property int index
                                width: list.width
                                function focusField() { settingRow.focusField() }
                                function resetToDefault() { settingRow.resetToDefault() }
                                // hidden, not taken out of the model, so that the row of
                                // the bar style is not rebuilt under the click that changes it
                                visible: Schema.appliesTo(modelData, UserSettings.barStyle)
                                    && Schema.requirementsMet(modelData, UserSettings)

                                // a thin rule between visible rows (never above the first visible row)
                                Rectangle {
                                    visible: root.visibleRows.length > 0 && root.visibleRows[0].key !== item.modelData.key
                                    x: 14
                                    width: parent.width - 28
                                    height: 1
                                    color: Qt.alpha(Theme.fg, 0.06)
                                }
                                SettingRow {
                                    id: settingRow
                                    width: parent.width
                                    def: item.modelData
                                    focused: root.selectedKey === item.modelData.key
                                    onEditDone: keys.forceActiveFocus()
                                }
                            }
                        }
                    }
                }

                // the order of the bar's modules within their sides
                Row {
                    visible: root.group === "bar"
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Module order"
                        color: root.orderFocused ? Theme.accent : Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    Rectangle {
                        visible: root.orderFocused && barOrder.kbGrabbed
                        anchors.verticalCenter: parent.verticalCenter
                        width: grabLbl.implicitWidth + 12
                        height: 18
                        radius: Theme.full(height)
                        color: Qt.alpha(Theme.accent, 0.18)

                        Text {
                            id: grabLbl
                            anchors.centerIn: parent
                            text: "Grabbed"
                            color: Theme.accent
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.DemiBold
                        }
                    }
                }
                BarOrder {
                    id: barOrder
                    visible: root.group === "bar"
                    width: parent.width
                    kbActive: root.group === "bar" && root.orderFocused
                    onRequestLeaveUp: {
                        root.orderFocused = false
                        root.selectedRow = Math.max(0, root.visibleRows.length - 1)
                        Sounds.play("slide")
                        Qt.callLater(() => root.ensureRowVisible())
                    }
                    onFocusMoved: Qt.callLater(() => root.ensureBarOrderVisible())
                }

                // Actions footer for Launcher (edit custom bangs & aliases / clear frecency history)
                Row {
                    visible: root.group === "launcher"
                    width: parent.width
                    spacing: 8

                    Rectangle {
                        height: 32
                        width: bangsBtnRow.implicitWidth + 24
                        radius: Theme.r(10)
                        color: bangsBtnMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                        border.width: Theme.softSkin ? Theme.bw(1) : 0
                        border.color: Theme.surfaceBorder
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Row {
                            id: bangsBtnRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰏫"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.iconSm
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Edit bangs & aliases"
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                            }
                        }
                        MouseArea {
                            id: bangsBtnMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Sounds.play("launch")
                                AppLauncherState.openBangsConfig()
                            }
                        }
                    }

                    Rectangle {
                        height: 32
                        width: clearFrecRow.implicitWidth + 24
                        radius: Theme.r(10)
                        color: clearFrecMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.08)
                        border.width: Theme.softSkin ? Theme.bw(1) : 0
                        border.color: Theme.surfaceBorder
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Row {
                            id: clearFrecRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰃢"
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.iconSm
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Clear frecency"
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                            }
                        }
                        MouseArea {
                            id: clearFrecMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Sounds.play("toggle")
                                AppLauncherState.clearRecents()
                                PillState.flash("Launcher history cleared")
                            }
                        }
                    }
                }

                // Focusable action rows for Window Manager overrides (reset defaults / open override file)
                Rectangle {
                    id: wmActionsBox
                    visible: root.group === "wm"
                    width: parent.width
                    height: wmActionCol.implicitHeight
                    radius: Theme.r(16)
                    color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.05)
                    border.width: Theme.softSkin ? Theme.bw(1) : 0
                    border.color: Theme.surfaceBorder

                    Column {
                        id: wmActionCol
                        width: parent.width

                        Repeater {
                            id: wmActionRepeater
                            model: root.wmActions

                            Item {
                                id: wmRow
                                required property var modelData
                                required property int index
                                readonly property bool isFocused: root.selectedKey === modelData.key
                                readonly property bool isArmed: modelData.key === "__wm_reset" && root.wmResetArmed

                                width: wmActionCol.width
                                height: 44

                                Accessible.role: Accessible.Button
                                Accessible.name: wmRow.isArmed ? "Confirm reset defaults" : wmRow.modelData.label

                                Rectangle {
                                    visible: wmRow.index > 0
                                    x: 14
                                    width: parent.width - 28
                                    height: 1
                                    color: Qt.alpha(Theme.fg, 0.06)
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    radius: Theme.r(10)
                                    visible: wmRow.isFocused || wmRow.isArmed
                                    color: wmRow.isArmed ? Qt.alpha(Theme.alert, 0.14) : Qt.alpha(Theme.accent, 0.10)

                                    Rectangle {
                                        x: 3
                                        y: 8
                                        width: 3
                                        height: parent.height - 16
                                        radius: Theme.full(width)
                                        color: wmRow.isArmed ? Theme.alert : Theme.accent
                                    }
                                }

                                Row {
                                    x: 14
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 8

                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: wmRow.modelData.glyph
                                        color: wmRow.isArmed ? Theme.alert : Theme.fgMuted
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.iconSm
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: wmRow.modelData.label
                                        color: wmRow.isArmed ? Theme.alert : Theme.fg
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(13)
                                        font.weight: wmRow.isArmed ? Font.Medium : Font.Normal
                                    }
                                }

                                Text {
                                    visible: wmRow.isArmed
                                    anchors.right: parent.right
                                    anchors.rightMargin: 14
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Press again to confirm"
                                    color: Theme.alert
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Medium
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.keyboardFocus = true
                                        root.selectedRow = root.visibleRows.length + wmRow.index
                                        root.triggerWmAction(wmRow.modelData.key)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
