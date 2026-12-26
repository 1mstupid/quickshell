import QtQuick
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"

// Schedule tab of PlannerPanel:
//   - "day"     : Chronological daily timeline (routine blocks, dated events, time-blocked tasks)
//                 with per-day skip/restore (`o`), ±15m shift (`+`/`-`), event creation (`n`),
//                 and task time-blocking (`b`).
//   - "week"    : Mon–Sun weekly overview grid; press Enter on any day to open its timeline.
//   - "routine" : Interactive Routine Blueprint editor for Clock blocks and Mon–Sun Week cells.
Item {
    id: tab

    signal reclaimFocus()

    property string subView: "day" // "day" | "week" | "routine"
    property string activeDate: Planner.today
    property int selectedIndex: 0

    // Week / Routine editor cursors
    property int weekDayIdx: 0
    property string routinePane: "clock" // "clock" | "grid"
    property int clockIdx: 0
    property int gridRow: 0
    property int gridCol: 0

    // Inline prompt state: "" | "event" | "blockTask" | "addClock" | "editClock" | "editCell"
    property string promptMode: ""
    property string promptTargetId: ""
    property int pickTaskIdx: 0

    readonly property bool textInputActive: promptInput.activeFocus

    readonly property var timeline: {
        Planner.revision
        return Planner.dayTimelineFor(activeDate)
    }
    readonly property var selectedEntry: timeline.length > 0
        ? timeline[Math.max(0, Math.min(timeline.length - 1, selectedIndex))]
        : null

    readonly property var blockableTasks: {
        Planner.revision
        return Planner.tasks.filter(t => !t.done && (t.due === "" || t.due <= activeDate) && t.time === "")
    }

    readonly property var weekDays: {
        const d = Planner.toDate(activeDate)
        const monOff = (d.getDay() + 6) % 7
        const mon = Planner.addDays(activeDate, -monOff)
        const out = []
        for (let i = 0; i < 7; i++) {
            const ds = Planner.addDays(mon, i)
            const tl = Planner.dayTimelineFor(ds)
            const evCount = tl.filter(x => x.entryKind === "event" || x.entryKind === "task").length
            out.push({
                date: ds,
                dayNum: Planner.toDate(ds).getDay(),
                label: Qt.formatDate(Planner.toDate(ds), "ddd d"),
                isToday: ds === Planner.today,
                timeline: tl,
                extraCount: evCount
            })
        }
        return out
    }

    readonly property var routineCols: {
        const wv = Planner.weekView
        return wv && Array.isArray(wv.cols) ? wv.cols : []
    }
    readonly property var routineDayOrder: [1, 2, 3, 4, 5, 6, 0]
    readonly property var routineDayNames: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    onTimelineChanged: {
        if (selectedIndex >= timeline.length)
            selectedIndex = Math.max(0, timeline.length - 1)
    }

    function openPrompt(mode, initial, targetId) {
        promptMode = mode
        promptTargetId = targetId || ""
        promptInput.text = initial || ""
        pickTaskIdx = 0
        promptInput.forceActiveFocus()
        if (initial) promptInput.selectAll()
    }

    function cancelPrompt() {
        promptMode = ""
        promptTargetId = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()
    }

    function commitPrompt() {
        const raw = promptInput.text.trim()
        const mode = promptMode
        const tid = promptTargetId
        promptMode = ""
        promptTargetId = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()

        if (mode === "event") {
            // Syntax: "14:00-15:30 Dentist" or "14:00 Dentist"
            const m = /^(\d{1,2}:\d{2})(?:\s*[-–—]\s*(\d{1,2}:\d{2}))?\s+(.+)$/.exec(raw)
            if (m) {
                const s = Planner.toMin(m[1])
                const e = m[2] ? Planner.toMin(m[2]) : (s + 60)
                if (s >= 0)
                    Planner.addEvent(m[3].trim(), activeDate, s, e > s ? e : s + 60, "Event", "")
            }
        } else if (mode === "blockTask") {
            const t = blockableTasks[Math.max(0, Math.min(blockableTasks.length - 1, pickTaskIdx))]
            if (!t) return
            const m = /^(\d{1,2}:\d{2})(?:\s*[-–—]\s*(\d{1,2}:\d{2}))?$/.exec(raw)
            if (m) {
                const s = Planner.toMin(m[1])
                const e = m[2] ? Planner.toMin(m[2]) : (t.estimate > 0 ? s + t.estimate : s + 45)
                if (s >= 0)
                    Planner.timeBlockTask(t.id, activeDate, s, e > s ? e : s + 30)
            }
        } else if (mode === "addClock" || mode === "editClock") {
            // Syntax: "05:00-07:30 Bloco 1 | Emergência | yes" or "18:15 Shutdown"
            const m = /^(\d{1,2}:\d{2})(?:\s*[-–—]\s*(\d{1,2}:\d{2}))?\s+(.+)$/.exec(raw)
            if (!m) return
            const s = Planner.toMin(m[1])
            const e = m[2] ? Planner.toMin(m[2]) : null
            const parts = m[3].split("|").map(x => x.trim())
            const name = parts[0] || ""
            const kind = parts[1] || ""
            const plan = parts[2] ? /^(y|yes|s|sim|1|true)$/i.test(parts[2]) : false
            if (s < 0 || !name) return
            if (mode === "addClock")
                Planner.addRoutineClockBlock(name, s, e, kind, plan)
            else
                Planner.updateRoutineClockBlock(tid, { start: s, end: e, name: name, kind: kind, plan: plan })
        } else if (mode === "editCell") {
            const dNum = routineDayOrder[gridRow]
            const col = routineCols[gridCol]
            if (col)
                Planner.setRoutineWeekCell(dNum, col.blockKey, raw === "-" ? "" : raw)
        }
    }

    function nudgeRoutine(entry, deltaMin) {
        if (!entry || entry.entryKind !== "routine" || entry.skipped)
            return
        const s = Math.max(0, Math.min(23 * 60, entry.start + deltaMin))
        const dur = Math.max(15, entry.end - entry.start)
        const e = Math.min(23 * 60 + 59, s + dur)
        Planner.setRoutineOverride(activeDate, entry.blockKey, { start: s, end: e })
    }

    function handleKey(event): bool {
        if (textInputActive)
            return false
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        // Cycle Day / Week / Routine sub-views with [ and ]
        if (k === Qt.Key_BracketRight) {
            subView = subView === "day" ? "week" : subView === "week" ? "routine" : "day"
            Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_BracketLeft) {
            subView = subView === "day" ? "routine" : subView === "routine" ? "week" : "day"
            Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_U && Planner.canUndo) {
            Planner.undo()
            return true
        }

        if (subView === "day") {
            if (k === Qt.Key_Left || k === Qt.Key_H) {
                activeDate = Planner.addDays(activeDate, -1)
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_Right || k === Qt.Key_L) {
                activeDate = Planner.addDays(activeDate, 1)
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_0 || k === Qt.Key_T) {
                activeDate = Planner.today
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                if (timeline.length > 0) {
                    selectedIndex = Math.min(timeline.length - 1, selectedIndex + 1)
                    dayList.positionViewAtIndex(selectedIndex, ListView.Contain)
                }
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                if (timeline.length > 0) {
                    selectedIndex = Math.max(0, selectedIndex - 1)
                    dayList.positionViewAtIndex(selectedIndex, ListView.Contain)
                }
                return true
            }
            if (k === Qt.Key_N || k === Qt.Key_A) {
                openPrompt("event", "")
                return true
            }
            if (k === Qt.Key_B && blockableTasks.length > 0) {
                openPrompt("blockTask", Planner.fmtTime(Math.max(Planner.nowMin, 9 * 60)))
                return true
            }
            const cur = selectedEntry
            if (!cur) return false

            if (k === Qt.Key_O && cur.entryKind === "routine") {
                Planner.setRoutineOverride(activeDate, cur.blockKey, { skipped: !cur.skipped })
                return true
            }
            if (k === Qt.Key_R && cur.entryKind === "routine" && cur.overridden) {
                Planner.clearRoutineOverride(activeDate, cur.blockKey)
                Sounds.play("toggle")
                return true
            }
            if ((k === Qt.Key_Plus || k === Qt.Key_Equal) && cur.entryKind === "routine") {
                nudgeRoutine(cur, 15)
                return true
            }
            if (k === Qt.Key_Minus && cur.entryKind === "routine") {
                nudgeRoutine(cur, -15)
                return true
            }
            if ((k === Qt.Key_Return || k === Qt.Key_Enter) && cur.planned && !cur.skipped) {
                if (cur.task) {
                    Planner.openTask(cur.task.id)
                    Sounds.play("page")
                } else if (cur.slot) {
                    const mat = Planner.materializeSlot(
                        Object.assign({ due: activeDate }, cur.slot),
                        false,
                        Planner.subtasksFor(cur.slot.title, Planner.toDate(activeDate).getDay())
                    )
                    if (mat) { Planner.openTask(mat.id); Sounds.play("page") }
                }
                return true
            }
            if (k === Qt.Key_F && cur.planned && !cur.skipped) {
                if (cur.task) {
                    TaskFocus.focus(cur.task)
                    Sounds.play("toggle")
                } else if (cur.slot) {
                    const mat = Planner.materializeSlot(
                        Object.assign({ due: activeDate }, cur.slot),
                        false,
                        Planner.subtasksFor(cur.slot.title, Planner.toDate(activeDate).getDay())
                    )
                    if (mat) { TaskFocus.focus(mat); Sounds.play("toggle") }
                }
                return true
            }
            if (k === Qt.Key_Space && cur.planned && !cur.skipped) {
                if (cur.task)
                    Planner.toggleTask(cur.task.id)
                else if (cur.slot)
                    Planner.materializeSlot(Object.assign({ due: activeDate }, cur.slot), true,
                        Planner.subtasksFor(cur.slot.title, Planner.toDate(activeDate).getDay()))
                return true
            }
            if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
                if (cur.entryKind === "event" && cur.event) {
                    Planner.removeEvent(cur.event.id)
                    return true
                }
                if (cur.entryKind === "task" && cur.task) {
                    Planner.timeBlockTask(cur.task.id, cur.task.due, -1, -1)
                    return true
                }
            }
            return false
        }

        if (subView === "week") {
            if (k === Qt.Key_Left || k === Qt.Key_H) {
                activeDate = Planner.addDays(activeDate, -7)
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_Right || k === Qt.Key_L) {
                activeDate = Planner.addDays(activeDate, 7)
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_0 || k === Qt.Key_T) {
                activeDate = Planner.today
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                weekDayIdx = Math.min(6, weekDayIdx + 1)
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                weekDayIdx = Math.max(0, weekDayIdx - 1)
                return true
            }
            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                if (weekDays[weekDayIdx]) {
                    activeDate = weekDays[weekDayIdx].date
                    subView = "day"
                    Sounds.play("page")
                }
                return true
            }
            return false
        }

        if (subView === "routine") {
            if (k === Qt.Key_G) {
                routinePane = routinePane === "clock" ? "grid" : "clock"
                Sounds.play("slide")
                return true
            }
            if (routinePane === "clock") {
                const clks = Planner.routine.clock || []
                if (k === Qt.Key_Down || k === Qt.Key_J) {
                    if (clks.length > 0) clockIdx = Math.min(clks.length - 1, clockIdx + 1)
                    return true
                }
                if (k === Qt.Key_Up || k === Qt.Key_K) {
                    if (clks.length > 0) clockIdx = Math.max(0, clockIdx - 1)
                    return true
                }
                if (k === Qt.Key_A || k === Qt.Key_N) {
                    openPrompt("addClock", "")
                    return true
                }
                const c = clks[Math.max(0, Math.min(clks.length - 1, clockIdx))]
                if (!c) return false
                if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_E) {
                    const span = c.end !== null ? (Planner.fmtTime(c.start) + "-" + Planner.fmtTime(c.end)) : Planner.fmtTime(c.start)
                    const init = span + " " + c.name + (c.kind ? (" | " + c.kind) : "") + (c.plan ? " | yes" : "")
                    openPrompt("editClock", init, c.id)
                    return true
                }
                if (k === Qt.Key_P && c.end !== null) {
                    Planner.updateRoutineClockBlock(c.id, { plan: !c.plan })
                    return true
                }
                if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
                    Planner.removeRoutineClockBlock(c.id)
                    return true
                }
                return false
            } else {
                const cols = routineCols
                if (k === Qt.Key_Down || k === Qt.Key_J) { gridRow = Math.min(6, gridRow + 1); return true }
                if (k === Qt.Key_Up || k === Qt.Key_K) { gridRow = Math.max(0, gridRow - 1); return true }
                if (k === Qt.Key_Right || k === Qt.Key_L) { if (cols.length > 0) gridCol = Math.min(cols.length - 1, gridCol + 1); return true }
                if (k === Qt.Key_Left || k === Qt.Key_H) { if (cols.length > 0) gridCol = Math.max(0, gridCol - 1); return true }
                if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_E) {
                    if (cols[gridCol]) {
                        const dKey = String(routineDayOrder[gridRow])
                        const curSubj = (Planner.routine.week[dKey] && Planner.routine.week[dKey][cols[gridCol].blockKey]) || ""
                        openPrompt("editCell", curSubj)
                    }
                    return true
                }
                if (k === Qt.Key_D || k === Qt.Key_Minus || k === Qt.Key_Backspace) {
                    if (cols[gridCol])
                        Planner.setRoutineWeekCell(routineDayOrder[gridRow], cols[gridCol].blockKey, "")
                    return true
                }
                return false
            }
        }
        return false
    }

    Column {
        anchors.fill: parent
        spacing: 8

        // ── Top Controls: Sub-view Switcher + Date / Action Controls ─────────
        Item {
            width: parent.width
            height: 28

            // Day | Week | Routine segmented pill
            Rectangle {
                id: subSwitch
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: subSwitchRow.implicitWidth + 6
                height: 26
                radius: Theme.r(8)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)

                Row {
                    id: subSwitchRow
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        model: [
                            { key: "day", label: "Day" },
                            { key: "week", label: "Week" },
                            { key: "routine", label: "Routine" }
                        ]

                        Rectangle {
                            required property var modelData
                            readonly property bool active: tab.subView === modelData.key
                            width: swLbl.implicitWidth + 16
                            height: 20
                            radius: Theme.r(6)
                            color: active ? Theme.accent : (swMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent")
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Text {
                                id: swLbl
                                anchors.centerIn: parent
                                text: modelData.label
                                color: active ? Theme.onAccent : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                                font.weight: active ? Font.Medium : Font.Normal
                            }
                            MouseArea {
                                id: swMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: { tab.subView = modelData.key; Sounds.play("slide") }
                            }
                        }
                    }
                }
            }

            // Day date navigator
            Row {
                visible: tab.subView === "day"
                anchors.centerIn: parent
                spacing: 8

                Rectangle {
                    width: 22; height: 22; radius: Theme.r(6)
                    color: Qt.alpha(Theme.fg, prevMa.containsMouse ? 0.14 : 0.06)
                    Text { anchors.centerIn: parent; text: "‹"; color: Theme.fg; font.pixelSize: Theme.fs(13) }
                    MouseArea {
                        id: prevMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: { tab.activeDate = Planner.addDays(tab.activeDate, -1); Sounds.play("slide") }
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Qt.formatDate(Planner.toDate(tab.activeDate), "ddd, MMM d")
                        + (tab.activeDate === Planner.today ? " · Today" : "")
                    color: tab.activeDate === Planner.today ? Theme.fg : Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Medium
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: { tab.activeDate = Planner.today; Sounds.play("slide") }
                    }
                }
                Rectangle {
                    width: 22; height: 22; radius: Theme.r(6)
                    color: Qt.alpha(Theme.fg, nextMa.containsMouse ? 0.14 : 0.06)
                    Text { anchors.centerIn: parent; text: "›"; color: Theme.fg; font.pixelSize: Theme.fs(13) }
                    MouseArea {
                        id: nextMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: { tab.activeDate = Planner.addDays(tab.activeDate, 1); Sounds.play("slide") }
                    }
                }
            }

            // Right action buttons per sub-view
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    visible: tab.subView === "day"
                    width: evBtnTxt.implicitWidth + 14; height: 22; radius: Theme.r(7)
                    color: Qt.alpha(Theme.fg, evBtnMa.containsMouse ? 0.14 : 0.07)
                    Text { id: evBtnTxt; anchors.centerIn: parent; text: "+ Event"; color: Theme.fgMuted; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(10) }
                    MouseArea {
                        id: evBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: tab.openPrompt("event", "")
                    }
                }

                Rectangle {
                    visible: tab.subView === "day" && tab.blockableTasks.length > 0
                    width: blkBtnTxt.implicitWidth + 14; height: 22; radius: Theme.r(7)
                    color: Qt.alpha(Theme.accent, blkBtnMa.containsMouse ? 0.24 : 0.14)
                    Text { id: blkBtnTxt; anchors.centerIn: parent; text: "+ Block Task"; color: Theme.accent; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(10); font.weight: Font.Medium }
                    MouseArea {
                        id: blkBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: tab.openPrompt("blockTask", Planner.fmtTime(Math.max(Planner.nowMin, 9 * 60)))
                    }
                }

                Rectangle {
                    visible: tab.subView === "routine"
                    width: rtPaneTxt.implicitWidth + 14; height: 22; radius: Theme.r(7)
                    color: Qt.alpha(Theme.fg, rtPaneMa.containsMouse ? 0.14 : 0.07)
                    Text { id: rtPaneTxt; anchors.centerIn: parent; text: tab.routinePane === "clock" ? "Weekly Grid" : "Clock Blocks"; color: Theme.fgMuted; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(10) }
                    MouseArea {
                        id: rtPaneMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: { tab.routinePane = tab.routinePane === "clock" ? "grid" : "clock"; Sounds.play("slide") }
                    }
                }

                Rectangle {
                    visible: tab.subView === "routine" && tab.routinePane === "clock"
                    width: addClkTxt.implicitWidth + 14; height: 22; radius: Theme.r(7)
                    color: Qt.alpha(Theme.accent, addClkMa.containsMouse ? 0.24 : 0.14)
                    Text { id: addClkTxt; anchors.centerIn: parent; text: "+ Block"; color: Theme.accent; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(10); font.weight: Font.Medium }
                    MouseArea {
                        id: addClkMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: tab.openPrompt("addClock", "")
                    }
                }
            }
        }

        // ── Inline Prompt (Add Event / Time-Block Task / Routine Edit) ───────
        Column {
            visible: tab.promptMode !== ""
            width: parent.width
            spacing: 5

            // Task picker strip when time-blocking an unscheduled Today/Inbox task
            Flow {
                visible: tab.promptMode === "blockTask"
                width: parent.width
                spacing: 5

                Repeater {
                    model: tab.blockableTasks.slice(0, 6)

                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool chosen: tab.pickTaskIdx === index
                        width: Math.min(180, ptLbl.implicitWidth + 14)
                        height: 20
                        radius: Theme.r(6)
                        color: chosen ? Theme.accent : Qt.alpha(Theme.fg, 0.08)

                        Text {
                            id: ptLbl
                            anchors.centerIn: parent
                            width: parent.width - 10
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: modelData.title
                            color: chosen ? Theme.onAccent : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: tab.pickTaskIdx = index
                        }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: 32
                radius: Theme.r(9)
                color: Qt.alpha(Theme.accent, 0.12)
                border.width: Theme.bw(1)
                border.color: Theme.accent

                Text {
                    id: pLbl
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: tab.promptMode === "event" ? "Event:"
                        : tab.promptMode === "blockTask" ? "Slot:"
                        : tab.promptMode === "editCell" ? "Subject:"
                        : "Block:"
                    color: Theme.accent
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Medium
                }

                TextInput {
                    id: promptInput
                    anchors.left: pLbl.right
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.fg
                    selectionColor: Qt.alpha(Theme.accent, 0.35)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    onAccepted: tab.commitPrompt()
                    Keys.onEscapePressed: event => { tab.cancelPrompt(); event.accepted = true }
                    Keys.onUpPressed: if (tab.promptMode === "blockTask" && tab.pickTaskIdx > 0) tab.pickTaskIdx--
                    Keys.onDownPressed: if (tab.promptMode === "blockTask" && tab.pickTaskIdx + 1 < tab.blockableTasks.length) tab.pickTaskIdx++

                    Text {
                        visible: promptInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: tab.promptMode === "event" ? "14:00-15:00 Meeting with advisor"
                            : tab.promptMode === "blockTask" ? "14:00-15:00 (↑/↓ picks task)"
                            : tab.promptMode === "editCell" ? "Subject name (or - to clear)"
                            : "08:00-10:00 Bloco 1 | Focus | yes"
                        color: Theme.fgFaint
                        font: promptInput.font
                    }
                }
            }
        }

        // ── View 1: Day Timeline ─────────────────────────────────────────────
        Item {
            visible: tab.subView === "day"
            width: parent.width
            height: Math.max(80, parent.height - y)

            Text {
                visible: tab.timeline.length === 0
                anchors.centerIn: parent
                text: "Day off — no blocks or events scheduled"
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }

            ListView {
                id: dayList
                anchors.fill: parent
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: tab.timeline

                delegate: Rectangle {
                    id: tlRow
                    required property var modelData
                    required property int index
                    readonly property bool sel: tab.selectedIndex === index
                    readonly property bool isNow: tab.activeDate === Planner.today
                        && !modelData.skipped && modelData.entryKind !== "marker"
                        && modelData.start <= Planner.nowMin && Planner.nowMin < modelData.end
                    readonly property var prj: modelData.projectId ? Planner.projectById(modelData.projectId) : null
                    readonly property color barCol: modelData.skipped ? Theme.fgFaint
                        : modelData.entryKind === "event" ? Theme.accent
                        : modelData.entryKind === "task" ? (prj ? prj.color : Theme.green)
                        : modelData.planned ? Theme.primary : Theme.fgFaint

                    width: dayList.width
                    height: modelData.entryKind === "marker" ? 26 : 40
                    radius: Theme.r(10)
                    opacity: modelData.skipped ? 0.45 : (modelData.done ? 0.58 : 1.0)
                    color: sel ? Qt.alpha(Theme.primary, Theme.light ? 0.14 : 0.18)
                        : isNow ? Qt.alpha(Theme.accent, 0.10)
                        : (modelData.entryKind === "marker" ? "transparent" : Qt.alpha(Theme.fg, 0.04))
                    border.width: sel || isNow ? Theme.bw(1) : 0
                    border.color: sel ? Qt.alpha(Theme.primary, 0.5) : Qt.alpha(Theme.accent, 0.45)

                    // Time column
                    Text {
                        id: tlTime
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 96
                        text: modelData.endTime !== ""
                            ? (Format.fmtTimeStr(modelData.time, UserSettings.clock24) + "–" + Format.fmtTimeStr(modelData.endTime, UserSettings.clock24))
                            : Format.fmtTimeStr(modelData.time, UserSettings.clock24)
                        color: tlRow.isNow ? Theme.accent : Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                        font.weight: tlRow.isNow ? Font.Medium : Font.Normal
                        font.features: ({ "tnum": 1 })
                    }

                    // Color rail
                    Rectangle {
                        id: rail
                        anchors.left: tlTime.right
                        anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3
                        height: modelData.entryKind === "marker" ? 10 : 20
                        radius: 2
                        color: tlRow.barCol
                    }

                    // Title + block subtitle
                    Column {
                        anchors.left: rail.right
                        anchors.leftMargin: 10
                        anchors.right: tlMeta.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1

                        Text {
                            width: parent.width
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: modelData.title
                            color: modelData.entryKind === "marker" ? Theme.fgFaint : Theme.fg
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(modelData.entryKind === "marker" ? 11 : 12)
                            font.weight: tlRow.isNow || tlRow.sel ? Font.Medium : Font.Normal
                            font.strikeout: modelData.done || modelData.skipped
                        }

                        Text {
                            visible: modelData.kind !== "" && modelData.entryKind !== "marker"
                            width: parent.width
                            elide: Text.ElideRight
                            text: (modelData.blockName && modelData.blockName !== modelData.title ? (modelData.blockName + " · ") : "")
                                + modelData.kind
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }
                    }

                    // Right status badges & quick actions
                    Row {
                        id: tlMeta
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        Rectangle {
                            visible: tlRow.isNow
                            anchors.verticalCenter: parent.verticalCenter
                            width: nowTxt.implicitWidth + 10; height: 16; radius: Theme.r(5)
                            color: Theme.accent
                            Text { id: nowTxt; anchors.centerIn: parent; text: "NOW"; color: Theme.onAccent; font.pixelSize: Theme.fs(8); font.bold: true }
                        }

                        Text {
                            visible: modelData.overridden && !modelData.skipped
                            anchors.verticalCenter: parent.verticalCenter
                            text: "edited"
                            color: Theme.accent
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }

                        Text {
                            visible: modelData.skipped
                            anchors.verticalCenter: parent.verticalCenter
                            text: "skipped"
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }

                        Text {
                            visible: modelData.done
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰄬"
                            color: Theme.accent
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(13)
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: tab.selectedIndex = index
                        onDoubleClicked: {
                            if (modelData.entryKind === "routine")
                                Planner.setRoutineOverride(tab.activeDate, modelData.blockKey, { skipped: !modelData.skipped })
                            else if (modelData.task)
                                Planner.toggleTask(modelData.task.id)
                        }
                    }
                }
            }
        }

        // ── View 2: Week Overview Grid ───────────────────────────────────────
        Item {
            visible: tab.subView === "week"
            width: parent.width
            height: Math.max(80, parent.height - y)

            ListView {
                anchors.fill: parent
                clip: true
                spacing: 5
                boundsBehavior: Flickable.StopAtBounds
                model: tab.weekDays

                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool sel: tab.weekDayIdx === index
                    readonly property var plannedBlocks: modelData.timeline.filter(x => x.planned && !x.skipped)

                    width: parent ? parent.width : 400
                    height: 46
                    radius: Theme.r(10)
                    color: sel ? Qt.alpha(Theme.primary, Theme.light ? 0.14 : 0.18)
                        : modelData.isToday ? Qt.alpha(Theme.accent, 0.08)
                        : Qt.alpha(Theme.fg, 0.04)
                    border.width: sel || modelData.isToday ? Theme.bw(1) : 0
                    border.color: sel ? Qt.alpha(Theme.primary, 0.5) : Qt.alpha(Theme.accent, 0.35)

                    Text {
                        id: wdLbl
                        anchors.left: parent.left
                        anchors.leftMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 64
                        text: modelData.label
                        color: modelData.isToday ? Theme.accent : Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: modelData.isToday || sel ? Font.DemiBold : Font.Normal
                    }

                    Row {
                        anchors.left: wdLbl.right
                        anchors.leftMargin: 8
                        anchors.right: wdCount.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5
                        clip: true

                        Repeater {
                            model: plannedBlocks.slice(0, 6)

                            Rectangle {
                                required property var modelData
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(92, wChipTxt.implicitWidth + 12)
                                height: 22
                                radius: Theme.r(6)
                                color: modelData.entryKind === "event" ? Qt.alpha(Theme.accent, 0.18)
                                    : modelData.entryKind === "task" ? Qt.alpha(Theme.green, 0.16)
                                    : Qt.alpha(Theme.fg, 0.07)

                                Text {
                                    id: wChipTxt
                                    anchors.centerIn: parent
                                    width: parent.width - 8
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: modelData.title
                                    color: modelData.done ? Theme.fgFaint : Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.strikeout: modelData.done
                                }
                            }
                        }

                        Text {
                            visible: plannedBlocks.length === 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Day off"
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                        }
                    }

                    Text {
                        id: wdCount
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: plannedBlocks.length > 0 ? (plannedBlocks.length + " blocks") : ""
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            tab.weekDayIdx = index
                            tab.activeDate = modelData.date
                            tab.subView = "day"
                            Sounds.play("page")
                        }
                    }
                }
            }
        }

        // ── View 3: Interactive Routine Blueprint Editor ─────────────────────
        Item {
            visible: tab.subView === "routine"
            width: parent.width
            height: Math.max(80, parent.height - y)

            // 3A. Clock blocks list
            ListView {
                visible: tab.routinePane === "clock"
                anchors.fill: parent
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: Planner.routine.clock || []

                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool sel: tab.clockIdx === index

                    width: parent ? parent.width : 400
                    height: 36
                    radius: Theme.r(9)
                    color: sel ? Qt.alpha(Theme.primary, 0.16) : Qt.alpha(Theme.fg, 0.04)
                    border.width: sel ? Theme.bw(1) : 0
                    border.color: Qt.alpha(Theme.primary, 0.45)

                    Text {
                        id: clkTime
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 104
                        text: modelData.end !== null
                            ? (Planner.fmtTime(modelData.start) + "–" + Planner.fmtTime(modelData.end))
                            : Planner.fmtTime(modelData.start)
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                        font.features: ({ "tnum": 1 })
                    }

                    Text {
                        anchors.left: clkTime.right
                        anchors.leftMargin: 8
                        anchors.right: clkRight.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        text: modelData.name + (modelData.kind ? (" · " + modelData.kind) : "")
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                    }

                    Row {
                        id: clkRight
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        Rectangle {
                            visible: modelData.end !== null
                            anchors.verticalCenter: parent.verticalCenter
                            width: plTxt.implicitWidth + 10; height: 18; radius: Theme.r(5)
                            color: modelData.plan ? Qt.alpha(Theme.accent, 0.2) : Qt.alpha(Theme.fg, 0.06)
                            Text {
                                id: plTxt; anchors.centerIn: parent
                                text: modelData.plan ? "Task" : "Fixed"
                                color: modelData.plan ? Theme.accent : Theme.fgFaint
                                font.pixelSize: Theme.fs(9)
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: Planner.updateRoutineClockBlock(modelData.id, { plan: !modelData.plan })
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "×"
                            color: delClkMa.containsMouse ? Theme.alert : Theme.fgFaint
                            font.pixelSize: Theme.fs(14)
                            MouseArea {
                                id: delClkMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: Planner.removeRoutineClockBlock(modelData.id)
                            }
                        }
                    }

                    MouseArea {
                        anchors.left: parent.left
                        anchors.right: clkRight.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        cursorShape: Qt.PointingHandCursor
                        onClicked: tab.clockIdx = index
                        onDoubleClicked: {
                            const span = modelData.end !== null
                                ? (Planner.fmtTime(modelData.start) + "-" + Planner.fmtTime(modelData.end))
                                : Planner.fmtTime(modelData.start)
                            tab.openPrompt("editClock",
                                span + " " + modelData.name + (modelData.kind ? (" | " + modelData.kind) : "") + (modelData.plan ? " | yes" : ""),
                                modelData.id)
                        }
                    }
                }
            }

            // 3B. Mon–Sun × Block Weekly Matrix editor
            Column {
                visible: tab.routinePane === "grid"
                anchors.fill: parent
                spacing: 4

                // Column headers
                Row {
                    width: parent.width
                    height: 22
                    spacing: 4

                    Item { width: 42; height: parent.height }

                    Repeater {
                        model: tab.routineCols

                        Text {
                            required property var modelData
                            width: Math.max(40, (parent.width - 42 - tab.routineCols.length * 4) / Math.max(1, tab.routineCols.length))
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: modelData.name
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                        }
                    }
                }

                // 7 weekday rows
                Repeater {
                    model: 7

                    Row {
                        id: gRowItem
                        required property int index
                        readonly property int dayNum: tab.routineDayOrder[index]

                        width: parent.width
                        height: 34
                        spacing: 4

                        Text {
                            width: 42
                            anchors.verticalCenter: parent.verticalCenter
                            text: tab.routineDayNames[gRowItem.index]
                            color: gRowItem.dayNum === Planner.weekday ? Theme.accent : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: gRowItem.dayNum === Planner.weekday ? Font.DemiBold : Font.Normal
                        }

                        Repeater {
                            model: tab.routineCols

                            Rectangle {
                                required property var modelData
                                required property int index
                                readonly property bool cellSel: tab.gridRow === gRowItem.index && tab.gridCol === index
                                readonly property string subj: {
                                    Planner.revision
                                    const w = Planner.routine.week[String(gRowItem.dayNum)]
                                    return (w && w[modelData.blockKey]) ? w[modelData.blockKey] : ""
                                }

                                width: Math.max(40, (gRowItem.width - 42 - tab.routineCols.length * 4) / Math.max(1, tab.routineCols.length))
                                height: gRowItem.height
                                radius: Theme.r(7)
                                color: cellSel ? Qt.alpha(Theme.accent, 0.22)
                                    : (subj !== "" ? Qt.alpha(Theme.fg, 0.06) : Qt.alpha(Theme.fg, 0.02))
                                border.width: cellSel ? Theme.bw(1) : 0
                                border.color: Theme.accent

                                Text {
                                    anchors.centerIn: parent
                                    width: parent.width - 8
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: subj !== "" ? subj : "–"
                                    color: subj !== "" ? Theme.fg : Theme.fgFaint
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        tab.gridRow = gRowItem.index
                                        tab.gridCol = index
                                        tab.openPrompt("editCell", subj)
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
