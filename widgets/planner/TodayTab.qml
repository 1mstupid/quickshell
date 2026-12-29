import QtQuick
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"

// Today tab of PlannerPanel: merged Overdue + Today agenda (tasks, routine blocks, events),
// active TaskFocus strip, live token-parsed quick-add, inline edit / time-block / note bars,
// expandable subtasks, and full vim/arrow keyboard control.
Item {
    id: tab

    signal reclaimFocus()

    property int selectedIndex: 0
    property string expandedTaskKey: ""
    property int selectedSubIdx: -1
    property string noteExpandedKey: ""
    property bool showCompleted: false

    // Inline editor mode: "" | "edit" | "time" | "note"
    property string inlineMode: ""
    property string inlineTaskId: ""
    property string refusedKey: ""
    property string refusedText: ""
    property bool subInputActive: false

    readonly property bool textInputActive: quickInput.activeFocus || inlineInput.activeFocus || inlineNoteEditor.editActive || subInputActive

    Timer {
        id: refuseTimer
        interval: 2200
        onTriggered: { tab.refusedKey = ""; tab.refusedText = "" }
    }

    function rowKey(r) {
        if (!r) return ""
        if (r.task) return "t:" + r.task.id
        if (r.slot) return "s:" + r.slot.routineKey
        if (r.event) return "e:" + r.event.id
        return ""
    }

    // Build flattened navigable list of section headers + items (Overdue, Today, Completed).
    readonly property var flatRows: {
        Planner.revision
        const today = Planner.today
        const agenda = Planner.agenda
        const overdue = agenda.filter(r => r.late)
        const todayOpen = agenda.filter(r => !r.late)
        const todayEvents = Planner.events.filter(e => e.date === today)
            .slice().sort((a, b) => a.start - b.start)
        const doneToday = Planner.tasks.filter(t => t.done && t.due === today)
            .slice().sort((a, b) => b.completedAt - a.completedAt)

        const out = []
        if (overdue.length > 0) {
            out.push({ kind: "header", label: "OVERDUE", count: overdue.length, alert: true })
            for (const r of overdue)
                out.push({ kind: "agenda", key: rowKey(r), task: r.task, slot: null, agendaRow: r, isRoutine: r.isRoutine })
        }

        if (todayEvents.length > 0) {
            out.push({ kind: "header", label: "EVENTS", count: todayEvents.length, alert: false })
            for (const ev of todayEvents)
                out.push({ kind: "event", key: "e:" + ev.id, event: ev })
        }

        out.push({ kind: "header", label: "TODAY", count: todayOpen.length, alert: false })
        if (todayOpen.length === 0) {
            out.push({ kind: "empty", label: "Nothing left today" })
        } else {
            for (const r of todayOpen)
                out.push({
                    kind: "agenda",
                    key: r.task ? ("t:" + r.task.id) : ("s:" + r.routineKey),
                    task: r.task,
                    slot: r.kind === "slot" ? r : null,
                    agendaRow: r,
                    isRoutine: r.isRoutine
                })
        }

        if (doneToday.length > 0) {
            out.push({ kind: "doneToggle", label: "COMPLETED", count: doneToday.length })
            if (showCompleted) {
                for (const t of doneToday)
                    out.push({ kind: "doneTask", key: "t:" + t.id, task: t, slot: null, agendaRow: null, isRoutine: false })
            }
        }
        return out
    }

    readonly property var selectableIndices: {
        const idx = []
        for (let i = 0; i < flatRows.length; i++) {
            const k = flatRows[i].kind
            if (k === "agenda" || k === "event" || k === "doneTask" || k === "doneToggle")
                idx.push(i)
        }
        return idx
    }

    readonly property var selectedEntry: {
        if (selectableIndices.length === 0) return null
        const pos = Math.max(0, Math.min(selectableIndices.length - 1, selectedIndex))
        return flatRows[selectableIndices[pos]] ?? null
    }

    onSelectableIndicesChanged: {
        if (selectedIndex >= selectableIndices.length)
            selectedIndex = Math.max(0, selectableIndices.length - 1)
    }

    onSelectedIndexChanged: selectedSubIdx = -1

    function ensureSelectedVisible() {
        Qt.callLater(() => {
            if (selectedIndex < 0 || selectedIndex >= selectableIndices.length)
                return
            const rowIdx = selectableIndices[selectedIndex]
            listView.positionViewAtIndex(rowIdx, ListView.Contain)
            if (selectedSubIdx >= 0) {
                const item = listView.itemAtIndex(rowIdx)
                if (item) {
                    const subTop = item.y + 36 + selectedSubIdx * 26
                    const subBottom = subTop + 26
                    const viewTop = listView.contentY
                    const viewBottom = viewTop + listView.height
                    if (subBottom > viewBottom)
                        listView.contentY = Math.min(Math.max(0, listView.contentHeight - listView.height), subBottom - listView.height + 8)
                    else if (subTop < viewTop)
                        listView.contentY = Math.max(0, subTop - 8)
                }
            }
        })
    }

    // Live parsed preview of the quick-add text
    readonly property var parsedQuick: quickInput.text.trim() !== ""
        ? Planner.parseInput(quickInput.text, Planner.today)
        : null

    function ensureMaterialized(entry) {
        if (!entry) return null
        if (entry.task) return entry.task
        if (entry.slot)
            return Planner.materializeSlot(entry.slot, false, Planner.subtasksFor(entry.slot.title))
        return null
    }

    function canTickRow(entry) {
        if (!entry || !entry.isRoutine)
            return true
        const t = entry.task
        const subTotal = t ? (t.subTotal || 0) : 0
        const subProg = t ? (t.subProgress || 0) : 0
        if (subTotal > 0 && subProg >= 0.5)
            return true
        const planned = t && t.estimate > 0 ? t.estimate : (entry.slot ? (entry.slot.end - entry.slot.start) : Planner.minutesFor(entry.agendaRow ? entry.agendaRow.title : ""))
        if (planned <= 0)
            return true
        const spent = (t ? t.spent : 0) + (entry.agendaRow && TaskFocus.sameTask(entry.agendaRow) ? TaskFocus.elapsedMs / 60000 : 0)
        return spent >= planned / 2
    }

    function tickEntry(entry, force) {
        if (!entry) return
        if (entry.kind === "doneToggle") {
            showCompleted = !showCompleted
            Sounds.play("slide")
            return
        }
        if (entry.kind === "event")
            return
        if (!force && !canTickRow(entry)) {
            const planned = entry.task && entry.task.estimate > 0 ? entry.task.estimate
                : (entry.slot ? (entry.slot.end - entry.slot.start) : 0)
            const needed = Math.ceil(planned / 2)
            const spent = Math.floor((entry.task ? entry.task.spent : 0)
                + (entry.agendaRow && TaskFocus.sameTask(entry.agendaRow) ? TaskFocus.elapsedMs / 60000 : 0))
            refusedKey = entry.key
            refusedText = (spent > 0 ? Format.fmtMinutes(spent) : "0m") + " of " + Format.fmtMinutes(needed) + " needed"
            refuseTimer.restart()
            Sounds.play("slide")
            return
        }
        if (entry.slot)
            Planner.materializeSlot(entry.slot, true, Planner.subtasksFor(entry.slot.title))
        else if (entry.task)
            Planner.toggleTask(entry.task.id)
    }

    function focusEntry(entry) {
        const t = ensureMaterialized(entry)
        if (!t || t.done) return
        if (TaskFocus.sameTask(t))
            TaskFocus.toggle()
        else
            TaskFocus.focus(t)
        Sounds.play("toggle")
    }

    function openInline(mode, entry) {
        const t = ensureMaterialized(entry)
        if (!t) return
        inlineMode = mode
        inlineTaskId = t.id
        if (mode === "note") {
            inlineNoteEditor.startEdit(t.notes || "")
            return
        }
        if (mode === "edit")
            inlineInput.text = t.title
        else if (mode === "time")
            inlineInput.text = t.time ? (t.endTime ? (t.time + "-" + t.endTime) : t.time) : ""
        inlineInput.forceActiveFocus()
        inlineInput.selectAll()
    }

    function commitInlineNote(newText) {
        const id = inlineTaskId
        inlineMode = ""
        inlineTaskId = ""
        reclaimFocus()
        if (!id) return
        Planner.updateTask(id, { notes: newText })
        noteExpandedKey = newText !== "" ? ("t:" + id) : ""
        Sounds.play("toggle")
    }

    function commitInline() {
        const raw = inlineInput.text.trim()
        const id = inlineTaskId
        const mode = inlineMode
        inlineMode = ""
        inlineTaskId = ""
        inlineInput.focus = false
        reclaimFocus()
        if (!id) return
        if (mode === "edit" && raw !== "") {
            Planner.updateTaskFromText(id, raw)
            Sounds.play("done")
        } else if (mode === "time") {
            if (raw === "" || raw === "-") {
                Planner.timeBlockTask(id, undefined, -1, -1)
            } else {
                const m = /^(\d{1,2}:\d{2})(?:\s*[-–—]\s*(\d{1,2}:\d{2}))?$/.exec(raw)
                if (m) {
                    const s = Planner.toMin(m[1])
                    const e = m[2] ? Planner.toMin(m[2]) : -1
                    if (s >= 0)
                        Planner.timeBlockTask(id, undefined, s, e)
                }
            }
        } else if (mode === "note") {
            Planner.updateTask(id, { notes: raw })
            noteExpandedKey = raw !== "" ? ("t:" + id) : ""
            Sounds.play("toggle")
        }
    }

    function cancelInline() {
        inlineMode = ""
        inlineTaskId = ""
        inlineInput.focus = false
        reclaimFocus()
    }

    function handleKey(event): bool {
        if (textInputActive)
            return false
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        const cur = selectedEntry

        // Subtask-level navigation when stepping inside an expanded task
        if (cur && cur.task && expandedTaskKey === cur.key && selectedSubIdx >= 0) {
            const subs = cur.task.subtasks || []
            if (subs.length === 0) {
                selectedSubIdx = -1
            } else {
                if (selectedSubIdx >= subs.length)
                    selectedSubIdx = subs.length - 1
                if (k === Qt.Key_Left || k === Qt.Key_H) {
                    selectedSubIdx = -1
                    return true
                }
                if (shift && (k === Qt.Key_Up || k === Qt.Key_K)) {
                    if (selectedSubIdx > 0 && Planner.moveSubtask(cur.task.id, selectedSubIdx, -1)) {
                        selectedSubIdx--
                        ensureSelectedVisible()
                    }
                    return true
                }
                if (shift && (k === Qt.Key_Down || k === Qt.Key_J)) {
                    if (selectedSubIdx + 1 < subs.length && Planner.moveSubtask(cur.task.id, selectedSubIdx, 1)) {
                        selectedSubIdx++
                        ensureSelectedVisible()
                    }
                    return true
                }
                if (k === Qt.Key_Down || k === Qt.Key_J) {
                    if (selectedSubIdx + 1 < subs.length) {
                        selectedSubIdx++
                        ensureSelectedVisible()
                    } else if (selectedIndex + 1 < selectableIndices.length) {
                        selectedSubIdx = -1
                        selectedIndex++
                        ensureSelectedVisible()
                    }
                    return true
                }
                if (k === Qt.Key_Up || k === Qt.Key_K) {
                    if (selectedSubIdx > 0) {
                        selectedSubIdx--
                        ensureSelectedVisible()
                    } else {
                        selectedSubIdx = -1
                        ensureSelectedVisible()
                    }
                    return true
                }
                if (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter) {
                    if (subs[selectedSubIdx])
                        Planner.toggleSubtask(subs[selectedSubIdx].id, cur.task.id)
                    return true
                }
                if (k === Qt.Key_Plus || k === Qt.Key_Equal) {
                    if (subs[selectedSubIdx])
                        Planner.stepSubtask(subs[selectedSubIdx].id, 1, cur.task.id)
                    return true
                }
                if (k === Qt.Key_Minus) {
                    if (subs[selectedSubIdx])
                        Planner.stepSubtask(subs[selectedSubIdx].id, -1, cur.task.id)
                    return true
                }
                if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete || k === Qt.Key_Backspace) {
                    if (event.isAutoRepeat) return true
                    if (subs[selectedSubIdx]) {
                        Planner.removeSubtask(subs[selectedSubIdx].id, cur.task.id)
                        selectedSubIdx = Math.min(selectedSubIdx, subs.length - 2)
                        ensureSelectedVisible()
                    }
                    return true
                }
            }
        }

        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (cur && cur.task && expandedTaskKey === cur.key && cur.task.subTotal > 0 && selectedSubIdx < 0) {
                selectedSubIdx = 0
                ensureSelectedVisible()
                return true
            }
            if (selectableIndices.length > 0) {
                selectedIndex = Math.min(selectableIndices.length - 1, selectedIndex + 1)
                listView.positionViewAtIndex(selectableIndices[selectedIndex], ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (selectableIndices.length > 0) {
                selectedIndex = Math.max(0, selectedIndex - 1)
                listView.positionViewAtIndex(selectableIndices[selectedIndex], ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_A || k === Qt.Key_Slash) {
            quickInput.forceActiveFocus()
            return true
        }
        if (((!ctrl && !shift && k === Qt.Key_U) || (ctrl && !shift && k === Qt.Key_Z)) && Planner.canUndo) {
            if (!event.isAutoRepeat)
                Planner.undo()
            return true
        }
        if (k === Qt.Key_C) {
            showCompleted = !showCompleted
            Sounds.play("slide")
            return true
        }
        if (!cur)
            return false

        if (k === Qt.Key_Space) {
            tickEntry(cur, shift)
            return true
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_O) {
            if (cur.kind === "doneToggle") {
                showCompleted = !showCompleted
                Sounds.play("slide")
                return true
            }
            if (cur.kind === "agenda" || cur.kind === "doneTask") {
                const t = ensureMaterialized(cur)
                if (t) {
                    Planner.openTask(t.id)
                    Sounds.play("page")
                }
                return true
            }
        }
        if (k === Qt.Key_F) {
            focusEntry(cur)
            return true
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            if (cur.kind === "agenda" || cur.kind === "doneTask") {
                const t = ensureMaterialized(cur)
                if (t) {
                    const key = "t:" + t.id
                    expandedTaskKey = expandedTaskKey === key ? "" : key
                    selectedSubIdx = -1
                    if (expandedTaskKey === key)
                        ensureSelectedVisible()
                    Sounds.play("page")
                }
                return true
            }
        }
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            if (expandedTaskKey !== "") {
                expandedTaskKey = ""
                selectedSubIdx = -1
                Sounds.play("slide")
                return true
            }
        }
        if (k === Qt.Key_E && (cur.kind === "agenda" || cur.kind === "doneTask")) {
            openInline("edit", cur)
            return true
        }
        if (k === Qt.Key_S && (cur.kind === "agenda" || cur.kind === "doneTask")) {
            openInline("time", cur)
            return true
        }
        if (k === Qt.Key_N && (cur.kind === "agenda" || cur.kind === "doneTask")) {
            if (shift || !cur.task || cur.task.notes === "")
                openInline("note", cur)
            else {
                noteExpandedKey = noteExpandedKey === cur.key ? "" : cur.key
                if (noteExpandedKey === cur.key)
                    ensureSelectedVisible()
            }
            return true
        }
        if (k === Qt.Key_T && cur.task) {
            Planner.rescheduleTask(cur.task.id, Planner.today)
            return true
        }
        if (k === Qt.Key_M && cur.task) {
            Planner.rescheduleTask(cur.task.id, Planner.addDays(Planner.today, 1))
            return true
        }
        if (k === Qt.Key_BracketRight && cur.task) {
            Planner.rescheduleTask(cur.task.id, Planner.addDays(cur.task.due || Planner.today, 1))
            return true
        }
        if (k === Qt.Key_BracketLeft && cur.task) {
            Planner.rescheduleTask(cur.task.id, Planner.addDays(cur.task.due || Planner.today, -1))
            return true
        }
        if (k === Qt.Key_P && cur.task) {
            Planner.updateTask(cur.task.id, { priority: (cur.task.priority + 1) % 4 })
            Sounds.play("toggle")
            return true
        }
        if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
            if (event.isAutoRepeat) return true
            if (cur.kind === "event" && cur.event) {
                Planner.removeEvent(cur.event.id)
                return true
            }
            if (cur.task) {
                Planner.removeTask(cur.task.id)
                return true
            }
        }
        return false
    }

    Column {
        anchors.fill: parent
        spacing: 8

        // ── Active Focus Timer Banner ────────────────────────────────────────
        Rectangle {
            visible: TaskFocus.active
            width: parent.width
            height: 36
            radius: Theme.r(10)
            color: Qt.alpha(Theme.accent, Theme.light ? 0.14 : 0.18)
            border.width: Theme.bw(1)
            border.color: Qt.alpha(Theme.accent, 0.35)

            Row {
                anchors.left: parent.left
                anchors.leftMargin: 12
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 8; height: 8; radius: Theme.full(width)
                    color: TaskFocus.running ? Theme.accent : Theme.fgFaint
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, parent.width - 100)
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: TaskFocus.title
                    color: Theme.fg
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.Medium
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Format.fmtMinutes(Math.floor(TaskFocus.elapsedMs / 60000))
                        + (TaskFocus.paused ? " · paused" : "")
                    color: Theme.accent
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(11)
                    font.features: ({ "tnum": 1 })
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: if (TaskFocus.item) { Planner.openTask(TaskFocus.item.id); Sounds.play("page") }
            }
        }

        // ── Quick-Add Input + Live Token Preview ─────────────────────────────
        Column {
            width: parent.width
            spacing: 5

            Rectangle {
                width: parent.width
                height: 34
                radius: Theme.r(10)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.07)
                border.width: Theme.bw(1)
                border.color: quickInput.activeFocus ? Theme.accent : Theme.surfaceBorder
                Behavior on border.color { ColorAnimation { duration: 110 } }

                Text {
                    id: addIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰐕"
                    color: quickInput.activeFocus ? Theme.accent : Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                }

                TextInput {
                    id: quickInput
                    anchors.left: addIcon.right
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
                    onAccepted: {
                        if (text.trim() !== "") {
                            const added = Planner.addTaskFromText(text, Planner.today)
                            if (added) {
                                Sounds.play("done")
                                text = ""
                            }
                        }
                        focus = false
                        tab.reclaimFocus()
                    }
                    Keys.onEscapePressed: event => {
                        text = ""
                        focus = false
                        tab.reclaimFocus()
                        event.accepted = true
                    }

                    Text {
                        visible: quickInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Add task…  (@14:00 p1 =45m #project +tag ^tom every:weekdays)"
                        color: Theme.fgFaint
                        font: quickInput.font
                    }
                }
            }

            // Live parsed token chips while typing
            Flow {
                visible: tab.parsedQuick !== null
                width: parent.width
                spacing: 5

                Repeater {
                    model: {
                        const p = tab.parsedQuick
                        if (!p) return []
                        const chips = []
                        if (p.due === "") chips.push("Inbox")
                        else if (p.due !== Planner.today) chips.push(Qt.formatDate(Planner.toDate(p.due), "ddd d MMM"))
                        if (p.time) chips.push(p.endTime ? (p.time + "–" + p.endTime) : p.time)
                        if (p.projectName) chips.push("#" + p.projectName)
                        if (p.priority > 0) chips.push("p" + p.priority)
                        if (p.estimate > 0) chips.push("=" + Format.fmtMinutes(p.estimate))
                        if (p.recurrence) chips.push("󰑖 " + Planner.formatRecurrence(p.recurrence))
                        for (const tg of p.tags) chips.push("+" + tg)
                        return chips
                    }

                    Rectangle {
                        required property string modelData
                        width: chipTxt.implicitWidth + 12
                        height: 18
                        radius: Theme.r(6)
                        color: Qt.alpha(Theme.accent, 0.16)
                        Text {
                            id: chipTxt
                            anchors.centerIn: parent
                            text: modelData
                            color: Theme.accent
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                        }
                    }
                }
            }
        }

        // ── Compact Daily Habits Check-In Strip ──────────────────────────────
        Flow {
            visible: Planner.activeHabits.length > 0
            width: parent.width
            spacing: 5

            Repeater {
                model: Planner.activeHabits

                Rectangle {
                    id: hPill
                    required property var modelData
                    readonly property var st: { Planner.revision; return Planner.habitStatsOf(modelData) }
                    readonly property bool done: st !== null && st.doneToday

                    width: Math.min(200, hPillRow.implicitWidth + 14)
                    height: 24
                    radius: Theme.full(height)
                    color: done
                        ? Qt.alpha(modelData.color, Theme.light ? 0.22 : 0.26)
                        : Qt.alpha(Theme.fg, hPillMa.containsMouse ? 0.12 : 0.06)
                    border.width: Theme.bw(1)
                    border.color: done ? Qt.alpha(modelData.color, 0.65) : Theme.surfaceBorder

                    Row {
                        id: hPillRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: hPill.done ? "󰄬" : "󰄰"
                            color: hPill.done ? modelData.color : Theme.fgFaint
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, 128)
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: modelData.name
                            color: hPill.done ? Theme.fg : Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            font.weight: hPill.done ? Font.Medium : Font.Normal
                        }
                        Row {
                            visible: hPill.st !== null && hPill.st.streak >= 2
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰈸"
                                color: modelData.color
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: hPill.st ? String(hPill.st.streak) : ""
                                color: modelData.color
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                font.features: ({ "tnum": 1 })
                            }
                        }
                    }

                    MouseArea {
                        id: hPillMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Planner.toggleHabit(modelData.id, Planner.today)
                    }
                }
            }
        }

        // ── Inline Edit / Time-Block Bar ─────────────────────────────────────
        Rectangle {
            visible: tab.inlineMode === "edit" || tab.inlineMode === "time"
            width: parent.width
            height: 32
            radius: Theme.r(9)
            color: Qt.alpha(Theme.accent, 0.12)
            border.width: Theme.bw(1)
            border.color: Theme.accent

            Text {
                id: modeLbl
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: tab.inlineMode === "time" ? "Time:" : "Edit:"
                color: Theme.accent
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Medium
            }

            TextInput {
                id: inlineInput
                anchors.left: modeLbl.right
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
                onAccepted: tab.commitInline()
                Keys.onEscapePressed: event => { tab.cancelInline(); event.accepted = true }

                Text {
                    visible: inlineInput.text === ""
                    anchors.verticalCenter: parent.verticalCenter
                    text: tab.inlineMode === "time" ? "14:00 or 14:00-15:30 (blank to clear)" : "Task title…"
                    color: Theme.fgFaint
                    font: inlineInput.font
                }
            }
        }

        // ── Multi-Line Task Note Editor ──────────────────────────────────────
        NoteCard {
            id: inlineNoteEditor
            visible: tab.inlineMode === "note"
            width: parent.width
            height: 152
            compact: true
            title: "TASK NOTE"
            onCommitted: newText => tab.commitInlineNote(newText)
            onCancelled: tab.cancelInline()
        }

        // ── Undo Banner ──────────────────────────────────────────────────────
        Rectangle {
            visible: Planner.canUndo
            width: parent.width
            height: 26
            radius: Theme.r(8)
            color: Qt.alpha(Theme.fg, 0.08)

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.right: undoBtn.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                text: "Deleted \"" + Planner.undoTitle + "\""
                color: Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }

            Text {
                id: undoBtn
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: "Undo"
                color: Theme.accent
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Medium

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Planner.undo()
                }
            }
        }

        // ── Main Scrollable Agenda List ──────────────────────────────────────
        ListView {
            id: listView
            width: parent.width
            height: Math.max(80, parent.height - y)
            clip: true
            spacing: 3
            boundsBehavior: Flickable.StopAtBounds
            model: tab.flatRows

            delegate: Item {
                id: wrap
                required property var modelData
                required property int index

                readonly property int selPos: tab.selectableIndices.indexOf(index)
                readonly property bool isSel: selPos >= 0 && selPos === tab.selectedIndex

                width: listView.width
                height: modelData.kind === "header" || modelData.kind === "doneToggle" ? 24
                    : modelData.kind === "empty" ? 30
                    : modelData.kind === "event" ? 34
                    : taskRowItem.height

                // Section header
                Item {
                    visible: wrap.modelData.kind === "header" || wrap.modelData.kind === "doneToggle"
                    anchors.fill: parent

                    Rectangle {
                        visible: wrap.modelData.kind === "doneToggle" && wrap.isSel
                        anchors.fill: parent
                        radius: Theme.r(7)
                        color: Qt.alpha(Theme.primary, 0.14)
                    }

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        Text {
                            visible: wrap.modelData.kind === "doneToggle"
                            text: tab.showCompleted ? "▾" : "▸"
                            color: Theme.fgFaint
                            font.pixelSize: Theme.fs(10)
                        }
                        Text {
                            text: wrap.modelData.label || ""
                            color: wrap.modelData.alert ? Theme.alert : Theme.fgMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.bold: true
                            font.letterSpacing: 1.2
                        }
                        Text {
                            text: String(wrap.modelData.count ?? 0)
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(10)
                        }
                    }

                    Text {
                        visible: wrap.modelData.kind === "header"
                            && wrap.modelData.label === "TODAY"
                            && (Planner.tracked.todayMin > 0 || Planner.tracked.weekMin > 0)
                        anchors.right: parent.right
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            const parts = []
                            if (Planner.tracked.todayMin > 0)
                                parts.push(Format.fmtMinutes(Planner.tracked.todayMin) + " today")
                            if (Planner.tracked.weekMin > 0)
                                parts.push(Format.fmtMinutes(Planner.tracked.weekMin) + " wk")
                            return "Tracked " + parts.join(" · ")
                        }
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }

                    MouseArea {
                        visible: wrap.modelData.kind === "doneToggle"
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { tab.showCompleted = !tab.showCompleted; Sounds.play("slide") }
                    }
                }

                // Empty notice
                Text {
                    visible: wrap.modelData.kind === "empty"
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: wrap.modelData.label || ""
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                }

                // Dated Event row
                Rectangle {
                    visible: wrap.modelData.kind === "event"
                    anchors.fill: parent
                    radius: Theme.r(9)
                    color: wrap.isSel ? Qt.alpha(Theme.primary, 0.14) : Qt.alpha(Theme.fg, 0.04)
                    border.width: wrap.isSel ? Theme.bw(1) : 0
                    border.color: Qt.alpha(Theme.primary, 0.45)

                    Rectangle {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3; height: 16; radius: 2
                        color: Theme.accent
                    }
                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 22
                        anchors.right: evTime.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        text: wrap.modelData.event ? wrap.modelData.event.title : ""
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: Font.Medium
                    }
                    Text {
                        id: evTime
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: wrap.modelData.event
                            ? (Format.fmtTimeStr(Planner.fmtTime(wrap.modelData.event.start), UserSettings.clock24)
                                + "–" + Format.fmtTimeStr(Planner.fmtTime(wrap.modelData.event.end), UserSettings.clock24))
                            : ""
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (wrap.selPos >= 0) tab.selectedIndex = wrap.selPos
                    }
                }

                // Task or routine slot row
                TaskRow {
                    id: taskRowItem
                    visible: wrap.modelData.kind === "agenda" || wrap.modelData.kind === "doneTask"
                    task: wrap.modelData.task ?? null
                    slot: wrap.modelData.slot ?? null
                    selected: wrap.isSel
                    showProject: true
                    showDue: false
                    subExpanded: wrap.modelData.key !== "" && tab.expandedTaskKey === wrap.modelData.key
                    noteExpanded: wrap.modelData.key !== "" && tab.noteExpandedKey === wrap.modelData.key
                    selectedSubIdx: wrap.isSel ? tab.selectedSubIdx : -1
                    focusActive: wrap.modelData.agendaRow ? TaskFocus.sameTask(wrap.modelData.agendaRow) : false
                    refusedText: tab.refusedKey === wrap.modelData.key ? tab.refusedText : ""

                    onActivated: {
                        if (wrap.selPos >= 0) tab.selectedIndex = wrap.selPos
                    }
                    onOpenRequested: {
                        const t = tab.ensureMaterialized(wrap.modelData)
                        if (t) {
                            Planner.openTask(t.id)
                            Sounds.play("page")
                        }
                    }
                    onToggleTick: force => tab.tickEntry(wrap.modelData, force)
                    onFocusRequested: tab.focusEntry(wrap.modelData)
                    onToggleExpandSub: {
                        const t = tab.ensureMaterialized(wrap.modelData)
                        if (t) {
                            const k = "t:" + t.id
                            tab.expandedTaskKey = tab.expandedTaskKey === k ? "" : k
                            tab.selectedSubIdx = -1
                            if (tab.expandedTaskKey === k) {
                                const idx = wrap.index
                                Qt.callLater(() => listView.positionViewAtIndex(idx, ListView.Contain))
                            }
                            Sounds.play("page")
                        }
                    }
                    onToggleNote: {
                        tab.noteExpandedKey = tab.noteExpandedKey === wrap.modelData.key ? "" : wrap.modelData.key
                        if (tab.noteExpandedKey === wrap.modelData.key) {
                            const idx = wrap.index
                            Qt.callLater(() => listView.positionViewAtIndex(idx, ListView.Contain))
                        }
                    }
                    onEditNoteRequested: tab.openInline("note", wrap.modelData)
                    onEditTaskRequested: tab.openInline("edit", wrap.modelData)
                    onAddSubRequested: text => {
                        const t = tab.ensureMaterialized(wrap.modelData)
                        if (t) {
                            Planner.addSubtask(t.id, text)
                            Sounds.play("done")
                        }
                    }
                    onSubInputFocusChanged: active => tab.subInputActive = active
                    onReclaimFocus: tab.reclaimFocus()
                }
            }
        }
    }
}
