.pragma library

// Pure JS core for the unified Lumin Planner (Tasks, Projects, Milestones,
// Weekly Routine Blueprint, Dated Events, Per-Day Overrides & Progress History).
// Zero QML imports so it can be unit-tested directly with plain Node.js.

const PROJECT_COLORS = [
    "#58a6ff", "#a371f7", "#3fb950", "#f0883e",
    "#f778ba", "#39c5cf", "#d29922", "#f85149"
]

const DAY_KEYS = {
    dom: 0, sun: 0, seg: 1, mon: 1, ter: 2, tue: 2, qua: 3, wed: 3,
    qui: 4, thu: 4, sex: 5, fri: 5, sab: 6, sat: 6
}

const DAY_LABELS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

const setsRe = /(?:^|\s)(\d{1,2})\s*[x×]\s*(\d{1,3})(?=\s|$|[.,;:])/i
const setsProgressRe = /\s+\((\d{1,3})\/(\d{1,3})\)$/
const trailingRatioRe = /\s+(\d{1,3})\/(\d{1,3})$/

let _seq = 1
function uid(prefix) {
    _seq = (_seq + 1) % 100000
    return (prefix || "id") + "_" + Date.now().toString(36) + "_" + _seq.toString(36)
}

function deepClone(obj) {
    return JSON.parse(JSON.stringify(obj))
}

function pad2(n) {
    return (n < 10 ? "0" : "") + n
}

function fmtDate(d) {
    return d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate())
}

function toDate(s) {
    if (!s || typeof s !== "string")
        return new Date()
    const p = s.split("-").map(Number)
    if (p.length !== 3 || isNaN(p[0]) || isNaN(p[1]) || isNaN(p[2]))
        return new Date()
    return new Date(p[0], p[1] - 1, p[2])
}

function isDateStr(s) {
    return typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s)
}

function addDays(s, n) {
    const d = toDate(s)
    d.setDate(d.getDate() + n)
    return fmtDate(d)
}

function weekdayOf(s) {
    return toDate(s).getDay()
}

function dayIndex(name) {
    if (!name || typeof name !== "string")
        return -1
    const k = name.trim().toLowerCase().replace(/[áàâã]/g, "a").slice(0, 3)
    return Object.prototype.hasOwnProperty.call(DAY_KEYS, k) ? DAY_KEYS[k] : -1
}

function toMin(hhmm) {
    if (!hhmm || typeof hhmm !== "string")
        return -1
    const m = /^(\d{1,2}):([0-5]\d)$/.exec(hhmm.trim())
    if (!m)
        return -1
    const h = parseInt(m[1], 10)
    if (h > 23)
        return -1
    return h * 60 + parseInt(m[2], 10)
}

function fmtTime(min) {
    if (typeof min !== "number" || !isFinite(min) || min < 0)
        return ""
    const clamped = Math.max(0, Math.min(23 * 60 + 59, Math.round(min)))
    return pad2(Math.floor(clamped / 60)) + ":" + pad2(clamped % 60)
}

function parseDuration(str) {
    if (!str || typeof str !== "string")
        return 0
    const m = /^(?:(\d+)h)?(?:(\d+)m)?$/i.exec(str.trim())
    if (!m || (m[1] === undefined && m[2] === undefined))
        return 0
    return (parseInt(m[1], 10) || 0) * 60 + (parseInt(m[2], 10) || 0)
}

// Parses optional sets×reps (`4x8`, `4x8 (2/4)`) or trailing ratio (`0/15`) on a subtask title.
function parseSubMeta(title, done) {
    const rawTitle = String(title || "").trim()
    let base = rawTitle
    let explicitDone = -1
    const pm = base.match(setsProgressRe)
    if (pm) {
        const d = parseInt(pm[1], 10)
        const tot = parseInt(pm[2], 10)
        const smCheck = base.slice(0, pm.index).match(setsRe)
        if (smCheck && parseInt(smCheck[1], 10) === tot && tot >= 1) {
            explicitDone = Math.max(0, Math.min(tot, d))
            base = base.slice(0, pm.index)
        }
    }
    const sm = base.match(setsRe)
    if (sm) {
        const sets = parseInt(sm[1], 10)
        if (sets >= 1 && sets <= 99) {
            const countDone = explicitDone >= 0 ? explicitDone : (done ? sets : 0)
            return {
                displayTitle: base,
                countKind: "sets",
                countDone: countDone,
                countTotal: sets
            }
        }
    }
    const rm = rawTitle.match(trailingRatioRe)
    if (rm) {
        const d = parseInt(rm[1], 10)
        const tot = parseInt(rm[2], 10)
        if (tot >= 2 && tot <= 999 && d <= tot) {
            return {
                displayTitle: rawTitle.slice(0, rm.index),
                countKind: "ratio",
                countDone: done ? tot : d,
                countTotal: tot
            }
        }
    }
    return {
        displayTitle: rawTitle,
        countKind: "",
        countDone: 0,
        countTotal: 0
    }
}

function makeSubtask(title, done, order, id) {
    const clean = String(title || "").trim()
    const meta = parseSubMeta(clean, !!done)
    return {
        id: id || uid("sub"),
        title: clean,
        displayTitle: meta.displayTitle,
        done: !!done,
        countKind: meta.countKind,
        countDone: meta.countDone,
        countTotal: meta.countTotal,
        order: order || 0
    }
}

function finalizeTask(task) {
    const subs = Array.isArray(task.subtasks) ? task.subtasks : []
    task.subtasks = subs
    let doneCount = 0
    let fracSum = 0
    for (let i = 0; i < subs.length; i++) {
        const s = subs[i]
        s.order = i
        if (!s.displayTitle) {
            const meta = parseSubMeta(s.title, s.done)
            s.displayTitle = meta.displayTitle
            if (!s.countKind) {
                s.countKind = meta.countKind
                s.countDone = meta.countDone
                s.countTotal = meta.countTotal
            }
        }
        if (s.done) {
            doneCount++
            fracSum += 1
        } else if (s.countTotal > 0 && s.countDone > 0) {
            fracSum += Math.min(1, s.countDone / s.countTotal)
        }
    }
    task.subTotal = subs.length
    task.subDone = doneCount
    task.subProgress = subs.length > 0 ? fracSum / subs.length : 0
    return task
}

function emptyState() {
    return {
        version: 1,
        projects: [],
        goals: [],
        habits: [],
        tasks: [],
        routine: { clock: [], week: {}, subtasks: [] },
        events: [],
        overrides: {},
        history: [],
        ui: { pinnedGoalKey: "", habitsMigrated: false }
    }
}

