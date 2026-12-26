import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"
import "../common"

// Dedicated standalone keyboard-first Planner overlay (Today, Schedule, Projects & Goals, Habits, Inbox).
// Positioned via `UserSettings.plannerPos` (default: center) inside a dynamic PanelFrame.
// Toggled via `qs ipc call planner toggle`, App Launcher "Open Planner", TodoWidget header,
// or clicking the desktop ProgressWidget.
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "planner"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-planner"

    readonly property int screenW: root.width > 0 ? root.width : (root.screen ? root.screen.width : 1920)
    readonly property int screenH: root.height > 0 ? root.height : (root.screen ? root.screen.height : 1080)
    readonly property bool isSideEdge: UserSettings.plannerPos === "left" || UserSettings.plannerPos === "right"
    readonly property real panelW: Math.min(screenW - 40, isSideEdge ? 460 : 840)
    readonly property real panelH: Math.min(screenH - 88, isSideEdge ? 680 : 540)

    readonly property var tabs: [
        { key: "today",    label: "Today",    glyph: "󰄬" },
        { key: "schedule", label: "Schedule", glyph: "󰸗" },
        { key: "projects", label: "Projects", glyph: "󰉋" },
        { key: "habits",   label: "Habits",   glyph: "󰄳" },
        { key: "inbox",    label: "Inbox",    glyph: "󰇮" }
    ]

    readonly property bool hasFocusedTask: {
        Planner.revision
        return Planner.focusedTaskId !== "" && Planner.taskById(Planner.focusedTaskId) !== null
    }

    // 0 = closed, 1 = open
    property real t: 0

    function openPanel() {
        if (FocusMode.active) {
            Planner.hide()
            return
        }
        if (!PillState.claim("planner"))
            return
        Sounds.play("open")
        visible = true
        keyHost.forceActiveFocus()
        Qt.callLater(() => keyHost.forceActiveFocus())
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closePanel() {
        if (!visible)
            return
        Sounds.play("close")
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    function stepTab(delta) {
        Planner.closeTask()
        const idx = tabs.findIndex(x => x.key === Planner.activeTab)
        const cur = idx >= 0 ? idx : 0
        Planner.activeTab = tabs[(cur + delta + tabs.length) % tabs.length].key
        Sounds.play("slide")
    }

    function activeTabItem() {
        if (Planner.activeTab === "today") return todayTab
        if (Planner.activeTab === "schedule") return scheduleTab
        if (Planner.activeTab === "projects") return projectsTab
        if (Planner.activeTab === "habits") return habitsTab
        return inboxTab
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
                if (PillState.owner === "planner")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: Planner
        function onOpenChanged() {
            if (Planner.open) root.openPanel()
            else root.closePanel()
        }
        function onFocusedTaskIdChanged() {
            if (Planner.focusedTaskId !== "") {
                taskFocusView.resetTransient()
                keyHost.forceActiveFocus()
            }
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "planner" && root.visible)
                Planner.hide()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                Planner.hide()
        }
    }

    Connections {
        target: FocusMode
        function onActiveChanged() {
            if (FocusMode.active && root.visible)
                Planner.hide()
        }
    }

    // Click outside closes the Planner overlay.
    MouseArea {
        anchors.fill: parent
        onClicked: Planner.hide()
    }

    PanelFrame {
        id: frame
        position: UserSettings.plannerPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true

            Keys.onEscapePressed: event => {
                if (root.hasFocusedTask) {
                    if (taskFocusView.textInputActive)
                        return
                    Planner.closeTask()
                    Sounds.play("slide")
                    event.accepted = true
                    return
                }
                const view = root.activeTabItem()
                if (view && view.textInputActive)
                    return
                Planner.hide()
                event.accepted = true
            }

            Keys.onPressed: event => {
                const k = event.key
                const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                const ctrl = (event.modifiers & Qt.ControlModifier) !== 0

                if (root.hasFocusedTask) {
                    if (taskFocusView.textInputActive)
                        return
                    if (k === Qt.Key_Tab && !shift) {
                        root.stepTab(1)
                        event.accepted = true
                        return
                    }
                    if (k === Qt.Key_Backtab || (k === Qt.Key_Tab && shift)) {
                        root.stepTab(-1)
                        event.accepted = true
                        return
                    }
                    if (ctrl) {
                        if (k === Qt.Key_1) { Planner.closeTask(); Planner.activeTab = "today"; Sounds.play("slide"); event.accepted = true; return }
                        if (k === Qt.Key_2) { Planner.closeTask(); Planner.activeTab = "schedule"; Sounds.play("slide"); event.accepted = true; return }
                        if (k === Qt.Key_3) { Planner.closeTask(); Planner.activeTab = "projects"; Sounds.play("slide"); event.accepted = true; return }
                        if (k === Qt.Key_4) { Planner.closeTask(); Planner.activeTab = "habits"; Sounds.play("slide"); event.accepted = true; return }
                        if (k === Qt.Key_5) { Planner.closeTask(); Planner.activeTab = "inbox"; Sounds.play("slide"); event.accepted = true; return }
                    }
                    if (taskFocusView.handleKey(event))
                        event.accepted = true
                    return
                }

                const view = root.activeTabItem()
                if (view && view.textInputActive)
                    return
                if (k === Qt.Key_Tab && !shift) {
                    root.stepTab(1)
                    event.accepted = true
                    return
                }
                if (k === Qt.Key_Backtab || (k === Qt.Key_Tab && shift)) {
                    root.stepTab(-1)
                    event.accepted = true
                    return
                }
                // Shift+F jumps straight into the currently running TaskFocus task page
                if (shift && k === Qt.Key_F && TaskFocus.active && TaskFocus.item) {
                    Planner.openTask(TaskFocus.item.id)
                    Sounds.play("page")
                    event.accepted = true
                    return
                }
                // Direct 1-5 tab switching (Ctrl+1..5 works on every tab; bare 1-3 set priority on Inbox)
                if (ctrl || Planner.activeTab !== "inbox") {
                    if (k === Qt.Key_1) { Planner.activeTab = "today"; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_2) { Planner.activeTab = "schedule"; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_3) { Planner.activeTab = "projects"; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_4) { Planner.activeTab = "habits"; Sounds.play("slide"); event.accepted = true; return }
                    if (k === Qt.Key_5) { Planner.activeTab = "inbox"; Sounds.play("slide"); event.accepted = true; return }
                } else if (k === Qt.Key_4) {
                    Planner.activeTab = "habits"
                    Sounds.play("slide")
                    event.accepted = true
                    return
                } else if (k === Qt.Key_5) {
                    Planner.activeTab = "inbox"
                    event.accepted = true
                    return
                }
                if (view && view.handleKey && view.handleKey(event))
                    event.accepted = true
            }

            Column {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                // ── Top Navigation Header ────────────────────────────────────
                Item {
                    width: parent.width
                    height: 30

                    // 5-tab pill rail
                    Rectangle {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: tabRow.implicitWidth + 6
                        height: 30
                        radius: Theme.r(10)
                        color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)

                        Row {
                            id: tabRow
                            anchors.centerIn: parent
                            spacing: 2

                            Repeater {
                                model: root.tabs

                                Rectangle {
                                    required property var modelData
                                    readonly property bool active: Planner.activeTab === modelData.key
                                    readonly property int badgeCount: {
                                        Planner.revision
                                        if (modelData.key === "today") return Planner.agenda.length
                                        if (modelData.key === "inbox") return Planner.inboxTasks.length
                                        if (modelData.key === "projects") return Planner.activeProjects.length + Planner.activeGoals.length
                                        if (modelData.key === "habits") {
                                            let rem = 0
                                            for (const h of Planner.activeHabits)
                                                if (!Planner.habitDoneOn(h, Planner.today)) rem++
                                            return rem
                                        }
                                        return 0
                                    }

                                    width: tabInner.implicitWidth + 18
                                    height: 24
                                    radius: Theme.r(7)
                                    color: active ? Theme.accent
                                        : (tbMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent")
                                    Behavior on color { ColorAnimation { duration: 110 } }

                                    Row {
                                        id: tabInner
                                        anchors.centerIn: parent
                                        spacing: 6

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: modelData.glyph
                                            color: active ? Theme.onAccent : Theme.fgMuted
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(12)
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: modelData.label
                                            color: active ? Theme.onAccent : Theme.fgMuted
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(11)
                                            font.weight: active ? Font.Medium : Font.Normal
                                        }
                                        Text {
                                            visible: badgeCount > 0
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: String(badgeCount)
                                            color: active ? Qt.alpha(Theme.onAccent, 0.78) : Theme.fgFaint
                                            font.family: Theme.fontFamilyNum
                                            font.pixelSize: Theme.fs(10)
                                            font.features: ({ "tnum": 1 })
                                        }
                                    }

                                    MouseArea {
                                        id: tbMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            Planner.closeTask()
                                            Planner.activeTab = modelData.key
                                            Sounds.play("slide")
                                            keyHost.forceActiveFocus()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Right date + tracked-today readout
                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: Qt.formatDate(Planner.toDate(Planner.today), "ddd, MMM d")
                            + (Planner.tracked.todayMin > 0 ? ("  ·  " + Format.fmtMinutes(Planner.tracked.todayMin)) : "")
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: Theme.surfaceBorder
                }

                // ── Active Tab Body ──────────────────────────────────────────
                Item {
                    width: parent.width
                    height: Math.max(120, parent.height - y)

                    TodayTab {
                        id: todayTab
                        anchors.fill: parent
                        visible: !root.hasFocusedTask && Planner.activeTab === "today"
                        onReclaimFocus: keyHost.forceActiveFocus()
                    }

                    ScheduleTab {
                        id: scheduleTab
                        anchors.fill: parent
                        visible: !root.hasFocusedTask && Planner.activeTab === "schedule"
                        onReclaimFocus: keyHost.forceActiveFocus()
                    }

                    ProjectsTab {
                        id: projectsTab
                        anchors.fill: parent
                        visible: !root.hasFocusedTask && Planner.activeTab === "projects"
                        onReclaimFocus: keyHost.forceActiveFocus()
                    }

                    HabitsTab {
                        id: habitsTab
                        anchors.fill: parent
                        visible: !root.hasFocusedTask && Planner.activeTab === "habits"
                        onReclaimFocus: keyHost.forceActiveFocus()
                    }

                    InboxTab {
                        id: inboxTab
                        anchors.fill: parent
                        visible: !root.hasFocusedTask && Planner.activeTab === "inbox"
                        onReclaimFocus: keyHost.forceActiveFocus()
                    }

                    TaskFocusView {
                        id: taskFocusView
                        anchors.fill: parent
                        visible: root.hasFocusedTask
                        onReclaimFocus: keyHost.forceActiveFocus()
                    }
                }
            }
        }
    }
}
