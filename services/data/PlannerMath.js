.pragma library

// Pure JS progress, velocity forecast, and period-over-period delta analytics
// for Projects, Weekly Task Pace, and legacy [progress] date countdowns.
// Zero QML imports so it can be unit-tested directly with plain Node.js.

const DAY_MS = 86400000

function pad2(n) {
    return (n < 10 ? "0" : "") + n
}

function toDate(s) {
    if (!s || typeof s !== "string")
        return null
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s)
    if (!m)
        return null
    return new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]))
}

function fmtDate(d) {
    return d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate())
}

function addDays(s, n) {
    const d = toDate(s) || new Date()
    d.setDate(d.getDate() + n)
    return fmtDate(d)
}

function pluralDays(n) {
    const a = Math.abs(Math.round(n))
    return a === 1 ? "1 day" : (a + " days")
}

// Computes live progress stats for a single project across its 3 supported modes:
//   - "tasks"  : completed tasks + partial subtask progress / total tasks
//   - "metric" : metricCurrent / metricTarget (e.g. 14/20 chapters)
//   - "hours"  : (sum of task spent minutes / 60 + manual metricCurrent) / metricTarget
function projectStats(state, project, nowMs) {
    const tasks = (state && Array.isArray(state.tasks) ? state.tasks : [])
        .filter(t => t.projectId === project.id)

    let doneTasks = 0
    let doneUnits = 0
    let totalSpentMin = 0
    for (let i = 0; i < tasks.length; i++) {
        const t = tasks[i]
        totalSpentMin += Number(t.spent) || 0
        if (t.done) {
            doneTasks++
            doneUnits += 1
        } else if (t.subTotal > 0 && t.subProgress > 0) {
            doneUnits += Math.min(1, t.subProgress)
        } else if (t.progress > 0) {
            doneUnits += Math.min(0.99, t.progress / 100)
        }
    }

    const milestones = (project.milestones || []).map(ms => {
        const mTasks = tasks.filter(t => t.milestoneId === ms.id)
        let mUnits = 0
        let mDone = 0
        for (const t of mTasks) {
            if (t.done) {
                mDone++
                mUnits += 1
            } else if (t.subTotal > 0 && t.subProgress > 0) {
                mUnits += Math.min(1, t.subProgress)
            } else if (t.progress > 0) {
                mUnits += Math.min(0.99, t.progress / 100)
            }
        }
        return {
            id: ms.id,
            title: ms.title,
            done: mDone,
            total: mTasks.length,
            fraction: mTasks.length > 0 ? mUnits / mTasks.length : 0
        }
    })

    const mode = project.mode || "tasks"
    let current = doneUnits
    let target = tasks.length
    let unitLabel = "tasks"

    if (mode === "metric") {
        current = Math.max(0, Number(project.metricCurrent) || 0)
        target = Math.max(0, Number(project.metricTarget) || 0)
        unitLabel = project.metricUnit || "units"
    } else if (mode === "hours") {
        const loggedHours = totalSpentMin / 60
        current = Math.round((loggedHours + Math.max(0, Number(project.metricCurrent) || 0)) * 10) / 10
        target = Math.max(0, Number(project.metricTarget) || 0)
        unitLabel = "h"
    }

    const fraction = target > 0 ? Math.max(0, Math.min(1, current / target)) : 0
    const percent = target > 0 && current >= target ? 100 : Math.min(99, Math.round(fraction * 100))
    const remaining = Math.max(0, target - current)

    return {
        mode: mode,
        fraction: fraction,
        percent: target === 0 ? 0 : percent,
        current: current,
        target: target,
        remaining: remaining,
        unitLabel: unitLabel,
        doneTasks: doneTasks,
        totalTasks: tasks.length,
        totalSpentMin: totalSpentMin,
        milestones: milestones
    }
}