function normalizeTask(t, idx) {
    const subs = Array.isArray(t.subtasks) ? t.subtasks.map((s, si) => ({
        id: s.id || uid("sub"),
        title: String(s.title || ""),
        displayTitle: s.displayTitle ? String(s.displayTitle) : parseSubMeta(s.title, s.done).displayTitle,
        done: !!s.done,
        countKind: String(s.countKind || ""),
        countDone: Math.max(0, parseInt(s.countDone, 10) || 0),
        countTotal: Math.max(0, parseInt(s.countTotal, 10) || 0),
        order: si
    })) : []
    const task = {
        id: t.id || uid("tsk"),
        title: String(t.title || "").trim(),
        notes: String(t.notes || ""),
        done: !!t.done,
        completedAt: typeof t.completedAt === "number" ? t.completedAt : 0,
        createdAt: typeof t.createdAt === "number" ? t.createdAt : Date.now(),
        due: isDateStr(t.due) ? t.due : "",
        time: toMin(t.time) >= 0 ? fmtTime(toMin(t.time)) : "",
        endTime: toMin(t.endTime) >= 0 ? fmtTime(toMin(t.endTime)) : "",
        priority: Math.max(0, Math.min(3, parseInt(t.priority, 10) || 0)),
        estimate: Math.max(0, parseInt(t.estimate, 10) || 0),
        spent: Math.max(0, parseInt(t.spent, 10) || 0),
        progress: typeof t.progress === "number" && isFinite(t.progress)
            ? Math.max(0, Math.min(100, Math.round(t.progress)))
            : (t.done ? 100 : 0),
        projectId: String(t.projectId || ""),
        milestoneId: String(t.milestoneId || ""),
        tags: Array.isArray(t.tags) ? t.tags.map(x => String(x).trim().toLowerCase()).filter(Boolean) : [],
        recurrence: t.recurrence && typeof t.recurrence === "object" && t.recurrence.kind
            ? {
                kind: String(t.recurrence.kind),
                days: Array.isArray(t.recurrence.days) ? t.recurrence.days.map(Number).filter(d => d >= 0 && d <= 6) : []
            } : null,
        routineKey: String(t.routineKey || ""),
        subtasks: subs,
        // Compatibility fields for legacy consumers (`TodoWidget` / `DayPage`)
        line: typeof idx === "number" ? idx : 0,
        subDone: 0,
        subTotal: 0,
        subProgress: 0
    }
    return finalizeTask(task)
}

function normalizeProject(p, idx) {
    const mode = p.mode === "metric" || p.mode === "hours" ? p.mode : "tasks"
    return {
        id: p.id || uid("prj"),
        name: String(p.name || "Untitled").trim(),
        color: String(p.color || PROJECT_COLORS[(idx || 0) % PROJECT_COLORS.length]),
        notes: String(p.notes || ""),
        targetDate: isDateStr(p.targetDate) ? p.targetDate : "",
        createdAt: typeof p.createdAt === "number" ? p.createdAt : Date.now(),
        archived: !!p.archived,
        mode: mode,
        metricUnit: String(p.metricUnit || (mode === "hours" ? "h" : "")),
        metricCurrent: Math.max(0, Number(p.metricCurrent) || 0),
        metricTarget: Math.max(0, Number(p.metricTarget) || 0),
        milestones: Array.isArray(p.milestones) ? p.milestones.map((m, mi) => ({
            id: m.id || uid("ms"),
            title: String(m.title || "").trim(),
            order: mi
        })).filter(m => m.title !== "") : []
    }
}

function normalizeHabit(h, idx) {
    const rawDates = Array.isArray(h.dates) ? h.dates : []
    const seen = {}
    const dates = []
    for (let i = 0; i < rawDates.length; i++) {
        const d = String(rawDates[i] || "").trim()
        if (isDateStr(d) && !seen[d]) {
            seen[d] = true
            dates.push(d)
        }
    }
    dates.sort()
    return {
        id: h.id || uid("hab"),
        name: String(h.name || "Habit").trim(),
        color: String(h.color || PROJECT_COLORS[(idx || 0) % PROJECT_COLORS.length]),
        targetPerWeek: Math.max(1, Math.min(7, parseInt(h.targetPerWeek, 10) || 7)),
        createdAt: typeof h.createdAt === "number" ? h.createdAt : Date.now(),
        archived: !!h.archived,
        dates: dates
    }
}

function normalizeGoal(g, idx) {
    const kind = (g.kind === "countdown" || g.kind === "linked") ? g.kind : "numeric"
    const rawTargetDate = String(g.targetDate || "").trim()
    const isMonthDay = /^\d{2}-\d{2}$/.test(rawTargetDate)
    const targetDate = isDateStr(rawTargetDate) || isMonthDay ? rawTargetDate : ""
    const uniqIds = arr => {
        if (!Array.isArray(arr)) return []
        const out = []
        for (const x of arr) {
            const s = String(x || "").trim()
            if (s && out.indexOf(s) < 0) out.push(s)
        }
        return out
    }
    return {
        id: g.id || uid("gol"),
        name: String(g.name || "Goal").trim(),
        color: String(g.color || PROJECT_COLORS[(idx || 0) % PROJECT_COLORS.length]),
        notes: String(g.notes || ""),
        kind: kind,
        current: Math.max(0, Number(g.current) || 0),
        target: Math.max(0, Number(g.target) || 0),
        unit: String(g.unit || ""),
        startDate: isDateStr(g.startDate) ? g.startDate : "",
        targetDate: targetDate,
        yearly: !!g.yearly || isMonthDay,
        projectIds: uniqIds(g.projectIds),
        habitIds: uniqIds(g.habitIds),
        createdAt: typeof g.createdAt === "number" ? g.createdAt : Date.now(),
        archived: !!g.archived
    }
}

function importLegacyHabits(rawText) {
    if (typeof rawText !== "string" || rawText.trim() === "")
        return []
    let doc = null
    try {
        doc = JSON.parse(rawText)
    } catch (e) {
        return []
    }
    if (!doc || !Array.isArray(doc.habits))
        return []
    const datesById = {}
    const hist = doc.history && typeof doc.history === "object" ? doc.history : {}
    for (const dateStr in hist) {
        if (!isDateStr(dateStr) || !Array.isArray(hist[dateStr]))
            continue
        for (const hid of hist[dateStr]) {
            const key = String(hid)
            if (!datesById[key]) datesById[key] = []
            datesById[key].push(dateStr)
        }
    }
    const day = isDateStr(doc.day) ? doc.day : ""
    const out = []
    for (let i = 0; i < doc.habits.length; i++) {
        const lh = doc.habits[i]
        if (!lh || !lh.name)
            continue
        const id = String(lh.id !== undefined ? lh.id : uid("hab"))
        const dates = (datesById[id] || []).slice()
        if (day && lh.status === "completed")
            dates.push(day)
        out.push(normalizeHabit({
            id: id,
            name: lh.name,
            targetPerWeek: 7,
            dates: dates
        }, i))
    }
    return out
}

