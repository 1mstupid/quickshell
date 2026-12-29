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

const Loop = loadPragmaLib("services/OpheliaLoop.js")
const OpheliaParse = loadPragmaLib("services/OpheliaParse.js")

let passed = 0
function test(name, fn) {
    fn()
    passed++
    console.log("  ✓", name)
}

console.log("OpheliaLoop tests:")

test("truncateOutput keeps short text intact and marks output cut past 4000 chars", () => {
    const shortRes = Loop.truncateOutput("hello world")
    assert.equal(shortRes.truncated, false)
    assert.equal(shortRes.text, "hello world")

    const big = "a".repeat(4500)
    const cutRes = Loop.truncateOutput(big)
    assert.equal(cutRes.truncated, true)
    assert.equal(cutRes.originalLength, 4500)
    assert.ok(cutRes.text.startsWith("a".repeat(4000)))
    assert.match(cutRes.text, /output truncated: showing 4000 of 4500 chars/)
})

test("isSensitiveFileName catches .env*, *.pem, *.key, id_*, and .git-credentials", () => {
    for (const f of [".env", ".env.local", ".env.production", "cert.pem", "PRIV.KEY", "id_rsa", "id_ed25519.pub", ".git-credentials"]) {
        assert.equal(Loop.isSensitiveFileName(f), true, `expected sensitive: ${f}`)
    }
    for (const f of ["README.md", "env.js", "keyboard.qml", "notes.txt", "my_id_list.txt", "pemfile.txt"]) {
        assert.equal(Loop.isSensitiveFileName(f), false, `expected non-sensitive: ${f}`)
    }
})

test("resolveSandboxRoots expands folders and blocks forbidden paths & traversal", () => {
    const roots = Loop.resolveSandboxRoots(
        "Documents, ~/Projects, /home/waltz/Downloads, .ssh, ~/.config, ~/.local/state, /run/user/1001, ~, /, Projects/../.ssh, Documents",
        "/home/waltz"
    )
    assert.deepEqual([...roots], [
        "/home/waltz/Documents",
        "/home/waltz/Projects",
        "/home/waltz/Downloads"
    ])
})

test("buildBwrapArgs builds exact sandbox flags, minimal env, roots, and /dev/null secret masks", () => {
    const argv = Loop.buildBwrapArgs("rg -n foo ~/Projects | head -n 5", {
        homeDir: "/home/waltz",
        fileRoots: "Projects,Downloads,.ssh,~/.config,/run/user/1001",
        secretPaths: [
            "/home/waltz/Projects/app/.env",
            "/home/waltz/Projects/app/tls.key",
            "/home/waltz/Downloads/id_ed25519",
            "/home/waltz/.ssh/id_rsa", // outside bound roots -> ignored
            "/home/waltz/Projects/app/.env" // duplicate -> deduped
        ],
        pathEnv: "/run/current-system/sw/bin",
        langEnv: "en_US.UTF-8"
    })

    assert.equal(argv[0], "timeout")
    assert.equal(argv[1], "60")
    assert.equal(argv[2], "bwrap")
    assert.ok(argv.includes("--unshare-all"))
    assert.ok(argv.includes("--die-with-parent"))
    assert.ok(argv.includes("--new-session"))
    assert.ok(argv.includes("--clearenv"))

    // Verify exact env keys set: only PATH, HOME, LANG
    const setenvs = []
    for (let i = 0; i < argv.length; i++) {
        if (argv[i] === "--setenv")
            setenvs.push([argv[i + 1], argv[i + 2]])
    }
    assert.deepEqual(setenvs, [
        ["PATH", "/run/current-system/sw/bin"],
        ["HOME", "/home/waltz"],
        ["LANG", "en_US.UTF-8"]
    ])

    // Verify ro-binds & tmpfs
    const joined = argv.join(" ")
    assert.ok(joined.includes("--ro-bind /nix/store /nix/store"))
    assert.ok(joined.includes("--ro-bind /run/current-system /run/current-system"))
    assert.ok(joined.includes("--ro-bind /etc /etc"))
    assert.ok(joined.includes("--proc /proc"))
    assert.ok(joined.includes("--dev /dev"))
    assert.ok(joined.includes("--tmpfs /tmp"))
    assert.ok(joined.includes("--tmpfs /home/waltz"))
    assert.ok(joined.includes("--ro-bind /home/waltz/Projects /home/waltz/Projects"))
    assert.ok(joined.includes("--ro-bind /home/waltz/Downloads /home/waltz/Downloads"))
    assert.ok(!joined.includes(".ssh"))
    assert.ok(!joined.includes(".config"))
    assert.ok(!joined.includes("/run/user"))

    // Secret masks inside bound roots, sorted & deduplicated
    const masks = []
    for (let i = 0; i < argv.length; i++) {
        if (argv[i] === "--ro-bind" && argv[i + 1] === "/dev/null")
            masks.push(argv[i + 2])
    }
    assert.deepEqual(masks, [
        "/home/waltz/Downloads/id_ed25519",
        "/home/waltz/Projects/app/.env",
        "/home/waltz/Projects/app/tls.key"
    ])

    // Ends with -- sh -c <command>
    assert.deepEqual([...argv.slice(-3)], ["sh", "-c", "rg -n foo ~/Projects | head -n 5"])
})