// Period-over-period delta for a project (last 7 days vs. previous 7 days).
function periodDelta(state, project, stats, nowMs) {
    const now = typeof nowMs === "number" ? nowMs : Date.now()
    const w1Start = now - 7 * DAY_MS
    const w0Start = now - 14 * DAY_MS
    const history = state && Array.isArray(state.history) ? state.history : []
    const mode = project.mode || "tasks"

    let cur = 0
    let prev = 0
    for (let i = 0; i < history.length; i++) {
        const h = history[i]
        if (h.projectId !== project.id || h.ts < w0Start || h.ts > now)
            continue
        let gain = 0
        if (mode === "tasks" && h.kind === "task_done")
            gain = Number(h.delta) || 0
        else if (mode === "metric" && h.kind === "metric")
            gain = Number(h.delta) || 0
        else if (mode === "hours") {
            if (h.kind === "focus_min") gain = (Number(h.delta) || 0) / 60
            else if (h.kind === "metric") gain = Number(h.delta) || 0
        }
        if (gain === 0)
            continue
        if (h.ts >= w1Start) cur += gain
        else prev += gain
    }

    cur = Math.max(0, cur)
    prev = Math.max(0, prev)
    if (cur === 0 && prev === 0)
        return { hasDelta: false, pct: 0, sign: 0, label: "vs. the last period", cur7d: 0, prev7d: 0 }

    let rawPct = 0
    if (prev > 0) {
        rawPct = Math.round(((cur - prev) / prev) * 100)
    } else if (stats && stats.target > 0) {
        rawPct = Math.max(1, Math.round((cur / stats.target) * 100))
    } else {
        rawPct = 100
    }
    const clamped = Math.max(-999, Math.min(999, rawPct))
    return {
        hasDelta: true,
        pct: Math.abs(clamped),
        sign: clamped > 0 ? 1 : clamped < 0 ? -1 : 0,
        label: "vs. the last period",
        cur7d: cur,
        prev7d: prev
    }
}

// Human-friendly velocity forecast subtitle for a project card.
function forecastSubtitle(state, project, stats, delta, nowMs) {
    const now = typeof nowMs === "number" ? nowMs : Date.now()
    if (stats.target > 0 && stats.fraction >= 0.999)
        return "Goal completed"

    const targetDate = toDate(project.targetDate)
    if (targetDate) {
        // End of the target day in local time
        const targetEnd = targetDate.getTime() + DAY_MS
        const daysLeft = Math.ceil((targetEnd - now) / DAY_MS)
        if (daysLeft < 0)
            return "Past target date by " + pluralDays(daysLeft)

        // Compute recent pace over up to 14 days (clamped to project age >= 1 day).
        const ageDays = project.createdAt > 0
            ? Math.max(1, Math.min(14, (now - project.createdAt) / DAY_MS))
            : 14
        const recentGain = (delta.cur7d || 0) + (delta.prev7d || 0)
        const ratePerDay = recentGain > 0
            ? recentGain / Math.min(14, ageDays)
            : (stats.current > 0 && ageDays >= 1 ? stats.current / ageDays : 0)

        if (ratePerDay > 0 && stats.remaining > 0) {
            const estDays = stats.remaining / ratePerDay
            const diff = Math.round(daysLeft - estDays)
            if (diff >= 1)
                return "You are on track to finish " + pluralDays(diff) + " early"
            if (diff === 0)
                return "You are right on track for the target date"
            return "Running " + pluralDays(diff) + " behind target pace"
        }

        if (stats.target === 0)
            return pluralDays(daysLeft) + " left · add tasks to track pace"
        const remStr = stats.mode === "hours"
            ? (Math.round(stats.remaining * 10) / 10) + "h left"
            : stats.mode === "metric"
                ? Math.round(stats.remaining) + " " + stats.unitLabel + " left"
                : Math.ceil(stats.remaining) + (Math.ceil(stats.remaining) === 1 ? " task left" : " tasks left")
        return remStr + " · " + pluralDays(daysLeft) + " remaining"
    }

    if (stats.mode === "hours") {
        return stats.target > 0
            ? (stats.current + " / " + stats.target + "h logged")
            : (stats.current + "h logged")
    }
    if (stats.mode === "metric") {
        return stats.target > 0
            ? (stats.current + " / " + stats.target + (stats.unitLabel ? " " + stats.unitLabel : "") + " completed")
            : (stats.current + (stats.unitLabel ? " " + stats.unitLabel : "") + " logged")
    }
    if (stats.totalTasks === 0)
        return "Add tasks to track progress"
    return stats.doneTasks + " of " + stats.totalTasks + " tasks completed"
}

