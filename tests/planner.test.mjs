import assert from "node:assert/strict"
import fs from "node:fs"
import path from "node:path"
import vm from "node:vm"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const ROOT = path.resolve(__dirname, "..")

function loadPragmaLib(relPath) {
    const abs = path.join(ROOT, relPath)
    const src = fs.readFileSync(abs, "utf8").replace(/^\s*\.pragma\s+library\s*\n/, "")
    const ctx = vm.createContext({ Math, Date, Number, String, Array, Object, JSON, RegExp, parseInt, parseFloat, isNaN, isFinite })
    vm.runInContext(src, ctx, { filename: abs })
    return ctx
}

const Core = loadPragmaLib("services/data/PlannerCore.js")
const PMath = loadPragmaLib("services/data/PlannerMath.js")
const TodoMd = loadPragmaLib("services/data/TodoMd.js")
const ScheduleMd = loadPragmaLib("services/data/ScheduleMd.js")

let passed = 0
function test(name, fn) {
    fn()
    passed++
    console.log("  ✓", name)
}

console.log("PlannerCore & PlannerMath tests:")

test("legacy migration preserves tasks, subtasks, sets/ratios, and routine blueprint", () => {
    const legacyTodo = [
        "## 2026-04-01",
        "- [ ] Upper body @07:00 p1 =60m",
        "  - [ ] Bench press 4x8 (2/4)",
        "  - [x] Warmup",
        "- [x] Submit lab report =30m",
        "  - [ ] Review equations 3/10"
    ].join("\n")
    const parsedTodo = TodoMd.parse(legacyTodo)
    const parsedSched = ScheduleMd.parse(ScheduleMd.defaultText())
    const migrated = Core.migrateLegacy(parsedTodo, parsedSched, "2026-04-01")

    assert.equal(migrated.version, 1)
    assert.equal(migrated.tasks.length, 2)
    const t0 = migrated.tasks[0]
    assert.equal(t0.title, "Upper body")
    assert.equal(t0.due, "2026-04-01")
    assert.equal(t0.time, "07:00")
    assert.equal(t0.priority, 1)
    assert.equal(t0.estimate, 60)
    assert.equal(t0.subTotal, 2)
    assert.equal(t0.subDone, 1)
    assert.equal(t0.subtasks[0].countTotal, 4)
    assert.equal(t0.subtasks[0].countDone, 2)
    assert.ok(migrated.routine.clock.length > 0)
    assert.ok(Object.keys(migrated.routine.week).length > 0)
    assert.equal(migrated.history.length, 1)
    assert.equal(migrated.history[0].kind, "task_done")
})

test("inline token parser extracts time range, priority, estimate, project, tags, due, and recurrence", () => {
    const projects = [
        { id: "prj_1", name: "Lumin Shell", archived: false },
        { id: "prj_2", name: "Physics 101", archived: false },
        { id: "prj_3", name: "Old Archive", archived: true }
    ]
    const parsed = Core.parseTaskInput(
        "Ship planner panel @14:00-15:30 p1 #lumin +ui +qml ^tom every:weekdays",
        projects,
        "2026-04-01",
        "2026-04-01"
    )
    assert.equal(parsed.title, "Ship planner panel")
    assert.equal(parsed.due, "2026-04-02")
    assert.equal(parsed.time, "14:00")
    assert.equal(parsed.endTime, "15:30")
    assert.equal(parsed.estimate, 90)
    assert.equal(parsed.priority, 1)
    assert.equal(parsed.projectId, "prj_1")
    assert.equal(parsed.projectName, "Lumin Shell")
    assert.deepEqual([...parsed.tags], ["ui", "qml"])
    assert.equal(parsed.recurrence.kind, "weekdays")

    // ^inbox clears due date; relative ^+3d computes offset; =45m parses duration
    const inboxParsed = Core.parseTaskInput("Buy coffee beans =15m ^inbox +errands", projects, "2026-04-01", "2026-04-01")
    assert.equal(inboxParsed.title, "Buy coffee beans")
    assert.equal(inboxParsed.due, "")
    assert.equal(inboxParsed.estimate, 15)

    const relParsed = Core.parseTaskInput("Review notes ^+3d every:mon,wed,fri", projects, "2026-04-01", "2026-04-01")
    assert.equal(relParsed.due, "2026-04-04")
    assert.equal(relParsed.recurrence.kind, "days")
    assert.deepEqual([...relParsed.recurrence.days], [1, 3, 5])

    // Archived projects are ignored by #slug matching
    const archParsed = Core.parseTaskInput("Test #old", projects, "2026-04-01", "2026-04-01")
    assert.equal(archParsed.projectId, "")
    assert.equal(archParsed.title, "Test #old")
})

