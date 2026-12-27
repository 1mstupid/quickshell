pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."
import "PlannerCore.js" as Core
import "PlannerMath.js" as PMath
import "TodoMd.js" as TodoMd
import "ScheduleMd.js" as ScheduleMd
import "ProgressMath.js" as ProgressMath

// Unified productivity service backing PlannerPanel, TodoWidget, ProgressWidget,
// FocusNotch, TaskFocus, StudyWidget, and AppLauncher quick-capture.
// Persists atomically to ~/.local/state/lumin/planner.json and non-destructively
// imports existing todo.md + schedule.md on first run when planner.json is absent.
Singleton {
    id: root

    readonly property string path: Quickshell.env("HOME") + "/.local/state/lumin/planner.json"
    readonly property string legacyTodoPath: Quickshell.env("HOME") + "/.local/xdg/config/todo.md"
    readonly property string legacySchedulePath: Quickshell.env("HOME") + "/.local/xdg/config/schedule.md"
    readonly property string legacyHabitsPath: Quickshell.env("HOME") + "/.local/state/lumin/habits.json"

    property var state: Core.emptyState()
    property bool loaded: false
    property int revision: 0
    property string _rawJson: ""

    // Overlay panel coordination & deep-linking (IPC / ProgressWidget / TodoWidget / HabitsWidget / Launcher)
    property bool open: false
    property string activeTab: "today" // "today" | "schedule" | "projects" | "habits" | "inbox"
    property string projectsSubView: "projects" // "projects" | "goals"
    property string selectedProjectId: ""
    property string selectedGoalId: ""
    property string focusedTaskId: ""

    function show(tab, itemId) {
        if (FocusMode.active)
            return
        if (tab === "goals") {
            activeTab = "projects"
            projectsSubView = "goals"
            if (itemId !== undefined && itemId !== "")
                selectedGoalId = itemId
        } else if (tab && ["today", "schedule", "projects", "habits", "inbox"].includes(tab)) {
            activeTab = tab
            if (tab === "projects") {
                projectsSubView = "projects"
                if (itemId !== undefined && itemId !== "")
                    selectedProjectId = itemId
            }
        }
        focusedTaskId = ""
        open = true
    }

    function openTask(taskOrId) {
        if (FocusMode.active)
            return
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        if (!id)
            return
        focusedTaskId = id
        open = true
    }

    function closeTask() {
        focusedTaskId = ""
    }

    function taskById(id) {
        return id ? (tasks.find(t => t.id === id) ?? null) : null
    }

    function hide() {
        open = false
    }

    function toggle() {
        if (FocusMode.active) {
            open = false
            return
        }
        open = !open
    }

    // Minute clock for midnight rollover, live timeline needle, and countdown updates.
    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    readonly property string today: Qt.formatDate(clock.date, "yyyy-MM-dd")
    readonly property int nowMin: clock.date.getHours() * 60 + clock.date.getMinutes()
    readonly property int weekday: clock.date.getDay()

    // Reactive slices exposed for clean QML bindings.
    readonly property var tasks: state.tasks || []
    readonly property var projects: state.projects || []
    readonly property var activeProjects: projects.filter(p => !p.archived)
    readonly property var goals: state.goals || []
    readonly property var activeGoals: goals.filter(g => !g.archived)
    readonly property var habits: state.habits || []
    readonly property var activeHabits: habits.filter(h => !h.archived)
    readonly property var inboxTasks: tasks.filter(t => !t.done && t.due === "")
    readonly property var events: state.events || []
    readonly property var routine: state.routine || { clock: [], week: {}, subtasks: [] }
    readonly property string pinnedGoalKey: (state.ui && state.ui.pinnedGoalKey) ? state.ui.pinnedGoalKey : ""

    readonly property var upcoming: Core.upcomingTasks(tasks, today)
    readonly property var todayPlan: Core.dayPlan(state, today, false)
    readonly property var todaySlots: Core.daySlots(todayPlan, today)
    readonly property var currentBlock: Core.blockAt(todayPlan, nowMin)
    readonly property string currentBlockTitle: {
        const s = todaySlots.find(x => x.start <= nowMin && nowMin < x.end)
        return s !== undefined ? s.title : ""
    }
    readonly property var weekView: Core.weekView(state)
    readonly property var todayTimeline: Core.dayTimeline(state, today)
    readonly property var agenda: Core.buildAgenda(state, today, nowMin)
    readonly property var tracked: {
        revision
        return PMath.trackedSummary(state, today, TaskFocus.active ? Math.floor(TaskFocus.elapsedMs / 60000) : 0)
    }

    readonly property var progressCards: {
        revision
        const legacy = ProgressMath.items(Config.data.progress, clock.date)
        return PMath.buildProgressCards(state, legacy, today, clock.date.getTime())
    }

    // Undo buffer (5-second window for destructive task/project/event actions).
    property string _undoJson: ""
    property string undoTitle: ""
    readonly property bool canUndo: _undoJson !== ""

    Timer {
        id: undoTimer
        interval: 5000
        onTriggered: root.clearUndo()
    }

    function clearUndo() {
        undoTimer.stop()
        _undoJson = ""
        undoTitle = ""
    }

    function undo(): bool {
        if (_undoJson === "")
            return false
        try {
            const restored = Core.normalizeState(JSON.parse(_undoJson))
            clearUndo()
            Sounds.play("toggle")
            _commit(restored, false)
            return true
        } catch (e) {
            clearUndo()
            return false
        }
    }

    function _commit(nextState, recordUndoLabel) {
        if (recordUndoLabel) {
            _undoJson = JSON.stringify(state)
            undoTitle = recordUndoLabel
            undoTimer.restart()
        } else {
            clearUndo()
        }
        const normalized = Core.normalizeState(nextState)
        const text = JSON.stringify(normalized, null, 2) + "\n"
        _rawJson = text
        state = normalized
        revision++
        storeFile.setText(text)
    }

    function _mutate(fn, undoLabel) {
        const next = Core.deepClone(state)
        const res = fn(next)
        if (res === false)
            return null
        _commit(next, undoLabel || "")
        return res === undefined ? true : res
    }

    // ── Helpers ──────────────────────────────────────────────────────────────
    function toDate(s) { return Core.toDate(s) }
    function addDays(s, n) { return Core.addDays(s, n) }
    function fmtTime(min) { return Core.fmtTime(min) }
    function toMin(hhmm) { return Core.toMin(hhmm) }
    function parseInput(text, defaultDue) { return Core.parseTaskInput(text, projects, defaultDue, today) }
    function formatRecurrence(rule) { return Core.formatRecurrence(rule) }
    function dayTimelineFor(dateStr) { return Core.dayTimeline(state, dateStr) }
    function dayPlanFor(dateStr, includeSkipped) { return Core.dayPlan(state, dateStr, !!includeSkipped) }
    function projectById(id) { return id ? (projects.find(p => p.id === id) ?? null) : null }
    function goalById(id) { return id ? (goals.find(g => g.id === id) ?? null) : null }
    function habitById(id) { return id ? (habits.find(h => h.id === id) ?? null) : null }
    function habitDoneOn(habit, dateStr) { return PMath.habitDoneOn(habit, dateStr) }
    function habitStatsOf(habit) { return habit ? PMath.habitStats(habit, today) : null }
    function goalStatsOf(goal) { return goal ? PMath.goalStats(state, goal, today, Date.now()) : null }
    function projectStatsOf(project) { return project ? PMath.projectStats(state, project, Date.now()) : null }
    function projectDeltaOf(project) {
        if (!project) return null
        const st = PMath.projectStats(state, project, Date.now())
        return PMath.periodDelta(state, project, st, Date.now())
    }
    function projectForecastOf(project) {
        if (!project) return ""
        const now = Date.now()
        const st = PMath.projectStats(state, project, now)
        const d = PMath.periodDelta(state, project, st, now)
        return PMath.forecastSubtitle(state, project, st, d, now)
    }
    function subtasksFor(title, wd) {
        return Core.subtasksFor(state, title, wd !== undefined ? wd : weekday)
    }
    function minutesFor(title) {
        const s = todaySlots.find(x => x.title === title)
        return s !== undefined ? s.minutes : 0
    }
    function findTask(due, title, id) {
        if (id) {
            const byId = tasks.find(t => t.id === id)
            if (byId) return byId
        }
        return tasks.find(t => t.due === due && t.title === title && !t.done)
            ?? tasks.find(t => t.due === due && t.title === title) ?? null
    }

    // ── Task Mutations ───────────────────────────────────────────────────────
    function addTaskFromText(text, defaultDue, extra) {
        const parsed = Core.parseTaskInput(text, projects, defaultDue !== undefined ? defaultDue : today, today)
        if (!parsed.title)
            return null
        let createdId = ""
        _mutate(next => {
            const task = Core.normalizeTask({
                id: Core.uid("tsk"),
                title: parsed.title,
                notes: extra && extra.notes ? extra.notes : "",
                done: false,
                completedAt: 0,
                createdAt: Date.now(),
                due: parsed.due,
                time: parsed.time,
                endTime: parsed.endTime,
                priority: parsed.priority,
                estimate: parsed.estimate,
                spent: 0,
                projectId: parsed.projectId || (extra && extra.projectId ? extra.projectId : ""),
                milestoneId: extra && extra.milestoneId ? extra.milestoneId : "",
                tags: parsed.tags,
                recurrence: parsed.recurrence,
                routineKey: "",
                subtasks: []
            })
            createdId = task.id
            next.tasks.push(task)
        })
        return tasks.find(t => t.id === createdId) ?? null
    }

    function updateTask(taskId, patch) {
        if (!taskId || !patch)
            return false
        return !!_mutate(next => {
            const idx = next.tasks.findIndex(t => t.id === taskId)
            if (idx < 0) return false
            next.tasks[idx] = Core.normalizeTask(Object.assign({}, next.tasks[idx], patch))
        })
    }

    function updateTaskFromText(taskId, rawText) {
        const existing = tasks.find(t => t.id === taskId)
        if (!existing)
            return false
        const parsed = Core.parseTaskInput(rawText, projects, existing.due, today)
        if (!parsed.title)
            return false
        return updateTask(taskId, {
            title: parsed.title,
            due: parsed.due,
            time: parsed.time || existing.time,
            endTime: parsed.endTime || (parsed.time ? "" : existing.endTime),
            priority: parsed.priority || existing.priority,
            estimate: parsed.estimate || existing.estimate,
            projectId: parsed.projectId || existing.projectId,
            tags: parsed.tags.length > 0 ? parsed.tags : existing.tags,
            recurrence: parsed.recurrence !== null ? parsed.recurrence : existing.recurrence
        })
    }

    function toggleTask(taskOrId) {
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        if (!id)
            return false
        let nowDone = false
        const ok = !!_mutate(next => {
            const idx = next.tasks.findIndex(t => t.id === id)
            if (idx < 0) return false
            const t = next.tasks[idx]
            t.done = !t.done
            nowDone = t.done
            const now = Date.now()
            t.completedAt = t.done ? now : 0
            t.progress = t.done ? 100 : (t.progress >= 100 ? 0 : t.progress)
            Core.appendHistory(next, {
                date: today,
                kind: "task_done",
                projectId: t.projectId,
                taskId: t.id,
                delta: t.done ? 1 : -1
            }, now)
            // Auto-spawn the next occurrence when ticking a recurring task done.
            if (t.done && t.recurrence) {
                const spawned = Core.spawnRecurringTask(t, today)
                if (spawned) {
                    const dup = next.tasks.some(x => !x.done && x.title === spawned.title && x.due === spawned.due)
                    if (!dup)
                        next.tasks.push(spawned)
                }
            }
        })
        if (ok)
            Sounds.play(nowDone ? "done" : "toggle")
        return ok
    }

    function removeTask(taskOrId) {
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        const target = tasks.find(t => t.id === id)
        if (!target)
            return false
        const ok = !!_mutate(next => {
            const idx = next.tasks.findIndex(t => t.id === id)
            if (idx < 0) return false
            next.tasks.splice(idx, 1)
        }, target.title)
        if (ok)
            Sounds.play("slide")
        return ok
    }

    function setTaskProgress(taskOrId, pct) {
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        if (!id)
            return false
        const clamped = Math.max(0, Math.min(100, Math.round(Number(pct) || 0)))
        let finishedNow = false
        const ok = !!_mutate(next => {
            const idx = next.tasks.findIndex(t => t.id === id)
            if (idx < 0) return false
            const t = next.tasks[idx]
            const wasDone = t.done
            const now = Date.now()
            t.progress = clamped
            if (clamped >= 100 && !wasDone) {
                t.done = true
                t.completedAt = now
                finishedNow = true
                Core.appendHistory(next, {
                    date: today,
                    kind: "task_done",
                    projectId: t.projectId,
                    taskId: t.id,
                    delta: 1
                }, now)
                if (t.recurrence) {
                    const spawned = Core.spawnRecurringTask(t, today)
                    if (spawned) {
                        const dup = next.tasks.some(x => !x.done && x.title === spawned.title && x.due === spawned.due)
                        if (!dup) next.tasks.push(spawned)
                    }
                }
            } else if (clamped < 100 && wasDone) {
                t.done = false
                t.completedAt = 0
                Core.appendHistory(next, {
                    date: today,
                    kind: "task_done",
                    projectId: t.projectId,
                    taskId: t.id,
                    delta: -1
                }, now)
            }
        })
        if (ok)
            Sounds.play(finishedNow ? "done" : "toggle")
        return ok
    }

    function logTaskMinutes(taskOrId, deltaMin) {
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        const delta = Math.round(Number(deltaMin) || 0)
        if (!id || delta === 0)
            return false
        const ok = !!_mutate(next => {
            const idx = next.tasks.findIndex(t => t.id === id)
            if (idx < 0) return false
            const t = next.tasks[idx]
            const prev = t.spent || 0
            const nextSpent = Math.max(0, prev + delta)
            const diff = nextSpent - prev
            if (diff === 0) return false
            t.spent = nextSpent
            Core.appendHistory(next, {
                date: today,
                kind: "focus_min",
                projectId: t.projectId,
                taskId: t.id,
                delta: diff
            })
        })
        if (ok) Sounds.play(delta > 0 ? "done" : "toggle")
        return ok
    }

    function rescheduleTask(taskId, nextDue) {
        const ok = updateTask(taskId, { due: nextDue })
        if (ok) Sounds.play("slide")
        return ok
    }

    function timeBlockTask(taskId, dateStr, startMin, endMin) {
        const startStr = startMin >= 0 ? Core.fmtTime(startMin) : ""
        const endStr = endMin > startMin ? Core.fmtTime(endMin) : ""
        const patch = { time: startStr, endTime: endStr }
        if (dateStr !== undefined)
            patch.due = dateStr
        if (endMin > startMin)
            patch.estimate = endMin - startMin
        const ok = updateTask(taskId, patch)
        if (ok) Sounds.play("slide")
        return ok
    }

    function materializeSlot(row, done, templateSubtasks) {
        if (!row)
            return null
        const due = row.due || today
        const existing = findTask(due, row.title)
        if (existing) {
            if (done && !existing.done)
                toggleTask(existing.id)
            return findTask(due, row.title, existing.id)
        }
        let createdId = ""
        const now = Date.now()
        _mutate(next => {
            const subs = Array.isArray(templateSubtasks)
                ? templateSubtasks.map((s, si) => Core.makeSubtask(s, !!done, si))
                : []
            const t = Core.normalizeTask({
                id: Core.uid("tsk"),
                title: row.title,
                notes: "",
                done: !!done,
                completedAt: done ? now : 0,
                createdAt: now,
                due: due,
                time: row.time || "",
                endTime: row.endTime || (row.end > 0 ? Core.fmtTime(row.end) : ""),
                priority: 0,
                estimate: row.end > row.start && row.start >= 0 ? (row.end - row.start) : 0,
                spent: 0,
                projectId: "",
                milestoneId: "",
                tags: [],
                recurrence: null,
                routineKey: row.routineKey || "",
                subtasks: subs
            })
            createdId = t.id
            next.tasks.push(t)
            if (done) {
                Core.appendHistory(next, {
                    date: today,
                    kind: "task_done",
                    projectId: "",
                    taskId: t.id,
                    delta: 1
                }, now)
            }
        })
        return findTask(due, row.title, createdId)
    }

    function addSpent(taskOrId, minutes, finish) {
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        if (!id)
            return false
        return !!_mutate(next => {
            const idx = next.tasks.findIndex(t => t.id === id)
            if (idx < 0) return false
            const t = next.tasks[idx]
            const now = Date.now()
            if (minutes > 0) {
                t.spent = (t.spent || 0) + minutes
                Core.appendHistory(next, {
                    date: today,
                    kind: "focus_min",
                    projectId: t.projectId,
                    taskId: t.id,
                    delta: minutes
                }, now)
            }
            if (finish && !t.done) {
                t.done = true
                t.progress = 100
                t.completedAt = now
                Core.appendHistory(next, {
                    date: today,
                    kind: "task_done",
                    projectId: t.projectId,
                    taskId: t.id,
                    delta: 1
                }, now)
                if (t.recurrence) {
                    const spawned = Core.spawnRecurringTask(t, today)
                    if (spawned)
                        next.tasks.push(spawned)
                }
            }
        })
    }

    // ── Subtask Mutations ────────────────────────────────────────────────────
    function _findTaskForSub(next, subOrId, taskIdHint) {
        const sid = typeof subOrId === "string" ? subOrId : (subOrId ? subOrId.id : "")
        if (taskIdHint) {
            const t = next.tasks.find(x => x.id === taskIdHint)
            if (t) return { task: t, subIdx: t.subtasks.findIndex(s => s.id === sid) }
        }
        for (const t of next.tasks) {
            const si = t.subtasks.findIndex(s => s.id === sid)
            if (si >= 0) return { task: t, subIdx: si }
        }
        return { task: null, subIdx: -1 }
    }

    function addSubtask(taskOrId, text) {
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        const clean = String(text || "").trim()
        if (!id || clean === "")
            return false
        return !!_mutate(next => {
            const t = next.tasks.find(x => x.id === id)
            if (!t) return false
            t.subtasks.push(Core.makeSubtask(clean, false, t.subtasks.length))
            Core.finalizeTask(t)
        })
    }

    function toggleSubtask(subOrId, taskIdHint) {
        let nowDone = false
        const ok = !!_mutate(next => {
            const hit = _findTaskForSub(next, subOrId, taskIdHint)
            if (!hit.task || hit.subIdx < 0) return false
            const s = hit.task.subtasks[hit.subIdx]
            s.done = !s.done
            nowDone = s.done
            if (s.countTotal > 0)
                s.countDone = s.done ? s.countTotal : 0
            Core.finalizeTask(hit.task)
        })
        if (ok) Sounds.play(nowDone ? "done" : "toggle")
        return ok
    }

    function stepSubtask(subOrId, delta, taskIdHint) {
        let finished = false
        const ok = !!_mutate(next => {
            const hit = _findTaskForSub(next, subOrId, taskIdHint)
            if (!hit.task || hit.subIdx < 0) return false
            const s = hit.task.subtasks[hit.subIdx]
            if (s.countTotal <= 0) return false
            const nextCount = Math.max(0, Math.min(s.countTotal, s.countDone + delta))
            if (nextCount === s.countDone) return false
            s.countDone = nextCount
            finished = !s.done && nextCount >= s.countTotal
            s.done = nextCount >= s.countTotal
            Core.finalizeTask(hit.task)
        })
        if (ok) Sounds.play(finished ? "done" : "toggle")
        return ok
    }

    function moveSubtask(taskOrId, index, delta) {
        const id = typeof taskOrId === "string" ? taskOrId : (taskOrId ? taskOrId.id : "")
        const ok = !!_mutate(next => {
            const t = next.tasks.find(x => x.id === id)
            if (!t) return false
            const to = index + delta
            if (index < 0 || index >= t.subtasks.length || to < 0 || to >= t.subtasks.length)
                return false
            const tmp = t.subtasks[index]
            t.subtasks[index] = t.subtasks[to]
            t.subtasks[to] = tmp
            Core.finalizeTask(t)
        })
        if (ok) Sounds.play("slide")
        return ok
    }

    function updateSubtask(subOrId, newTitle, taskIdHint) {
        const clean = String(newTitle || "").trim()
        if (!clean)
            return false
        const ok = !!_mutate(next => {
            const hit = _findTaskForSub(next, subOrId, taskIdHint)
            if (!hit.task || hit.subIdx < 0) return false
            const prev = hit.task.subtasks[hit.subIdx]
            const rebuilt = Core.makeSubtask(clean, prev.done, prev.order, prev.id)
            if (prev.countTotal > 0 && rebuilt.countTotal === prev.countTotal && !prev.done && rebuilt.countDone === 0)
                rebuilt.countDone = Math.min(prev.countDone, rebuilt.countTotal)
            hit.task.subtasks[hit.subIdx] = rebuilt
            Core.finalizeTask(hit.task)
        })
        if (ok) Sounds.play("toggle")
        return ok
    }

    function removeSubtask(subOrId, taskIdHint) {
        const curHit = _findTaskForSub(state, subOrId, taskIdHint)
        if (!curHit.task || curHit.subIdx < 0)
            return false
        const target = curHit.task.subtasks[curHit.subIdx]
        const label = target ? (target.displayTitle || target.title || "Subtask") : "Subtask"
        const ok = !!_mutate(next => {
            const hit = _findTaskForSub(next, subOrId, taskIdHint)
            if (!hit.task || hit.subIdx < 0) return false
            hit.task.subtasks.splice(hit.subIdx, 1)
            Core.finalizeTask(hit.task)
        }, label)
        if (ok) Sounds.play("slide")
        return ok
    }

    // ── Project & Milestone Mutations ────────────────────────────────────────
    function addProject(name, opts) {
        const clean = String(name || "").trim()
        if (!clean)
            return null
        let createdId = ""
        _mutate(next => {
            const idx = next.projects.length
            const p = Core.normalizeProject(Object.assign({
                id: Core.uid("prj"),
                name: clean,
                color: Core.PROJECT_COLORS[idx % Core.PROJECT_COLORS.length],
                notes: "",
                targetDate: "",
                createdAt: Date.now(),
                archived: false,
                mode: "tasks",
                metricUnit: "",
                metricCurrent: 0,
                metricTarget: 0,
                milestones: []
            }, opts || {}), idx)
            createdId = p.id
            next.projects.push(p)
        })
        Sounds.play("done")
        return projects.find(p => p.id === createdId) ?? null
    }

    function updateProject(projectId, patch) {
        if (!projectId || !patch)
            return false
        return !!_mutate(next => {
            const idx = next.projects.findIndex(p => p.id === projectId)
            if (idx < 0) return false
            next.projects[idx] = Core.normalizeProject(Object.assign({}, next.projects[idx], patch), idx)
        })
    }

    function stepProjectMetric(projectId, delta) {
        if (!projectId || !delta)
            return false
        const ok = !!_mutate(next => {
            const p = next.projects.find(x => x.id === projectId)
            if (!p) return false
            const prev = Number(p.metricCurrent) || 0
            const nextVal = Math.max(0, Math.round((prev + delta) * 10) / 10)
            const diff = Math.round((nextVal - prev) * 10) / 10
            if (diff === 0) return false
            p.metricCurrent = nextVal
            Core.appendHistory(next, {
                date: today,
                kind: "metric",
                projectId: p.id,
                taskId: "",
                delta: diff
            })
        })
        if (ok) Sounds.play(delta > 0 ? "done" : "toggle")
        return ok
    }

    function archiveProject(projectId, archived) {
        return updateProject(projectId, { archived: !!archived })
    }

    function deleteProject(projectId) {
        const target = projectById(projectId)
        if (!target)
            return false
        const ok = !!_mutate(next => {
            const idx = next.projects.findIndex(p => p.id === projectId)
            if (idx < 0) return false
            next.projects.splice(idx, 1)
            for (const t of next.tasks) {
                if (t.projectId === projectId) {
                    t.projectId = ""
                    t.milestoneId = ""
                }
            }
            if (next.ui && next.ui.pinnedGoalKey === "project:" + projectId)
                next.ui.pinnedGoalKey = ""
        }, target.name)
        if (ok) Sounds.play("slide")
        return ok
    }

    function addMilestone(projectId, title) {
        const clean = String(title || "").trim()
        if (!projectId || !clean)
            return false
        const ok = !!_mutate(next => {
            const p = next.projects.find(x => x.id === projectId)
            if (!p) return false
            p.milestones.push({ id: Core.uid("ms"), title: clean, order: p.milestones.length })
        })
        if (ok) Sounds.play("toggle")
        return ok
    }

    function removeMilestone(projectId, milestoneId) {
        const prj = projectById(projectId)
        const target = prj && Array.isArray(prj.milestones)
            ? prj.milestones.find(m => m.id === milestoneId)
            : null
        if (!target)
            return false
        const ok = !!_mutate(next => {
            const p = next.projects.find(x => x.id === projectId)
            if (!p) return false
            const idx = p.milestones.findIndex(m => m.id === milestoneId)
            if (idx < 0) return false
            p.milestones.splice(idx, 1)
            for (const t of next.tasks)
                if (t.milestoneId === milestoneId) t.milestoneId = ""
        }, target.title || "Milestone")
        if (ok) Sounds.play("slide")
        return ok
    }

    // ── Habit Mutations ──────────────────────────────────────────────────────
    function addHabit(name, opts) {
        const clean = String(name || "").trim()
        if (!clean)
            return null
        let createdId = ""
        _mutate(next => {
            const idx = next.habits.length
            const h = Core.normalizeHabit(Object.assign({
                id: Core.uid("hab"),
                name: clean,
                color: Core.PROJECT_COLORS[idx % Core.PROJECT_COLORS.length],
                targetPerWeek: 7,
                createdAt: Date.now(),
                archived: false,
                dates: []
            }, opts || {}), idx)
            createdId = h.id
            next.habits.push(h)
        })
        Sounds.play("done")
        return habits.find(h => h.id === createdId) ?? null
    }

    function updateHabit(habitId, patch) {
        if (!habitId || !patch)
            return false
        return !!_mutate(next => {
            const idx = next.habits.findIndex(h => h.id === habitId)
            if (idx < 0) return false
            next.habits[idx] = Core.normalizeHabit(Object.assign({}, next.habits[idx], patch), idx)
        })
    }

    function toggleHabit(habitOrId, dateStr) {
        const id = typeof habitOrId === "string" ? habitOrId : (habitOrId ? habitOrId.id : "")
        const targetDate = Core.isDateStr(dateStr) ? dateStr : today
        if (!id)
            return false
        let nowDone = false
        const ok = !!_mutate(next => {
            const h = next.habits.find(x => x.id === id)
            if (!h) return false
            const pos = h.dates.indexOf(targetDate)
            if (pos >= 0) {
                h.dates.splice(pos, 1)
                nowDone = false
            } else {
                h.dates.push(targetDate)
                h.dates.sort()
                nowDone = true
            }
            Core.appendHistory(next, {
                date: targetDate,
                kind: "habit_done",
                projectId: "",
                taskId: h.id,
                delta: nowDone ? 1 : -1
            })
        })
        if (ok) Sounds.play(nowDone ? "done" : "toggle")
        return ok
    }

    function archiveHabit(habitId, archived) {
        return updateHabit(habitId, { archived: !!archived })
    }

    function deleteHabit(habitId) {
        const target = habitById(habitId)
        if (!target)
            return false
        const ok = !!_mutate(next => {
            const idx = next.habits.findIndex(h => h.id === habitId)
            if (idx < 0) return false
            next.habits.splice(idx, 1)
            for (const g of next.goals)
                g.habitIds = (g.habitIds || []).filter(x => x !== habitId)
        }, target.name)
        if (ok) Sounds.play("slide")
        return ok
    }

    // ── Goal Mutations (numeric targets, countdowns, linked goals) ───────────
    function addGoal(name, opts) {
        const clean = String(name || "").trim()
        if (!clean)
            return null
        let createdId = ""
        _mutate(next => {
            const idx = next.goals.length
            const g = Core.normalizeGoal(Object.assign({
                id: Core.uid("gol"),
                name: clean,
                color: Core.PROJECT_COLORS[idx % Core.PROJECT_COLORS.length],
                notes: "",
                kind: "numeric",
                current: 0,
                target: 0,
                unit: "",
                startDate: today,
                targetDate: "",
                yearly: false,
                projectIds: [],
                habitIds: [],
                createdAt: Date.now(),
                archived: false
            }, opts || {}), idx)
            createdId = g.id
            next.goals.push(g)
        })
        Sounds.play("done")
        return goals.find(g => g.id === createdId) ?? null
    }

    function updateGoal(goalId, patch) {
        if (!goalId || !patch)
            return false
        return !!_mutate(next => {
            const idx = next.goals.findIndex(g => g.id === goalId)
            if (idx < 0) return false
            next.goals[idx] = Core.normalizeGoal(Object.assign({}, next.goals[idx], patch), idx)
        })
    }

    function stepGoalCurrent(goalId, delta) {
        if (!goalId || !delta)
            return false
        const ok = !!_mutate(next => {
            const g = next.goals.find(x => x.id === goalId)
            if (!g) return false
            const prev = Number(g.current) || 0
            const nextVal = Math.max(0, Math.round((prev + delta) * 10) / 10)
            const diff = Math.round((nextVal - prev) * 10) / 10
            if (diff === 0) return false
            g.current = nextVal
            Core.appendHistory(next, {
                date: today,
                kind: "goal_metric",
                projectId: "",
                taskId: g.id,
                delta: diff
            })
        })
        if (ok) Sounds.play(delta > 0 ? "done" : "toggle")
        return ok
    }

    function toggleGoalLinkProject(goalId, projectId) {
        if (!goalId || !projectId)
            return false
        const ok = !!_mutate(next => {
            const g = next.goals.find(x => x.id === goalId)
            if (!g) return false
            const pos = g.projectIds.indexOf(projectId)
            if (pos >= 0) g.projectIds.splice(pos, 1)
            else g.projectIds.push(projectId)
        })
        if (ok) Sounds.play("toggle")
        return ok
    }

    function toggleGoalLinkHabit(goalId, habitId) {
        if (!goalId || !habitId)
            return false
        const ok = !!_mutate(next => {
            const g = next.goals.find(x => x.id === goalId)
            if (!g) return false
            const pos = g.habitIds.indexOf(habitId)
            if (pos >= 0) g.habitIds.splice(pos, 1)
            else g.habitIds.push(habitId)
        })
        if (ok) Sounds.play("toggle")
        return ok
    }

    function archiveGoal(goalId, archived) {
        return updateGoal(goalId, { archived: !!archived })
    }

    function deleteGoal(goalId) {
        const target = goalById(goalId)
        if (!target)
            return false
        const ok = !!_mutate(next => {
            const idx = next.goals.findIndex(g => g.id === goalId)
            if (idx < 0) return false
            next.goals.splice(idx, 1)
            if (next.ui && next.ui.pinnedGoalKey === "goal:" + goalId)
                next.ui.pinnedGoalKey = ""
        }, target.name)
        if (ok) Sounds.play("slide")
        return ok
    }

    // ── Schedule, Event & Routine Blueprint Mutations ────────────────────────
    function addEvent(title, dateStr, startMin, endMin, kind, notes) {
        const clean = String(title || "").trim()
        if (!clean || !Core.isDateStr(dateStr) || startMin < 0)
            return false
        const ok = !!_mutate(next => {
            next.events.push({
                id: Core.uid("evt"),
                title: clean,
                date: dateStr,
                start: startMin,
                end: endMin > startMin ? endMin : startMin + 60,
                kind: kind || "Event",
                notes: notes || "",
                color: ""
            })
        })
        if (ok) Sounds.play("done")
        return ok
    }

    function removeEvent(eventId) {
        const target = events.find(e => e.id === eventId)
        if (!target)
            return false
        const ok = !!_mutate(next => {
            const idx = next.events.findIndex(e => e.id === eventId)
            if (idx < 0) return false
            next.events.splice(idx, 1)
        }, target.title)
        if (ok) Sounds.play("slide")
        return ok
    }

    function setRoutineOverride(dateStr, blockKey, patch) {
        if (!Core.isDateStr(dateStr) || !blockKey)
            return false
        const ok = !!_mutate(next => {
            if (!next.overrides[dateStr])
                next.overrides[dateStr] = {}
            const cur = next.overrides[dateStr][blockKey] || {}
            next.overrides[dateStr][blockKey] = Object.assign({}, cur, patch)
        })
        if (ok) Sounds.play("slide")
        return ok
    }

    function clearRoutineOverride(dateStr, blockKey) {
        return !!_mutate(next => {
            if (next.overrides[dateStr]) {
                delete next.overrides[dateStr][blockKey]
                if (Object.keys(next.overrides[dateStr]).length === 0)
                    delete next.overrides[dateStr]
            }
        })
    }

    function addRoutineClockBlock(name, startMin, endMin, kind, plan) {
        const clean = String(name || "").trim()
        if (!clean || startMin < 0)
            return false
        const ok = !!_mutate(next => {
            next.routine.clock.push({
                id: Core.uid("clk"),
                start: startMin,
                end: endMin !== null && endMin > startMin ? endMin : null,
                name: clean,
                kind: kind || "",
                plan: !!plan
            })
            next.routine.clock.sort((a, b) => a.start - b.start)
        })
        if (ok) Sounds.play("done")
        return ok
    }

    function updateRoutineClockBlock(clockId, patch) {
        const ok = !!_mutate(next => {
            const idx = next.routine.clock.findIndex(c => c.id === clockId)
            if (idx < 0) return false
            const prevKey = next.routine.clock[idx].name.toLowerCase()
            next.routine.clock[idx] = Object.assign({}, next.routine.clock[idx], patch)
            const newKey = next.routine.clock[idx].name.toLowerCase()
            if (newKey !== prevKey) {
                for (const d in next.routine.week) {
                    if (Object.prototype.hasOwnProperty.call(next.routine.week[d], prevKey)) {
                        next.routine.week[d][newKey] = next.routine.week[d][prevKey]
                        delete next.routine.week[d][prevKey]
                    }
                }
            }
            next.routine.clock.sort((a, b) => a.start - b.start)
        })
        if (ok) Sounds.play("toggle")
        return ok
    }

    function removeRoutineClockBlock(clockId) {
        const clkList = (routine && Array.isArray(routine.clock)) ? routine.clock : []
        const target = clkList.find(c => c.id === clockId)
        if (!target)
            return false
        const ok = !!_mutate(next => {
            const idx = next.routine.clock.findIndex(c => c.id === clockId)
            if (idx < 0) return false
            const key = next.routine.clock[idx].name.toLowerCase()
            next.routine.clock.splice(idx, 1)
            for (const d in next.routine.week)
                delete next.routine.week[d][key]
        }, target.name || "Block")
        if (ok) Sounds.play("slide")
        return ok
    }

    function setRoutineWeekCell(dayNum, blockKey, subject) {
        const dk = String(dayNum)
        const bk = String(blockKey || "").toLowerCase()
        if (!bk)
            return false
        const ok = !!_mutate(next => {
            if (!next.routine.week[dk])
                next.routine.week[dk] = {}
            next.routine.week[dk][bk] = String(subject || "").trim()
        })
        if (ok) Sounds.play("toggle")
        return ok
    }

    function saveRoutineSubtasks(title, items) {
        const key = String(title || "").trim().toLowerCase()
        if (!key)
            return false
        const cleanItems = (items || []).map(s => String(s).trim()).filter(Boolean)
        return !!_mutate(next => {
            const idx = next.routine.subtasks.findIndex(x => x.titleKey === key && !x.days)
            if (cleanItems.length === 0) {
                if (idx >= 0) next.routine.subtasks.splice(idx, 1)
                return
            }
            if (idx >= 0)
                next.routine.subtasks[idx].items = cleanItems
            else
                next.routine.subtasks.push({ id: Core.uid("rtpl"), titleKey: key, days: null, items: cleanItems })
        })
    }

    // Materialize the currently active routine block once it starts (same behavior as legacy Schedule).
    function writeStartedRoutine() {
        if (!loaded)
            return
        const s = todaySlots.find(x => x.start <= nowMin && nowMin < x.end)
        if (!s)
            return
        const exists = tasks.some(t => t.due === today && (t.routineKey === s.routineKey || t.title === s.title))
        if (exists)
            return
        materializeSlot({ due: today, title: s.title, time: s.time, endTime: s.endTime, start: s.start, end: s.end, routineKey: s.routineKey },
                        false, subtasksFor(s.title, weekday))
    }

    onCurrentBlockTitleChanged: writeStartedRoutine()
    onLoadedChanged: if (loaded) writeStartedRoutine()

    // ── Progress Widget Goal Pinning ─────────────────────────────────────────
    function pinGoal(goalKey) {
        const key = String(goalKey || "")
        if (key === pinnedGoalKey)
            return
        _mutate(next => {
            next.ui.pinnedGoalKey = key
        })
    }

    // ── Atomic Batch Apply & Snapshot Restore (used by Luma assistant) ───────
    function applyBatch(payload) {
        if (!payload || typeof payload !== "object")
            return { ok: false }
        const prevJson = JSON.stringify(state)
        let outcome = null
        _mutate(next => {
            outcome = Core.applyBatchToState(next, payload, today)
            if (!outcome || !outcome.ok)
                return false
        })
        if (!outcome || !outcome.ok)
            return { ok: false }
        return Object.assign({ prevJson: prevJson }, outcome)
    }

    function restoreSnapshot(jsonStr) {
        if (typeof jsonStr !== "string" || jsonStr.trim() === "")
            return false
        try {
            const restored = Core.normalizeState(JSON.parse(jsonStr))
            _commit(restored, false)
            return true
        } catch (e) {
            return false
        }
    }

    // ── Persistence & Non-Destructive One-Time Legacy Migration ──────────────
    property bool _migrating: false
    property bool _todoReadDone: false
    property bool _schedReadDone: false
    property bool _habitsReadDone: false
    property string _legacyTodoText: ""
    property string _legacySchedText: ""
    property string _legacyHabitsText: ""

    function _maybeImportHabitsIntoLoadedState() {
        if (!loaded || !_habitsReadDone)
            return
        if (state.ui && state.ui.habitsMigrated)
            return
        const imported = Core.importLegacyHabits(_legacyHabitsText)
        _mutate(next => {
            if (next.habits.length === 0 && imported.length > 0)
                next.habits = imported
            next.ui.habitsMigrated = true
        })
    }

    function _finishMigrationIfReady() {
        if (!_migrating || !_todoReadDone || !_schedReadDone || !_habitsReadDone)
            return
        _migrating = false
        const parsedTodo = _legacyTodoText !== "" ? TodoMd.parse(_legacyTodoText) : []
        const schedSrc = _legacySchedText !== "" ? _legacySchedText : ScheduleMd.defaultText()
        const parsedSched = ScheduleMd.parse(schedSrc)
        const migrated = Core.migrateLegacy(parsedTodo, parsedSched, today)
        migrated.habits = Core.importLegacyHabits(_legacyHabitsText)
        migrated.ui.habitsMigrated = true
        loaded = true
        _commit(migrated, false)
    }

    FileView {
        id: legacyHabitsFile
        path: root.legacyHabitsPath
        onLoaded: {
            root._legacyHabitsText = text()
            root._habitsReadDone = true
            root._finishMigrationIfReady()
            root._maybeImportHabitsIntoLoadedState()
        }
        onLoadFailed: {
            root._legacyHabitsText = ""
            root._habitsReadDone = true
            root._finishMigrationIfReady()
            root._maybeImportHabitsIntoLoadedState()
        }
    }

    FileView {
        id: legacyTodoFile
        path: root.legacyTodoPath
        onLoaded: {
            root._legacyTodoText = text()
            root._todoReadDone = true
            root._finishMigrationIfReady()
        }
        onLoadFailed: {
            root._legacyTodoText = ""
            root._todoReadDone = true
            root._finishMigrationIfReady()
        }
    }

    FileView {
        id: legacyScheduleFile
        path: root.legacySchedulePath
        onLoaded: {
            root._legacySchedText = text()
            root._schedReadDone = true
            root._finishMigrationIfReady()
        }
        onLoadFailed: {
            root._legacySchedText = ""
            root._schedReadDone = true
            root._finishMigrationIfReady()
        }
    }

    FileView {
        id: storeFile
        path: root.path
        atomicWrites: true
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const incoming = text()
            if (root.loaded && incoming === root._rawJson)
                return
            try {
                const parsed = JSON.parse(incoming)
                root._rawJson = incoming
                root.state = Core.normalizeState(parsed)
                root.loaded = true
                root.revision++
                root._maybeImportHabitsIntoLoadedState()
            } catch (e) {
                root.loaded = true
            }
        }
        onLoadFailed: {
            // planner.json does not exist yet: perform one-time non-destructive migration.
            root._migrating = true
            root._finishMigrationIfReady()
        }
    }

    // qs ipc call planner toggle | openTab <tab> | openProject <id> | openTask <id> | quickAdd <text>
    IpcHandler {
        target: "planner"
        function toggle(): void { root.toggle() }
        function openTab(tab: string): void { root.show(tab, "") }
        function openProject(id: string): void { root.show("projects", id) }
        function openTask(id: string): void { root.openTask(id) }
        function quickAdd(text: string): void {
            const added = root.addTaskFromText(text, root.today)
            if (added) {
                Sounds.play("done")
                PillState.flash("Added: " + added.title)
            }
        }
    }
}