// Overall weekly task completion pace card (Mon–Sun vs. prior week).
function weeklyPaceCard(state, todayStr, nowMs) {
    const now = typeof nowMs === "number" ? nowMs : Date.now()
    const todayDate = toDate(todayStr) || new Date(now)
    const today = fmtDate(todayDate)
    const mondayOffset = (todayDate.getDay() + 6) % 7
    const monday = addDays(today, -mondayOffset)
    const sunday = addDays(monday, 6)
    const prevMonday = addDays(monday, -7)
    const prevSunday = addDays(monday, -1)

    const tasks = state && Array.isArray(state.tasks) ? state.tasks : []
    let totalWeek = 0
    let doneWeek = 0
    let donePrev = 0

    for (let i = 0; i < tasks.length; i++) {
        const t = tasks[i]
        if (t.due >= monday && t.due <= sunday) {
            totalWeek++
            if (t.done) doneWeek++
        } else if (t.done && t.completedAt > 0) {
            const cDate = fmtDate(new Date(t.completedAt))
            if (cDate >= monday && cDate <= sunday) {
                totalWeek++
                doneWeek++
            }
        }
        if (t.done) {
            const ref = t.completedAt > 0 ? fmtDate(new Date(t.completedAt)) : t.due
            if (ref >= prevMonday && ref <= prevSunday)
                donePrev++
        }
    }

    const fraction = totalWeek > 0 ? Math.min(1, doneWeek / totalWeek) : 0
    const percent = totalWeek > 0 && doneWeek >= totalWeek ? 100 : Math.round(fraction * 100)

    let hasDelta = doneWeek > 0 || donePrev > 0
    let rawPct = 0
    if (donePrev > 0)
        rawPct = Math.round(((doneWeek - donePrev) / donePrev) * 100)
    else if (doneWeek > 0)
        rawPct = 100
    const clamped = Math.max(-999, Math.min(999, rawPct))

    let subtitle = "No tasks scheduled this week"
    if (totalWeek > 0) {
        const left = totalWeek - doneWeek
        subtitle = left === 0
            ? "All " + totalWeek + " tasks completed this week"
            : doneWeek + " of " + totalWeek + " tasks done · " + left + " remaining this week"
    }

    return {
        key: "weekly",
        kind: "weekly",
        title: "Weekly Pace",
        subtitle: subtitle,
        percent: percent,
        fraction: fraction,
        hasDelta: hasDelta,
        deltaPct: Math.abs(clamped),
        deltaSign: clamped > 0 ? 1 : clamped < 0 ? -1 : 0,
        deltaLabel: "vs. last week",
        accent: "",
        projectId: ""
    }
}

// ── Habit Analytics ──────────────────────────────────────────────────────────
function habitDoneOn(habit, dateStr) {
    if (!habit || !Array.isArray(habit.dates) || !dateStr)
        return false
    return habit.dates.indexOf(dateStr) >= 0
}

function habitStreak(habit, todayStr) {
    if (!habit || !Array.isArray(habit.dates) || habit.dates.length === 0)
        return 0
    const set = {}
    for (const d of habit.dates) set[d] = true
    let cur = todayStr
    if (!set[cur])
        cur = addDays(cur, -1)
    let n = 0
    while (set[cur]) {
        n++
        cur = addDays(cur, -1)
    }
    return n
}

function habitBestStreak(habit) {
    if (!habit || !Array.isArray(habit.dates) || habit.dates.length === 0)
        return 0
    const sorted = habit.dates.slice().sort()
    let best = 1
    let run = 1
    for (let i = 1; i < sorted.length; i++) {
        if (sorted[i] === addDays(sorted[i - 1], 1)) {
            run++
            if (run > best) best = run
        } else if (sorted[i] !== sorted[i - 1]) {
            run = 1
        }
    }
    return best
}

