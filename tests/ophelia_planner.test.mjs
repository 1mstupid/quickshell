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
const OpheliaParse = loadPragmaLib("services/OpheliaParse.js")

let passed = 0
function test(name, fn) {
    fn()
    passed++
    console.log("  ✓", name)
}

console.log("Ophelia ↔ Planner integration tests:")

test("formatStudyContext serializes active projects, milestones, tasks, inbox, events, and routine", () => {
    const st = Core.normalizeState({
        projects: [
            {
                id: "p1",
                name: "Physics Final",
                mode: "hours",
                metricTarget: 40,
                metricCurrent: 5,
                targetDate: "2026-05-20",
                milestones: [{ id: "m1", title: "Mechanics", order: 0 }, { id: "m2", title: "Optics", order: 1 }]
            },
            { id: "p2", name: "Old Done", archived: true }
        ],
        tasks: [
            { id: "t1", title: "Solve list 4", due: "2026-04-02", time: "14:00", priority: 1, projectId: "p1", spent: 120 },
            { id: "t2", title: "Buy notebook", due: "", projectId: "" }
        ],
        events: [
            { id: "e1", title: "Lab Check-in", date: "2026-04-03", start: 600, end: 660, kind: "Event" }
        ],
        routine: {
            clock: [{ id: "c1", start: 480, end: 600, name: "Block 1", kind: "Deep", plan: true }],
            week: { "1": { "block 1": "Calculus" } },
            subtasks: []
        }
    })

    const ctx = OpheliaParse.formatStudyContext({
        currentBlock: "Calculus",
        activeFocus: "Solve list 4 (15m)",
        plannerState: st,
        today: "2026-04-01"
    })
    assert.match(ctx, /Current scheduled block: Calculus/)
    assert.match(ctx, /Active focus timer: Solve list 4 \(15m\)/)
    assert.match(ctx, /Physics Final \(7\/40h; target 2026-05-20; phases: Mechanics, Optics\)/)
    assert.doesNotMatch(ctx, /Old Done/)
    assert.match(ctx, /\[2026-04-02\] @14:00 Solve list 4 #Physics Final p1/)
    assert.match(ctx, /Inbox \/ undated \(1\): Buy notebook/)
    assert.match(ctx, /2026-04-03 10:00-11:00 Lab Check-in/)
    assert.match(ctx, /Mon: Calculus/)
})

test("parseResponse validates unified planner payload and keeps legacy todo fallback", () => {
    const raw = JSON.stringify({
        kind: "planner",
        summary: "Set up Compiler Lab",
        answer: "Created project with 2 phases and initial tasks.",
        planner: {
            projects: [
                {
                    name: "Compiler Lab",
                    targetDate: "2026-06-01",
                    mode: "hours",
                    metricTarget: 30,
                    pin: true,
                    milestones: ["Lexer", "Parser", "Lexer"]
                }
            ],
            tasks: [
                {
                    text: "- [ ] Implement tokenizer p1 =60m +rust",
                    project: "Compiler Lab",
                    milestone: "Lexer",
                    subtasks: ["- [ ] Token enum", "Unit tests 0/5"]
                },
                {
                    text: "Submit lab proposal @10:00",
                    due: "2026-04-02"
                }
            ],
            events: [
                { title: "TA Office Hours", date: "2026-04-03", start: "15:00" }
            ]
        }
    })

    const res = OpheliaParse.parseResponse(raw, [], "2026-04-01")
    assert.equal(res.kind, "planner")
    assert.equal(res.planner.projects.length, 1)
    assert.deepEqual([...res.planner.projects[0].milestones], ["Lexer", "Parser"])
    assert.equal(res.planner.projects[0].pin, true)
    assert.equal(res.planner.tasks.length, 2)
    // Unscheduled project task defaults to undated backlog ("")
    assert.equal(res.planner.tasks[0].due, "")
    assert.equal(res.planner.tasks[0].text, "Implement tokenizer p1 =60m +rust")
    assert.deepEqual([...res.planner.tasks[0].subtasks], ["Token enum", "Unit tests 0/5"])
    // Explicit due preserved
    assert.equal(res.planner.tasks[1].due, "2026-04-02")
    // Event missing end defaults to +60m
    assert.equal(res.planner.events.length, 1)
    assert.equal(res.planner.events[0].start, "15:00")
    assert.equal(res.planner.events[0].end, "16:00")

    // Legacy `kind: "todo"` transparently normalizes into `kind: "planner"`
    const legacyRes = OpheliaParse.parseResponse(JSON.stringify({
        kind: "todo",
        summary: "Add groceries",
        todos: [{ due: "2026-04-02", text: "Buy coffee p2" }]
    }), [], "2026-04-01")
    assert.equal(legacyRes.kind, "planner")
    assert.equal(legacyRes.planner.tasks.length, 1)
    assert.equal(legacyRes.planner.tasks[0].text, "Buy coffee p2")
    assert.equal(legacyRes.planner.tasks[0].due, "2026-04-02")
})

test("applyBatchToState commits projects, milestones, tasks, subtasks, events, and supports exact rollback", () => {
    const initial = Core.emptyState()
    const snapshot = JSON.stringify(initial)

    const parsed = OpheliaParse.parseResponse(JSON.stringify({
        kind: "planner",
        planner: {
            projects: [
                {
                    name: "Compiler Lab",
                    targetDate: "2026-06-01",
                    mode: "hours",
                    metricTarget: 30,
                    pin: true,
                    milestones: ["Lexer", "Parser"]
                }
            ],
            tasks: [
                {
                    text: "Implement tokenizer p1 =60m +rust",
                    project: "Compiler Lab",
                    milestone: "Lexer",
                    subtasks: ["Token enum", "Tests 0/5"]
                },
                {
                    text: "Write grammar",
                    project: "Compiler Lab",
                    milestone: "AST" // new milestone auto-created on matched project
                }
            ],
            events: [
                { title: "TA Office Hours", date: "2026-04-03", start: "15:00", end: "16:30" }
            ]
        }
    }), [], "2026-04-01")

    const state = Core.deepClone(initial)
    const outcome = Core.applyBatchToState(state, parsed.planner, "2026-04-01")
    assert.equal(outcome.ok, true)
    assert.equal(outcome.primaryTab, "projects")
    assert.equal(outcome.counts.projects, 1)
    assert.equal(outcome.counts.milestones, 3) // Lexer, Parser, AST
    assert.equal(outcome.counts.tasks, 2)
    assert.equal(outcome.counts.events, 1)

    const proj = state.projects[0]
    assert.equal(proj.name, "Compiler Lab")
    assert.equal(state.ui.pinnedGoalKey, "project:" + proj.id)
    assert.equal(proj.milestones.length, 3)
    assert.equal(state.tasks[0].projectId, proj.id)
    assert.equal(state.tasks[0].milestoneId, proj.milestones[0].id)
    assert.equal(state.tasks[0].priority, 1)
    assert.equal(state.tasks[0].estimate, 60)
    assert.deepEqual([...state.tasks[0].tags], ["rust"])
    assert.equal(state.tasks[0].subtasks.length, 2)
    assert.equal(state.tasks[0].subtasks[1].countTotal, 5)

    // Reusing exact project name merges milestones; distinct substring name ("Lab") creates a separate project
    const second = Core.applyBatchToState(state, {
        projects: [
            { name: "compiler-lab", milestones: ["Lexer", "Codegen"] },
            { name: "Lab", milestones: ["Setup"] }
        ],
        tasks: [],
        events: []
    }, "2026-04-01")
    assert.equal(second.ok, true)
    assert.equal(state.projects.length, 2)
    assert.equal(state.projects[0].milestones.length, 4) // Lexer, Parser, AST, Codegen
    assert.equal(state.projects[1].name, "Lab")

    // Exact snapshot restore
    const restored = Core.normalizeState(JSON.parse(snapshot))
    assert.equal(restored.projects.length, 0)
    assert.equal(restored.tasks.length, 0)
    assert.equal(restored.events.length, 0)
})

test("formatTurnForContext and notifyBody summarize planner turns cleanly", () => {
    const res = OpheliaParse.parseResponse(JSON.stringify({
        kind: "planner",
        summary: "Plan Physics",
        planner: {
            projects: [{ name: "Physics Final" }],
            tasks: [{ text: "Review kinematics", due: "2026-04-02" }],
            events: [{ title: "Midterm", date: "2026-04-10", start: "09:00", end: "11:00" }]
        }
    }), [], "2026-04-01")

    const turnTxt = OpheliaParse.formatTurnForContext({ prompt: "plan physics", result: res })
    assert.match(turnTxt, /Projects: Physics Final/)
    assert.match(turnTxt, /Tasks: Review kinematics/)
    assert.match(turnTxt, /Events: Midterm \(2026-04-10 09:00\)/)

    const body = OpheliaParse.notifyBody(res)
    assert.match(body, /• Project: Physics Final/)
    assert.match(body, /• Review kinematics/)
    assert.match(body, /• 09:00 Midterm/)
})

test("Ophelia context, parser, and batch apply handle Goals and Habits end-to-end", () => {
    const st = Core.normalizeState({
        projects: [{ id: "p1", name: "Thesis", mode: "tasks" }],
        goals: [
            { id: "g1", name: "Read 24 Books", kind: "numeric", current: 6, target: 24, unit: "books", targetDate: "2026-12-31" },
            { id: "g_arch", name: "Old Goal", kind: "numeric", current: 1, target: 5, archived: true }
        ],
        habits: [
            { id: "h1", name: "Meditate", targetPerWeek: 7, dates: ["2026-03-31", "2026-04-01"] },
            { id: "h2", name: "Gym", targetPerWeek: 4, dates: [] }
        ]
    })

    const ctx = OpheliaParse.formatStudyContext({ plannerState: st, today: "2026-04-01" })
    assert.match(ctx, /Active Goals:/)
    assert.match(ctx, /Read 24 Books \(numeric; 6\/24 books; target 2026-12-31\)/)
    assert.doesNotMatch(ctx, /Old Goal/)
    assert.match(ctx, /Active Habits:/)
    assert.match(ctx, /Meditate \(done today; daily; streak 2d\)/)
    assert.match(ctx, /Gym \(pending today; 4\/w\)/)

    // Parse response creating a new habit, a linked goal, and updating an existing numeric goal
    const parsed = OpheliaParse.parseResponse(JSON.stringify({
        kind: "planner",
        summary: "Track reading & fitness",
        planner: {
            habits: [
                { name: "Run 5k", targetPerWeek: 3, doneToday: true },
                { name: "Gym", doneToday: true }
            ],
            goals: [
                { name: "Read 24 Books", kind: "numeric", current: 8, target: 24, unit: "books" },
                { name: "Healthy Year", kind: "linked", projects: ["Thesis"], habits: ["Run 5k", "Meditate"], pin: true },
                { name: "Birthday", targetDate: "09-14" }
            ]
        }
    }), [], "2026-04-01")

    assert.equal(parsed.kind, "planner")
    assert.equal(parsed.planner.habits.length, 2)
    assert.equal(parsed.planner.goals.length, 3)
    assert.equal(parsed.planner.goals[2].kind, "countdown")
    assert.equal(parsed.planner.goals[2].yearly, true)
    assert.equal(parsed.planner.goals[2].targetDate, "09-14")

    const snap = JSON.stringify(st)
    const next = Core.deepClone(st)
    const outcome = Core.applyBatchToState(next, parsed.planner, "2026-04-01")
    assert.equal(outcome.ok, true)
    assert.equal(outcome.primaryTab, "goals")
    assert.ok(outcome.primaryGoalId !== "")
    assert.equal(outcome.counts.habits, 2)
    assert.equal(outcome.counts.goals, 3)

    // Existing "Gym" ticked today; new "Run 5k" created & ticked today
    const gym = next.habits.find(h => h.name === "Gym")
    const run = next.habits.find(h => h.name === "Run 5k")
    assert.ok(gym.dates.includes("2026-04-01"))
    assert.ok(run && run.targetPerWeek === 3 && run.dates.includes("2026-04-01"))

    // Existing numeric goal updated to 8; new linked goal links both Thesis & habits and is pinned
    const books = next.goals.find(g => g.name === "Read 24 Books")
    const healthy = next.goals.find(g => g.name === "Healthy Year")
    assert.equal(books.current, 8)
    assert.deepEqual([...healthy.projectIds], ["p1"])
    assert.equal(healthy.habitIds.length, 2)
    assert.equal(next.ui.pinnedGoalKey, "goal:" + healthy.id)

    // Turn summary & notification body include Goals and Habits
    const turnTxt = OpheliaParse.formatTurnForContext({ prompt: "track goals", result: parsed })
    assert.match(turnTxt, /Goals: Read 24 Books, Healthy Year, Birthday/)
    assert.match(turnTxt, /Habits: Run 5k, Gym/)
    const notif = OpheliaParse.notifyBody(parsed)
    assert.match(notif, /• Goal: Read 24 Books/)
    assert.match(notif, /• Habit: Run 5k/)

    // Snapshot rollback restores exact prior state
    const restored = Core.normalizeState(JSON.parse(snap))
    assert.equal(restored.goals.length, 2)
    assert.equal(restored.goals[0].current, 6)
    assert.equal(restored.habits.length, 2)
})

test("defaultCommandPolicyText requires confirmation for herdr-task report and gates chains/pipes", () => {
    const policyText = OpheliaParse.defaultCommandPolicyText()
    assert.doesNotMatch(policyText, /^\+ .*herdr-task report$/m)

    const policy = OpheliaParse.parseCommandPolicy(policyText)
    assert.equal(
        OpheliaParse.evaluateCommandPolicy('herdr-task report --repo quickshell --from ophelia "Blur flicker at 0:04"', policy).decision,
        "confirm"
    )
    assert.equal(
        OpheliaParse.evaluateCommandPolicy('/home/waltz/.local/bin/herdr-task report --repo quickshell --from ophelia "Thumb pop-in"', policy).decision,
        "confirm"
    )
    assert.equal(
        OpheliaParse.evaluateCommandPolicy('ls ~/Projects && rm -rf /tmp/x', policy).decision,
        "confirm"
    )
    assert.equal(
        OpheliaParse.evaluateCommandPolicy('ls ~/Projects | cat', policy).decision,
        "confirm"
    )
    assert.equal(
        OpheliaParse.evaluateCommandPolicy('git status', policy).decision,
        "allow"
    )
})

test("buildPrompt includes Lead/worker workflow and herdr-task report guidance", () => {
    const prompt = OpheliaParse.buildPrompt("report this animation bug to the lead agent", {})
    assert.match(prompt, /Herdr \(`hc`\) Lead \+ warm-worker workflow/)
    assert.match(prompt, /~\/Projects\/tasks\/<repo>\//)
    assert.match(prompt, /\/home\/waltz\/\.local\/bin\/herdr-task report --repo quickshell --from ophelia/)
    assert.match(prompt, /hc send/)
})

test("buildPrompt allows web search only and buildAgyArgs pins non-auto plan mode", () => {
    const plainPrompt = OpheliaParse.buildPrompt("what is the latest bubblewrap version?", {})
    assert.match(plainPrompt, /search_web/)
    assert.match(plainPrompt, /Do NOT read URLs directly/)
    assert.match(plainPrompt, /do NOT run commands/i)

    const mediaPrompt = OpheliaParse.buildPrompt("describe this image", { screenImage: "/tmp/ophelia-screen-1.png" })
    assert.match(mediaPrompt, /read_file/)
    assert.match(mediaPrompt, /\/tmp\/ophelia-screen-1\.png/)
    assert.match(mediaPrompt, /search_web/)

    const args = OpheliaParse.buildAgyArgs("hello", "Gemini Helium (Low)")
    assert.equal(args[0], "agy")
    assert.ok(args.includes("--mode"))
    assert.equal(args[args.indexOf("--mode") + 1], "plan")
    assert.ok(args.includes("--settings"))
    const settingsObj = JSON.parse(args[args.indexOf("--settings") + 1])
    assert.equal(settingsObj.allowNonWorkspaceAccess, false)
    assert.deepEqual(settingsObj.permissions.allow, [])
    assert.equal(args[args.indexOf("--model") + 1], "Gemini Helium (Low)")
})

console.log(`\nAll ${passed} Ophelia ↔ Planner test suites passed!`)
