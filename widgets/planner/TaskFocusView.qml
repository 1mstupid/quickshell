import QtQuick
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"

// Dedicated drill-in Task Focus & Subtasks page hosted by PlannerPanel.
// Visualizes subtasks (ordered checklists + sets/reps & ratio progress bars),
// lets you scrub or step task progress directly (feeding Projects & ProgressWidget),
// runs TaskFocus right inside the hero card, and shows notes & parent project context.
Item {
    id: view

    signal reclaimFocus()

    property int selectedSubIdx: 0
    // Inline prompt mode: "" | "editTitle" | "editTime" | "editNote" | "editSub"
    property string promptMode: ""
    property string promptSubId: ""
    property string refusedText: ""

    readonly property bool textInputActive: promptInput.activeFocus || addStepInput.activeFocus

    readonly property var task: {
        Planner.revision
        return Planner.taskById(Planner.focusedTaskId)
    }
    readonly property var project: {
        Planner.revision
        return task && task.projectId ? Planner.projectById(task.projectId) : null
    }
    readonly property var projectStats: {
        Planner.revision
        return project ? Planner.projectStatsOf(project) : null
    }
    readonly property var milestone: {
        if (!project || !task || !task.milestoneId)
            return null
        return (project.milestones || []).find(m => m.id === task.milestoneId) ?? null
    }

    readonly property var subtasks: task && Array.isArray(task.subtasks) ? task.subtasks : []
    readonly property int subTotal: subtasks.length
    readonly property int subDone: task ? (task.subDone || 0) : 0
    readonly property bool hasSubs: subTotal > 0

    readonly property bool isFocused: task !== null && TaskFocus.sameTask(task)
    readonly property int liveElapsedMin: isFocused ? Math.floor(TaskFocus.elapsedMs / 60000) : 0
    readonly property int totalSpentMin: (task ? (task.spent || 0) : 0) + liveElapsedMin

    readonly property real progressFraction: {
        if (!task) return 0
        if (task.done) return 1
        if (hasSubs) return Math.max(0, Math.min(1, task.subProgress || 0))
        return Math.max(0, Math.min(1, (task.progress || 0) / 100))
    }
    readonly property int progressPct: {
        if (!task) return 0
        if (task.done) return 100
        if (hasSubs) return Math.min(99, Math.round(progressFraction * 100))
        return Math.max(0, Math.min(99, task.progress || 0))
    }

    readonly property string timeSpanLabel: {
        if (!task || !task.time) return ""
        const s = Format.fmtTimeStr(task.time, UserSettings.clock24)
        return task.endTime ? (s + "–" + Format.fmtTimeStr(task.endTime, UserSettings.clock24)) : s
    }

    readonly property string dueLabel: {
        if (!task || !task.due) return "Inbox"
        if (task.due === Planner.today) return "Today"
        if (task.due === Planner.addDays(Planner.today, 1)) return "Tomorrow"
        return Qt.formatDate(Planner.toDate(task.due), "ddd, d MMM")
    }
    readonly property bool isLate: task !== null && !task.done && task.due !== "" && task.due < Planner.today

    function fmtClock(ms) {
        const secs = Math.max(0, Math.floor(ms / 1000))
        const h = Math.floor(secs / 3600)
        const m = Math.floor(secs / 60) % 60
        const s = secs % 60
        const mm = String(m).padStart(2, "0")
        const ss = String(s).padStart(2, "0")
        return h > 0 ? (h + ":" + mm + ":" + ss) : (mm + ":" + ss)
    }

    Timer {
        id: refuseTimer
        interval: 2200
        onTriggered: view.refusedText = ""
    }

    onSubtasksChanged: {
        if (selectedSubIdx >= subtasks.length)
            selectedSubIdx = Math.max(0, subtasks.length - 1)
    }

    onTaskChanged: {
        if (task === null && Planner.focusedTaskId !== "")
            Planner.closeTask()
    }

    function resetTransient() {
        promptMode = ""
        promptSubId = ""
        refusedText = ""
        selectedSubIdx = 0
        promptInput.text = ""
        addStepInput.text = ""
    }

    function openPrompt(mode, initial, subId) {
        promptMode = mode
        promptSubId = subId || ""
        promptInput.text = initial || ""
        promptInput.forceActiveFocus()
        if (initial) promptInput.selectAll()
    }

    function cancelPrompt() {
        promptMode = ""
        promptSubId = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()
    }

    function commitPrompt() {
        const raw = promptInput.text.trim()
        const mode = promptMode
        const sid = promptSubId
        promptMode = ""
        promptSubId = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()
        if (!task) return

        if (mode === "editTitle" && raw !== "") {
            Planner.updateTaskFromText(task.id, raw)
            Sounds.play("done")
        } else if (mode === "editTime") {
            if (raw === "" || raw === "-") {
                Planner.timeBlockTask(task.id, undefined, -1, -1)
            } else {
                const m = /^(\d{1,2}:\d{2})(?:\s*[-–—]\s*(\d{1,2}:\d{2}))?$/.exec(raw)
                if (m) {
                    const s = Planner.toMin(m[1])
                    const e = m[2] ? Planner.toMin(m[2]) : -1
                    if (s >= 0)
                        Planner.timeBlockTask(task.id, undefined, s, e)
                }
            }
        } else if (mode === "editNote") {
            Planner.updateTask(task.id, { notes: raw })
            Sounds.play("toggle")
        } else if (mode === "editSub" && sid && raw !== "") {
            Planner.updateSubtask(sid, raw, task.id)
        }
    }

    function toggleParentTask(force) {
        if (!task) return
        if (!force && !task.done && task.routineKey !== "") {
            const planned = task.estimate > 0 ? task.estimate : Planner.minutesFor(task.title)
            const halfSubs = hasSubs && (task.subProgress || 0) >= 0.5
            if (planned > 0 && !halfSubs && totalSpentMin < planned / 2) {
                const needed = Math.ceil(planned / 2)
                refusedText = (totalSpentMin > 0 ? Format.fmtMinutes(totalSpentMin) : "0m")
                    + " of " + Format.fmtMinutes(needed) + " needed"
                refuseTimer.restart()
                Sounds.play("slide")
                return
            }
        }
        Planner.toggleTask(task.id)
    }

    function toggleFocusTimer() {
        if (!task || task.done) return
        if (isFocused) {
            TaskFocus.toggle()
        } else {
            if (task.due === "")
                Planner.rescheduleTask(task.id, Planner.today)
            TaskFocus.focus(task)
        }
        Sounds.play("toggle")
    }

    function cycleDueDate() {
        if (!task) return
        const tom = Planner.addDays(Planner.today, 1)
        const nextDue = task.due === "" ? Planner.today
            : task.due === Planner.today ? tom
            : ""
        Planner.rescheduleTask(task.id, nextDue)
    }

    function stepManualProgress(delta) {
        if (!task || hasSubs) return
        const cur = task.done ? 100 : (task.progress || 0)
        const next = Math.max(0, Math.min(100, cur + delta))
        Planner.setTaskProgress(task.id, next)
    }

    function scrubMeterAt(mouseX, meterW) {
        if (!task || hasSubs || meterW <= 0) return
        const raw = Math.max(0, Math.min(1, mouseX / meterW))
        const pct = Math.round(raw * 20) * 5
        Planner.setTaskProgress(task.id, pct)
    }

    function handleKey(event): bool {
        if (textInputActive || !task)
            return false
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        if (k === Qt.Key_Backspace) {
            Planner.closeTask()
            Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_U && Planner.canUndo) {
            Planner.undo()
            return true
        }
        if (k === Qt.Key_A || k === Qt.Key_Slash) {
            addStepInput.forceActiveFocus()
            return true
        }
        if (shift && k === Qt.Key_Space) {
            toggleParentTask(true)
            return true
        }
        if (shift && k === Qt.Key_F && isFocused) {
            TaskFocus.stop()
            Sounds.play("close")
            return true
        }
        if (k === Qt.Key_F) {
            toggleFocusTimer()
            return true
        }
        if (shift && k === Qt.Key_E) {
            if (hasSubs && subtasks[selectedSubIdx])
                openPrompt("editSub", subtasks[selectedSubIdx].title, subtasks[selectedSubIdx].id)
            return true
        }
        if (k === Qt.Key_E) {
            openPrompt("editTitle", task.title)
            return true
        }
        if (k === Qt.Key_S) {
            openPrompt("editTime", task.time ? (task.endTime ? (task.time + "-" + task.endTime) : task.time) : "")
            return true
        }
        if (k === Qt.Key_N) {
            openPrompt("editNote", task.notes || "")
            return true
        }
        if (k === Qt.Key_P) {
            Planner.updateTask(task.id, { priority: (task.priority + 1) % 4 })
            Sounds.play("toggle")
            return true
        }
        if (k === Qt.Key_T) {
            Planner.rescheduleTask(task.id, Planner.today)
            return true
        }
        if (k === Qt.Key_M) {
            Planner.rescheduleTask(task.id, Planner.addDays(Planner.today, 1))
            return true
        }
        if (k === Qt.Key_BracketRight) {
            Planner.rescheduleTask(task.id, Planner.addDays(task.due || Planner.today, 1))
            return true
        }
        if (k === Qt.Key_BracketLeft) {
            Planner.rescheduleTask(task.id, Planner.addDays(task.due || Planner.today, -1))
            return true
        }
        if (k === Qt.Key_G && project !== null) {
            Planner.show("projects", project.id)
            Sounds.play("page")
            return true
        }

        // Subtask navigation, reordering, toggling & counter stepping
        if (hasSubs) {
            if (shift && (k === Qt.Key_Down || k === Qt.Key_J)) {
                if (selectedSubIdx + 1 < subtasks.length && Planner.moveSubtask(task.id, selectedSubIdx, 1))
                    selectedSubIdx++
                return true
            }
            if (shift && (k === Qt.Key_Up || k === Qt.Key_K)) {
                if (selectedSubIdx > 0 && Planner.moveSubtask(task.id, selectedSubIdx, -1))
                    selectedSubIdx--
                return true
            }
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                selectedSubIdx = Math.min(subtasks.length - 1, selectedSubIdx + 1)
                subList.positionViewAtIndex(selectedSubIdx, ListView.Contain)
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                selectedSubIdx = Math.max(0, selectedSubIdx - 1)
                subList.positionViewAtIndex(selectedSubIdx, ListView.Contain)
                return true
            }
            const sub = subtasks[selectedSubIdx]
            if (sub) {
                if (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter) {
                    Planner.toggleSubtask(sub.id, task.id)
                    return true
                }
                if (k === Qt.Key_Plus || k === Qt.Key_Equal || k === Qt.Key_Right || k === Qt.Key_L) {
                    if (sub.countTotal > 0)
                        Planner.stepSubtask(sub.id, 1, task.id)
                    return true
                }
                if (k === Qt.Key_Minus || k === Qt.Key_Left || k === Qt.Key_H) {
                    if (sub.countTotal > 0)
                        Planner.stepSubtask(sub.id, -1, task.id)
                    return true
                }
                if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
                    Planner.removeSubtask(sub.id, task.id)
                    return true
                }
            }
        } else {
            if (k === Qt.Key_Space) {
                toggleParentTask(false)
                return true
            }
            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                toggleFocusTimer()
                return true
            }
            if (k === Qt.Key_Plus || k === Qt.Key_Equal || k === Qt.Key_Right || k === Qt.Key_L) {
                stepManualProgress(shift ? 25 : 10)
                return true
            }
            if (k === Qt.Key_Minus || k === Qt.Key_Left || k === Qt.Key_H) {
                stepManualProgress(shift ? -25 : -10)
                return true
            }
        }
        return false
    }

    Column {
        visible: view.task !== null
        anchors.fill: parent
        spacing: 9

        // ── 1. Breadcrumb & Interactive Metadata Row ─────────────────────────
        Item {
            width: parent.width
            height: 24

            Row {
                anchors.left: parent.left
                anchors.right: metaPills.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Rectangle {
                    width: backRow.implicitWidth + 14
                    height: 22
                    radius: Theme.r(7)
                    color: Qt.alpha(Theme.fg, backMa.containsMouse ? 0.14 : 0.07)

                    Row {
                        id: backRow
                        anchors.centerIn: parent
                        spacing: 4
                        Text { text: "‹"; color: Theme.fg; font.pixelSize: Theme.fs(12); anchors.verticalCenter: parent.verticalCenter }
                        Text { text: "Back"; color: Theme.fgMuted; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(10); anchors.verticalCenter: parent.verticalCenter }
                    }
                    MouseArea {
                        id: backMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { Planner.closeTask(); Sounds.play("slide") }
                    }
                }

                // Parent project breadcrumb pill
                Rectangle {
                    visible: view.project !== null
                    width: Math.min(180, prjCrumbRow.implicitWidth + 14)
                    height: 22
                    radius: Theme.r(7)
                    color: view.project ? Qt.alpha(view.project.color, prjCrumbMa.containsMouse ? 0.24 : 0.15) : "transparent"

                    Row {
                        id: prjCrumbRow
                        anchors.centerIn: parent
                        spacing: 5
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6; height: 6; radius: 3
                            color: view.project ? view.project.color : Theme.accent
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.min(implicitWidth, 152)
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: view.project ? view.project.name : ""
                            color: view.project ? view.project.color : Theme.fg
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                        }
                    }
                    MouseArea {
                        id: prjCrumbMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (view.project) { Planner.show("projects", view.project.id); Sounds.play("page") }
                    }
                }

                // Milestone breadcrumb pill
                Rectangle {
                    visible: view.milestone !== null
                    width: Math.min(140, msCrumbTxt.implicitWidth + 12)
                    height: 22
                    radius: Theme.r(7)
                    color: Qt.alpha(Theme.fg, 0.06)
                    Text {
                        id: msCrumbTxt
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, 128)
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: view.milestone ? ("◆ " + view.milestone.title) : ""
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                    }
                }
            }

            // Right clickable metadata pills
            Row {
                id: metaPills
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 5

                // Recurrence badge
                Rectangle {
                    visible: view.task !== null && view.task.recurrence !== null
                    width: recTxt.implicitWidth + 12
                    height: 22
                    radius: Theme.r(7)
                    color: Qt.alpha(Theme.fg, 0.06)
                    Text {
                        id: recTxt
                        anchors.centerIn: parent
                        text: view.task && view.task.recurrence ? ("󰑖 " + Planner.formatRecurrence(view.task.recurrence)) : ""
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                    }
                }

                // Due pill (click cycles Today / Tomorrow / Inbox)
                Rectangle {
                    width: dueTxt.implicitWidth + 12
                    height: 22
                    radius: Theme.r(7)
                    color: view.isLate
                        ? Qt.alpha(Theme.alert, 0.16)
                        : Qt.alpha(Theme.fg, dueMa.containsMouse ? 0.14 : 0.07)
                    Text {
                        id: dueTxt
                        anchors.centerIn: parent
                        text: view.dueLabel
                        color: view.isLate ? Theme.alert : Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                        font.weight: view.isLate ? Font.Medium : Font.Normal
                    }
                    MouseArea {
                        id: dueMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.cycleDueDate()
                    }
                }

                // Time-block pill
                Rectangle {
                    width: tmTxt.implicitWidth + 12
                    height: 22
                    radius: Theme.r(7)
                    color: view.timeSpanLabel !== ""
                        ? Qt.alpha(Theme.accent, tmMa.containsMouse ? 0.24 : 0.14)
                        : Qt.alpha(Theme.fg, tmMa.containsMouse ? 0.14 : 0.06)
                    Text {
                        id: tmTxt
                        anchors.centerIn: parent
                        text: view.timeSpanLabel !== "" ? view.timeSpanLabel : "+ Time"
                        color: view.timeSpanLabel !== "" ? Theme.accent : Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }
                    MouseArea {
                        id: tmMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (view.task) view.openPrompt("editTime",
                            view.task.time ? (view.task.endTime ? (view.task.time + "-" + view.task.endTime) : view.task.time) : "")
                    }
                }

                // Priority pill (click cycles p0..p3)
                Rectangle {
                    width: prioTxt.implicitWidth + 12
                    height: 22
                    radius: Theme.r(7)
                    color: view.task && view.task.priority === 1 ? Qt.alpha(Theme.alert, 0.18)
                        : view.task && view.task.priority > 0 ? Qt.alpha(Theme.accent, 0.16)
                        : Qt.alpha(Theme.fg, prioMa.containsMouse ? 0.14 : 0.06)
                    Text {
                        id: prioTxt
                        anchors.centerIn: parent
                        text: view.task && view.task.priority > 0 ? ("P" + view.task.priority) : "P–"
                        color: view.task && view.task.priority === 1 ? Theme.alert
                            : view.task && view.task.priority > 0 ? Theme.accent : Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.bold: view.task !== null && view.task.priority > 0
                    }
                    MouseArea {
                        id: prioMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (view.task) {
                            Planner.updateTask(view.task.id, { priority: (view.task.priority + 1) % 4 })
                            Sounds.play("toggle")
                        }
                    }
                }
            }
        }

        // ── 2. Hero Task Progress & Live Focus Card ──────────────────────────
        Rectangle {
            width: parent.width
            height: heroCol.implicitHeight + 24
            radius: Theme.r(14)
            color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.045)
            border.width: Theme.bw(1)
            border.color: view.isFocused ? Qt.alpha(Theme.accent, 0.45) : Theme.surfaceBorder

            Column {
                id: heroCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 12
                spacing: 9

                // Row A: Checkbox + Title + Focus Controls
                Item {
                    width: parent.width
                    height: 26

                    Rectangle {
                        id: heroCheck
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 20
                        height: 20
                        radius: Theme.full(width)
                        color: view.task && view.task.done ? Theme.accent : "transparent"
                        border.width: Theme.bw(view.isFocused ? 2 : 1.6)
                        border.color: (view.task && view.task.done) || view.isFocused
                            ? Theme.accent
                            : (view.task && view.task.priority === 1 ? Theme.alert : Qt.alpha(Theme.fg, 0.42))
                        Behavior on color { ColorAnimation { duration: 110 } }

                        Text {
                            visible: view.task !== null && view.task.done
                            anchors.centerIn: parent
                            text: "󰄬"
                            color: Theme.onAccent
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(11)
                        }
                        Rectangle {
                            visible: view.task !== null && !view.task.done && view.isFocused
                            anchors.centerIn: parent
                            width: 7; height: 7; radius: Theme.full(width)
                            color: Theme.accent
                        }
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -4
                            cursorShape: Qt.PointingHandCursor
                            onClicked: mouse => view.toggleParentTask((mouse.modifiers & Qt.ShiftModifier) !== 0)
                        }
                    }

                    Text {
                        anchors.left: heroCheck.right
                        anchors.leftMargin: 10
                        anchors.right: focusCtrls.left
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: view.refusedText !== "" ? view.refusedText : (view.task ? view.task.title : "")
                        color: view.refusedText !== "" ? Theme.alert
                            : (view.task && view.task.done ? Theme.fgFaint : Theme.fg)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(15)
                        font.weight: Font.DemiBold
                        font.strikeout: view.task !== null && view.task.done && view.refusedText === ""

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (view.task) view.openPrompt("editTitle", view.task.title)
                        }
                    }

                    Row {
                        id: focusCtrls
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        // Live timer clock when focused
                        Text {
                            visible: view.isFocused
                            anchors.verticalCenter: parent.verticalCenter
                            text: view.fmtClock(TaskFocus.elapsedMs)
                            color: TaskFocus.running ? Theme.accent : Theme.fgMuted
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(12)
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                        }

                        // Quick +15m / -15m time logger
                        Rectangle {
                            width: log15Txt.implicitWidth + 12
                            height: 22
                            radius: Theme.r(7)
                            color: Qt.alpha(Theme.fg, log15Ma.containsMouse ? 0.14 : 0.07)
                            Text {
                                id: log15Txt
                                anchors.centerIn: parent
                                text: "+15m"
                                color: Theme.fgMuted
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                            }
                            MouseArea {
                                id: log15Ma
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => {
                                    if (view.task)
                                        Planner.logTaskMinutes(view.task.id, mouse.button === Qt.RightButton ? -15 : 15)
                                }
                            }
                        }

                        // Focus / Pause button
                        Rectangle {
                            visible: view.task !== null && !view.task.done
                            width: fBtnRow.implicitWidth + 14
                            height: 22
                            radius: Theme.r(7)
                            color: view.isFocused
                                ? Theme.accent
                                : Qt.alpha(Theme.accent, fBtnMa.containsMouse ? 0.28 : 0.18)

                            Row {
                                id: fBtnRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: view.isFocused && TaskFocus.running ? "󰏤" : "󰐊"
                                    color: view.isFocused ? Theme.onAccent : Theme.accent
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: view.isFocused ? (TaskFocus.running ? "Pause" : "Resume") : "Focus"
                                    color: view.isFocused ? Theme.onAccent : Theme.accent
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Medium
                                }
                            }
                            MouseArea {
                                id: fBtnMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: view.toggleFocusTimer()
                            }
                        }

                        // Stop button while focused
                        Rectangle {
                            visible: view.isFocused
                            width: 22; height: 22; radius: Theme.r(7)
                            color: Qt.alpha(Theme.fg, stpMa.containsMouse ? 0.16 : 0.08)
                            Text {
                                anchors.centerIn: parent
                                text: "󰓛"
                                color: Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                            }
                            MouseArea {
                                id: stpMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { TaskFocus.stop(); Sounds.play("close") }
                            }
                        }
                    }
                }

                // Optional tags strip
                Flow {
                    visible: view.task !== null && view.task.tags && view.task.tags.length > 0
                    width: parent.width
                    spacing: 5
                    Repeater {
                        model: view.task ? (view.task.tags || []) : []
                        Rectangle {
                            required property string modelData
                            width: tgChipTxt.implicitWidth + 10
                            height: 16
                            radius: Theme.r(5)
                            color: Qt.alpha(Theme.fg, 0.07)
                            Text {
                                id: tgChipTxt
                                anchors.centerIn: parent
                                text: "+" + modelData
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(9.5)
                            }
                        }
                    }
                }

                Rectangle { width: parent.width; height: 1; color: Theme.surfaceBorder }

                // Row B: Progress % + Breakdown / Manual Steppers + Time Logged
                Item {
                    width: parent.width
                    height: 28

                    Row {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 9

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: view.progressPct + "%"
                            color: view.task && view.task.done ? Theme.accent : Theme.fg
                            font.family: Theme.fontFamilyDisplay
                            font.pixelSize: Theme.fs(24)
                            font.weight: Font.Bold
                            font.features: ({ "tnum": 1 })
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: view.hasSubs
                                ? (view.subDone + " of " + view.subTotal + " steps completed")
                                : (view.task && view.task.done ? "Completed" : "Click bar or step progress")
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                        }

                        // Manual progress steppers when no subtasks are attached
                        Row {
                            visible: !view.hasSubs
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Rectangle {
                                width: 32; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, pDecMa.containsMouse ? 0.16 : 0.08)
                                Text {
                                    anchors.centerIn: parent
                                    text: "−10"
                                    color: Theme.fgMuted
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                }
                                MouseArea {
                                    id: pDecMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: view.stepManualProgress(-10)
                                }
                            }
                            Rectangle {
                                width: 32; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.accent, pIncMa.containsMouse ? 0.28 : 0.18)
                                Text {
                                    anchors.centerIn: parent
                                    text: "+10"
                                    color: Theme.accent
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Medium
                                }
                                MouseArea {
                                    id: pIncMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: view.stepManualProgress(10)
                                }
                            }
                        }
                    }

                    // Right time spent / estimate readout
                    Text {
                        visible: view.totalSpentMin > 0 || (view.task !== null && view.task.estimate > 0)
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            if (!view.task) return ""
                            const sp = view.totalSpentMin
                            const est = view.task.estimate || 0
                            if (sp > 0 && est > 0) return Format.fmtMinutes(sp) + " / " + Format.fmtMinutes(est)
                            if (sp > 0) return Format.fmtMinutes(sp) + " logged"
                            return "est " + Format.fmtMinutes(est)
                        }
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                        font.features: ({ "tnum": 1 })
                    }
                }

                // Row C: Interactive Segmented Progress Bar
                Item {
                    id: meterWrap
                    width: parent.width
                    height: 28

                    SegmentedMeter {
                        anchors.fill: parent
                        segments: 30
                        gap: 3
                        barRadius: Theme.r(2.5)
                        value: view.progressFraction
                        fillColor: view.task && view.task.done ? Theme.accent : Theme.fg
                    }

                    // Scrubbable / clickable when task has no subtasks
                    MouseArea {
                        anchors.fill: parent
                        enabled: !view.hasSubs
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onPressed: mouse => view.scrubMeterAt(mouse.x, meterWrap.width)
                        onPositionChanged: mouse => {
                            if (pressed) view.scrubMeterAt(mouse.x, meterWrap.width)
                        }
                    }
                }

                // Row D: Compact Parent Project Live Progress Strip (when task belongs to a project)
                Item {
                    visible: view.project !== null && view.projectStats !== null
                    width: parent.width
                    height: 22

                    Row {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 7

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6; height: 6; radius: 3
                            color: view.project ? view.project.color : Theme.accent
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: view.project ? view.project.name : ""
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10.5)
                        }
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 64; height: 4; radius: 2
                            color: Qt.alpha(Theme.fg, 0.12)
                            Rectangle {
                                width: Math.round(parent.width * (view.projectStats ? view.projectStats.fraction : 0))
                                height: parent.height
                                radius: parent.radius
                                color: view.project ? view.project.color : Theme.accent
                                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: view.projectStats ? (view.projectStats.percent + "%") : ""
                            color: Theme.fg
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(10)
                            font.weight: Font.Medium
                            font.features: ({ "tnum": 1 })
                        }
                    }

                    // Optional metric / hours stepper on parent project right from inside the task
                    Row {
                        visible: view.project !== null && view.project.mode !== "tasks"
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: view.projectStats
                                ? (view.projectStats.current + " / " + view.projectStats.target + " " + view.projectStats.unitLabel)
                                : ""
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(10)
                        }
                        Rectangle {
                            width: 18; height: 18; radius: Theme.r(5)
                            color: Qt.alpha(Theme.fg, pmDecMa.containsMouse ? 0.16 : 0.08)
                            Text { anchors.centerIn: parent; text: "−"; color: Theme.fgMuted; font.pixelSize: Theme.fs(10) }
                            MouseArea {
                                id: pmDecMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: if (view.project)
                                    Planner.stepProjectMetric(view.project.id, view.project.mode === "hours" ? -0.5 : -1)
                            }
                        }
                        Rectangle {
                            width: 18; height: 18; radius: Theme.r(5)
                            color: Qt.alpha(Theme.accent, pmIncMa.containsMouse ? 0.28 : 0.18)
                            Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: Theme.fs(10); font.bold: true }
                            MouseArea {
                                id: pmIncMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: if (view.project)
                                    Planner.stepProjectMetric(view.project.id, view.project.mode === "hours" ? 0.5 : 1)
                            }
                        }
                    }
                }
            }
        }

        // ── 3. Task Notes Block ──────────────────────────────────────────────
        Rectangle {
            width: parent.width
            height: view.task && view.task.notes !== "" ? Math.min(72, noteBody.implicitHeight + 14) : 26
            radius: Theme.r(9)
            color: Qt.alpha(Theme.fg, noteMa.containsMouse ? 0.07 : 0.04)

            Row {
                visible: !view.task || view.task.notes === ""
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Text { text: "󰎞"; color: Theme.fgFaint; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11); anchors.verticalCenter: parent.verticalCenter }
                Text { text: "Add note…"; color: Theme.fgFaint; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(11); anchors.verticalCenter: parent.verticalCenter }
            }

            Text {
                id: noteBody
                visible: view.task !== null && view.task.notes !== ""
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: view.task ? view.task.notes : ""
                color: Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }

            MouseArea {
                id: noteMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (view.task) view.openPrompt("editNote", view.task.notes || "")
            }
        }

        // ── 4. Inline Edit Prompt Bar ────────────────────────────────────────
        Rectangle {
            visible: view.promptMode !== ""
            width: parent.width
            height: 32
            radius: Theme.r(9)
            color: Qt.alpha(Theme.accent, 0.12)
            border.width: Theme.bw(1)
            border.color: Theme.accent

            Text {
                id: pModeLbl
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: view.promptMode === "editTime" ? "Time:"
                    : view.promptMode === "editNote" ? "Note:"
                    : view.promptMode === "editSub" ? "Step:" : "Edit:"
                color: Theme.accent
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Medium
            }

            TextInput {
                id: promptInput
                anchors.left: pModeLbl.right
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
                onAccepted: view.commitPrompt()
                Keys.onEscapePressed: event => { view.cancelPrompt(); event.accepted = true }

                Text {
                    visible: promptInput.text === ""
                    anchors.verticalCenter: parent.verticalCenter
                    text: view.promptMode === "editTime" ? "14:00 or 14:00-15:30 (blank to clear)"
                        : view.promptMode === "editNote" ? "Notes, links, or details…"
                        : view.promptMode === "editSub" ? "Step title (e.g. Bench 4x8, List 0/10)…"
                        : "Task title & tokens…"
                    color: Theme.fgFaint
                    font: promptInput.font
                }
            }
        }

        // ── 5. Undo Strip ────────────────────────────────────────────────────
        Rectangle {
            visible: Planner.canUndo
            width: parent.width
            height: 24
            radius: Theme.r(8)
            color: Qt.alpha(Theme.fg, 0.08)

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: "Deleted \"" + Planner.undoTitle + "\""
                color: Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10.5)
            }
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                text: "Undo"
                color: Theme.accent
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10.5)
                font.weight: Font.Medium
                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -4
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Planner.undo()
                }
            }
        }

        // ── 6. Subtasks / Steps Workbench ────────────────────────────────────
        Item {
            width: parent.width
            height: Math.max(100, parent.height - y)

            // Subtasks header
            Item {
                id: subHead
                width: parent.width
                height: 20

                Row {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "SUBTASKS"
                        color: Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(9)
                        font.bold: true
                        font.letterSpacing: 1.2
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: view.hasSubs ? (view.subDone + "/" + view.subTotal) : "0"
                        color: view.subDone > 0 ? Theme.accent : Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }
                }
            }

            // Empty placeholder
            Text {
                visible: !view.hasSubs
                anchors.horizontalCenter: parent.horizontalCenter
                y: subHead.height + 24
                text: "No subtasks yet — add ordered steps, sets (4x8), or counters (0/10) below"
                color: Theme.fgFaint
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }

            // Spacious scrollable subtask list
            ListView {
                id: subList
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: subHead.bottom
                anchors.topMargin: 6
                anchors.bottom: addStepBar.top
                anchors.bottomMargin: 6
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: view.subtasks

                delegate: Rectangle {
                    id: sRow
                    required property var modelData
                    required property int index
                    readonly property bool sel: view.selectedSubIdx === index
                    readonly property real stepFrac: modelData.countTotal > 0
                        ? Math.max(0, Math.min(1, modelData.countDone / modelData.countTotal))
                        : (modelData.done ? 1 : 0)

                    width: subList.width
                    height: 36
                    radius: Theme.r(9)
                    color: sel
                        ? Qt.alpha(Theme.primary, Theme.light ? 0.14 : 0.18)
                        : (sHover.hovered ? Qt.alpha(Theme.fg, 0.06) : Qt.alpha(Theme.fg, 0.03))
                    border.width: sel ? Theme.bw(1) : 0
                    border.color: Qt.alpha(Theme.primary, 0.45)
                    Behavior on color { ColorAnimation { duration: 100 } }

                    HoverHandler { id: sHover }

                    // Order index
                    Text {
                        id: sIdx
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        width: 18
                        text: (sRow.index + 1) + "."
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10)
                        font.features: ({ "tnum": 1 })
                    }

                    // Checkbox
                    Rectangle {
                        id: sCheck
                        anchors.left: sIdx.right
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 16
                        radius: Theme.r(4)
                        color: sRow.modelData.done ? Theme.accent : "transparent"
                        border.width: Theme.bw(1.4)
                        border.color: sRow.modelData.done ? Theme.accent : Qt.alpha(Theme.fg, 0.4)
                        Behavior on color { ColorAnimation { duration: 100 } }

                        Text {
                            visible: sRow.modelData.done
                            anchors.centerIn: parent
                            text: "󰄬"
                            color: Theme.onAccent
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(10)
                        }
                    }

                    MouseArea {
                        anchors.left: parent.left
                        anchors.right: sRight.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            view.selectedSubIdx = sRow.index
                            if (view.task) Planner.toggleSubtask(sRow.modelData.id, view.task.id)
                        }
                        onDoubleClicked: {
                            view.selectedSubIdx = sRow.index
                            view.openPrompt("editSub", sRow.modelData.title, sRow.modelData.id)
                        }
                    }

                    // Step title
                    Text {
                        anchors.left: sCheck.right
                        anchors.leftMargin: 9
                        anchors.right: sRight.left
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: sRow.modelData.displayTitle || sRow.modelData.title
                        color: sRow.modelData.done ? Theme.fgFaint : Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        font.weight: sRow.sel ? Font.Medium : Font.Normal
                        font.strikeout: sRow.modelData.done
                    }

                    // Right side: counted step progress bar + stepper + hover reorder/edit/delete
                    Row {
                        id: sRight
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 7

                        // Mini progress bar + −/count/+ stepper for sets (4x8) or ratios (3/10)
                        Row {
                            visible: sRow.modelData.countTotal > 0
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 48
                                height: 4
                                radius: 2
                                color: Qt.alpha(Theme.fg, 0.14)

                                Rectangle {
                                    width: Math.round(parent.width * sRow.stepFrac)
                                    height: parent.height
                                    radius: parent.radius
                                    color: Theme.accent
                                    Behavior on width { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                }
                            }

                            Rectangle {
                                width: 20; height: 20; radius: Theme.r(5)
                                color: Qt.alpha(Theme.fg, sDecMa.containsMouse ? 0.16 : 0.08)
                                Text { anchors.centerIn: parent; text: "−"; color: Theme.fgMuted; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: sDecMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        view.selectedSubIdx = sRow.index
                                        if (view.task) Planner.stepSubtask(sRow.modelData.id, -1, view.task.id)
                                    }
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: sRow.modelData.countDone + "/" + sRow.modelData.countTotal
                                color: sRow.modelData.done ? Theme.accent : Theme.fg
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.Medium
                                font.features: ({ "tnum": 1 })
                            }

                            Rectangle {
                                width: 20; height: 20; radius: Theme.r(5)
                                color: Qt.alpha(Theme.accent, sIncMa.containsMouse ? 0.28 : 0.16)
                                Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: Theme.fs(11); font.bold: true }
                                MouseArea {
                                    id: sIncMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        view.selectedSubIdx = sRow.index
                                        if (view.task) Planner.stepSubtask(sRow.modelData.id, 1, view.task.id)
                                    }
                                }
                            }
                        }

                        // Reorder / Edit / Remove controls on hover or selection
                        Row {
                            visible: sHover.hovered || sRow.sel
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Text {
                                width: 15
                                horizontalAlignment: Text.AlignHCenter
                                text: "↑"
                                opacity: sRow.index > 0 ? 1 : 0.25
                                color: sUpMa.containsMouse ? Theme.accent : Theme.fgFaint
                                font.pixelSize: Theme.fs(11)
                                MouseArea {
                                    id: sUpMa; anchors.fill: parent; anchors.margins: -3; enabled: sRow.index > 0; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (view.task && Planner.moveSubtask(view.task.id, sRow.index, -1)) view.selectedSubIdx = sRow.index - 1
                                }
                            }
                            Text {
                                width: 15
                                horizontalAlignment: Text.AlignHCenter
                                text: "↓"
                                opacity: sRow.index + 1 < view.subTotal ? 1 : 0.25
                                color: sDnMa.containsMouse ? Theme.accent : Theme.fgFaint
                                font.pixelSize: Theme.fs(11)
                                MouseArea {
                                    id: sDnMa; anchors.fill: parent; anchors.margins: -3; enabled: sRow.index + 1 < view.subTotal; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (view.task && Planner.moveSubtask(view.task.id, sRow.index, 1)) view.selectedSubIdx = sRow.index + 1
                                }
                            }
                            Text {
                                width: 15
                                horizontalAlignment: Text.AlignHCenter
                                text: "󰏫"
                                color: sEdMa.containsMouse ? Theme.accent : Theme.fgFaint
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                MouseArea {
                                    id: sEdMa; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        view.selectedSubIdx = sRow.index
                                        view.openPrompt("editSub", sRow.modelData.title, sRow.modelData.id)
                                    }
                                }
                            }
                            Text {
                                width: 15
                                horizontalAlignment: Text.AlignHCenter
                                text: "×"
                                color: sRmMa.containsMouse ? Theme.alert : Theme.fgFaint
                                font.pixelSize: Theme.fs(14)
                                MouseArea {
                                    id: sRmMa; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (view.task) Planner.removeSubtask(sRow.modelData.id, view.task.id)
                                }
                            }
                        }
                    }
                }
            }

            // Persistent bottom "+ Add step" rapid-entry bar
            Rectangle {
                id: addStepBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 32
                radius: Theme.r(9)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.06)
                border.width: Theme.bw(1)
                border.color: addStepInput.activeFocus ? Theme.accent : Theme.surfaceBorder
                Behavior on border.color { ColorAnimation { duration: 110 } }

                Text {
                    id: stepPlus
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰐕"
                    color: addStepInput.activeFocus ? Theme.accent : Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                }

                TextInput {
                    id: addStepInput
                    anchors.left: stepPlus.right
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
                        const clean = text.trim()
                        if (clean !== "" && view.task) {
                            Planner.addSubtask(view.task.id, clean)
                            Sounds.play("done")
                            text = ""
                            view.selectedSubIdx = Math.max(0, view.subTotal - 1)
                        } else {
                            focus = false
                            view.reclaimFocus()
                        }
                    }
                    Keys.onEscapePressed: event => {
                        text = ""
                        focus = false
                        view.reclaimFocus()
                        event.accepted = true
                    }

                    Text {
                        visible: addStepInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Add step…  (e.g. Bench 4x8, Exercises 0/10, Draft intro)"
                        color: Theme.fgFaint
                        font: addStepInput.font
                    }
                }
            }
        }
    }
}