function normalizeState(raw) {
    const base = emptyState()
    if (!raw || typeof raw !== "object")
        return base
    base.projects = Array.isArray(raw.projects) ? raw.projects.map(normalizeProject) : []
    base.goals = Array.isArray(raw.goals) ? raw.goals.map(normalizeGoal).filter(g => g.name !== "") : []
    base.habits = Array.isArray(raw.habits) ? raw.habits.map(normalizeHabit).filter(h => h.name !== "") : []
    base.tasks = Array.isArray(raw.tasks) ? raw.tasks.map(normalizeTask).filter(t => t.title !== "") : []
    if (raw.routine && typeof raw.routine === "object") {
        base.routine.clock = Array.isArray(raw.routine.clock) ? raw.routine.clock.map(c => ({
            id: c.id || uid("clk"),
            start: Number(c.start) || 0,
            end: c.end === null || c.end === undefined ? null : Number(c.end),
            name: String(c.name || "").trim(),
            kind: String(c.kind || ""),
            plan: !!c.plan
        })).filter(c => c.name !== "") : []
        base.routine.week = raw.routine.week && typeof raw.routine.week === "object" ? deepClone(raw.routine.week) : {}
        base.routine.subtasks = Array.isArray(raw.routine.subtasks) ? raw.routine.subtasks.map(st => ({
            id: st.id || uid("rtpl"),
            titleKey: String(st.titleKey || "").toLowerCase(),
            days: Array.isArray(st.days) ? st.days.map(Number).filter(d => d >= 0 && d <= 6) : null,
            items: Array.isArray(st.items) ? st.items.map(x => String(x).trim()).filter(Boolean) : []
        })).filter(st => st.titleKey !== "") : []
    }
    base.events = Array.isArray(raw.events) ? raw.events.map(e => ({
        id: e.id || uid("evt"),
        title: String(e.title || "").trim(),
        date: isDateStr(e.date) ? e.date : "",
        start: Number(e.start) || 0,
        end: Number(e.end) || (Number(e.start) || 0) + 60,
        kind: String(e.kind || "Event"),
        notes: String(e.notes || ""),
        color: String(e.color || "")
    })).filter(e => e.title !== "" && e.date !== "") : []
    base.overrides = raw.overrides && typeof raw.overrides === "object" ? deepClone(raw.overrides) : {}
    base.history = Array.isArray(raw.history) ? raw.history.filter(h => h && typeof h.ts === "number") : []
    base.ui = raw.ui && typeof raw.ui === "object"
        ? {
            pinnedGoalKey: String(raw.ui.pinnedGoalKey || ""),
            habitsMigrated: !!raw.ui.habitsMigrated
        }
        : { pinnedGoalKey: "", habitsMigrated: false }
    return base
}

// Lossless one-time import from legacy TodoMd.parse(...) and ScheduleMd.parse(...) outputs.
function migrateLegacy(legacyTasks, legacySched, todayStr) {
    const st = emptyState()
    const now = Date.now()
    if (Array.isArray(legacyTasks)) {
        for (let i = 0; i < legacyTasks.length; i++) {
            const lt = legacyTasks[i]
            if (!lt || !lt.title)
                continue
            const subs = Array.isArray(lt.subtasks) ? lt.subtasks.map((s, si) => ({
                id: uid("sub"),
                title: String(s.title || ""),
                displayTitle: String(s.displayTitle || s.title || ""),
                done: !!s.done,
                countKind: String(s.countKind || ""),
                countDone: Number(s.countDone) || 0,
                countTotal: Number(s.countTotal) || 0,
                order: si
            })) : []
            st.tasks.push(normalizeTask({
                id: uid("tsk"),
                title: lt.title,
                notes: "",
                done: !!lt.done,
                completedAt: lt.done ? now : 0,
                createdAt: now,
                due: lt.due || "",
                time: lt.time || "",
                endTime: "",
                priority: lt.priority || 0,
                estimate: lt.estimate || 0,
                spent: lt.spent || 0,
                projectId: "",
                milestoneId: "",
                tags: [],
                recurrence: null,
                routineKey: "",
                subtasks: subs
            }, i))
            if (lt.done && lt.due) {
                st.history.push({
                    ts: toDate(lt.due).getTime() + 43200000,
                    date: lt.due,
                    kind: "task_done",
                    projectId: "",
                    taskId: st.tasks[st.tasks.length - 1].id,
                    delta: 1
                })
            }
        }
    }
    if (legacySched && typeof legacySched === "object") {
        if (Array.isArray(legacySched.clock)) {
            st.routine.clock = legacySched.clock.map(c => ({
                id: uid("clk"),
                start: c.start,
                end: c.end,
                name: c.name,
                kind: c.kind || "",
                plan: !!c.plan
            }))
        }
        if (legacySched.week && typeof legacySched.week === "object") {
            const w = {}
            for (const d in legacySched.week)
                w[String(d)] = deepClone(legacySched.week[d])
            st.routine.week = w
        }
        if (Array.isArray(legacySched.subtasks)) {
            st.routine.subtasks = legacySched.subtasks.map(entry => ({
                id: uid("rtpl"),
                titleKey: entry.titleKey,
                days: Array.isArray(entry.days) ? entry.days.slice() : null,
                items: Array.isArray(entry.items) ? entry.items.slice() : []
            }))
        }
    }
    return normalizeState(st)
}

// ── Inline Natural Token Parser ──────────────────────────────────────────────
// Supports tokens anywhere in the input string:
//   @HH:MM or @HH:MM-HH:MM   scheduled time / time-block
//   p1 | p2 | p3             priority
//   =45m | =1h30m            estimate
//   #project                 match project by slug / prefix / name
//   +tag                     free-form label(s)
//   ^today|^tom|^mon|^+3d|^YYYY-MM-DD|^inbox   due date
//   every:daily|weekdays|weekly|monthly|mon,wed,fri   recurrence
function matchProject(projects, token) {
    if (!Array.isArray(projects) || !token)
        return null
    const q = token.toLowerCase().replace(/[-_\s]+/g, "")
    if (!q)
        return null
    const active = projects.filter(p => !p.archived)
    // Exact normalized match first, then prefix, then substring.
    for (const p of active) {
        const n = p.name.toLowerCase().replace(/[-_\s]+/g, "")
        if (n === q || p.id.toLowerCase() === q)
            return p
    }
    for (const p of active) {
        const n = p.name.toLowerCase().replace(/[-_\s]+/g, "")
        if (n.indexOf(q) === 0)
            return p
    }
    for (const p of active) {
        const n = p.name.toLowerCase().replace(/[-_\s]+/g, "")
        if (n.indexOf(q) >= 0)
            return p
    }
    return null
}

function parseDueToken(raw, todayStr) {
    const v = raw.toLowerCase()
    if (v === "inbox" || v === "none" || v === "backlog")
        return { matched: true, due: "" }
    if (v === "today" || v === "tod" || v === "hoje")
        return { matched: true, due: todayStr }
    if (v === "tom" || v === "tomorrow" || v === "amanha")
        return { matched: true, due: addDays(todayStr, 1) }
    if (isDateStr(v))
        return { matched: true, due: v }
    const rel = /^\+(\d{1,3})([dw])$/.exec(v)
    if (rel) {
        const mult = rel[2] === "w" ? 7 : 1
        return { matched: true, due: addDays(todayStr, parseInt(rel[1], 10) * mult) }
    }
    const wd = dayIndex(v)
    if (wd >= 0) {
        const cur = weekdayOf(todayStr)
        let diff = (wd - cur + 7) % 7
        if (diff === 0)
            diff = 7
        return { matched: true, due: addDays(todayStr, diff) }
    }
    return { matched: false, due: "" }
}

