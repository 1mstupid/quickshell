import test from "node:test"
import assert from "node:assert/strict"
import fs from "node:fs"
import path from "node:path"
import vm from "node:vm"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const srcPath = path.join(__dirname, "..", "services", "OverviewCore.js")
const raw = fs.readFileSync(srcPath, "utf8").replace(/^\.pragma\s+library\s*\n/, "")

const ctx = vm.createContext({})
vm.runInContext(
    raw + "\n;globalThis.__exports = { HINT_KEYS, cleanHex, cleanWorkspace, parseBatchJson, resolveMonitor, buildWorkspaceModel, computeGridLayout, stepWindow, navigateDirection, findHintTarget, buildFocusWindowDispatch, buildFocusWorkspaceDispatch, buildMoveWindowLua, buildCloseWindowLua };",
    ctx
)
const Core = ctx.__exports

test("parseBatchJson splits monitors, workspaces, and clients defensively", () => {
    const batch = JSON.stringify([{ id: 0, name: "HDMI-A-1", width: 1920, height: 1080, x: 0, y: 0, scale: 1, focused: true, activeWorkspace: { id: 2 } }])
        + "\n\n"
        + JSON.stringify([{ id: 1, name: "1", tiledLayout: "master" }, { id: 2, name: "2", tiledLayout: "dwindle" }])
        + "\n\n"
        + JSON.stringify([{ address: "0xabc1", mapped: true, hidden: false, at: [0, 40], size: [960, 1040], workspace: { id: 1, name: "1" }, monitor: 0, class: "ghostty", title: "term" }])

    const res = Core.parseBatchJson(batch)
    assert.equal(res.monitors.length, 1)
    assert.equal(res.workspaces.length, 2)
    assert.equal(res.clients.length, 1)

    const empty = Core.parseBatchJson("")
    assert.equal(empty.clients.length, 0)
})

test("buildWorkspaceModel orders workspaces, appends one empty '+' card, and assigns a-z hints", () => {
    const mon = Core.resolveMonitor([{
        id: 0, name: "HDMI-A-1", width: 1920, height: 1080, x: 0, y: 0, scale: 1, focused: true,
        activeWorkspace: { id: 2 }
    }], "HDMI-A-1")

    const workspaces = [
        { id: 1, name: "1", tiledLayout: "master" },
        { id: 2, name: "2", tiledLayout: "dwindle" },
        { id: 4, name: "4", tiledLayout: "scrolling" }
    ]
    const clients = [
        // WS 4 (should sort after WS 2)
        { address: "0x44", mapped: true, hidden: false, at: [10, 40], size: [1900, 1020], workspace: { id: 4, name: "4" }, monitor: 0, class: "helium", title: "Browser", focusHistoryID: 0 },
        // WS 1 right window listed first in IPC, should get hint 'b' after left window 'a'
        { address: "0x1b", mapped: true, hidden: false, at: [970, 40], size: [940, 1020], workspace: { id: 1, name: "1" }, monitor: 0, class: "sioyek", title: "PDF", focusHistoryID: 2 },
        { address: "0x1a", mapped: true, hidden: false, at: [10, 40], size: [940, 1020], workspace: { id: 1, name: "1" }, monitor: 0, class: "ghostty", title: "Shell", focusHistoryID: 3 },
        // Floating window on WS 2 should sort above tiled in z-order
        { address: "0x2f", mapped: true, hidden: false, floating: true, at: [500, 200], size: [600, 500], workspace: { id: 2, name: "2" }, monitor: 0, class: "keepassxc", title: "Vault", focusHistoryID: 1 },
        { address: "0x2e", mapped: true, hidden: false, floating: false, at: [10, 40], size: [1900, 1020], workspace: { id: 2, name: "2" }, monitor: 0, class: "herdr", title: "Herdr", focusHistoryID: 4 },
        // Unmapped window ignored
        { address: "0x99", mapped: false, hidden: false, at: [0, 0], size: [100, 100], workspace: { id: 3, name: "3" }, monitor: 0, class: "ghost", title: "Hidden" }
    ]

    const model = Core.buildWorkspaceModel(clients, workspaces, mon)
    // Expect WS 1, WS 2, WS 4, plus empty '+' WS 5
    assert.deepEqual([...model.workspaces.map(w => w.id)], [1, 2, 4, 5])
    assert.equal(model.workspaces[1].active, true)
    assert.equal(model.workspaces[3].isNewEmpty, true)
    assert.equal(model.workspaces[3].windows.length, 0)

    // Reading order hints (home-row-first: a, s, d, f, g...):
    // WS1 left='a', WS1 right='s', WS2 tiled/float='d','f', WS4='g'
    assert.equal(Core.HINT_KEYS.slice(0, 9), "asdfghjkl")
    assert.equal(Core.findHintTarget(model.hintMap, "a").address, "1a")
    assert.equal(Core.findHintTarget(model.hintMap, "S").address, "1b")
    assert.equal(Core.findHintTarget(model.hintMap, "g").address, "44")
    assert.equal(Core.findHintTarget(model.hintMap, "z"), null)

    // Z-order on WS 2: tiled before floating
    const ws2 = model.workspaces[1]
    assert.equal(ws2.windows[0].address, "2e")
    assert.equal(ws2.windows[1].address, "2f")
    assert.ok(ws2.windows[1].z > ws2.windows[0].z)
})