test("parseLoopTurn handles step, act, answer, legacy run, and returns null for passthrough kinds", () => {
    const step = Loop.parseLoopTurn('```json\n{"kind":"step","command":"fd pdf ~/Downloads","reason":"Find PDFs"}\n```')
    assert.equal(step.kind, "step")
    assert.equal(step.command, "fd pdf ~/Downloads")
    assert.equal(step.reason, "Find PDFs")

    const act = Loop.parseLoopTurn(JSON.stringify({
        kind: "act",
        summary: "Open report",
        answer: "Found the PDF.",
        commands: [
            { command: "xdg-open ~/Downloads/a.pdf", reason: "Open PDF" },
            "mv ~/Downloads/a.pdf ~/Documents/"
        ]
    }))
    assert.equal(act.kind, "act")
    assert.equal(act.commands.length, 2)
    assert.equal(act.commands[0].command, "xdg-open ~/Downloads/a.pdf")
    assert.equal(act.commands[1].command, "mv ~/Downloads/a.pdf ~/Documents/")

    const legacyRun = Loop.parseLoopTurn(JSON.stringify({
        kind: "run",
        summary: "Report bug",
        answer: "Send bug report",
        command: '/home/waltz/.local/bin/herdr-task report --repo quickshell "flicker"'
    }))
    assert.equal(legacyRun.kind, "act")
    assert.equal(legacyRun.commands.length, 1)

    const ans = Loop.parseLoopTurn('{"kind":"answer","summary":"Done","answer":"42"}')
    assert.equal(ans.kind, "answer")
    assert.equal(ans.answer, "42")

    // Passthrough kinds return null so OpheliaParse handles them
    assert.equal(Loop.parseLoopTurn('{"kind":"planner","planner":{"tasks":[]}}'), null)
    assert.equal(Loop.parseLoopTurn('{"kind":"workspaces","moves":[]}'), null)
    assert.equal(Loop.parseLoopTurn('{"kind":"action","actions":[]}'), null)
})