function habitStats(habit, todayStr) {
    const today = todayStr || fmtDate(new Date())
    const dates = habit && Array.isArray(habit.dates) ? habit.dates : []
    const set = {}
    for (const d of dates) set[d] = true
    const doneToday = !!set[today]
    const streak = habitStreak(habit, today)
    const bestStreak = habitBestStreak(habit)
    const total = dates.length
    const targetPerWeek = Math.max(1, Math.min(7, Number(habit?.targetPerWeek) || 7))

    // Current week (Mon..Sun) completion count
    const td = toDate(today) || new Date()
    const monOff = (td.getDay() + 6) % 7
    const monday = addDays(today, -monOff)
    let weekDone = 0
    for (let i = 0; i < 7; i++) {
        if (set[addDays(monday, i)]) weekDone++
    }

    // Rolling 30-day consistency scaled against targetPerWeek
    let done30 = 0
    for (let i = 0; i < 30; i++) {
        if (set[addDays(today, -i)]) done30++
    }
    const expected30 = Math.max(1, Math.round((30 / 7) * targetPerWeek))
    const rate30 = Math.min(1, done30 / expected30)

    // Current calendar month completion
    const monthPrefix = today.slice(0, 7)
    const dayOfMonth = Math.max(1, td.getDate())
    let monthDone = 0
    for (const d of dates) {
        if (d.indexOf(monthPrefix) === 0 && d <= today)
            monthDone++
    }
    const expectedMonth = Math.max(1, Math.round((dayOfMonth / 7) * targetPerWeek))
    const monthFraction = Math.min(1, monthDone / expectedMonth)

    return {
        doneToday: doneToday,
        streak: streak,
        bestStreak: bestStreak,
        total: total,
        weekDone: weekDone,
        targetPerWeek: targetPerWeek,
        weekFraction: Math.min(1, weekDone / targetPerWeek),
        done30: done30,
        rate30: rate30,
        rate30Pct: Math.round(rate30 * 100),
        monthDone: monthDone,
        monthElapsed: dayOfMonth,
        monthFraction: monthFraction,
        monthPct: Math.round(monthFraction * 100)
    }
}

