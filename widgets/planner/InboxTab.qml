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
    property string noteExpandedId: ""
    property string inlineMode: "" // "" | "edit" | "time" | "note"
    property string inlineTaskId: ""
    property bool subInputActive: false

    readonly property bool textInputActive: captureInput.activeFocus || inlineInput.activeFocus || subInputActive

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

    readonly property var parsedCapture: captureInput.text.trim() !== ""
        ? Planner.parseInput(captureInput.text, "")
        : null

    function openInline(mode, t) {
        if (!t) return
        inlineMode = mode
        inlineTaskId = t.id
        if (mode === "edit") inlineInput.text = t.title
        else if (mode === "time") inlineInput.text = t.time || ""
        else if (mode === "note") inlineInput.text = t.notes || ""
        inlineInput.forceActiveFocus()
        inlineInput.selectAll()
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
        const cur = currentTask

        if (k === Qt.Key_Down || k === Qt.Key_J) {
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
        if (k === Qt.Key_U && Planner.canUndo) {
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
            else
                noteExpandedId = noteExpandedId === cur.id ? "" : cur.id
            return true
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            expandedTaskId = expandedTaskId === cur.id ? "" : cur.id
            Sounds.play("page")
            return true
        }
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            if (expandedTaskId !== "") {
                expandedTaskId = ""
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

        // ── Inline Edit / Time-Block / Note Bar ──────────────────────────────
        Rectangle {
            visible: tab.inlineMode !== ""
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
                text: tab.inlineMode === "time" ? "Block Today:"
                    : tab.inlineMode === "note" ? "Note:" : "Edit:"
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

        // ── Triage Quick-Action Strip for Selected Item ──────────────────────
        Row {
            visible: tab.currentTask !== null
            spacing: 6

            Repeater {
                model: [
                    { label: "Today", act: "today" },
                    { label: "Tomorrow", act: "tom" },
                    { label: "Project", act: "project" },
                    { label: "Time-block", act: "time" },
                    { label: "Note", act: "note" }
                ]

                Rectangle {
                    required property var modelData
                    width: actLbl.implicitWidth + 14
                    height: 22
                    radius: Theme.r(7)
                    color: Qt.alpha(Theme.fg, actMa.containsMouse ? 0.14 : 0.07)

                    Text {
                        id: actLbl
                        anchors.centerIn: parent
                        text: modelData.label
                        color: actMa.containsMouse ? Theme.fg : Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                    }

                    MouseArea {
                        id: actMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const t = tab.currentTask
                            if (!t) return
                            if (modelData.act === "today") Planner.rescheduleTask(t.id, Planner.today)
                            else if (modelData.act === "tom") Planner.rescheduleTask(t.id, Planner.addDays(Planner.today, 1))
                            else if (modelData.act === "project") tab.cycleProject(t)
                            else if (modelData.act === "time") tab.openInline("time", t)
                            else if (modelData.act === "note") tab.openInline("note", t)
                        }
                    }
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
                        Sounds.play("page")
                    }
                    onToggleNote: tab.noteExpandedId = tab.noteExpandedId === modelData.id ? "" : modelData.id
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