function parseRecurrenceToken(raw) {
    const v = raw.toLowerCase()
    if (v === "daily" || v === "day" || v === "diario")
        return { kind: "daily", days: [] }
    if (v === "weekdays" || v === "weekday" || v === "uteis")
        return { kind: "weekdays", days: [1, 2, 3, 4, 5] }
    if (v === "weekly" || v === "week" || v === "semanal")
        return { kind: "weekly", days: [] }
    if (v === "monthly" || v === "month" || v === "mensal")
        return { kind: "monthly", days: [] }
    const parts = v.split(",").map(dayIndex).filter(d => d >= 0)
    if (parts.length > 0) {
        const uniq = []
        for (const d of parts)
            if (uniq.indexOf(d) < 0)
                uniq.push(d)
        uniq.sort((a, b) => a - b)
        return { kind: "days", days: uniq }
    }
    return null
}

function parseTaskInput(rawText, projects, defaultDue, todayStr) {
    const today = isDateStr(todayStr) ? todayStr : fmtDate(new Date())
    const tokens = String(rawText || "").trim().split(/\s+/).filter(Boolean)
    const words = []
    let due = defaultDue !== undefined ? defaultDue : today
    let dueExplicit = false
    let time = ""
    let endTime = ""
    let priority = 0
    let estimate = 0
    let projectId = ""
    let projectName = ""
    const tags = []
    let recurrence = null

    for (let i = 0; i < tokens.length; i++) {
        const tok = tokens[i]

        // @HH:MM or @HH:MM-HH:MM
        const tm = /^@([01]?\d|2[0-3]):([0-5]\d)(?:[-–—]([01]?\d|2[0-3]):([0-5]\d))?$/.exec(tok)
        if (tm && time === "") {
            const sMin = parseInt(tm[1], 10) * 60 + parseInt(tm[2], 10)
            time = fmtTime(sMin)
            if (tm[3] !== undefined) {
                const eMin = parseInt(tm[3], 10) * 60 + parseInt(tm[4], 10)
                if (eMin > sMin) {
                    endTime = fmtTime(eMin)
                    if (estimate === 0)
                        estimate = eMin - sMin
                }
            }
            continue
        }

        // Priority p1..p3
        const pm = /^p([1-3])$/i.exec(tok)
        if (pm && priority === 0) {
            priority = parseInt(pm[1], 10)
            continue
        }

        // Estimate =45m or =1h30m
        if (tok.charAt(0) === "=" && estimate === 0) {
            const mins = parseDuration(tok.slice(1))
            if (mins > 0) {
                estimate = mins
                continue
            }
        }

        // Project #slug
        if (tok.charAt(0) === "#" && tok.length > 1 && projectId === "") {
            const p = matchProject(projects, tok.slice(1))
            if (p) {
                projectId = p.id
                projectName = p.name
                continue
            }
        }

        // Tag +name
        if (tok.charAt(0) === "+" && tok.length > 1) {
            const tag = tok.slice(1).toLowerCase().replace(/[^a-z0-9_-]/g, "")
            if (tag !== "") {
                if (tags.indexOf(tag) < 0)
                    tags.push(tag)
                continue
            }
        }

        // Due date ^today | ^tom | ^mon | ^+3d | ^2026-04-10 | ^inbox
        if (tok.charAt(0) === "^" && tok.length > 1 && !dueExplicit) {
            const parsed = parseDueToken(tok.slice(1), today)
            if (parsed.matched) {
                due = parsed.due
                dueExplicit = true
                continue
            }
        }

        // Recurrence every:...
        if (/^every:/i.test(tok) && recurrence === null) {
            const rec = parseRecurrenceToken(tok.slice(6))
            if (rec) {
                recurrence = rec
                continue
            }
        }

        words.push(tok)
    }

    // If a time was given on an inbox default without explicit ^inbox, schedule it for today.
    if (time !== "" && due === "" && !dueExplicit)
        due = today

    return {
        title: words.join(" ").trim(),
        due: due,
        time: time,
        endTime: endTime,
        priority: priority,
        estimate: estimate,
        projectId: projectId,
        projectName: projectName,
        tags: tags,
        recurrence: recurrence
    }
}

function formatRecurrence(rule) {
    if (!rule || !rule.kind)
        return ""
    if (rule.kind === "daily") return "Daily"
    if (rule.kind === "weekdays") return "Weekdays"
    if (rule.kind === "weekly") return "Weekly"
    if (rule.kind === "monthly") return "Monthly"
    if (rule.kind === "days" && Array.isArray(rule.days) && rule.days.length > 0)
        return rule.days.map(d => DAY_LABELS[d] || "").filter(Boolean).join("/")
    return ""
}

function nextRecurrenceDate(baseDateStr, rule) {
    if (!rule || !rule.kind)
        return ""
    const base = isDateStr(baseDateStr) ? baseDateStr : fmtDate(new Date())
    if (rule.kind === "daily")
        return addDays(base, 1)
    if (rule.kind === "weekly")
        return addDays(base, 7)
    if (rule.kind === "weekdays") {
        let next = addDays(base, 1)
        while (weekdayOf(next) === 0 || weekdayOf(next) === 6)
            next = addDays(next, 1)
        return next
    }
    if (rule.kind === "days" && Array.isArray(rule.days) && rule.days.length > 0) {
        for (let step = 1; step <= 7; step++) {
            const cand = addDays(base, step)
            if (rule.days.indexOf(weekdayOf(cand)) >= 0)
                return cand
        }
        return addDays(base, 7)
    }
    if (rule.kind === "monthly") {
        const d = toDate(base)
        const origDay = d.getDate()
        const targetMonth = d.getMonth() + 1
        const targetYear = d.getFullYear() + Math.floor(targetMonth / 12)
        const modMonth = targetMonth % 12
        const maxDay = new Date(targetYear, modMonth + 1, 0).getDate()
        return fmtDate(new Date(targetYear, modMonth, Math.min(origDay, maxDay)))
    }
    return ""
}

function spawnRecurringTask(task, todayStr) {
    if (!task || !task.recurrence)
        return null
    const anchor = task.due && task.due >= todayStr ? task.due : todayStr
    const nextDue = nextRecurrenceDate(anchor, task.recurrence)
    if (!nextDue)
        return null
    const freshSubs = (task.subtasks || []).map((s, idx) => makeSubtask(s.title, false, idx))
    return normalizeTask({
        id: uid("tsk"),
        title: task.title,
        notes: task.notes,
        done: false,
        completedAt: 0,
        createdAt: Date.now(),
        due: nextDue,
        time: task.time,
        endTime: task.endTime,
        priority: task.priority,
        estimate: task.estimate,
        spent: 0,
        progress: 0,
        projectId: task.projectId,
        milestoneId: task.milestoneId,
        tags: (task.tags || []).slice(),
        recurrence: deepClone(task.recurrence),
        routineKey: "",
        subtasks: freshSubs
    })
}