// ── Goal Analytics (numeric targets, date countdowns, and linked goals) ──────
function goalStats(state, goal, todayStr, nowMs) {
    const now = typeof nowMs === "number" ? nowMs : Date.now()
    const today = todayStr || fmtDate(new Date(now))
    const kind = goal.kind || "numeric"

    if (kind === "countdown") {
        let fromMs = 0
        let toMs = 0
        let fraction = 0
        let subtitle = "Set target date"
        const tdStr = String(goal.targetDate || "").trim()

        if (goal.yearly || /^\d{2}-\d{2}$/.test(tdStr)) {
            const m = /^(?:\d{4}-)?(\d{2})-(\d{2})$/.exec(tdStr)
            if (m) {
                const mo = Number(m[1]) - 1
                const dy = Number(m[2])
                const nowD = new Date(now)
                const yr = nowD.getFullYear()
                const todayMid = new Date(yr, nowD.getMonth(), nowD.getDate()).getTime()
                const thisYr = new Date(yr, mo, dy).getTime()
                if (thisYr === todayMid) {
                    fraction = 1
                    subtitle = "Today"
                } else {
                    const nextYr = thisYr > now ? yr : yr + 1
                    fromMs = new Date(nextYr - 1, mo, dy).getTime()
                    toMs = new Date(nextYr, mo, dy).getTime()
                    fraction = Math.max(0, Math.min(1, (now - fromMs) / Math.max(1, toMs - fromMs)))
                    const daysLeft = Math.max(1, Math.ceil((toMs - now) / DAY_MS))
                    subtitle = pluralDays(daysLeft) + " left"
                }
            }
        } else {
            const toD = toDate(tdStr)
            const fromD = toDate(goal.startDate) || (goal.createdAt > 0 ? new Date(goal.createdAt) : null)
            if (toD && fromD) {
                fromMs = fromD.getTime()
                toMs = toD.getTime() + DAY_MS
                if (now >= toMs) {
                    fraction = 1
                    subtitle = "Completed"
                } else if (now < fromMs) {
                    fraction = 0
                    subtitle = "Starts in " + pluralDays(Math.ceil((fromMs - now) / DAY_MS))
                } else {
                    fraction = Math.max(0, Math.min(1, (now - fromMs) / Math.max(1, toMs - fromMs)))
                    subtitle = pluralDays(Math.ceil((toMs - now) / DAY_MS)) + " left"
                }
            }
        }
        const percent = fraction >= 0.999 ? 100 : Math.floor(fraction * 100)
        return {
            kind: "countdown",
            fraction: fraction,
            percent: percent,
            subtitle: subtitle,
            hasDelta: false,
            deltaPct: 0,
            deltaSign: 0,
            deltaLabel: "",
            linkedProjects: 0,
            linkedHabits: 0
        }
    }

    if (kind === "linked") {
        const projects = (state && Array.isArray(state.projects) ? state.projects : [])
            .filter(p => !p.archived && (goal.projectIds || []).indexOf(p.id) >= 0)
        const habits = (state && Array.isArray(state.habits) ? state.habits : [])
            .filter(h => !h.archived && (goal.habitIds || []).indexOf(h.id) >= 0)

        let sum = 0
        let count = 0
        for (const p of projects) {
            sum += projectStats(state, p, now).fraction
            count++
        }
        for (const h of habits) {
            sum += habitStats(h, today).rate30
            count++
        }
        const fraction = count > 0 ? Math.max(0, Math.min(1, sum / count)) : 0
        const percent = count > 0 && fraction >= 0.999 ? 100 : Math.round(fraction * 100)
        const bits = []
        if (projects.length > 0) bits.push(projects.length + (projects.length === 1 ? " project" : " projects"))
        if (habits.length > 0) bits.push(habits.length + (habits.length === 1 ? " habit" : " habits"))
        const subtitle = bits.length > 0 ? (bits.join(" · ") + " linked") : "Link projects or habits to track"
        return {
            kind: "linked",
            fraction: fraction,
            percent: percent,
            subtitle: subtitle,
            hasDelta: false,
            deltaPct: 0,
            deltaSign: 0,
            deltaLabel: "",
            linkedProjects: projects.length,
            linkedHabits: habits.length
        }
    }

    // Numeric target goal
    const current = Math.max(0, Number(goal.current) || 0)
    const target = Math.max(0, Number(goal.target) || 0)
    const fraction = target > 0 ? Math.max(0, Math.min(1, current / target)) : 0
    const percent = target > 0 && current >= target ? 100 : Math.min(99, Math.round(fraction * 100))
    const remaining = Math.max(0, target - current)

    // 7d vs prior 7d period delta from history (`kind === "goal_metric"`)
    const w1Start = now - 7 * DAY_MS
    const w0Start = now - 14 * DAY_MS
    const history = state && Array.isArray(state.history) ? state.history : []
    let cur7 = 0
    let prev7 = 0
    for (let i = 0; i < history.length; i++) {
        const h = history[i]
        if (h.kind !== "goal_metric" || h.taskId !== goal.id || h.ts < w0Start || h.ts > now)
            continue
        const d = Number(h.delta) || 0
        if (h.ts >= w1Start) cur7 += d
        else prev7 += d
    }
    cur7 = Math.max(0, cur7)
    prev7 = Math.max(0, prev7)
    let hasDelta = cur7 > 0 || prev7 > 0
    let rawPct = 0
    if (prev7 > 0) rawPct = Math.round(((cur7 - prev7) / prev7) * 100)
    else if (cur7 > 0 && target > 0) rawPct = Math.max(1, Math.round((cur7 / target) * 100))
    else if (cur7 > 0) rawPct = 100
    const clamped = Math.max(-999, Math.min(999, rawPct))

    let subtitle = ""
    if (target > 0 && current >= target) {
        subtitle = "Goal achieved"
    } else {
        const unit = goal.unit ? (" " + goal.unit) : ""
        const targetD = toDate(goal.targetDate)
        if (targetD) {
            const daysLeft = Math.ceil((targetD.getTime() + DAY_MS - now) / DAY_MS)
            if (daysLeft < 0) subtitle = "Past target date by " + pluralDays(daysLeft)
            else subtitle = (Math.round(current * 10) / 10) + " / " + target + unit + " · " + pluralDays(daysLeft) + " left"
        } else {
            subtitle = target > 0
                ? ((Math.round(current * 10) / 10) + " / " + target + unit + " · " + (Math.round(remaining * 10) / 10) + unit + " left")
                : ((Math.round(current * 10) / 10) + unit + " logged")
        }
    }

    return {
        kind: "numeric",
        fraction: fraction,
        percent: target === 0 ? 0 : percent,
        subtitle: subtitle,
        hasDelta: hasDelta,
        deltaPct: Math.abs(clamped),
        deltaSign: clamped > 0 ? 1 : clamped < 0 ? -1 : 0,
        deltaLabel: "vs. the last period",
        linkedProjects: 0,
        linkedHabits: 0
    }
}