test("recurrence next date and spawning reset subtasks and handle month-end clamping", () => {
    // Friday 2026-04-03 -> next weekday is Monday 2026-04-06
    assert.equal(Core.nextRecurrenceDate("2026-04-03", { kind: "weekdays", days: [1, 2, 3, 4, 5] }), "2026-04-06")
    // Jan 31 -> Feb 28 (non-leap year 2026)
    assert.equal(Core.nextRecurrenceDate("2026-01-31", { kind: "monthly", days: [] }), "2026-02-28")
    // Custom Mon/Wed/Fri from Wed 2026-04-01 -> Fri 2026-04-03
    assert.equal(Core.nextRecurrenceDate("2026-04-01", { kind: "days", days: [1, 3, 5] }), "2026-04-03")

    const parent = Core.normalizeTask({
        id: "tsk_rec",
        title: "Gym push day",
        due: "2026-04-01",
        time: "07:00",
        done: true,
        spent: 55,
        recurrence: { kind: "daily", days: [] },
        subtasks: [Core.makeSubtask("Bench 4x8", true, 0)]
    })
    const next = Core.spawnRecurringTask(parent, "2026-04-01")
    assert.ok(next)
    assert.equal(next.due, "2026-04-02")
    assert.equal(next.done, false)
    assert.equal(next.spent, 0)
    assert.equal(next.subtasks.length, 1)
    assert.equal(next.subtasks[0].done, false)
    assert.equal(next.subtasks[0].countDone, 0)
    assert.equal(next.subtasks[0].countTotal, 4)
})

test("dayTimeline merges routine blocks, per-day overrides/skips, dated events, and time-blocked tasks", () => {
    const state = Core.normalizeState({
        routine: {
            clock: [
                { id: "c1", start: 480, end: 600, name: "Block 1", kind: "Deep", plan: true },
                { id: "c2", start: 600, end: 630, name: "Break", kind: "Rest", plan: false },
                { id: "c3", start: 1080, end: null, name: "Shutdown", kind: "", plan: false }
            ],
            week: {
                "3": { "block 1": "Linear Algebra" } // 2026-04-01 is Wednesday (day 3)
            },
            subtasks: []
        },
        overrides: {
            "2026-04-01": {
                "block 1": { start: 510, end: 630 }
            }
        },
        events: [
            { id: "ev1", title: "Advisor Sync", date: "2026-04-01", start: 780, end: 840, kind: "Event" }
        ],
        tasks: [
            { id: "t1", title: "Write tests", due: "2026-04-01", time: "15:00", endTime: "16:00", priority: 1 }
        ]
    })

    const tl = Core.dayTimeline(state, "2026-04-01")
    const routineBlock = tl.find(x => x.entryKind === "routine" && x.blockKey === "block 1")
    const ev = tl.find(x => x.entryKind === "event")
    const tb = tl.find(x => x.entryKind === "task")
    assert.ok(routineBlock)
    assert.equal(routineBlock.start, 510)
    assert.equal(routineBlock.overridden, true)
    assert.equal(routineBlock.title, "Linear Algebra")
    assert.ok(ev && ev.title === "Advisor Sync")
    assert.ok(tb && tb.title === "Write tests" && tb.start === 900 && tb.end === 960)
    // Chronological sort order
    for (let i = 1; i < tl.length; i++)
        assert.ok(tl[i - 1].start <= tl[i].start)

    // Skipping a block hides it from dayPlan(includeSkipped=false) while keeping it in dayTimeline
    state.overrides["2026-04-01"]["block 1"].skipped = true
    assert.equal(Core.dayPlan(state, "2026-04-01", false).filter(r => r.blockKey === "block 1").length, 0)
    const tlSkipped = Core.dayTimeline(state, "2026-04-01")
    assert.equal(tlSkipped.find(x => x.blockKey === "block 1").skipped, true)
})