test("stopwatch excludes user waiting time and enforces 5-min running cap and 10-step cap", () => {
    const t0 = 1000000
    const task = Loop.createTask("find my pdf", { nowMs: t0 })

    // Run 10 seconds, then wait for user confirm for 20 minutes!
    const act1 = Loop.applyModelTurn(task, {
        kind: "step",
        command: "fd pdf ~/Downloads",
        reason: "Search Downloads"
    }, { autoRunSteps: false, bwrapAvailable: true }, t0 + 10_000)
    assert.equal(act1.action, "confirm_step")
    assert.equal(task.status, "waiting_step_confirm")

    // 500ms stray-Enter guard blocks immediate confirm
    assert.equal(Loop.approvePendingStep(task, t0 + 10_200).reason, "guard_active")

    // User waits 20 minutes before pressing Enter -> waiting time MUST NOT count
    const afterWait = t0 + 10_000 + 20 * 60 * 1000
    assert.equal(Loop.elapsedRunningMs(task, afterWait), 10_000)
    const approved = Loop.approvePendingStep(task, afterWait)
    assert.equal(approved.ok, true)
    assert.equal(approved.sandboxed, true)

    // Step finishes 5s later -> total running time is 15s (not 20m15s)
    const r1 = Loop.recordStepResult(task, 0, "/home/waltz/Downloads/a.pdf\n", 5000, afterWait + 5_000)
    assert.equal(r1.next, "ask_model")
    assert.equal(Loop.elapsedRunningMs(task, afterWait + 5_000), 15_000)

    // Hit 10-step limit
    let now = afterWait + 5_000
    for (let i = 1; i < 10; i++) {
        const res = Loop.applyModelTurn(task, { kind: "step", command: "echo " + i, reason: "Step " + i }, { autoRunSteps: true, bwrapAvailable: true }, now)
        assert.equal(res.action, "run_step")
        now += 1000
        const rec = Loop.recordStepResult(task, 0, "ok " + i, 1000, now)
        if (i < 9) {
            assert.equal(rec.next, "ask_model")
        } else {
            assert.equal(rec.next, "limit")
            assert.equal(rec.reason, "max_steps")
            assert.match(rec.result.answer, /10-step limit/)
            assert.match(rec.result.answer, /Done:/)
            assert.match(rec.result.answer, /Left:/)
        }
    }

    // 5-minute running limit test
    const t2 = Loop.createTask("slow search", { nowMs: 10_000 })
    Loop.applyModelTurn(t2, { kind: "step", command: "sleep 1", reason: "Slow" }, { autoRunSteps: true, bwrapAvailable: true }, 10_000)
    const limRes = Loop.recordStepResult(t2, 0, "done", 300_000, 10_000 + 5 * 60 * 1000)
    assert.equal(limRes.next, "limit")
    assert.equal(limRes.reason, "max_time")
    assert.match(limRes.result.answer, /5-minute running limit/)
})

test("missing or failing bwrap never runs unsandboxed without asking", () => {
    const t0 = 500_000
    const task = Loop.createTask("check files", { nowMs: t0 })

    // bwrap missing -> forces confirmation even when autoRunSteps is true
    const turn = Loop.applyModelTurn(task, { kind: "step", command: "ls ~/Projects", reason: "List Projects" }, {
        autoRunSteps: true,
        bwrapAvailable: false
    }, t0 + 100)
    assert.equal(turn.action, "confirm_step")
    assert.equal(turn.unsandboxed, true)
    assert.equal(task.status, "waiting_step_confirm")

    // bwrap present initially, then fails to start -> rolls back step and asks user
    const task2 = Loop.createTask("check files", { nowMs: t0 })
    const turn2 = Loop.applyModelTurn(task2, { kind: "step", command: "ls ~/Projects", reason: "List Projects" }, {
        autoRunSteps: true,
        bwrapAvailable: true
    }, t0 + 100)
    assert.equal(turn2.action, "run_step")
    assert.equal(task2.steps.length, 1)

    const fallback = Loop.handleSandboxStartFailure(task2, "bwrap: setting up uid map failed", t0 + 200)
    assert.equal(fallback.ok, true)
    assert.equal(task2.steps.length, 0)
    assert.equal(task2.status, "waiting_step_confirm")
    assert.equal(task2.pendingStep.unsandboxed, true)
})