// Tracked focus minutes today and this week (Mon–Sun), replacing FocusPage's summary.
function trackedSummary(state, todayStr, extraElapsedMin) {
    const today = todayStr || fmtDate(new Date())
    const td = toDate(today) || new Date()
    const monday = addDays(today, -((td.getDay() + 6) % 7))
    const sunday = addDays(monday, 6)
    const tasks = state && Array.isArray(state.tasks) ? state.tasks : []
    let todayMin = Math.max(0, Math.round(Number(extraElapsedMin) || 0))
    let weekMin = todayMin
    for (let i = 0; i < tasks.length; i++) {
        const t = tasks[i]
        const sp = Number(t.spent) || 0
        if (sp <= 0) continue
        if (t.due === today) todayMin += sp
        if (t.due >= monday && t.due <= sunday) weekMin += sp
    }
    return { todayMin: todayMin, weekMin: weekMin }
}

// Unified ordered list of Progress Indicator cards:
//   1. Active (non-archived) Goals
//   2. Active (non-archived) Projects
//   3. Weekly Task Pace
//   4. Legacy `config.toml [progress]` date countdown entries
function buildProgressCards(state, legacyItems, todayStr, nowMs) {
    const now = typeof nowMs === "number" ? nowMs : Date.now()
    const cards = []
    const goals = state && Array.isArray(state.goals) ? state.goals : []
    const projects = state && Array.isArray(state.projects) ? state.projects : []

    for (let i = 0; i < goals.length; i++) {
        const g = goals[i]
        if (g.archived)
            continue
        const st = goalStats(state, g, todayStr, now)
        cards.push({
            key: "goal:" + g.id,
            kind: "goal",
            title: g.name,
            subtitle: st.subtitle,
            percent: st.percent,
            fraction: st.fraction,
            hasDelta: st.hasDelta,
            deltaPct: st.deltaPct,
            deltaSign: st.deltaSign,
            deltaLabel: st.deltaLabel,
            accent: g.color,
            projectId: "",
            goalId: g.id
        })
    }

    for (let i = 0; i < projects.length; i++) {
        const p = projects[i]
        if (p.archived)
            continue
        const stats = projectStats(state, p, now)
        const delta = periodDelta(state, p, stats, now)
        const subtitle = forecastSubtitle(state, p, stats, delta, now)
        cards.push({
            key: "project:" + p.id,
            kind: "project",
            title: p.name,
            subtitle: subtitle,
            percent: stats.percent,
            fraction: stats.fraction,
            hasDelta: delta.hasDelta,
            deltaPct: delta.pct,
            deltaSign: delta.sign,
            deltaLabel: delta.label,
            accent: p.color,
            projectId: p.id,
            goalId: "",
            stats: stats
        })
    }

    cards.push(weeklyPaceCard(state, todayStr, now))

    if (Array.isArray(legacyItems)) {
        for (let i = 0; i < legacyItems.length; i++) {
            const it = legacyItems[i]
            if (!it || !it.name)
                continue
            cards.push({
                key: "legacy:" + it.name,
                kind: "legacy",
                title: it.name,
                subtitle: it.note || "",
                percent: Number(it.percent) || 0,
                fraction: Math.max(0, Math.min(1, Number(it.fraction) || 0)),
                hasDelta: false,
                deltaPct: 0,
                deltaSign: 0,
                deltaLabel: "",
                accent: "",
                projectId: "",
                goalId: ""
            })
        }
    }

    return cards
}
