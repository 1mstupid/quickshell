import QtQuick
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"

// Inbox tab of PlannerPanel: undated backlog capture & fast keyboard triage
// (t = Today, m = Tomorrow, p = cycle Project, s = time-block Today, 1-3 = priority, e = edit, n = note, d = delete).
Item {
    id: tab

    signal reclaimFocus()

    property int selectedIndex: 0
    property string activeTag: ""
    property string expandedTaskId: ""
    property int selectedSubIdx: -1
    property string noteExpandedId: ""
    property string inlineMode: "" // "" | "edit" | "time" | "note"
    property string inlineTaskId: ""
    property bool subInputActive: false

    readonly property bool textInputActive: captureInput.activeFocus || inlineInput.activeFocus || inlineNoteEditor.editActive || subInputActive

    readonly property var allInbox: {
        Planner.revision
        return Planner.tasks
            .filter(t => !t.done && t.due === "")
            .slice()
            .sort((a, b) => ((a.priority || 4) - (b.priority || 4)) || (b.createdAt - a.createdAt))
    }

    readonly property var availableTags: {
        const seen = {}
        const out = []
        for (const t of allInbox) {
            for (const tg of (t.tags || [])) {
                if (!seen[tg]) { seen[tg] = true; out.push(tg) }
            }
        }
        return out.sort()
    }

    readonly property var filteredTasks: activeTag === ""
        ? allInbox
        : allInbox.filter(t => (t.tags || []).indexOf(activeTag) >= 0)

    readonly property var currentTask: filteredTasks.length > 0
        ? filteredTasks[Math.max(0, Math.min(filteredTasks.length - 1, selectedIndex))]
        : null

    onFilteredTasksChanged: {
        if (selectedIndex >= filteredTasks.length)
            selectedIndex = Math.max(0, filteredTasks.length - 1)
    }

    onSelectedIndexChanged: selectedSubIdx = -1

    function ensureSelectedVisible() {
        Qt.callLater(() => {
            if (selectedIndex < 0 || selectedIndex >= filteredTasks.length)
                return
            inboxList.positionViewAtIndex(selectedIndex, ListView.Contain)
            if (selectedSubIdx >= 0) {
                const item = inboxList.itemAtIndex(selectedIndex)
                if (item) {
                    const subTop = item.y + 36 + selectedSubIdx * 26
                    const subBottom = subTop + 26
                    const viewTop = inboxList.contentY
                    const viewBottom = viewTop + inboxList.height
                    if (subBottom > viewBottom)
                        inboxList.contentY = Math.min(Math.max(0, inboxList.contentHeight - inboxList.height), subBottom - inboxList.height + 8)
                    else if (subTop < viewTop)
                        inboxList.contentY = Math.max(0, subTop - 8)
                }
            }
        })
    }

    readonly property var parsedCapture: captureInput.text.trim() !== ""
        ? Planner.parseInput(captureInput.text, "")
        : null

    function openInline(mode, t) {
        if (!t) return
        inlineMode = mode
        inlineTaskId = t.id
        if (mode === "note") {
            inlineNoteEditor.startEdit(t.notes || "")
            return
        }
        if (mode === "edit") inlineInput.text = t.title
        else if (mode === "time") inlineInput.text = t.time || ""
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
        noteExpandedId = newText !== "" ? id : ""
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
            const m = /^(\d{1,2}:\d{2})(?:\s*[-–—]\s*(\d{1,2}:\d{2}))?$/.exec(raw)
            if (m) {
                const s = Planner.toMin(m[1])
                const e = m[2] ? Planner.toMin(m[2]) : -1
                if (s >= 0)
                    Planner.timeBlockTask(id, Planner.today, s, e)
            }
        } else if (mode === "note") {
            Planner.updateTask(id, { notes: raw })
            noteExpandedId = raw !== "" ? id : ""
            Sounds.play("toggle")
        }
    }

    function cancelInline() {
        inlineMode = ""
        inlineTaskId = ""
        inlineInput.focus = false
        reclaimFocus()
    }

    function cycleProject(t) {
        const active = Planner.activeProjects
        if (!t || active.length === 0) return
        const cur = active.findIndex(p => p.id === t.projectId)
        const nextId = cur + 1 < active.length ? active[cur + 1].id : ""
        Planner.updateTask(t.id, { projectId: nextId, milestoneId: "" })
        Sounds.play("toggle")
    }

    function handleKey(event): bool {
        if (textInputActive)
            return false
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        const cur = currentTask

        // Subtask-level navigation when stepping inside an expanded task
        if (cur && expandedTaskId === cur.id && selectedSubIdx >= 0) {
            const subs = cur.subtasks || []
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
                    if (selectedSubIdx > 0 && Planner.moveSubtask(cur.id, selectedSubIdx, -1)) {
                        selectedSubIdx--
                        ensureSelectedVisible()
                    }
                    return true
                }
                if (shift && (k === Qt.Key_Down || k === Qt.Key_J)) {
                    if (selectedSubIdx + 1 < subs.length && Planner.moveSubtask(cur.id, selectedSubIdx, 1)) {
                        selectedSubIdx++
                        ensureSelectedVisible()
                    }
                    return true
                }
                if (k === Qt.Key_Down || k === Qt.Key_J) {
                    if (selectedSubIdx + 1 < subs.length) {
                        selectedSubIdx++
                        ensureSelectedVisible()
                    } else if (selectedIndex + 1 < filteredTasks.length) {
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
                        Planner.toggleSubtask(subs[selectedSubIdx].id, cur.id)
                    return true
                }
                if (k === Qt.Key_Plus || k === Qt.Key_Equal) {
                    if (subs[selectedSubIdx])
                        Planner.stepSubtask(subs[selectedSubIdx].id, 1, cur.id)
                    return true
                }
                if (k === Qt.Key_Minus) {
                    if (subs[selectedSubIdx])
                        Planner.stepSubtask(subs[selectedSubIdx].id, -1, cur.id)
                    return true
                }
                if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete || k === Qt.Key_Backspace) {
                    if (event.isAutoRepeat) return true
                    if (subs[selectedSubIdx]) {
                        Planner.removeSubtask(subs[selectedSubIdx].id, cur.id)
                        selectedSubIdx = Math.min(selectedSubIdx, subs.length - 2)
                        ensureSelectedVisible()
                    }
                    return true
                }
            }
        }

        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (cur && expandedTaskId === cur.id && cur.subTotal > 0 && selectedSubIdx < 0) {
                selectedSubIdx = 0
                ensureSelectedVisible()
                return true
            }
            if (filteredTasks.length > 0) {
                selectedIndex = Math.min(filteredTasks.length - 1, selectedIndex + 1)
                inboxList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (filteredTasks.length > 0) {
                selectedIndex = Math.max(0, selectedIndex - 1)
                inboxList.positionViewAtIndex(selectedIndex, ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_A || k === Qt.Key_Slash) {
            captureInput.forceActiveFocus()
            return true
        }
        if (((!ctrl && !shift && k === Qt.Key_U) || (ctrl && !shift && k === Qt.Key_Z)) && Planner.canUndo) {
            if (!event.isAutoRepeat)
                Planner.undo()
            return true
        }
        if (!cur)
            return false

        if (k === Qt.Key_T) {
            Planner.rescheduleTask(cur.id, Planner.today)
            return true
        }
        if (k === Qt.Key_M) {
            Planner.rescheduleTask(cur.id, Planner.addDays(Planner.today, 1))
            return true
        }
        if (k === Qt.Key_P) {
            cycleProject(cur)
            return true
        }
        if (k === Qt.Key_S) {
            openInline("time", cur)
            return true
        }
        if (k === Qt.Key_E) {
            openInline("edit", cur)
            return true
        }
        if (k === Qt.Key_N) {
            if (shift || cur.notes === "")
                openInline("note", cur)
            else {
                noteExpandedId = noteExpandedId === cur.id ? "" : cur.id
                if (noteExpandedId === cur.id)
                    ensureSelectedVisible()
            }
            return true
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            expandedTaskId = expandedTaskId === cur.id ? "" : cur.id
            selectedSubIdx = -1
            if (expandedTaskId === cur.id)
                ensureSelectedVisible()
            Sounds.play("page")
            return true
        }
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            if (expandedTaskId !== "") {
                expandedTaskId = ""
                selectedSubIdx = -1
                Sounds.play("slide")
                return true
            }
        }
        if (k === Qt.Key_Space) {
            Planner.toggleTask(cur.id)
            return true
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_O) {
            Planner.openTask(cur.id)
            Sounds.play("page")
            return true
        }
        if (k === Qt.Key_F) {
            Planner.rescheduleTask(cur.id, Planner.today)
            TaskFocus.focus(cur)
            Sounds.play("toggle")
            return true
        }
        if (k === Qt.Key_1 || k === Qt.Key_2 || k === Qt.Key_3) {
            const p = k - Qt.Key_0
            Planner.updateTask(cur.id, { priority: cur.priority === p ? 0 : p })
            Sounds.play("toggle")
            return true
        }
        if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
            if (event.isAutoRepeat) return true
            Planner.removeTask(cur.id)
            return true
        }
        return false
    }

    Column {
        anchors.fill: parent
        spacing: 8

        // ── Undated Quick Capture Bar ────────────────────────────────────────
        Column {
            width: parent.width
            spacing: 5

            Rectangle {
                width: parent.width
                height: 34
                radius: Theme.r(10)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.07)
                border.width: Theme.bw(1)
                border.color: captureInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                Text {
                    id: capIcon
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰇮"
                    color: captureInput.activeFocus ? Theme.accent : Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                }

                TextInput {
                    id: captureInput
                    anchors.left: capIcon.right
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
                            const added = Planner.addTaskFromText(text, "")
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
                        visible: captureInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Capture to Inbox…  (#project +tag p1 =30m ^today)"
                        color: Theme.fgFaint
                        font: captureInput.font
                    }
                }
            }

            Flow {
                visible: tab.parsedCapture !== null
                width: parent.width
                spacing: 5

                Repeater {
                    model: {
                        const p = tab.parsedCapture
                        if (!p) return []
                        const chips = []
                        chips.push(p.due === "" ? "Inbox" : Qt.formatDate(Planner.toDate(p.due), "ddd d MMM"))
                        if (p.projectName) chips.push("#" + p.projectName)
                        if (p.priority > 0) chips.push("p" + p.priority)
                        if (p.time) chips.push(p.time)
                        for (const tg of p.tags) chips.push("+" + tg)
                        return chips
                    }

                    Rectangle {
                        required property string modelData
                        width: cTxt.implicitWidth + 12
                        height: 18
                        radius: Theme.r(6)
                        color: Qt.alpha(Theme.accent, 0.16)
                        Text {
                            id: cTxt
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

        // ── Tag Filter Strip ─────────────────────────────────────────────────
        Flow {
            visible: tab.availableTags.length > 0
            width: parent.width
            spacing: 6

            Rectangle {
                width: allTagTxt.implicitWidth + 14
                height: 22
                radius: Theme.full(height)
                color: tab.activeTag === "" ? Theme.accent : Qt.alpha(Theme.fg, 0.07)
                Text {
                    id: allTagTxt
                    anchors.centerIn: parent
                    text: "All (" + tab.allInbox.length + ")"
                    color: tab.activeTag === "" ? Theme.onAccent : Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10)
                    font.weight: Font.Medium
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { tab.activeTag = ""; Sounds.play("slide") }
                }
            }

            Repeater {
                model: tab.availableTags

                Rectangle {
                    required property string modelData
                    readonly property bool active: tab.activeTag === modelData
                    width: tgTxt.implicitWidth + 14
                    height: 22
                    radius: Theme.full(height)
                    color: active ? Theme.accent : Qt.alpha(Theme.fg, 0.07)
                    Text {
                        id: tgTxt
                        anchors.centerIn: parent
                        text: "+" + modelData
                        color: active ? Theme.onAccent : Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            tab.activeTag = active ? "" : modelData
                            Sounds.play("slide")
                        }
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
                id: inlLbl
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: tab.inlineMode === "time" ? "Block Today:" : "Edit:"
                color: Theme.accent
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Medium
            }

            TextInput {
                id: inlineInput
                anchors.left: inlLbl.right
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

        // ── Inbox List ───────────────────────────────────────────────────────
        Item {
            width: parent.width
            height: Math.max(80, parent.height - y)

            Text {
                visible: tab.filteredTasks.length === 0
                anchors.centerIn: parent
                text: tab.activeTag !== "" ? ("No Inbox tasks with +" + tab.activeTag) : "Inbox is clear"
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }

            ListView {
                id: inboxList
                anchors.fill: parent
                clip: true
                spacing: 3
                boundsBehavior: Flickable.StopAtBounds
                model: tab.filteredTasks

                delegate: TaskRow {
                    required property var modelData
                    required property int index

                    width: inboxList.width
                    task: modelData
                    selected: tab.selectedIndex === index
                    showProject: true
                    showDue: false
                    subExpanded: tab.expandedTaskId === modelData.id
                    noteExpanded: tab.noteExpandedId === modelData.id
                    selectedSubIdx: tab.selectedIndex === index ? tab.selectedSubIdx : -1

                    onActivated: tab.selectedIndex = index
                    onOpenRequested: {
                        Planner.openTask(modelData.id)
                        Sounds.play("page")
                    }
                    onToggleTick: Planner.toggleTask(modelData.id)
                    onFocusRequested: {
                        Planner.rescheduleTask(modelData.id, Planner.today)
                        TaskFocus.focus(modelData)
                    }
                    onToggleExpandSub: {
                        tab.expandedTaskId = tab.expandedTaskId === modelData.id ? "" : modelData.id
                        tab.selectedSubIdx = -1
                        if (tab.expandedTaskId === modelData.id) {
                            const idx = index
                            Qt.callLater(() => inboxList.positionViewAtIndex(idx, ListView.Contain))
                        }
                        Sounds.play("page")
                    }
                    onToggleNote: {
                        tab.noteExpandedId = tab.noteExpandedId === modelData.id ? "" : modelData.id
                        if (tab.noteExpandedId === modelData.id) {
                            const idx = index
                            Qt.callLater(() => inboxList.positionViewAtIndex(idx, ListView.Contain))
                        }
                    }
                    onEditNoteRequested: tab.openInline("note", modelData)
                    onEditTaskRequested: tab.openInline("edit", modelData)
                    onAddSubRequested: text => {
                        Planner.addSubtask(modelData.id, text)
                        Sounds.play("done")
                    }
                    onSubInputFocusChanged: active => tab.subInputActive = active
                    onReclaimFocus: tab.reclaimFocus()
                }
            }
        }
    }
}