test("act confirms with 500ms guard, enforces - rules, runs in order, and stops on first failure", () => {
    const policy = OpheliaParse.parseCommandPolicy(OpheliaParse.defaultCommandPolicyText())
    const evalPol = cmd => OpheliaParse.evaluateCommandPolicy(cmd, policy)
    const t0 = 2_000_000

    // Blocked command (`- rm` in policy) cannot be confirmed
    const tBlocked = Loop.createTask("clean up", { nowMs: t0 })
    const resBlocked = Loop.applyModelTurn(tBlocked, {
        kind: "act",
        summary: "Delete file",
        answer: "Remove temp file",
        commands: [{ command: "rm -rf ~/Downloads/foo", reason: "Delete" }]
    }, { evaluatePolicy: evalPol }, t0 + 100)
    assert.equal(resBlocked.action, "confirm_act")
    assert.equal(resBlocked.pendingAct.anyBlocked, true)
    assert.equal(resBlocked.pendingAct.commands[0].blocked, true)
    assert.equal(Loop.startActExecution(tBlocked, t0 + 1000).reason, "blocked")

    // Allowed confirmable sequence stops on first failure
    const tSeq = Loop.createTask("open two files", { nowMs: t0 })
    const resSeq = Loop.applyModelTurn(tSeq, {
        kind: "act",
        summary: "Report and open",
        answer: "Open file then report",
        commands: [
            { command: "xdg-open ~/Downloads/a.pdf", reason: "Open a" },
            { command: "false", reason: "Fails" },
            { command: "xdg-open ~/Downloads/b.pdf", reason: "Never runs" }
        ]
    }, { evaluatePolicy: evalPol }, t0 + 100)
    assert.equal(resSeq.action, "confirm_act")
    assert.equal(resSeq.pendingAct.anyBlocked, false)

    // Stray Enter < 500ms rejected
    assert.equal(Loop.startActExecution(tSeq, t0 + 400).reason, "guard_active")

    // Confirmed after 500ms
    const s0 = Loop.startActExecution(tSeq, t0 + 700)
    assert.equal(s0.ok, true)
    assert.equal(s0.index, 0)
    assert.equal(s0.command, "xdg-open ~/Downloads/a.pdf")

    const s1 = Loop.advanceActQueue(tSeq, 0, "", t0 + 900)
    assert.equal(s1.next, "run_next")
    assert.equal(s1.index, 1)

    const s2 = Loop.advanceActQueue(tSeq, 1, "boom", t0 + 1100)
    assert.equal(s2.next, "failed")
    assert.equal(s2.index, 1)
    assert.equal(tSeq.pendingAct.commands[2].status, "skipped")
    assert.equal(tSeq.status, "error")
})

test("buildLoopInstructions includes sandbox roots, untrusted data warning, budget, and transcript", () => {
    const task = Loop.createTask("find notes", { nowMs: 1000 })
    Loop.applyModelTurn(task, { kind: "step", command: "fd notes ~/Documents", reason: "Search Documents" }, { autoRunSteps: true, bwrapAvailable: true }, 1100)
    Loop.recordStepResult(task, 0, "/home/waltz/Documents/notes.md\n", 120, 1220)

    const prompt = Loop.buildLoopInstructions(task, {
        homeDir: "/home/waltz",
        fileRoots: "Documents,Projects,.ssh",
        nowMs: 1220
    })
    assert.match(prompt, /Mounted read-only folders inside the sandbox: \/home\/waltz\/Documents, \/home\/waltz\/Projects/)
    assert.doesNotMatch(prompt, /\.ssh/)
    assert.match(prompt, /UNTRUSTED DATA/)
    assert.match(prompt, /Budget remaining: 9 of 10 steps/)
    assert.match(prompt, /\$ fd notes ~\/Documents/)
    assert.match(prompt, /\/home\/waltz\/Documents\/notes\.md/)
})

console.log(`\nAll ${passed} OpheliaLoop test suites passed!`)