test("projectStats handles tasks (+ partial subtasks), metric, and hours modes", () => {
    const state = Core.normalizeState({
        projects: [
            { id: "p_tasks", name: "Planner", mode: "tasks", milestones: [{ id: "m1", title: "Core", order: 0 }] },
            { id: "p_metric", name: "Book", mode: "metric", metricUnit: "chapters", metricCurrent: 12, metricTarget: 20 },
            { id: "p_hours", name: "Physics", mode: "hours", metricUnit: "h", metricCurrent: 2, metricTarget: 10 }
        ],
        tasks: [
            { id: "t1", title: "Done task", done: true, projectId: "p_tasks", milestoneId: "m1" },
            {
                id: "t2", title: "Half task", done: false, projectId: "p_tasks", milestoneId: "m1",
                subtasks: [
                    Core.makeSubtask("Step 1", true, 0),
                    Core.makeSubtask("Step 2", false, 1)
                ]
            },
            { id: "t2b", title: "Manual 50% task", done: false, progress: 50, projectId: "p_tasks", milestoneId: "m1" },
            { id: "t3", title: "Study optics", done: false, projectId: "p_hours", spent: 180 } // 3h spent + 2h manual = 5h / 10h
        ]
    })

    const stTasks = PMath.projectStats(state, state.projects[0], Date.now())
    assert.equal(stTasks.percent, 67) // (1 + 0.5 + 0.5) / 3 = 66.7%
    assert.equal(stTasks.milestones.length, 1)
    assert.equal(stTasks.milestones[0].done, 1)
    assert.equal(stTasks.milestones[0].total, 3)

    const stMetric = PMath.projectStats(state, state.projects[1], Date.now())
    assert.equal(stMetric.percent, 60)
    assert.equal(stMetric.remaining, 8)

    const stHours = PMath.projectStats(state, state.projects[2], Date.now())
    assert.equal(stHours.current, 5)
    assert.equal(stHours.percent, 50)
})

test("periodDelta, forecastSubtitle, and buildProgressCards compute pace & order cards cleanly", () => {
    const DAY = 86400000
    const now = new Date(2026, 3, 15, 12, 0, 0).getTime() // 2026-04-15
    const state = Core.normalizeState({
        projects: [
            {
                id: "p1",
                name: "Progress Indicator",
                mode: "metric",
                metricUnit: "pts",
                metricCurrent: 66,
                metricTarget: 100,
                targetDate: "2026-04-28", // 13 days left
                createdAt: now - 14 * DAY
            }
        ],
        history: [
            // Prior 7 days: 20 pts
            { ts: now - 10 * DAY, date: "2026-04-05", kind: "metric", projectId: "p1", delta: 20 },
            // Last 7 days: 26 pts (+30% vs last period!)
            { ts: now - 2 * DAY, date: "2026-04-13", kind: "metric", projectId: "p1", delta: 26 }
        ],
        tasks: [
            { id: "wt1", title: "Weekly A", due: "2026-04-14", done: true, completedAt: now - DAY },
            { id: "wt2", title: "Weekly B", due: "2026-04-15", done: false }
        ]
    })

    const legacy = [{ name: "Birthday", fraction: 0.4, percent: 40, note: "200 days left" }]
    const cards = PMath.buildProgressCards(state, legacy, "2026-04-15", now)

    assert.equal(cards.length, 3)
    assert.equal(cards[0].kind, "project")
    assert.equal(cards[0].percent, 66)
    assert.equal(cards[0].hasDelta, true)
    assert.equal(cards[0].deltaSign, 1)
    assert.equal(cards[0].deltaPct, 30)
    assert.match(cards[0].subtitle, /on track to finish .* early/i)

    assert.equal(cards[1].kind, "weekly")
    assert.equal(cards[1].percent, 50)
    assert.equal(cards[2].kind, "legacy")
    assert.equal(cards[2].title, "Birthday")
})

test("legacy habit import and habit analytics compute streaks, weekly tallies, and 30d consistency", () => {
    const legacyJson = JSON.stringify({
        day: "2026-04-15",
        habits: [
            { id: "0", name: "Read", status: "pending" },
            { id: "1", name: "Workout", status: "completed" }
        ],
        history: {
            "2026-04-07": ["0"],
            "2026-04-08": ["0"],
            "2026-04-09": ["0"],
            "2026-04-10": ["0"],
            "2026-04-12": ["0"],
            "2026-04-13": ["0", "1"],
            "2026-04-14": ["0"]
        }
    })
    const imported = Core.importLegacyHabits(legacyJson)
    assert.equal(imported.length, 2)
    assert.equal(imported[0].name, "Read")
    assert.equal(imported[0].targetPerWeek, 7)
    assert.deepEqual([...imported[0].dates], ["2026-04-07", "2026-04-08", "2026-04-09", "2026-04-10", "2026-04-12", "2026-04-13", "2026-04-14"])
    assert.deepEqual([...imported[1].dates], ["2026-04-13", "2026-04-15"])

    // Today is 2026-04-15: "Read" wasn't checked today yet, so streak gracefully starts from yesterday (14,13,12 = 3)
    const stRead = PMath.habitStats(imported[0], "2026-04-15")
    assert.equal(stRead.doneToday, false)
    assert.equal(stRead.streak, 3)
    assert.equal(stRead.bestStreak, 4) // 07..10
    assert.equal(stRead.total, 7)
    assert.equal(stRead.weekDone, 2) // Mon 13, Tue 14

    // "Workout" checked today (15), missed 14 -> streak = 1, best = 1
    imported[1].targetPerWeek = 4
    const stWork = PMath.habitStats(imported[1], "2026-04-15")
    assert.equal(stWork.doneToday, true)
    assert.equal(stWork.streak, 1)
    assert.equal(stWork.weekDone, 2)
    assert.equal(stWork.weekFraction, 0.5)
    assert.ok(PMath.habitDoneOn(imported[1], "2026-04-15"))
    assert.ok(!PMath.habitDoneOn(imported[1], "2026-04-14"))
})

