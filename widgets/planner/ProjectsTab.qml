import QtQuick
import "../../services"
import "../../services/Format.js" as Format
import "../../services/data"

// Projects & Goals tab of PlannerPanel:
// Master-detail layout with a top segmented `Projects | Goals` switcher in the sidebar.
// - Projects view: segmented-bar Progress Indicator header, numeric/hours steppers,
//   collapsible project notes, optional Milestones/Phases, and inline tasks/subtasks.
// - Goals view: tracks Numeric targets (e.g. 24 books), Date Countdowns (span or yearly
//   MM-DD, replacing config.toml [progress]), and Linked Goals rolling up Projects & Habits.
Item {
    id: tab

    signal reclaimFocus()

    readonly property bool isGoals: Planner.projectsSubView === "goals"

    property string focusPane: "list" // "list" | "detail"
    property bool showArchived: false
    property int projectIdx: 0
    property int detailIdx: 0
    property int goalIdx: 0
    property int goalLinkIdx: 0
    property string expandedTaskId: ""
    property string noteExpandedId: ""
    property bool showProjectNotes: false

    // Inline prompt:
    //   "" | "newProject" | "editProject" | "projectNote" | "addMilestone" | "addTask" | "editTask" | "taskNote"
    //      | "newGoal" | "editGoal" | "goalNote"
    property string promptMode: ""
    property string promptMilestoneId: ""
    property string promptTaskId: ""
    property bool subInputActive: false

    readonly property bool textInputActive: promptInput.activeFocus || subInputActive

    // ── Projects state ───────────────────────────────────────────────────────
    readonly property var visibleProjects: {
        Planner.revision
        return Planner.projects.filter(p => tab.showArchived ? p.archived : !p.archived)
    }

    readonly property var selectedProject: {
        if (visibleProjects.length === 0) return null
        if (Planner.selectedProjectId !== "") {
            const found = visibleProjects.findIndex(p => p.id === Planner.selectedProjectId)
            if (found >= 0) return visibleProjects[found]
        }
        return visibleProjects[Math.max(0, Math.min(visibleProjects.length - 1, projectIdx))] ?? null
    }

    readonly property var projectStats: {
        Planner.revision
        return selectedProject ? Planner.projectStatsOf(selectedProject) : null
    }
    readonly property var projectDelta: {
        Planner.revision
        return selectedProject ? Planner.projectDeltaOf(selectedProject) : null
    }
    readonly property string projectForecast: {
        Planner.revision
        return selectedProject ? Planner.projectForecastOf(selectedProject) : ""
    }
    readonly property bool isPinned: selectedProject !== null
        && Planner.pinnedGoalKey === ("project:" + selectedProject.id)

    onVisibleProjectsChanged: {
        if (projectIdx >= visibleProjects.length)
            projectIdx = Math.max(0, visibleProjects.length - 1)
    }

    // ── Goals state ──────────────────────────────────────────────────────────
    readonly property var visibleGoals: {
        Planner.revision
        return Planner.goals.filter(g => tab.showArchived ? g.archived : !g.archived)
    }

    readonly property var selectedGoal: {
        if (visibleGoals.length === 0) return null
        if (Planner.selectedGoalId !== "") {
            const found = visibleGoals.findIndex(g => g.id === Planner.selectedGoalId)
            if (found >= 0) return visibleGoals[found]
        }
        return visibleGoals[Math.max(0, Math.min(visibleGoals.length - 1, goalIdx))] ?? null
    }

    readonly property var goalStats: {
        Planner.revision
        return selectedGoal ? Planner.goalStatsOf(selectedGoal) : null
    }
    readonly property bool isGoalPinned: selectedGoal !== null
        && Planner.pinnedGoalKey === ("goal:" + selectedGoal.id)

    readonly property var linkableItems: {
        Planner.revision
        if (!selectedGoal || selectedGoal.kind !== "linked")
            return []
        const out = []
        const pIds = selectedGoal.projectIds || []
        const hIds = selectedGoal.habitIds || []
        for (const p of Planner.activeProjects) {
            const st = Planner.projectStatsOf(p)
            out.push({
                kind: "project",
                id: p.id,
                name: p.name,
                color: p.color,
                meta: st ? (st.percent + "%") : "0%",
                linked: pIds.indexOf(p.id) >= 0
            })
        }
        for (const h of Planner.activeHabits) {
            const st = Planner.habitStatsOf(h)
            out.push({
                kind: "habit",
                id: h.id,
                name: h.name,
                color: h.color,
                meta: st ? (st.rate30Pct + "% · 30d") : "0%",
                linked: hIds.indexOf(h.id) >= 0
            })
        }
        return out
    }

    onVisibleGoalsChanged: {
        if (goalIdx >= visibleGoals.length)
            goalIdx = Math.max(0, visibleGoals.length - 1)
    }

    onLinkableItemsChanged: {
        if (goalLinkIdx >= linkableItems.length)
            goalLinkIdx = Math.max(0, linkableItems.length - 1)
    }

    Connections {
        target: Planner
        function onSelectedProjectIdChanged() {
            if (Planner.selectedProjectId === "") return
            const idx = tab.visibleProjects.findIndex(p => p.id === Planner.selectedProjectId)
            if (idx >= 0) {
                tab.projectIdx = idx
                tab.focusPane = "detail"
            }
        }
        function onSelectedGoalIdChanged() {
            if (Planner.selectedGoalId === "") return
            const idx = tab.visibleGoals.findIndex(g => g.id === Planner.selectedGoalId)
            if (idx >= 0) {
                tab.goalIdx = idx
                tab.focusPane = "detail"
            }
        }
    }

    // Flattened project detail items: milestone headers + tasks under each milestone + ungrouped tasks
    readonly property var detailRows: {
        Planner.revision
        if (!selectedProject) return []
        const all = Planner.tasks.filter(t => t.projectId === selectedProject.id)
        const order = (a, b) => (a.done - b.done) || ((a.priority || 4) - (b.priority || 4)) || (a.createdAt - b.createdAt)
        const out = []
        const msList = selectedProject.milestones || []
        const usedIds = {}

        for (const ms of msList) {
            const mt = all.filter(t => t.milestoneId === ms.id).slice().sort(order)
            const doneCount = mt.filter(t => t.done).length
            out.push({ kind: "milestone", milestone: ms, done: doneCount, total: mt.length })
            for (const t of mt) {
                usedIds[t.id] = true
                out.push({ kind: "task", task: t, milestoneId: ms.id })
            }
        }

        const rest = all.filter(t => !usedIds[t.id]).slice().sort(order)
        if (msList.length > 0 && rest.length > 0)
            out.push({ kind: "header", label: "GENERAL", count: rest.length })
        for (const t of rest)
            out.push({ kind: "task", task: t, milestoneId: "" })

        return out
    }

    readonly property var detailTaskIndices: {
        const out = []
        for (let i = 0; i < detailRows.length; i++)
            if (detailRows[i].kind === "task") out.push(i)
        return out
    }

    readonly property var selectedDetailTask: {
        if (detailTaskIndices.length === 0) return null
        const pos = Math.max(0, Math.min(detailTaskIndices.length - 1, detailIdx))
        const row = detailRows[detailTaskIndices[pos]]
        return row ? row.task : null
    }

    onDetailTaskIndicesChanged: {
        if (detailIdx >= detailTaskIndices.length)
            detailIdx = Math.max(0, detailTaskIndices.length - 1)
    }

    function setSubView(viewName) {
        if (Planner.projectsSubView === viewName) return
        Planner.projectsSubView = viewName
        focusPane = "list"
        Sounds.play("slide")
    }

    function selectProjectAt(idx) {
        if (idx < 0 || idx >= visibleProjects.length) return
        projectIdx = idx
        Planner.selectedProjectId = visibleProjects[idx].id
        detailIdx = 0
        showProjectNotes = false
    }

    function selectGoalAt(idx) {
        if (idx < 0 || idx >= visibleGoals.length) return
        goalIdx = idx
        Planner.selectedGoalId = visibleGoals[idx].id
        goalLinkIdx = 0
    }

    function openPrompt(mode, initial, msId, taskId) {
        promptMode = mode
        promptMilestoneId = msId || ""
        promptTaskId = taskId || ""
        promptInput.text = initial || ""
        promptInput.forceActiveFocus()
        if (initial) promptInput.selectAll()
    }

    function cancelPrompt() {
        promptMode = ""
        promptMilestoneId = ""
        promptTaskId = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()
    }

    // Parses concise project creation/edit syntax:
    //   "Launch Lumin ^2026-06-01"          -> tasks mode, deadline 2026-06-01
    //   "Read Books 20/books ^2026-12-31"   -> metric mode (target 20, unit "books")
    //   "Physics Study 60h ^2026-11-15"     -> hours mode (target 60h)
    function parseProjectSpec(raw) {
        const tokens = raw.trim().split(/\s+/).filter(Boolean)
        const words = []
        let targetDate = ""
        let mode = "tasks"
        let metricTarget = 0
        let metricUnit = ""

        for (const tok of tokens) {
            if (tok.charAt(0) === "^" && /^\d{4}-\d{2}-\d{2}$/.test(tok.slice(1))) {
                targetDate = tok.slice(1)
                continue
            }
            const hm = /^(\d+(?:\.\d+)?)h$/i.exec(tok)
            if (hm && mode === "tasks") {
                mode = "hours"
                metricTarget = Number(hm[1])
                metricUnit = "h"
                continue
            }
            const mm = /^(\d+(?:\.\d+)?)\/([a-zA-Z0-9_-]+)$/.exec(tok)
            if (mm && mode === "tasks") {
                mode = "metric"
                metricTarget = Number(mm[1])
                metricUnit = mm[2]
                continue
            }
            words.push(tok)
        }
        return {
            name: words.join(" ").trim(),
            targetDate: targetDate,
            mode: mode,
            metricTarget: metricTarget,
            metricUnit: metricUnit
        }
    }

    // Parses concise goal creation/edit syntax:
    //   "Read 24/books ^2026-12-31"         -> numeric (target 24, unit "books", deadline)
    //   "Study 100h"                        -> numeric (target 100, unit "h")
    //   "Semester 2026-08-03..2026-12-18"   -> countdown span
    //   "Birthday 03-14" or "^03-14"        -> yearly countdown
    //   "Launch ^2026-09-01"                -> countdown from today to targetDate
    //   "Health & Fitness"                  -> linked goal (projects + habits rollup)
    function parseGoalSpec(raw, fallbackKind) {
        const tokens = raw.trim().split(/\s+/).filter(Boolean)
        const words = []
        let kind = ""
        let target = 0
        let unit = ""
        let startDate = ""
        let targetDate = ""
        let yearly = false

        for (const tok of tokens) {
            const span = /^(\d{4}-\d{2}-\d{2})\.\.(\d{4}-\d{2}-\d{2})$/.exec(tok)
            if (span) {
                kind = "countdown"
                startDate = span[1]
                targetDate = span[2]
                yearly = false
                continue
            }
            const yr = /^\^?(\d{2}-\d{2})$/.exec(tok)
            if (yr) {
                kind = "countdown"
                targetDate = yr[1]
                yearly = true
                continue
            }
            if (tok.charAt(0) === "^" && /^\d{4}-\d{2}-\d{2}$/.test(tok.slice(1))) {
                targetDate = tok.slice(1)
                continue
            }
            const mm = /^(\d+(?:\.\d+)?)\/([a-zA-Z0-9_%-]+)$/.exec(tok)
            if (mm) {
                kind = "numeric"
                target = Number(mm[1])
                unit = mm[2]
                continue
            }
            const hm = /^(\d+(?:\.\d+)?)h$/i.exec(tok)
            if (hm) {
                kind = "numeric"
                target = Number(hm[1])
                unit = "h"
                continue
            }
            words.push(tok)
        }

        if (!kind) {
            if (targetDate) {
                kind = fallbackKind === "numeric" || fallbackKind === "linked" ? fallbackKind : "countdown"
            } else {
                kind = fallbackKind || "linked"
            }
        }
        return {
            name: words.join(" ").trim(),
            kind: kind,
            target: target,
            unit: unit,
            startDate: startDate,
            targetDate: targetDate,
            yearly: yearly
        }
    }

    function openEditGoal() {
        if (!selectedGoal) return
        let init = selectedGoal.name
        if (selectedGoal.kind === "numeric") {
            if (selectedGoal.target > 0)
                init += " " + selectedGoal.target + "/" + (selectedGoal.unit || "units")
            if (selectedGoal.targetDate)
                init += " ^" + selectedGoal.targetDate
        } else if (selectedGoal.kind === "countdown") {
            if (selectedGoal.yearly && selectedGoal.targetDate)
                init += " " + selectedGoal.targetDate
            else if (selectedGoal.startDate && selectedGoal.targetDate)
                init += " " + selectedGoal.startDate + ".." + selectedGoal.targetDate
            else if (selectedGoal.targetDate)
                init += " ^" + selectedGoal.targetDate
        } else if (selectedGoal.targetDate) {
            init += " ^" + selectedGoal.targetDate
        }
        openPrompt("editGoal", init)
    }

    function commitPrompt() {
        const raw = promptInput.text.trim()
        const mode = promptMode
        const msId = promptMilestoneId
        const tId = promptTaskId
        promptMode = ""
        promptMilestoneId = ""
        promptTaskId = ""
        promptInput.text = ""
        promptInput.focus = false
        reclaimFocus()

        if (mode === "newProject" && raw !== "") {
            const spec = parseProjectSpec(raw)
            if (spec.name) {
                const created = Planner.addProject(spec.name, {
                    targetDate: spec.targetDate,
                    mode: spec.mode,
                    metricTarget: spec.metricTarget,
                    metricUnit: spec.metricUnit
                })
                if (created) {
                    showArchived = false
                    Planner.selectedProjectId = created.id
                    focusPane = "detail"
                }
            }
        } else if (mode === "editProject" && selectedProject && raw !== "") {
            const spec = parseProjectSpec(raw)
            if (spec.name) {
                const patch = { name: spec.name }
                if (spec.targetDate !== "") patch.targetDate = spec.targetDate
                if (spec.mode !== "tasks") {
                    patch.mode = spec.mode
                    patch.metricTarget = spec.metricTarget
                    patch.metricUnit = spec.metricUnit
                }
                Planner.updateProject(selectedProject.id, patch)
                Sounds.play("done")
            }
        } else if (mode === "projectNote" && selectedProject) {
            Planner.updateProject(selectedProject.id, { notes: raw })
            showProjectNotes = raw !== ""
            Sounds.play("toggle")
        } else if (mode === "addMilestone" && selectedProject && raw !== "") {
            Planner.addMilestone(selectedProject.id, raw)
        } else if (mode === "addTask" && selectedProject && raw !== "") {
            const added = Planner.addTaskFromText(raw, "", {
                projectId: selectedProject.id,
                milestoneId: msId
            })
            if (added) Sounds.play("done")
        } else if (mode === "editTask" && tId && raw !== "") {
            Planner.updateTaskFromText(tId, raw)
            Sounds.play("done")
        } else if (mode === "taskNote" && tId) {
            Planner.updateTask(tId, { notes: raw })
            noteExpandedId = raw !== "" ? tId : ""
            Sounds.play("toggle")
        } else if (mode === "newGoal" && raw !== "") {
            const spec = parseGoalSpec(raw, "")
            if (spec.name) {
                const created = Planner.addGoal(spec.name, {
                    kind: spec.kind,
                    target: spec.target,
                    unit: spec.unit,
                    startDate: spec.startDate || Planner.today,
                    targetDate: spec.targetDate,
                    yearly: spec.yearly
                })
                if (created) {
                    showArchived = false
                    Planner.selectedGoalId = created.id
                    focusPane = "detail"
                }
            }
        } else if (mode === "editGoal" && selectedGoal && raw !== "") {
            const spec = parseGoalSpec(raw, selectedGoal.kind)
            if (spec.name) {
                const patch = { name: spec.name, kind: spec.kind }
                if (spec.kind === "numeric") {
                    if (spec.target > 0) patch.target = spec.target
                    if (spec.unit !== "") patch.unit = spec.unit
                    if (spec.targetDate !== "") patch.targetDate = spec.targetDate
                    patch.yearly = false
                } else if (spec.kind === "countdown") {
                    if (spec.startDate !== "") patch.startDate = spec.startDate
                    if (spec.targetDate !== "") patch.targetDate = spec.targetDate
                    patch.yearly = spec.yearly
                } else {
                    if (spec.targetDate !== "") patch.targetDate = spec.targetDate
                    patch.yearly = false
                }
                Planner.updateGoal(selectedGoal.id, patch)
                Sounds.play("done")
            }
        } else if (mode === "goalNote" && selectedGoal) {
            Planner.updateGoal(selectedGoal.id, { notes: raw })
            Sounds.play("toggle")
        }
    }

    function handleGoalKey(event): bool {
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        if (shift && k === Qt.Key_N) {
            openPrompt("newGoal", "")
            return true
        }
        if (focusPane === "list") {
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                if (visibleGoals.length > 0)
                    selectGoalAt(Math.min(visibleGoals.length - 1, goalIdx + 1))
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                if (visibleGoals.length > 0)
                    selectGoalAt(Math.max(0, goalIdx - 1))
                return true
            }
            if (k === Qt.Key_A || k === Qt.Key_Slash) {
                openPrompt("newGoal", "")
                return true
            }
            if (!selectedGoal)
                return false
            if (k === Qt.Key_Right || k === Qt.Key_L || k === Qt.Key_Return || k === Qt.Key_Enter) {
                focusPane = "detail"
                Sounds.play("slide")
                return true
            }
            if (shift && k === Qt.Key_P) {
                Planner.pinGoal("goal:" + selectedGoal.id)
                Sounds.play("done")
                return true
            }
            if ((k === Qt.Key_Plus || k === Qt.Key_Equal) && selectedGoal.kind === "numeric") {
                Planner.stepGoalCurrent(selectedGoal.id, shift ? 5 : 1)
                return true
            }
            if (k === Qt.Key_Minus && selectedGoal.kind === "numeric") {
                Planner.stepGoalCurrent(selectedGoal.id, shift ? -5 : -1)
                return true
            }
            if (k === Qt.Key_E) {
                openEditGoal()
                return true
            }
            if (shift && k === Qt.Key_A) {
                Planner.archiveGoal(selectedGoal.id, !selectedGoal.archived)
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
                Planner.deleteGoal(selectedGoal.id)
                return true
            }
            return false
        }

        // Goal detail pane
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            focusPane = "list"
            Sounds.play("slide")
            return true
        }
        if (!selectedGoal)
            return false
        if (shift && k === Qt.Key_P) {
            Planner.pinGoal("goal:" + selectedGoal.id)
            Sounds.play("done")
            return true
        }
        if (k === Qt.Key_E) {
            openEditGoal()
            return true
        }
        if (k === Qt.Key_N) {
            openPrompt("goalNote", selectedGoal.notes || "")
            return true
        }
        if (shift && k === Qt.Key_A) {
            Planner.archiveGoal(selectedGoal.id, !selectedGoal.archived)
            focusPane = "list"
            Sounds.play("slide")
            return true
        }
        if (shift && k === Qt.Key_D) {
            Planner.deleteGoal(selectedGoal.id)
            focusPane = "list"
            return true
        }
        if ((k === Qt.Key_Plus || k === Qt.Key_Equal) && selectedGoal.kind === "numeric") {
            Planner.stepGoalCurrent(selectedGoal.id, shift ? 5 : 1)
            return true
        }
        if (k === Qt.Key_Minus && selectedGoal.kind === "numeric") {
            Planner.stepGoalCurrent(selectedGoal.id, shift ? -5 : -1)
            return true
        }
        if (selectedGoal.kind === "linked" && linkableItems.length > 0) {
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                goalLinkIdx = Math.min(linkableItems.length - 1, goalLinkIdx + 1)
                linkList.positionViewAtIndex(goalLinkIdx, ListView.Contain)
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                goalLinkIdx = Math.max(0, goalLinkIdx - 1)
                linkList.positionViewAtIndex(goalLinkIdx, ListView.Contain)
                return true
            }
            const curLink = linkableItems[Math.max(0, Math.min(linkableItems.length - 1, goalLinkIdx))]
            if (curLink && (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter)) {
                if (curLink.kind === "project")
                    Planner.toggleGoalLinkProject(selectedGoal.id, curLink.id)
                else
                    Planner.toggleGoalLinkHabit(selectedGoal.id, curLink.id)
                return true
            }
            if (curLink && k === Qt.Key_O) {
                if (curLink.kind === "project")
                    Planner.show("projects", curLink.id)
                else
                    Planner.show("habits", "")
                Sounds.play("page")
                return true
            }
        }
        return false
    }

    function handleKey(event): bool {
        if (textInputActive)
            return false
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        if (k === Qt.Key_BracketLeft || k === Qt.Key_BracketRight) {
            setSubView(isGoals ? "projects" : "goals")
            return true
        }
        if (k === Qt.Key_U && Planner.canUndo) {
            Planner.undo()
            return true
        }
        if (isGoals)
            return handleGoalKey(event)

        if (shift && k === Qt.Key_N) {
            openPrompt("newProject", "")
            return true
        }

        if (focusPane === "list") {
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                if (visibleProjects.length > 0)
                    selectProjectAt(Math.min(visibleProjects.length - 1, projectIdx + 1))
                return true
            }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                if (visibleProjects.length > 0)
                    selectProjectAt(Math.max(0, projectIdx - 1))
                return true
            }
            if ((k === Qt.Key_Right || k === Qt.Key_L || k === Qt.Key_Return || k === Qt.Key_Enter) && selectedProject) {
                focusPane = "detail"
                Sounds.play("slide")
                return true
            }
            if (k === Qt.Key_A && selectedProject) {
                focusPane = "detail"
                openPrompt("addTask", "", "")
                return true
            }
            if (shift && k === Qt.Key_P && selectedProject) {
                Planner.pinGoal("project:" + selectedProject.id)
                Sounds.play("done")
                return true
            }
            return false
        }

        // Project Detail pane navigation
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            if (expandedTaskId !== "") {
                expandedTaskId = ""
                Sounds.play("slide")
            } else {
                focusPane = "list"
                Sounds.play("slide")
            }
            return true
        }
        if (!selectedProject)
            return false

        if (shift && k === Qt.Key_M) {
            openPrompt("addMilestone", "")
            return true
        }
        if (shift && k === Qt.Key_E) {
            const init = selectedProject.name
                + (selectedProject.mode === "hours" && selectedProject.metricTarget > 0 ? (" " + selectedProject.metricTarget + "h") : "")
                + (selectedProject.mode === "metric" && selectedProject.metricTarget > 0 ? (" " + selectedProject.metricTarget + "/" + (selectedProject.metricUnit || "units")) : "")
                + (selectedProject.targetDate ? (" ^" + selectedProject.targetDate) : "")
            openPrompt("editProject", init)
            return true
        }
        if (shift && k === Qt.Key_P) {
            Planner.pinGoal("project:" + selectedProject.id)
            Sounds.play("done")
            return true
        }
        if (shift && k === Qt.Key_D) {
            Planner.deleteProject(selectedProject.id)
            focusPane = "list"
            return true
        }
        if (shift && k === Qt.Key_A) {
            Planner.archiveProject(selectedProject.id, !selectedProject.archived)
            Sounds.play("slide")
            return true
        }
        if (k === Qt.Key_A || k === Qt.Key_Slash) {
            const cur = selectedDetailTask
            openPrompt("addTask", "", cur ? cur.milestoneId : "")
            return true
        }
        if ((k === Qt.Key_Plus || k === Qt.Key_Equal) && selectedProject.mode !== "tasks") {
            Planner.stepProjectMetric(selectedProject.id, selectedProject.mode === "hours" ? 0.5 : 1)
            return true
        }
        if (k === Qt.Key_Minus && selectedProject.mode !== "tasks") {
            Planner.stepProjectMetric(selectedProject.id, selectedProject.mode === "hours" ? -0.5 : -1)
            return true
        }
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (detailTaskIndices.length > 0) {
                detailIdx = Math.min(detailTaskIndices.length - 1, detailIdx + 1)
                detailList.positionViewAtIndex(detailTaskIndices[detailIdx], ListView.Contain)
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (detailTaskIndices.length > 0) {
                detailIdx = Math.max(0, detailIdx - 1)
                detailList.positionViewAtIndex(detailTaskIndices[detailIdx], ListView.Contain)
            }
            return true
        }

        const cur = selectedDetailTask
        if (!cur) {
            if (k === Qt.Key_N) {
                openPrompt("projectNote", selectedProject.notes || "")
                return true
            }
            return false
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
            if (!cur.done) {
                if (cur.due === "") Planner.rescheduleTask(cur.id, Planner.today)
                TaskFocus.focus(cur)
                Sounds.play("toggle")
            }
            return true
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            expandedTaskId = expandedTaskId === cur.id ? "" : cur.id
            Sounds.play("page")
            return true
        }
        if (k === Qt.Key_T) {
            Planner.rescheduleTask(cur.id, Planner.today)
            return true
        }
        if (k === Qt.Key_M) {
            Planner.rescheduleTask(cur.id, Planner.addDays(Planner.today, 1))
            return true
        }
        if (k === Qt.Key_P) {
            Planner.updateTask(cur.id, { priority: (cur.priority + 1) % 4 })
            Sounds.play("toggle")
            return true
        }
        if (k === Qt.Key_E) {
            openPrompt("editTask", cur.title, "", cur.id)
            return true
        }
        if (k === Qt.Key_N) {
            if (shift || cur.notes === "")
                openPrompt("taskNote", cur.notes || "", "", cur.id)
            else
                noteExpandedId = noteExpandedId === cur.id ? "" : cur.id
            return true
        }
        if (k === Qt.Key_D || k === Qt.Key_X || k === Qt.Key_Delete) {
            Planner.removeTask(cur.id)
            return true
        }
        return false
    }

    Row {
        anchors.fill: parent
        spacing: 12

        // ── Left Sidebar (Projects | Goals Switcher + List) ──────────────────
        Column {
            id: leftRail
            width: Math.min(224, Math.round(parent.width * 0.30))
            height: parent.height
            spacing: 8

            // Segmented Projects | Goals Switcher
            Rectangle {
                width: parent.width
                height: 26
                radius: Theme.r(8)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.07)

                Row {
                    anchors.fill: parent
                    anchors.margins: 2
                    spacing: 2

                    Repeater {
                        model: [
                            { key: "projects", label: "Projects", count: Planner.activeProjects.length },
                            { key: "goals",    label: "Goals",    count: Planner.activeGoals.length }
                        ]

                        Rectangle {
                            required property var modelData
                            readonly property bool active: Planner.projectsSubView === modelData.key

                            width: Math.floor((parent.width - 2) / 2)
                            height: parent.height
                            radius: Theme.r(6)
                            color: active ? Theme.accent
                                : (swMa.containsMouse ? Qt.alpha(Theme.fg, 0.08) : "transparent")
                            Behavior on color { ColorAnimation { duration: 110 } }

                            Row {
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.label
                                    color: active ? Theme.onAccent : Theme.fgMuted
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: active ? Font.DemiBold : Font.Normal
                                }
                                Text {
                                    visible: modelData.count > 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: String(modelData.count)
                                    color: active ? Qt.alpha(Theme.onAccent, 0.78) : Theme.fgFaint
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(9)
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            MouseArea {
                                id: swMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: tab.setSubView(modelData.key)
                            }
                        }
                    }
                }
            }

            // Rail sub-header (Active / Arch + Add button)
            Item {
                width: parent.width
                height: 22

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: tab.showArchived ? "ARCHIVED" : (tab.isGoals ? "GOALS" : "PROJECTS")
                    color: Theme.fgMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(9)
                    font.bold: true
                    font.letterSpacing: 1.2
                }

                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    Rectangle {
                        width: archTxt.implicitWidth + 10; height: 20; radius: Theme.r(6)
                        color: tab.showArchived ? Qt.alpha(Theme.accent, 0.2) : Qt.alpha(Theme.fg, archMa.containsMouse ? 0.14 : 0.06)
                        Text { id: archTxt; anchors.centerIn: parent; text: tab.showArchived ? "Active" : "Arch"; color: tab.showArchived ? Theme.accent : Theme.fgFaint; font.pixelSize: Theme.fs(9) }
                        MouseArea {
                            id: archMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { tab.showArchived = !tab.showArchived; Sounds.play("slide") }
                        }
                    }

                    Rectangle {
                        width: 22; height: 20; radius: Theme.r(6)
                        color: Qt.alpha(Theme.accent, newBtnMa.containsMouse ? 0.28 : 0.16)
                        Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: Theme.fs(12); font.bold: true }
                        MouseArea {
                            id: newBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: tab.openPrompt(tab.isGoals ? "newGoal" : "newProject", "")
                        }
                    }
                }
            }

            // Projects List
            Item {
                visible: !tab.isGoals
                width: parent.width
                height: Math.max(80, parent.height - y)

                Text {
                    visible: tab.visibleProjects.length === 0
                    anchors.centerIn: parent
                    width: parent.width - 12
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: tab.showArchived ? "No archived projects" : "No projects yet.\nClick + to start a plan."
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }

                ListView {
                    anchors.fill: parent
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: tab.visibleProjects

                    delegate: Rectangle {
                        id: pItem
                        required property var modelData
                        required property int index
                        readonly property bool chosen: tab.selectedProject !== null && tab.selectedProject.id === modelData.id
                        readonly property var st: { Planner.revision; return Planner.projectStatsOf(modelData) }

                        width: parent ? parent.width : 200
                        height: 50
                        radius: Theme.r(10)
                        color: chosen
                            ? Qt.alpha(Theme.primary, tab.focusPane === "list" ? 0.18 : 0.12)
                            : (pMa.containsMouse ? Qt.alpha(Theme.fg, 0.06) : Qt.alpha(Theme.fg, 0.03))
                        border.width: chosen ? Theme.bw(1) : 0
                        border.color: chosen ? Qt.alpha(modelData.color, 0.65) : "transparent"

                        Column {
                            anchors.fill: parent
                            anchors.margins: 9
                            spacing: 6

                            Item {
                                width: parent.width
                                height: 15

                                Rectangle {
                                    id: pDot
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 7; height: 7; radius: Theme.full(width)
                                    color: modelData.color
                                }

                                Text {
                                    anchors.left: pDot.right
                                    anchors.leftMargin: 7
                                    anchors.right: pPct.left
                                    anchors.rightMargin: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: modelData.name
                                    color: pItem.chosen ? Theme.fg : Theme.fgMuted
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: pItem.chosen ? Font.Medium : Font.Normal
                                }

                                Text {
                                    id: pPct
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: pItem.st ? (pItem.st.percent + "%") : "0%"
                                    color: pItem.chosen ? Theme.fg : Theme.fgFaint
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            Rectangle {
                                width: parent.width
                                height: 4
                                radius: Theme.full(height)
                                color: Qt.alpha(Theme.fg, 0.10)

                                Rectangle {
                                    width: Math.round(parent.width * (pItem.st ? pItem.st.fraction : 0))
                                    height: parent.height
                                    radius: parent.radius
                                    color: modelData.color
                                    Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                }
                            }
                        }

                        MouseArea {
                            id: pMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                tab.selectProjectAt(index)
                                tab.focusPane = "detail"
                                Sounds.play("slide")
                            }
                        }
                    }
                }
            }

            // Goals List
            Item {
                visible: tab.isGoals
                width: parent.width
                height: Math.max(80, parent.height - y)

                Text {
                    visible: tab.visibleGoals.length === 0
                    anchors.centerIn: parent
                    width: parent.width - 12
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: tab.showArchived ? "No archived goals" : "No goals yet.\nClick + to set a target or countdown."
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }

                ListView {
                    anchors.fill: parent
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: tab.visibleGoals

                    delegate: Rectangle {
                        id: gItem
                        required property var modelData
                        required property int index
                        readonly property bool chosen: tab.selectedGoal !== null && tab.selectedGoal.id === modelData.id
                        readonly property var st: { Planner.revision; return Planner.goalStatsOf(modelData) }

                        width: parent ? parent.width : 200
                        height: 54
                        radius: Theme.r(10)
                        color: chosen
                            ? Qt.alpha(Theme.primary, tab.focusPane === "list" ? 0.18 : 0.12)
                            : (gMa.containsMouse ? Qt.alpha(Theme.fg, 0.06) : Qt.alpha(Theme.fg, 0.03))
                        border.width: chosen ? Theme.bw(1) : 0
                        border.color: chosen ? Qt.alpha(modelData.color, 0.65) : "transparent"

                        Column {
                            anchors.fill: parent
                            anchors.margins: 9
                            spacing: 5

                            Item {
                                width: parent.width
                                height: 16

                                Rectangle {
                                    id: gDot
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 7; height: 7; radius: Theme.full(width)
                                    color: modelData.color
                                }

                                Text {
                                    anchors.left: gDot.right
                                    anchors.leftMargin: 7
                                    anchors.right: gPct.left
                                    anchors.rightMargin: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: modelData.name
                                    color: gItem.chosen ? Theme.fg : Theme.fgMuted
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: gItem.chosen ? Font.Medium : Font.Normal
                                }

                                Text {
                                    id: gPct
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: gItem.st ? (gItem.st.percent + "%") : "0%"
                                    color: gItem.chosen ? Theme.fg : Theme.fgFaint
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: gItem.st ? gItem.st.subtitle : ""
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(9)
                            }

                            Rectangle {
                                width: parent.width
                                height: 3
                                radius: Theme.full(height)
                                color: Qt.alpha(Theme.fg, 0.10)

                                Rectangle {
                                    width: Math.round(parent.width * (gItem.st ? gItem.st.fraction : 0))
                                    height: parent.height
                                    radius: parent.radius
                                    color: modelData.color
                                    Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                }
                            }
                        }

                        MouseArea {
                            id: gMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                tab.selectGoalAt(index)
                                tab.focusPane = "detail"
                                Sounds.play("slide")
                            }
                        }
                    }
                }
            }
        }

        // Subtle vertical divider
        Rectangle {
            width: 1
            height: parent.height
            color: Theme.surfaceBorder
        }

        // ── Right Detail Pane (Projects OR Goals) ────────────────────────────
        Column {
            width: Math.max(200, parent.width - leftRail.width - 25)
            height: parent.height
            spacing: 8

            // Shared Inline Prompt Bar
            Rectangle {
                visible: tab.promptMode !== ""
                width: parent.width
                height: 32
                radius: Theme.r(9)
                color: Qt.alpha(Theme.accent, 0.12)
                border.width: Theme.bw(1)
                border.color: Theme.accent

                Text {
                    id: prLbl
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: tab.promptMode === "newProject" ? "New Project:"
                        : tab.promptMode === "editProject" ? "Edit Project:"
                        : tab.promptMode === "projectNote" ? "Project Note:"
                        : tab.promptMode === "addMilestone" ? "Milestone:"
                        : tab.promptMode === "addTask" ? "Add Task:"
                        : tab.promptMode === "taskNote" ? "Task Note:"
                        : tab.promptMode === "newGoal" ? "New Goal:"
                        : tab.promptMode === "editGoal" ? "Edit Goal:"
                        : tab.promptMode === "goalNote" ? "Goal Note:"
                        : "Edit Task:"
                    color: Theme.accent
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.Medium
                }

                TextInput {
                    id: promptInput
                    anchors.left: prLbl.right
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

                    Text {
                        visible: promptInput.text === ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: tab.promptMode === "newProject" || tab.promptMode === "editProject"
                            ? "Name [50h or 20/chapters] [^YYYY-MM-DD]"
                            : tab.promptMode === "newGoal" || tab.promptMode === "editGoal"
                                ? "Name [24/books | 2026-08-03..2026-12-18 | 03-14] [^YYYY-MM-DD]"
                            : tab.promptMode === "addMilestone" ? "Phase or milestone title…"
                            : tab.promptMode === "addTask" ? "Task title (@14:00 p1 =45m ^tom +tag)…"
                            : "Enter text…"
                        color: Theme.fgFaint
                        font: promptInput.font
                    }
                }
            }

            // Shared Undo Banner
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

            // ═════════════════════════════════════════════════════════════════
            // PROJECTS WORKSPACE
            // ═════════════════════════════════════════════════════════════════

            Item {
                visible: !tab.isGoals && tab.selectedProject === null
                width: parent.width
                height: Math.max(80, parent.height - y)

                Column {
                    anchors.centerIn: parent
                    spacing: 10

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Create a project to track milestones, tasks, and live pace"
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: cpTxt.implicitWidth + 24; height: 28; radius: Theme.r(8)
                        color: Theme.accent
                        Text { id: cpTxt; anchors.centerIn: parent; text: "+ New Project"; color: Theme.onAccent; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(11); font.weight: Font.Medium }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: tab.openPrompt("newProject", "")
                        }
                    }
                }
            }

            // Hero Segmented-Bar Progress Card (Project)
            Rectangle {
                visible: !tab.isGoals && tab.selectedProject !== null
                width: parent.width
                height: heroCol.implicitHeight + 22
                radius: Theme.r(14)
                color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.045)
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder

                Column {
                    id: heroCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 8

                    Item {
                        width: parent.width
                        height: 22

                        Row {
                            anchors.left: parent.left
                            anchors.right: heroActs.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 7

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 8; height: 8; radius: Theme.full(width)
                                color: tab.selectedProject ? tab.selectedProject.color : Theme.accent
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, parent.width - 18)
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: tab.selectedProject ? tab.selectedProject.name : ""
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(14)
                                font.weight: Font.DemiBold
                            }
                        }

                        Row {
                            id: heroActs
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Rectangle {
                                width: pinTxt.implicitWidth + 12; height: 20; radius: Theme.r(6)
                                color: tab.isPinned ? Theme.accent : Qt.alpha(Theme.fg, pinMa.containsMouse ? 0.14 : 0.07)
                                Text {
                                    id: pinTxt; anchors.centerIn: parent
                                    text: tab.isPinned ? "Pinned" : "Pin"
                                    color: tab.isPinned ? Theme.onAccent : Theme.fgMuted
                                    font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(9); font.weight: Font.Medium
                                }
                                MouseArea {
                                    id: pinMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (tab.selectedProject) {
                                            Planner.pinGoal("project:" + tab.selectedProject.id)
                                            Sounds.play("done")
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                width: msBtnTxt.implicitWidth + 10; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, msBtnMa.containsMouse ? 0.14 : 0.07)
                                Text { id: msBtnTxt; anchors.centerIn: parent; text: "+ Phase"; color: Theme.fgMuted; font.pixelSize: Theme.fs(9) }
                                MouseArea {
                                    id: msBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.openPrompt("addMilestone", "")
                                }
                            }

                            Rectangle {
                                width: tskBtnTxt.implicitWidth + 10; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.accent, tskBtnMa.containsMouse ? 0.24 : 0.15)
                                Text { id: tskBtnTxt; anchors.centerIn: parent; text: "+ Task"; color: Theme.accent; font.pixelSize: Theme.fs(9); font.weight: Font.Medium }
                                MouseArea {
                                    id: tskBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.openPrompt("addTask", "", "")
                                }
                            }

                            Rectangle {
                                width: 20; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, noteBtnMa.containsMouse ? 0.14 : 0.07)
                                Text { anchors.centerIn: parent; text: "󰎞"; color: tab.selectedProject && tab.selectedProject.notes ? Theme.accent : Theme.fgFaint; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: noteBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.openPrompt("projectNote", tab.selectedProject ? tab.selectedProject.notes : "")
                                }
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: tab.projectForecast
                            + (tab.selectedProject && tab.selectedProject.targetDate
                                ? ("  ·  Target " + Qt.formatDate(Planner.toDate(tab.selectedProject.targetDate), "MMM d"))
                                : "")
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                    }

                    Rectangle { width: parent.width; height: 1; color: Theme.surfaceBorder }

                    Item {
                        width: parent.width
                        height: 28

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: tab.projectStats ? (tab.projectStats.percent + "%") : "0%"
                                color: Theme.fg
                                font.family: Theme.fontFamilyDisplay
                                font.pixelSize: Theme.fs(22)
                                font.weight: Font.Medium
                                font.features: ({ "tnum": 1 })
                            }

                            Rectangle {
                                visible: tab.projectDelta !== null && tab.projectDelta.hasDelta
                                anchors.verticalCenter: parent.verticalCenter
                                width: dPillTxt.implicitWidth + 12
                                height: 19
                                radius: Theme.full(height)
                                color: "transparent"
                                border.width: Theme.bw(1)
                                border.color: Qt.alpha(Theme.fg, 0.35)

                                Text {
                                    id: dPillTxt
                                    anchors.centerIn: parent
                                    text: tab.projectDelta
                                        ? ((tab.projectDelta.sign > 0 ? "↗ " : tab.projectDelta.sign < 0 ? "↘ " : "→ ")
                                            + tab.projectDelta.pct + "%")
                                        : ""
                                    color: Theme.fg
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            Text {
                                visible: tab.projectDelta !== null && tab.projectDelta.hasDelta
                                anchors.verticalCenter: parent.verticalCenter
                                text: tab.projectDelta ? tab.projectDelta.label : ""
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                            }
                        }

                        Row {
                            visible: tab.selectedProject !== null && tab.selectedProject.mode !== "tasks"
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: tab.projectStats
                                    ? (tab.projectStats.current + " / " + tab.projectStats.target + " " + tab.projectStats.unitLabel)
                                    : ""
                                color: Theme.fgMuted
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(11)
                                font.features: ({ "tnum": 1 })
                            }
                            Rectangle {
                                width: 22; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, mDecMa.containsMouse ? 0.16 : 0.08)
                                Text { anchors.centerIn: parent; text: "−"; color: Theme.fg; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: mDecMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedProject)
                                        Planner.stepProjectMetric(tab.selectedProject.id, tab.selectedProject.mode === "hours" ? -0.5 : -1)
                                }
                            }
                            Rectangle {
                                width: 22; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.accent, mIncMa.containsMouse ? 0.28 : 0.18)
                                Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: Theme.fs(11); font.bold: true }
                                MouseArea {
                                    id: mIncMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedProject)
                                        Planner.stepProjectMetric(tab.selectedProject.id, tab.selectedProject.mode === "hours" ? 0.5 : 1)
                                }
                            }
                        }
                    }

                    SegmentedMeter {
                        width: parent.width
                        height: 26
                        segments: 28
                        value: tab.projectStats ? tab.projectStats.fraction : 0
                        fillColor: Theme.fg
                    }
                }
            }

            Rectangle {
                visible: !tab.isGoals && tab.selectedProject !== null && tab.selectedProject.notes !== ""
                width: parent.width
                height: pNoteTxt.implicitHeight + 12
                radius: Theme.r(8)
                color: Qt.alpha(Theme.fg, 0.04)

                Text {
                    id: pNoteTxt
                    anchors.fill: parent
                    anchors.margins: 6
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: tab.selectedProject ? tab.selectedProject.notes : ""
                    color: Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }
                MouseArea {
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: tab.openPrompt("projectNote", tab.selectedProject ? tab.selectedProject.notes : "")
                }
            }

            Item {
                visible: !tab.isGoals && tab.selectedProject !== null
                width: parent.width
                height: Math.max(60, parent.height - y)

                Text {
                    visible: tab.detailRows.length === 0
                    anchors.centerIn: parent
                    text: "No tasks in this project yet"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }

                ListView {
                    id: detailList
                    anchors.fill: parent
                    clip: true
                    spacing: 3
                    boundsBehavior: Flickable.StopAtBounds
                    model: tab.detailRows

                    delegate: Item {
                        id: dWrap
                        required property var modelData
                        required property int index
                        readonly property int tPos: tab.detailTaskIndices.indexOf(index)
                        readonly property bool isSel: tab.focusPane === "detail" && tPos >= 0 && tPos === tab.detailIdx

                        width: detailList.width
                        height: modelData.kind === "milestone" ? 28
                            : modelData.kind === "header" ? 22
                            : dTaskRow.height

                        Item {
                            visible: dWrap.modelData.kind === "milestone"
                            anchors.fill: parent

                            Row {
                                anchors.left: parent.left
                                anchors.leftMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 7

                                Text {
                                    text: "◆"
                                    color: tab.selectedProject ? tab.selectedProject.color : Theme.accent
                                    font.pixelSize: Theme.fs(9)
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: dWrap.modelData.milestone ? dWrap.modelData.milestone.title : ""
                                    color: Theme.fg
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.DemiBold
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    text: (dWrap.modelData.done ?? 0) + "/" + (dWrap.modelData.total ?? 0)
                                    color: Theme.fgFaint
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            Row {
                                anchors.right: parent.right
                                anchors.rightMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Text {
                                    text: "+"
                                    color: msAddMa.containsMouse ? Theme.accent : Theme.fgFaint
                                    font.pixelSize: Theme.fs(13)
                                    MouseArea {
                                        id: msAddMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (dWrap.modelData.milestone) tab.openPrompt("addTask", "", dWrap.modelData.milestone.id)
                                    }
                                }
                                Text {
                                    text: "×"
                                    color: msDelMa.containsMouse ? Theme.alert : Theme.fgFaint
                                    font.pixelSize: Theme.fs(13)
                                    MouseArea {
                                        id: msDelMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (tab.selectedProject && dWrap.modelData.milestone)
                                            Planner.removeMilestone(tab.selectedProject.id, dWrap.modelData.milestone.id)
                                    }
                                }
                            }
                        }

                        Text {
                            visible: dWrap.modelData.kind === "header"
                            anchors.left: parent.left
                            anchors.leftMargin: 4
                            anchors.verticalCenter: parent.verticalCenter
                            text: dWrap.modelData.label || ""
                            color: Theme.fgMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.bold: true
                            font.letterSpacing: 1.2
                        }

                        TaskRow {
                            id: dTaskRow
                            visible: dWrap.modelData.kind === "task"
                            task: dWrap.modelData.task ?? null
                            selected: dWrap.isSel
                            showProject: false
                            showDue: true
                            subExpanded: dWrap.modelData.task !== undefined && dWrap.modelData.task !== null && tab.expandedTaskId === dWrap.modelData.task.id
                            noteExpanded: dWrap.modelData.task !== undefined && dWrap.modelData.task !== null && tab.noteExpandedId === dWrap.modelData.task.id
                            focusActive: dWrap.modelData.task ? TaskFocus.sameTask(dWrap.modelData.task) : false

                            onActivated: {
                                tab.focusPane = "detail"
                                if (dWrap.tPos >= 0) tab.detailIdx = dWrap.tPos
                            }
                            onOpenRequested: if (dWrap.modelData.task) {
                                Planner.openTask(dWrap.modelData.task.id)
                                Sounds.play("page")
                            }
                            onToggleTick: if (dWrap.modelData.task) Planner.toggleTask(dWrap.modelData.task.id)
                            onFocusRequested: {
                                const t = dWrap.modelData.task
                                if (!t || t.done) return
                                if (t.due === "") Planner.rescheduleTask(t.id, Planner.today)
                                TaskFocus.focus(t)
                                Sounds.play("toggle")
                            }
                            onToggleExpandSub: {
                                const t = dWrap.modelData.task
                                if (t) {
                                    tab.expandedTaskId = tab.expandedTaskId === t.id ? "" : t.id
                                    Sounds.play("page")
                                }
                            }
                            onToggleNote: {
                                const t = dWrap.modelData.task
                                if (t) tab.noteExpandedId = tab.noteExpandedId === t.id ? "" : t.id
                            }
                            onEditNoteRequested: if (dWrap.modelData.task) tab.openPrompt("taskNote", dWrap.modelData.task.notes || "", "", dWrap.modelData.task.id)
                            onEditTaskRequested: if (dWrap.modelData.task) tab.openPrompt("editTask", dWrap.modelData.task.title, "", dWrap.modelData.task.id)
                            onAddSubRequested: text => {
                                if (dWrap.modelData.task) {
                                    Planner.addSubtask(dWrap.modelData.task.id, text)
                                    Sounds.play("done")
                                }
                            }
                            onSubInputFocusChanged: active => tab.subInputActive = active
                            onReclaimFocus: tab.reclaimFocus()
                        }
                    }
                }
            }

            // ═════════════════════════════════════════════════════════════════
            // GOALS WORKSPACE
            // ═════════════════════════════════════════════════════════════════

            Item {
                visible: tab.isGoals && tab.selectedGoal === null
                width: parent.width
                height: Math.max(80, parent.height - y)

                Column {
                    anchors.centerIn: parent
                    spacing: 10

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        horizontalAlignment: Text.AlignHCenter
                        text: "Track numeric targets, date countdowns, or goals linked to projects & habits"
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: cgTxt.implicitWidth + 24; height: 28; radius: Theme.r(8)
                        color: Theme.accent
                        Text { id: cgTxt; anchors.centerIn: parent; text: "+ New Goal"; color: Theme.onAccent; font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(11); font.weight: Font.Medium }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: tab.openPrompt("newGoal", "")
                        }
                    }
                }
            }

            // Hero Segmented-Bar Progress Card (Goal)
            Rectangle {
                visible: tab.isGoals && tab.selectedGoal !== null
                width: parent.width
                height: goalHeroCol.implicitHeight + 22
                radius: Theme.r(14)
                color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.045)
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder

                Column {
                    id: goalHeroCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 8

                    // Header row: dot + name + Pin / Note / Edit / Archive / Delete
                    Item {
                        width: parent.width
                        height: 22

                        Row {
                            anchors.left: parent.left
                            anchors.right: goalHeroActs.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 7

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 8; height: 8; radius: Theme.full(width)
                                color: tab.selectedGoal ? tab.selectedGoal.color : Theme.accent
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, parent.width - 18)
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: tab.selectedGoal ? tab.selectedGoal.name : ""
                                color: Theme.fg
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(14)
                                font.weight: Font.DemiBold
                            }
                        }

                        Row {
                            id: goalHeroActs
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Rectangle {
                                width: gPinTxt.implicitWidth + 12; height: 20; radius: Theme.r(6)
                                color: tab.isGoalPinned ? Theme.accent : Qt.alpha(Theme.fg, gPinMa.containsMouse ? 0.14 : 0.07)
                                Text {
                                    id: gPinTxt; anchors.centerIn: parent
                                    text: tab.isGoalPinned ? "Pinned" : "Pin"
                                    color: tab.isGoalPinned ? Theme.onAccent : Theme.fgMuted
                                    font.family: Theme.fontFamilySans; font.pixelSize: Theme.fs(9); font.weight: Font.Medium
                                }
                                MouseArea {
                                    id: gPinMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedGoal) {
                                        Planner.pinGoal("goal:" + tab.selectedGoal.id)
                                        Sounds.play("done")
                                    }
                                }
                            }

                            Rectangle {
                                width: 20; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, gNoteMa.containsMouse ? 0.14 : 0.07)
                                Text { anchors.centerIn: parent; text: "󰎞"; color: tab.selectedGoal && tab.selectedGoal.notes ? Theme.accent : Theme.fgFaint; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: gNoteMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.openPrompt("goalNote", tab.selectedGoal ? tab.selectedGoal.notes : "")
                                }
                            }

                            Rectangle {
                                width: 20; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, gEditMa.containsMouse ? 0.14 : 0.07)
                                Text { anchors.centerIn: parent; text: "󰏫"; color: Theme.fgMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: gEditMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: tab.openEditGoal()
                                }
                            }

                            Rectangle {
                                width: 20; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, gArchMa.containsMouse ? 0.14 : 0.07)
                                Text { anchors.centerIn: parent; text: "󰀼"; color: Theme.fgMuted; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: gArchMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedGoal) {
                                        Planner.archiveGoal(tab.selectedGoal.id, !tab.selectedGoal.archived)
                                        Sounds.play("slide")
                                    }
                                }
                            }

                            Rectangle {
                                width: 20; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.alert, gDelMa.containsMouse ? 0.22 : 0.08)
                                Text { anchors.centerIn: parent; text: "󰆴"; color: gDelMa.containsMouse ? Theme.alert : Theme.fgFaint; font.family: Theme.fontFamily; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: gDelMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedGoal) Planner.deleteGoal(tab.selectedGoal.id)
                                }
                            }
                        }
                    }

                    // Subtitle + Goal Kind Mode Switcher
                    Item {
                        width: parent.width
                        height: 20

                        Text {
                            anchors.left: parent.left
                            anchors.right: kindRow.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: tab.goalStats ? tab.goalStats.subtitle : ""
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                        }

                        Row {
                            id: kindRow
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Repeater {
                                model: [
                                    { key: "numeric",   label: "Target" },
                                    { key: "countdown", label: "Countdown" },
                                    { key: "linked",    label: "Linked" }
                                ]

                                Rectangle {
                                    required property var modelData
                                    readonly property bool active: tab.selectedGoal !== null && tab.selectedGoal.kind === modelData.key
                                    width: gkTxt.implicitWidth + 10; height: 18; radius: Theme.r(5)
                                    color: active ? Qt.alpha(Theme.accent, 0.22)
                                        : Qt.alpha(Theme.fg, gkMa.containsMouse ? 0.12 : 0.05)
                                    Text {
                                        id: gkTxt; anchors.centerIn: parent
                                        text: modelData.label
                                        color: active ? Theme.accent : Theme.fgFaint
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(9)
                                        font.weight: active ? Font.DemiBold : Font.Normal
                                    }
                                    MouseArea {
                                        id: gkMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: if (tab.selectedGoal && !active) {
                                            Planner.updateGoal(tab.selectedGoal.id, { kind: modelData.key })
                                            Sounds.play("toggle")
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle { width: parent.width; height: 1; color: Theme.surfaceBorder }

                    // Stat row: Big % + Delta Pill + Numeric Steppers or Countdown Span
                    Item {
                        width: parent.width
                        height: 28

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 8

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: tab.goalStats ? (tab.goalStats.percent + "%") : "0%"
                                color: Theme.fg
                                font.family: Theme.fontFamilyDisplay
                                font.pixelSize: Theme.fs(22)
                                font.weight: Font.Medium
                                font.features: ({ "tnum": 1 })
                            }

                            Rectangle {
                                visible: tab.goalStats !== null && tab.goalStats.hasDelta
                                anchors.verticalCenter: parent.verticalCenter
                                width: gDeltaTxt.implicitWidth + 12
                                height: 19
                                radius: Theme.full(height)
                                color: "transparent"
                                border.width: Theme.bw(1)
                                border.color: Qt.alpha(Theme.fg, 0.35)

                                Text {
                                    id: gDeltaTxt
                                    anchors.centerIn: parent
                                    text: tab.goalStats
                                        ? ((tab.goalStats.deltaSign > 0 ? "↗ " : tab.goalStats.deltaSign < 0 ? "↘ " : "→ ")
                                            + tab.goalStats.deltaPct + "%")
                                        : ""
                                    color: Theme.fg
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            Text {
                                visible: tab.goalStats !== null && tab.goalStats.hasDelta
                                anchors.verticalCenter: parent.verticalCenter
                                text: tab.goalStats ? tab.goalStats.deltaLabel : ""
                                color: Theme.fgFaint
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                            }
                        }

                        // Numeric goal quick steppers
                        Row {
                            visible: tab.selectedGoal !== null && tab.selectedGoal.kind === "numeric"
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: tab.selectedGoal
                                    ? (tab.selectedGoal.current + " / " + tab.selectedGoal.target
                                        + (tab.selectedGoal.unit ? (" " + tab.selectedGoal.unit) : ""))
                                    : ""
                                color: Theme.fgMuted
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(11)
                                font.features: ({ "tnum": 1 })
                            }
                            Rectangle {
                                width: 22; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.fg, gDecMa.containsMouse ? 0.16 : 0.08)
                                Text { anchors.centerIn: parent; text: "−"; color: Theme.fg; font.pixelSize: Theme.fs(11) }
                                MouseArea {
                                    id: gDecMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedGoal) Planner.stepGoalCurrent(tab.selectedGoal.id, -1)
                                }
                            }
                            Rectangle {
                                width: 22; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.accent, gIncMa.containsMouse ? 0.28 : 0.18)
                                Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: Theme.fs(11); font.bold: true }
                                MouseArea {
                                    id: gIncMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedGoal) Planner.stepGoalCurrent(tab.selectedGoal.id, 1)
                                }
                            }
                            Rectangle {
                                width: 26; height: 20; radius: Theme.r(6)
                                color: Qt.alpha(Theme.accent, gInc5Ma.containsMouse ? 0.28 : 0.14)
                                Text { anchors.centerIn: parent; text: "+5"; color: Theme.accent; font.family: Theme.fontFamilyNum; font.pixelSize: Theme.fs(10); font.weight: Font.Medium }
                                MouseArea {
                                    id: gInc5Ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedGoal) Planner.stepGoalCurrent(tab.selectedGoal.id, 5)
                                }
                            }
                        }

                        // Countdown span label
                        Text {
                            visible: tab.selectedGoal !== null && tab.selectedGoal.kind === "countdown"
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: {
                                const g = tab.selectedGoal
                                if (!g) return ""
                                if (g.yearly) return "Yearly · " + (g.targetDate || "MM-DD")
                                const s = g.startDate ? Qt.formatDate(Planner.toDate(g.startDate), "MMM d") : "Start"
                                const e = g.targetDate ? Qt.formatDate(Planner.toDate(g.targetDate), "MMM d, yyyy") : "Set date"
                                return s + " → " + e
                            }
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                        }
                    }

                    SegmentedMeter {
                        width: parent.width
                        height: 26
                        segments: 28
                        value: tab.goalStats ? tab.goalStats.fraction : 0
                        fillColor: Theme.fg
                    }
                }
            }

            // Collapsible Goal Notes
            Rectangle {
                visible: tab.isGoals && tab.selectedGoal !== null && tab.selectedGoal.notes !== ""
                width: parent.width
                height: gNoteTxt.implicitHeight + 12
                radius: Theme.r(8)
                color: Qt.alpha(Theme.fg, 0.04)

                Text {
                    id: gNoteTxt
                    anchors.fill: parent
                    anchors.margins: 6
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: tab.selectedGoal ? tab.selectedGoal.notes : ""
                    color: Theme.fgMuted
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                }
                MouseArea {
                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: tab.openPrompt("goalNote", tab.selectedGoal ? tab.selectedGoal.notes : "")
                }
            }

            // Goal Body — Linked Projects & Habits Checklist
            Column {
                visible: tab.isGoals && tab.selectedGoal !== null && tab.selectedGoal.kind === "linked"
                width: parent.width
                height: Math.max(80, parent.height - y)
                spacing: 6

                Text {
                    text: "LINKED PROJECTS & HABITS"
                    color: Theme.fgMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(9)
                    font.bold: true
                    font.letterSpacing: 1.2
                }

                Item {
                    width: parent.width
                    height: Math.max(60, parent.height - 20)

                    Text {
                        visible: tab.linkableItems.length === 0
                        anchors.centerIn: parent
                        text: "Add Projects or Habits to roll them up into this goal"
                        color: Theme.fgFaint
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                    }

                    ListView {
                        id: linkList
                        anchors.fill: parent
                        clip: true
                        spacing: 4
                        boundsBehavior: Flickable.StopAtBounds
                        model: tab.linkableItems

                        delegate: Rectangle {
                            id: lkRow
                            required property var modelData
                            required property int index
                            readonly property bool isSel: tab.focusPane === "detail" && index === tab.goalLinkIdx

                            width: linkList.width
                            height: 36
                            radius: Theme.r(9)
                            color: isSel ? Qt.alpha(Theme.primary, 0.16)
                                : modelData.linked ? Qt.alpha(modelData.color, 0.10)
                                : (lkMa.containsMouse ? Qt.alpha(Theme.fg, 0.06) : Qt.alpha(Theme.fg, 0.03))
                            border.width: modelData.linked || isSel ? Theme.bw(1) : 0
                            border.color: isSel ? Theme.accent : Qt.alpha(modelData.color, 0.45)

                            MouseArea {
                                id: lkMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    tab.focusPane = "detail"
                                    tab.goalLinkIdx = index
                                    if (!tab.selectedGoal) return
                                    if (modelData.kind === "project")
                                        Planner.toggleGoalLinkProject(tab.selectedGoal.id, modelData.id)
                                    else
                                        Planner.toggleGoalLinkHabit(tab.selectedGoal.id, modelData.id)
                                }
                            }

                            Row {
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                anchors.right: lkRight.left
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 15; height: 15; radius: Theme.r(4)
                                    color: modelData.linked ? modelData.color : "transparent"
                                    border.width: Theme.bw(1.5)
                                    border.color: modelData.linked ? modelData.color : Qt.alpha(Theme.fg, 0.3)

                                    Text {
                                        visible: modelData.linked
                                        anchors.centerIn: parent
                                        text: "󰄬"
                                        color: Theme.onAccent
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(9)
                                        font.bold: true
                                    }
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.kind === "project" ? "󰉋" : "󰄳"
                                    color: modelData.color
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, parent.width - 54)
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    text: modelData.name
                                    color: modelData.linked ? Theme.fg : Theme.fgMuted
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: modelData.linked ? Font.Medium : Font.Normal
                                }
                            }

                            Row {
                                id: lkRight
                                anchors.right: parent.right
                                anchors.rightMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: modelData.meta
                                    color: Theme.fgFaint
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(10)
                                    font.features: ({ "tnum": 1 })
                                }

                                Rectangle {
                                    width: 20; height: 20; radius: Theme.r(5)
                                    color: Qt.alpha(Theme.fg, lkJumpMa.containsMouse ? 0.16 : 0.06)
                                    Text { anchors.centerIn: parent; text: "↗"; color: Theme.fgMuted; font.pixelSize: Theme.fs(10) }
                                    MouseArea {
                                        id: lkJumpMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (modelData.kind === "project")
                                                Planner.show("projects", modelData.id)
                                            else
                                                Planner.show("habits", "")
                                            Sounds.play("page")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Goal Body — Numeric Quick Log Card
            Rectangle {
                visible: tab.isGoals && tab.selectedGoal !== null && tab.selectedGoal.kind === "numeric"
                width: parent.width
                height: numCol.implicitHeight + 22
                radius: Theme.r(12)
                color: Qt.alpha(Theme.fg, 0.035)
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder

                Column {
                    id: numCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 8

                    Text {
                        text: "QUICK LOG"
                        color: Theme.fgMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(9)
                        font.bold: true
                        font.letterSpacing: 1.2
                    }

                    Flow {
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: [-10, -5, -1, 1, 5, 10]
                            Rectangle {
                                required property int modelData
                                width: Math.max(40, qlTxt.implicitWidth + 18)
                                height: 26
                                radius: Theme.r(7)
                                color: modelData > 0
                                    ? Qt.alpha(Theme.accent, qlMa.containsMouse ? 0.28 : 0.16)
                                    : Qt.alpha(Theme.fg, qlMa.containsMouse ? 0.16 : 0.08)

                                Text {
                                    id: qlTxt; anchors.centerIn: parent
                                    text: (modelData > 0 ? "+" : "") + modelData
                                    color: modelData > 0 ? Theme.accent : Theme.fgMuted
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Medium
                                    font.features: ({ "tnum": 1 })
                                }
                                MouseArea {
                                    id: qlMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: if (tab.selectedGoal) Planner.stepGoalCurrent(tab.selectedGoal.id, modelData)
                                }
                            }
                        }
                    }
                }
            }

            // Goal Body — Countdown Details Card
            Rectangle {
                visible: tab.isGoals && tab.selectedGoal !== null && tab.selectedGoal.kind === "countdown"
                width: parent.width
                height: cdCol.implicitHeight + 22
                radius: Theme.r(12)
                color: Qt.alpha(Theme.fg, 0.035)
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder

                Column {
                    id: cdCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 11
                    spacing: 8

                    Item {
                        width: parent.width
                        height: 20

                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: tab.selectedGoal && tab.selectedGoal.yearly ? "ANNUAL COUNTDOWN" : "DATE RANGE COUNTDOWN"
                            color: Theme.fgMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(9)
                            font.bold: true
                            font.letterSpacing: 1.2
                        }

                        Rectangle {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: edCdTxt.implicitWidth + 12; height: 20; radius: Theme.r(6)
                            color: Qt.alpha(Theme.accent, edCdMa.containsMouse ? 0.25 : 0.14)
                            Text { id: edCdTxt; anchors.centerIn: parent; text: "Edit dates"; color: Theme.accent; font.pixelSize: Theme.fs(9); font.weight: Font.Medium }
                            MouseArea {
                                id: edCdMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: tab.openEditGoal()
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: {
                            const g = tab.selectedGoal
                            if (!g) return ""
                            if (g.yearly)
                                return "Repeats annually on " + (g.targetDate || "MM-DD") + ". Pin this goal to keep it on your desktop Progress Indicator."
                            return "Span: " + (g.startDate || "today") + " to " + (g.targetDate || "unset") + ". Pin this goal to show the live segmented countdown on your desktop."
                        }
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                    }
                }
            }
        }
    }
}