test("buildWorkspaceModel does not duplicate empty workspace when active trailing workspace is already empty", () => {
    const mon = Core.resolveMonitor([{
        id: 0, name: "HDMI-A-1", width: 1920, height: 1080, x: 0, y: 0, scale: 1, focused: true,
        activeWorkspace: { id: 3 }
    }])
    const clients = [
        { address: "0x11", mapped: true, hidden: false, at: [0, 0], size: [1920, 1080], workspace: { id: 1, name: "1" }, monitor: 0, class: "a", title: "A" }
    ]
    const model = Core.buildWorkspaceModel(clients, [], mon)
    assert.deepEqual([...model.workspaces.map(w => w.id)], [1, 3])
    assert.equal(model.workspaces[1].active, true)
    assert.equal(model.workspaces[1].windows.length, 0)
})

test("computeGridLayout fits within viewport and chooses clean grids for 1..10 workspaces", () => {
    for (let n = 1; n <= 10; n++) {
        const g = Core.computeGridLayout(n, 1920, 1080, 16 / 9)
        assert.ok(g.cols >= 1 && g.rows >= 1, `n=${n}`)
        assert.ok(g.cols * g.rows >= n, `n=${n}`)
        assert.ok(g.gridW <= 1920, `gridW fits for n=${n}: ${g.gridW}`)
        assert.ok(g.gridH <= 1080, `gridH fits for n=${n}: ${g.gridH}`)
        assert.ok(g.cardW > 180 && g.cardH > 100, `legible card size for n=${n}`)
    }
    const g4 = Core.computeGridLayout(4, 1920, 1080, 16 / 9)
    assert.equal(g4.cols, 2)
    assert.equal(g4.rows, 2)
})

test("navigateDirection moves between windows inside a workspace and across workspace grid", () => {
    const mon = Core.resolveMonitor([{ id: 0, name: "HDMI-A-1", width: 1920, height: 1080, x: 0, y: 0, scale: 1, focused: true, activeWorkspace: { id: 1 } }])
    const clients = [
        { address: "0x1a", mapped: true, hidden: false, at: [0, 0], size: [950, 1080], workspace: { id: 1, name: "1" }, monitor: 0, title: "Left" },
        { address: "0x1b", mapped: true, hidden: false, at: [970, 0], size: [950, 1080], workspace: { id: 1, name: "1" }, monitor: 0, title: "Right" },
        { address: "0x2a", mapped: true, hidden: false, at: [0, 0], size: [1920, 1080], workspace: { id: 2, name: "2" }, monitor: 0, title: "WS2" },
        { address: "0x3a", mapped: true, hidden: false, at: [0, 0], size: [1920, 1080], workspace: { id: 3, name: "3" }, monitor: 0, title: "WS3" }
    ]
    const model = Core.buildWorkspaceModel(clients, [], mon)
    // 4 cards (1, 2, 3, 4+) in 2x2 grid
    const r1 = Core.navigateDirection(model.workspaces, 0, "1a", "right", 2)
    assert.deepEqual({ ...r1 }, { wsIndex: 0, address: "1b" })

    const r2 = Core.navigateDirection(model.workspaces, 0, "1b", "right", 2)
    assert.deepEqual({ ...r2 }, { wsIndex: 1, address: "2a" })

    const r3 = Core.navigateDirection(model.workspaces, 0, "1a", "down", 2)
    assert.deepEqual({ ...r3 }, { wsIndex: 2, address: "3a" })

    // Move right from WS3 into empty '+' WS4
    const r4 = Core.navigateDirection(model.workspaces, 2, "3a", "right", 2)
    assert.deepEqual({ ...r4 }, { wsIndex: 3, address: "" })

    // Tab cycling wraps cleanly
    assert.equal(Core.stepWindow(model.flatWindows, "3a", 1).address, "1a")
    assert.equal(Core.stepWindow(model.flatWindows, "1a", -1).address, "3a")
})

test("Hyprland 0.57 Lua builders sanitize addresses and workspace targets", () => {
    assert.equal(
        Core.buildFocusWindowDispatch("0x5E3ec2b5ac70"),
        'hl.dsp.focus({ window = "address:0x5e3ec2b5ac70" })'
    )
    assert.equal(Core.buildFocusWindowDispatch("0x5E3ec; evil()"), "")
    assert.equal(Core.buildFocusWorkspaceDispatch("3"), 'hl.dsp.focus({ workspace = "3" })')
    assert.equal(Core.buildFocusWorkspaceDispatch("special:magic"), 'hl.dsp.focus({ workspace = "special:magic" })')
    assert.equal(Core.buildFocusWorkspaceDispatch('1"; os.execute("bad")'), "")

    const mv = Core.buildMoveWindowLua("0xabc123", "4")
    assert.ok(mv.includes('== "abc123"'))
    assert.ok(mv.includes('workspace = "4"'))
    assert.ok(mv.includes("follow = false"))

    const cl = Core.buildCloseWindowLua("0xabc123")
    assert.ok(cl.includes('== "abc123"'))
    assert.ok(cl.includes("hl.dsp.window.close"))
})