// ── Unified Schedule & Timeline Resolver ─────────────────────────────────────
function routineCols(routine) {
    if (!routine || !routine.week)
        return []
    const seen = {}
    const out = []
    for (const d in routine.week) {
        const row = routine.week[d]
        if (!row || typeof row !== "object")
            continue
        for (const k in row) {
            if (!seen[k]) {
                seen[k] = true
                out.push(k)
            }
        }
    }
    return out
}

function subtasksFor(state, title, weekday) {
    const list = state && state.routine && Array.isArray(state.routine.subtasks)
        ? state.routine.subtasks : []
    const key = String(title || "").trim().toLowerCase()
    if (!key)
        return []
    let generic = null
    for (let i = 0; i < list.length; i++) {
        const entry = list[i]
        if (entry.titleKey !== key || !entry.items || entry.items.length === 0)
            continue
        if (Array.isArray(entry.days) && entry.days.length > 0) {
            if (entry.days.indexOf(weekday) >= 0)
                return entry.items.slice()
        } else if (generic === null) {
            generic = entry.items
        }
    }
    return generic ? generic.slice() : []
}

// Resolves the routine plan for `dateStr` (applying per-day overrides/skips).
// When `includeSkipped` is true, skipped blocks remain with `skipped: true` so the Schedule UI can restore them.
function dayPlan(state, dateStr, includeSkipped) {
    const routine = state && state.routine ? state.routine : { clock: [], week: {} }
    const wd = weekdayOf(dateStr)
    const weekRow = routine.week ? routine.week[String(wd)] : undefined
    const cols = routineCols(routine)
    const hasWeek = cols.length > 0
    if (hasWeek && weekRow === undefined)
        return []

    const ovMap = (state && state.overrides && state.overrides[dateStr]) ? state.overrides[dateStr] : {}
    const kept = []
    let marker = null
    const dropped = []

    for (let i = 0; i < routine.clock.length; i++) {
        const c = routine.clock[i]
        if (c.end === null) {
            marker = c
            continue
        }
        const key = c.name.toLowerCase()
        const inWeek = cols.indexOf(key) >= 0
        let subject = ""
        if (inWeek) {
            subject = weekRow && weekRow[key] ? String(weekRow[key]) : ""
            if (subject === "") {
                dropped.push(c)
                continue
            }
        } else if (c.plan) {
            subject = c.name
        }

        const ov = ovMap[key] || null
        const skipped = !!(ov && ov.skipped)
        if (skipped && !includeSkipped) {
            dropped.push(c)
            continue
        }
        const effStart = ov && typeof ov.start === "number" ? ov.start : c.start
        const effEnd = ov && typeof ov.end === "number" ? ov.end : c.end
        const effSubject = ov && typeof ov.subject === "string" && ov.subject.trim() !== ""
            ? ov.subject.trim() : subject

        kept.push({
            id: c.id,
            blockKey: key,
            start: effStart,
            end: effEnd,
            name: c.name,
            kind: c.kind || "",
            subject: effSubject,
            planned: effSubject !== "",
            marker: false,
            skipped: skipped,
            overridden: !!ov
        })
    }

    const activePlanned = kept.filter(r => r.planned && !r.skipped)
    if (activePlanned.length === 0 && !includeSkipped)
        return []
    if (marker !== null && activePlanned.length > 0) {
        const lastEnd = Math.max.apply(null, activePlanned.map(r => r.end))
        const cut = dropped.some(c => c.start >= lastEnd)
        kept.push({
            id: marker.id,
            blockKey: marker.name.toLowerCase(),
            start: cut ? lastEnd : marker.start,
            end: null,
            name: marker.name,
            kind: marker.kind || "",
            subject: "",
            planned: false,
            marker: true,
            skipped: false,
            overridden: false
        })
    }
    return kept.sort((a, b) => a.start - b.start)
}

function daySlots(plan, dateStr) {
    const rows = plan.filter(r => r.planned && !r.skipped)
    const count = {}
    for (const r of rows)
        count["k" + r.subject] = (count["k" + r.subject] || 0) + 1
    return rows.map(r => ({
        title: count["k" + r.subject] > 1 ? r.subject + " (" + r.name + ")" : r.subject,
        subject: r.subject,
        block: r.name,
        blockKey: r.blockKey,
        kind: r.kind,
        start: r.start,
        end: r.end,
        time: fmtTime(r.start),
        endTime: fmtTime(r.end),
        minutes: Math.max(0, r.end - r.start),
        routineKey: r.blockKey + "::" + (dateStr || ""),
        overridden: !!r.overridden
    }))
}

function blockAt(plan, nowMin) {
    for (let i = 0; i < plan.length; i++) {
        const r = plan[i]
        if (!r.marker && !r.skipped && r.start <= nowMin && nowMin < r.end)
            return r
    }
    return null
}

function weekView(state) {
    const routine = state && state.routine ? state.routine : { clock: [], week: {} }
    const colKeys = routineCols(routine)
    const cols = []
    for (const c of routine.clock) {
        if (c.end !== null && colKeys.indexOf(c.name.toLowerCase()) >= 0)
            cols.push({ name: c.name, blockKey: c.name.toLowerCase(), start: c.start, end: c.end, time: fmtTime(c.start) })
    }
    cols.sort((a, b) => a.start - b.start)
    const rows = []
    for (const d of [1, 2, 3, 4, 5, 6, 0]) {
        const r = routine.week ? routine.week[String(d)] : undefined
        if (r === undefined)
            continue
        rows.push({ day: d, cells: cols.map(c => (r[c.blockKey] || "")) })
    }
    return { cols: cols, rows: rows }
}