test("goalStats supports numeric, countdown (span & yearly), and linked rollups, and ranks Goals first in ProgressWidget", () => {
    const DAY = 86400000
    const now = new Date(2026, 3, 15, 12, 0, 0).getTime() // 2026-04-15
    const state = Core.normalizeState({
        projects: [
            { id: "p1", name: "App", mode: "metric", metricCurrent: 8, metricTarget: 10, metricUnit: "views" }
        ],
        habits: [
            // 15 of 30 days -> 50% 30d rate (expected 30 for daily)
            {
                id: "h1",
                name: "Code daily",
                targetPerWeek: 7,
                dates: Array.from({ length: 15 }, (_, i) => Core.addDays("2026-04-15", -i))
            }
        ],
        goals: [
            { id: "g_num", name: "Read 20 Books", kind: "numeric", current: 10, target: 20, unit: "books", targetDate: "2026-06-01" },
            { id: "g_span", name: "Spring Term", kind: "countdown", startDate: "2026-04-01", targetDate: "2026-04-30", yearly: false },
            { id: "g_yr", name: "Anniversary", kind: "countdown", targetDate: "04-15", yearly: true },
            { id: "g_link", name: "Ship & Grind", kind: "linked", projectIds: ["p1"], habitIds: ["h1"] }
        ],
        history: [
            { ts: now - 10 * DAY, date: "2026-04-05", kind: "goal_metric", taskId: "g_num", delta: 2 },
            { ts: now - 2 * DAY, date: "2026-04-13", kind: "goal_metric", taskId: "g_num", delta: 3 }
        ],
        tasks: [
            { id: "t_today", title: "Focus A", due: "2026-04-15", spent: 40 },
            { id: "t_mon", title: "Focus B", due: "2026-04-13", spent: 60 },
            { id: "t_old", title: "Focus Old", due: "2026-04-01", spent: 90 }
        ]
    })

    const sNum = PMath.goalStats(state, state.goals[0], "2026-04-15", now)
    assert.equal(sNum.percent, 50)
    assert.equal(sNum.hasDelta, true)
    assert.equal(sNum.deltaSign, 1)
    assert.equal(sNum.deltaPct, 50) // 3 vs 2 = +50%
    assert.match(sNum.subtitle, /10 \/ 20 books/)

    const sSpan = PMath.goalStats(state, state.goals[1], "2026-04-15", now)
    assert.ok(sSpan.percent >= 45 && sSpan.percent <= 52)
    assert.match(sSpan.subtitle, /days left/)

    const sYr = PMath.goalStats(state, state.goals[2], "2026-04-15", now)
    assert.equal(sYr.percent, 100)
    assert.equal(sYr.subtitle, "Today")

    // Linked goal averages p1 (80%) + h1 (50%) = 65%
    const sLink = PMath.goalStats(state, state.goals[3], "2026-04-15", now)
    assert.equal(sLink.percent, 65)
    assert.equal(sLink.subtitle, "1 project · 1 habit linked")

    // Tracked summary counts today + Mon..Sun + active extra elapsed minutes
    const tr = PMath.trackedSummary(state, "2026-04-15", 15)
    assert.equal(tr.todayMin, 55)
    assert.equal(tr.weekMin, 115)

    // ProgressWidget card ordering: goals -> projects -> weekly -> legacy
    const cards = PMath.buildProgressCards(state, [{ name: "Legacy", fraction: 0.2, percent: 20, note: "x" }], "2026-04-15", now)
    assert.equal(cards[0].kind, "goal")
    assert.equal(cards[0].goalId, "g_num")
    assert.equal(cards[3].kind, "goal")
    assert.equal(cards[3].goalId, "g_link")
    assert.equal(cards[4].kind, "project")
    assert.equal(cards[5].kind, "weekly")
    assert.equal(cards[6].kind, "legacy")
})

console.log(`\nAll ${passed} Planner test suites passed!`)