// Unified day timeline merging Routine blocks (including breaks/skipped for editing),
// one-off dated events, and time-blocked tasks for `dateStr`.
function dayTimeline(state, dateStr) {
    const plan = dayPlan(state, dateStr, true)
    const activeSlots = daySlots(plan, dateStr)
    const slotByKey = {}
    for (const s of activeSlots)
        slotByKey[s.blockKey] = s

    const dayTasks = (state.tasks || []).filter(t => t.due === dateStr)
    const taskByRoutine = {}
    const taskByTitle = {}
    for (const t of dayTasks) {
        if (t.routineKey)
            taskByRoutine[t.routineKey] = t
        taskByTitle["k" + t.title] = t
    }

    const entries = []

    // 1. Routine blocks (planned + breaks + skipped blocks)
    for (let i = 0; i < plan.length; i++) {
        const r = plan[i]
        if (r.marker) {
            entries.push({
                entryKind: "marker",
                id: "marker:" + r.blockKey,
                title: r.name,
                blockKey: r.blockKey,
                start: r.start,
                end: r.start,
                time: fmtTime(r.start),
                endTime: "",
                kind: r.kind,
                planned: false,
                skipped: false,
                overridden: false,
                done: false,
                task: null,
                slot: null,
                event: null,
                projectId: ""
            })
            continue
        }
        const s = slotByKey[r.blockKey] || null
        const title = s ? s.title : (r.subject || r.name)
        const matchedTask = s ? (taskByRoutine[s.routineKey] || taskByTitle["k" + s.title] || null) : null
        entries.push({
            entryKind: "routine",
            id: "routine:" + r.blockKey,
            title: title,
            blockName: r.name,
            blockKey: r.blockKey,
            start: r.start,
            end: r.end,
            time: fmtTime(r.start),
            endTime: fmtTime(r.end),
            kind: r.kind,
            planned: r.planned,
            skipped: r.skipped,
            overridden: r.overridden,
            done: matchedTask ? matchedTask.done : false,
            task: matchedTask,
            slot: s,
            event: null,
            projectId: matchedTask ? matchedTask.projectId : ""
        })
    }

    // 2. One-off dated events
    const dayEvents = (state.events || []).filter(e => e.date === dateStr)
    for (const ev of dayEvents) {
        entries.push({
            entryKind: "event",
            id: "event:" + ev.id,
            title: ev.title,
            blockName: "",
            blockKey: "",
            start: ev.start,
            end: ev.end,
            time: fmtTime(ev.start),
            endTime: fmtTime(ev.end),
            kind: ev.kind || "Event",
            planned: true,
            skipped: false,
            overridden: false,
            done: false,
            task: null,
            slot: null,
            event: ev,
            projectId: ""
        })
    }

    // 3. Time-blocked non-routine tasks with explicit `@HH:MM` on `dateStr`
    for (const t of dayTasks) {
        if (!t.time)
            continue
        // Avoid duplicating a materialized routine block already represented above
        if (t.routineKey && Object.values(slotByKey).some(s => s.routineKey === t.routineKey))
            continue
        if (Object.values(slotByKey).some(s => s.title === t.title))
            continue
        const sMin = toMin(t.time)
        if (sMin < 0)
            continue
        const eMin = t.endTime && toMin(t.endTime) > sMin
            ? toMin(t.endTime)
            : sMin + (t.estimate > 0 ? t.estimate : 30)
        entries.push({
            entryKind: "task",
            id: "task:" + t.id,
            title: t.title,
            blockName: "",
            blockKey: "",
            start: sMin,
            end: eMin,
            time: fmtTime(sMin),
            endTime: fmtTime(eMin),
            kind: t.priority > 0 ? ("P" + t.priority) : "Task",
            planned: true,
            skipped: false,
            overridden: false,
            done: t.done,
            task: t,
            slot: null,
            event: null,
            projectId: t.projectId
        })
    }

    entries.sort((a, b) => a.start - b.start || (a.entryKind === "marker" ? 1 : b.entryKind === "marker" ? -1 : 0))
    return entries
}

// FocusNotch / DayPage compatible merged agenda for today + overdue open tasks.
function rankPriority(task) {
    return !task || task.priority === 0 ? 4 : task.priority
}

function upcomingTasks(tasks, todayStr) {
    return (tasks || [])
        .filter(t => !t.done && t.due !== "" && t.due <= todayStr)
        .slice()
        .sort((a, b) => {
            const la = a.due < todayStr
            const lb = b.due < todayStr
            if (la !== lb) return la ? -1 : 1
            if (la && a.due !== b.due) return a.due < b.due ? -1 : 1
            if (a.time !== b.time) {
                if (!a.time || !b.time) return !a.time ? 1 : -1
                return a.time < b.time ? -1 : 1
            }
            return rankPriority(a) - rankPriority(b) || a.createdAt - b.createdAt
        })
}

function buildAgenda(state, todayStr, nowMin) {
    const plan = dayPlan(state, todayStr, false)
    const slots = daySlots(plan, todayStr)
    const tasks = state.tasks || []
    const upcoming = upcomingTasks(tasks, todayStr)

    const takenByKey = {}
    const takenByTitle = {}
    for (const t of tasks) {
        if (t.due === todayStr) {
            if (t.routineKey) takenByKey[t.routineKey] = true
            takenByTitle["k" + t.title] = true
        }
    }

    const slotByKey = {}
    const slotByTitle = {}
    for (const s of slots) {
        slotByKey[s.routineKey] = s
        slotByTitle["k" + s.title] = s
    }

    const rows = []
    for (const t of upcoming) {
        const s = t.due === todayStr ? (slotByKey[t.routineKey] || slotByTitle["k" + t.title] || null) : null
        const sMin = s ? s.start : (t.time ? toMin(t.time) : -1)
        const eMin = s ? s.end : (t.endTime ? toMin(t.endTime) : (sMin >= 0 && t.estimate > 0 ? sMin + t.estimate : -1))
        rows.push({
            kind: "task",
            task: t,
            title: t.title,
            due: t.due,
            time: t.time,
            endTime: t.endTime || (s ? s.endTime : ""),
            late: t.due < todayStr,
            priority: t.priority,
            start: sMin,
            end: eMin,
            block: s ? s.block : "",
            routineKey: t.routineKey || (s ? s.routineKey : ""),
            isRoutine: !!(t.routineKey || s),
            order: rows.length
        })
    }

    for (const s of slots) {
        if (takenByKey[s.routineKey] || takenByTitle["k" + s.title])
            continue
        if (s.end <= nowMin)
            continue
        rows.push({
            kind: "slot",
            task: null,
            title: s.title,
            due: todayStr,
            time: s.time,
            endTime: s.endTime,
            late: false,
            priority: 0,
            start: s.start,
            end: s.end,
            block: s.block,
            routineKey: s.routineKey,
            isRoutine: true,
            order: rows.length
        })
    }

    return rows.sort((a, b) => {
        if (a.late !== b.late)
            return a.late ? -1 : 1
        if (a.late && a.due !== b.due)
            return a.due < b.due ? -1 : 1
        if (!a.late && a.time !== b.time) {
            if (!a.time || !b.time)
                return !a.time ? 1 : -1
            return a.time < b.time ? -1 : 1
        }
        return a.order - b.order
    })
}

function appendHistory(state, entry, nowMs) {
    const ts = typeof nowMs === "number" ? nowMs : Date.now()
    const cutoff = ts - 180 * 86400000
    const next = (state.history || []).filter(h => h.ts >= cutoff)
    next.push({
        ts: ts,
        date: entry.date || fmtDate(new Date(ts)),
        kind: entry.kind,
        projectId: entry.projectId || "",
        taskId: entry.taskId || "",
        delta: Number(entry.delta) || 0
    })
    state.history = next
}

// Strict normalized active-project name lookup so batch creation reuses matching projects
// without false-positive substring collisions (e.g. "Math" vs "Applied Math").
function findProjectByExactName(projects, name) {
    if (!Array.isArray(projects) || !name)
        return null
    const q = String(name).trim().toLowerCase().replace(/[-_\s]+/g, "")
    if (!q)
        return null
    for (let i = 0; i < projects.length; i++) {
        const p = projects[i]
        if (p.archived)
            continue
        const n = String(p.name || "").trim().toLowerCase().replace(/[-_\s]+/g, "")
        if (n === q || String(p.id || "").toLowerCase() === q)
            return p
    }
    return null
}

function findHabitByExactName(habits, name) {
    if (!Array.isArray(habits) || !name)
        return null
    const q = String(name).trim().toLowerCase().replace(/[-_\s]+/g, "")
    if (!q) return null
    for (let i = 0; i < habits.length; i++) {
        const h = habits[i]
        if (h.archived) continue
        const n = String(h.name || "").trim().toLowerCase().replace(/[-_\s]+/g, "")
        if (n === q || String(h.id || "").toLowerCase() === q)
            return h
    }
    return null
}

function findGoalByExactName(goals, name) {
    if (!Array.isArray(goals) || !name)
        return null
    const q = String(name).trim().toLowerCase().replace(/[-_\s]+/g, "")
    if (!q) return null
    for (let i = 0; i < goals.length; i++) {
        const g = goals[i]
        if (g.archived) continue
        const n = String(g.name || "").trim().toLowerCase().replace(/[-_\s]+/g, "")
        if (n === q || String(g.id || "").toLowerCase() === q)
            return g
    }
    return null
}

// Atomically applies a structured Planner batch (projects, goals, habits, milestones,
// tasks/subtasks, and events) onto a cloned mutable `state` object.
function applyBatchToState(state, payload, todayStr) {
    if (!state || !payload || typeof payload !== "object")
        return { ok: false, primaryTab: "today", primaryProjectId: "", primaryGoalId: "", counts: { projects: 0, goals: 0, habits: 0, milestones: 0, tasks: 0, events: 0 } }

    const today = isDateStr(todayStr) ? todayStr : fmtDate(new Date())
    const now = Date.now()
    let createdProjects = 0
    let createdGoals = 0
    let createdHabits = 0
    let createdMilestones = 0
    let createdTasks = 0
    let createdEvents = 0
    let firstProjectId = ""
    let firstGoalId = ""
    let firstTaskDue = null

    // 1. Projects (+ optional milestones and desktop ProgressWidget pin)
    const rawProjects = Array.isArray(payload.projects) ? payload.projects : []
    for (let i = 0; i < rawProjects.length; i++) {
        const p = rawProjects[i]
        if (!p || typeof p !== "object")
            continue
        const name = String(p.name || "").trim()
        if (!name)
            continue

        let proj = findProjectByExactName(state.projects, name)
        const rawMs = Array.isArray(p.milestones) ? p.milestones : []
        if (proj) {
            if (isDateStr(p.targetDate) && !proj.targetDate)
                proj.targetDate = p.targetDate
            if (typeof p.notes === "string" && p.notes.trim() !== "" && !proj.notes)
                proj.notes = p.notes.trim()
            if ((p.mode === "metric" || p.mode === "hours") && proj.mode === "tasks" && Number(p.metricTarget) > 0) {
                proj.mode = p.mode
                proj.metricTarget = Number(p.metricTarget)
                proj.metricUnit = String(p.metricUnit || (p.mode === "hours" ? "h" : "units")).trim()
            }
            for (let mi = 0; mi < rawMs.length; mi++) {
                const mTitle = String(rawMs[mi] || "").trim()
                if (!mTitle)
                    continue
                const exists = proj.milestones.some(x => x.title.toLowerCase() === mTitle.toLowerCase())
                if (!exists) {
                    proj.milestones.push({ id: uid("ms"), title: mTitle, order: proj.milestones.length })
                    createdMilestones++
                }
            }
        } else {
            const idx = state.projects.length
            const milestones = []
            const seenMs = {}
            for (let mi = 0; mi < rawMs.length; mi++) {
                const mTitle = String(rawMs[mi] || "").trim()
                const key = mTitle.toLowerCase()
                if (!mTitle || seenMs[key])
                    continue
                seenMs[key] = true
                milestones.push({ id: uid("ms"), title: mTitle, order: milestones.length })
                createdMilestones++
            }
            const mode = p.mode === "metric" || p.mode === "hours" ? p.mode : "tasks"
            proj = normalizeProject({
                id: uid("prj"),
                name: name,
                color: p.color || PROJECT_COLORS[idx % PROJECT_COLORS.length],
                notes: String(p.notes || "").trim(),
                targetDate: isDateStr(p.targetDate) ? p.targetDate : "",
                createdAt: now,
                archived: false,
                mode: mode,
                metricUnit: String(p.metricUnit || (mode === "hours" ? "h" : "")).trim(),
                metricCurrent: Math.max(0, Number(p.metricCurrent) || 0),
                metricTarget: Math.max(0, Number(p.metricTarget) || 0),
                milestones: milestones
            }, idx)
            state.projects.push(proj)
            createdProjects++
        }

        if (!firstProjectId)
            firstProjectId = proj.id
        if (p.pin === true) {
            if (!state.ui || typeof state.ui !== "object")
                state.ui = { pinnedGoalKey: "" }
            state.ui.pinnedGoalKey = "project:" + proj.id
        }
    }

    // 2. Tasks (+ optional project/milestone attachment, notes, and subtasks)
    const rawTasks = Array.isArray(payload.tasks) ? payload.tasks : []
    for (let i = 0; i < rawTasks.length; i++) {
        const t = rawTasks[i]
        if (!t || typeof t !== "object")
            continue
        const rawText = String(t.text || t.title || "").trim()
        if (!rawText)
            continue

        const explicitProjName = typeof t.project === "string" ? t.project.trim() : ""
        const hasDueField = t.due !== undefined && t.due !== null
        const defaultDue = hasDueField
            ? (isDateStr(t.due) ? t.due : "")
            : (explicitProjName !== "" ? "" : today)

        const parsed = parseTaskInput(rawText, state.projects, defaultDue, today)
        if (!parsed.title)
            continue

        let projId = parsed.projectId
        if (explicitProjName !== "") {
            const matched = findProjectByExactName(state.projects, explicitProjName)
                || matchProject(state.projects, explicitProjName)
            if (matched)
                projId = matched.id
        }

        let msId = ""
        const explicitMs = typeof t.milestone === "string" ? t.milestone.trim() : ""
        if (projId !== "" && explicitMs !== "") {
            const proj = state.projects.find(p => p.id === projId)
            if (proj) {
                let ms = proj.milestones.find(m => m.title.toLowerCase() === explicitMs.toLowerCase())
                if (!ms) {
                    ms = { id: uid("ms"), title: explicitMs, order: proj.milestones.length }
                    proj.milestones.push(ms)
                    createdMilestones++
                }
                msId = ms.id
            }
        }

        const subs = Array.isArray(t.subtasks)
            ? t.subtasks.map(s => String(s || "").trim()).filter(Boolean).map((s, si) => makeSubtask(s, false, si))
            : []

        const task = normalizeTask({
            id: uid("tsk"),
            title: parsed.title,
            notes: typeof t.notes === "string" ? t.notes.trim() : "",
            done: false,
            completedAt: 0,
            createdAt: now + i,
            due: parsed.due,
            time: parsed.time,
            endTime: parsed.endTime,
            priority: parsed.priority,
            estimate: parsed.estimate,
            spent: 0,
            projectId: projId,
            milestoneId: msId,
            tags: parsed.tags,
            recurrence: parsed.recurrence,
            routineKey: "",
            subtasks: subs
        }, state.tasks.length)

        state.tasks.push(task)
        createdTasks++
        if (!firstProjectId && projId !== "")
            firstProjectId = projId
        if (firstTaskDue === null)
            firstTaskDue = task.due
    }

    // 3. Dated calendar events
    const rawEvents = Array.isArray(payload.events) ? payload.events : []
    for (let i = 0; i < rawEvents.length; i++) {
        const ev = rawEvents[i]
        if (!ev || typeof ev !== "object")
            continue
        const title = String(ev.title || "").trim()
        if (!title)
            continue
        const date = isDateStr(ev.date) ? ev.date : today
        const sMin = typeof ev.start === "number" ? ev.start : toMin(String(ev.start || ""))
        if (sMin < 0)
            continue
        const rawEnd = typeof ev.end === "number" ? ev.end : toMin(String(ev.end || ""))
        const eMin = rawEnd > sMin ? rawEnd : Math.min(23 * 60 + 59, sMin + 60)
        state.events.push({
            id: uid("evt"),
            title: title,
            date: date,
            start: sMin,
            end: eMin,
            kind: String(ev.kind || "Event").trim() || "Event",
            notes: String(ev.notes || "").trim(),
            color: ""
        })
        createdEvents++
    }

    // 4. Habits (create or reuse + optional doneToday tick)
    const rawHabits = Array.isArray(payload.habits) ? payload.habits : []
    for (let i = 0; i < rawHabits.length; i++) {
        const h = rawHabits[i]
        if (!h || typeof h !== "object")
            continue
        const name = String(h.name || "").trim()
        if (!name)
            continue
        let hab = findHabitByExactName(state.habits, name)
        if (!hab) {
            const idx = state.habits.length
            hab = normalizeHabit({
                id: uid("hab"),
                name: name,
                targetPerWeek: h.targetPerWeek || 7,
                createdAt: now + i,
                dates: h.doneToday ? [today] : []
            }, idx)
            state.habits.push(hab)
            createdHabits++
        } else if (h.doneToday && hab.dates.indexOf(today) < 0) {
            hab.dates.push(today)
            hab.dates.sort()
            createdHabits++
        }
    }

    // 5. Goals (numeric, countdown, or linked to projects/habits + optional pin)
    const rawGoals = Array.isArray(payload.goals) ? payload.goals : []
    for (let i = 0; i < rawGoals.length; i++) {
        const g = rawGoals[i]
        if (!g || typeof g !== "object")
            continue
        const name = String(g.name || "").trim()
        if (!name)
            continue
        const resolvedPrjIds = []
        if (Array.isArray(g.projects)) {
            for (const pn of g.projects) {
                const m = findProjectByExactName(state.projects, pn) || matchProject(state.projects, pn)
                if (m && resolvedPrjIds.indexOf(m.id) < 0) resolvedPrjIds.push(m.id)
            }
        }
        const resolvedHabIds = []
        if (Array.isArray(g.habits)) {
            for (const hn of g.habits) {
                const m = findHabitByExactName(state.habits, hn)
                if (m && resolvedHabIds.indexOf(m.id) < 0) resolvedHabIds.push(m.id)
            }
        }
        let goal = findGoalByExactName(state.goals, name)
        if (goal) {
            let changed = false
            if (g.current !== undefined && g.current !== null && goal.kind === "numeric") {
                const nextCur = Math.max(0, Number(g.current) || 0)
                if (nextCur !== goal.current) {
                    goal.current = nextCur
                    changed = true
                }
            }
            for (const pid of resolvedPrjIds) {
                if (goal.projectIds.indexOf(pid) < 0) {
                    goal.projectIds.push(pid)
                    changed = true
                }
            }
            for (const hid of resolvedHabIds) {
                if (goal.habitIds.indexOf(hid) < 0) {
                    goal.habitIds.push(hid)
                    changed = true
                }
            }
            if (changed)
                createdGoals++
        } else {
            const idx = state.goals.length
            const inferredKind = g.kind === "countdown" || g.kind === "linked" || g.kind === "numeric"
                ? g.kind
                : (resolvedPrjIds.length > 0 || resolvedHabIds.length > 0) ? "linked"
                : Number(g.target) > 0 ? "numeric" : "countdown"
            goal = normalizeGoal({
                id: uid("gol"),
                name: name,
                notes: String(g.notes || "").trim(),
                kind: inferredKind,
                current: Number(g.current) || 0,
                target: Number(g.target) || 0,
                unit: String(g.unit || "").trim(),
                startDate: isDateStr(g.startDate) ? g.startDate : (inferredKind === "countdown" && !g.yearly ? today : ""),
                targetDate: String(g.targetDate || "").trim(),
                yearly: !!g.yearly,
                projectIds: resolvedPrjIds,
                habitIds: resolvedHabIds,
                createdAt: now + i
            }, idx)
            state.goals.push(goal)
            createdGoals++
        }
        if (!firstGoalId)
            firstGoalId = goal.id
        if (g.pin === true) {
            if (!state.ui || typeof state.ui !== "object")
                state.ui = { pinnedGoalKey: "", habitsMigrated: false }
            state.ui.pinnedGoalKey = "goal:" + goal.id
        }
    }

    const total = createdProjects + createdGoals + createdHabits + createdMilestones + createdTasks + createdEvents
    if (total === 0)
        return { ok: false, primaryTab: "today", primaryProjectId: "", primaryGoalId: "", counts: { projects: 0, goals: 0, habits: 0, milestones: 0, tasks: 0, events: 0 } }

    let primaryTab = "today"
    if (createdGoals > 0 && createdProjects === 0)
        primaryTab = "goals"
    else if (createdProjects > 0 || (firstProjectId !== "" && createdEvents === 0 && firstTaskDue === ""))
        primaryTab = "projects"
    else if (createdHabits > 0 && createdTasks === 0 && createdEvents === 0)
        primaryTab = "habits"
    else if (createdEvents > 0 && createdTasks === 0)
        primaryTab = "schedule"
    else if (createdTasks > 0 && firstTaskDue === "")
        primaryTab = "inbox"

    return {
        ok: true,
        primaryTab: primaryTab,
        primaryProjectId: firstProjectId,
        primaryGoalId: firstGoalId,
        counts: {
            projects: createdProjects,
            goals: createdGoals,
            habits: createdHabits,
            milestones: createdMilestones,
            tasks: createdTasks,
            events: createdEvents
        }
    }
}
