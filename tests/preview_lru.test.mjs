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

const Lru = loadPragmaLib("services/PreviewLru.js")

let passed = 0
function test(name, fn) {
    fn()
    passed++
    console.log("  ✓", name)
}

console.log("PreviewLru tests:")

test("create initializes fixed-length empty slots and clamps capacity", () => {
    const def = Lru.create()
    assert.equal(def.capacity, Lru.DEFAULT_CAPACITY)
    assert.equal(Lru.slotKeys(def).length, Lru.DEFAULT_CAPACITY)
    assert.deepEqual([...Lru.keys(def)], [])

    const small = Lru.create(4)
    assert.equal(small.capacity, 4)
    assert.deepEqual([...Lru.slotKeys(small)], ["", "", "", ""])

    const invalid = Lru.create(0)
    assert.equal(invalid.capacity, Lru.DEFAULT_CAPACITY)
})

test("touch preserves slot indices on hits and evicts LRU on overflow", () => {
    const c = Lru.create(3)
    const rA = Lru.touch(c, "/w/a.png")
    const rB = Lru.touch(c, "/w/b.png")
    const rC = Lru.touch(c, "/w/c.png")
    assert.deepEqual([rA.index, rB.index, rC.index], [0, 1, 2])
    assert.equal(rA.hit, false)
    assert.equal(rC.evicted, "")

    // Promote A so B becomes least-recently-used; A must stay in slot 0.
    const rA2 = Lru.touch(c, "/w/a.png")
    assert.equal(rA2.hit, true)
    assert.equal(rA2.index, 0)
    assert.deepEqual([...Lru.keys(c)], ["/w/a.png", "/w/c.png", "/w/b.png"])

    // Inserting D evicts B (slot 1) without disturbing slots 0 or 2.
    const rD = Lru.touch(c, "/w/d.png")
    assert.equal(rD.hit, false)
    assert.equal(rD.index, 1)
    assert.equal(rD.evicted, "/w/b.png")
    assert.deepEqual([...Lru.slotKeys(c)], ["/w/a.png", "/w/d.png", "/w/c.png"])
    assert.equal(Lru.has(c, "/w/b.png"), false)
    assert.equal(Lru.has(c, "/w/d.png"), true)

    // Empty / non-string keys are ignored cleanly.
    const rEmpty = Lru.touch(c, "")
    assert.equal(rEmpty.index, -1)
    assert.deepEqual([...Lru.slotKeys(c)], ["/w/a.png", "/w/d.png", "/w/c.png"])
})

test("neighborPaths returns unique ±1..±radius paths in priority order", () => {
    const list = ["/w/0.png", "/w/1.png", "/w/2.png", "/w/3.png", "/w/4.png", "/w/5.png"]
    assert.deepEqual([...Lru.neighborPaths(list, 2, 2)], [
        "/w/3.png", "/w/1.png", "/w/4.png", "/w/0.png"
    ])
    // Clamps cleanly at start and end of list.
    assert.deepEqual([...Lru.neighborPaths(list, 0, 2)], ["/w/1.png", "/w/2.png"])
    assert.deepEqual([...Lru.neighborPaths(list, 5, 2)], ["/w/4.png", "/w/3.png"])
    assert.deepEqual([...Lru.neighborPaths([], 0, 2)], [])
})

test("warmNeighbors keeps existing slot indices stable across stepping and prioritizes center/±1", () => {
    const list = []
    for (let i = 0; i < 12; i++) list.push("/w/" + i + ".png")
    const c = Lru.create(6)

    // Warm around index 2: center=2, neighbors=3,1,4,0 (5 items total, fits in 6 slots).
    const w1 = Lru.warmNeighbors(c, list, 2, 2)
    assert.equal(w1.added.length, 5)
    assert.equal(w1.evicted.length, 0)
    // Center (2) is MRU, followed by ±1 (3, 1), then ±2 (4, 0).
    assert.equal(Lru.keys(c)[0], "/w/2.png")

    const slot2Before = Lru.slotOf(c, "/w/2.png")
    const slot3Before = Lru.slotOf(c, "/w/3.png")
    const slot4Before = Lru.slotOf(c, "/w/4.png")

    // Step right to index 3: only /w/5.png is new; existing items keep their exact slot indices.
    const w2 = Lru.warmNeighbors(c, list, 3, 2)
    assert.deepEqual([...w2.added], ["/w/5.png"])
    assert.equal(w2.evicted.length, 0)
    assert.equal(Lru.slotOf(c, "/w/2.png"), slot2Before)
    assert.equal(Lru.slotOf(c, "/w/3.png"), slot3Before)
    assert.equal(Lru.slotOf(c, "/w/4.png"), slot4Before)

    // Step right to index 4: cache is full (6), so oldest (/w/0.png) is evicted for /w/6.png.
    const w3 = Lru.warmNeighbors(c, list, 4, 2)
    assert.deepEqual([...w3.added], ["/w/6.png"])
    assert.deepEqual([...w3.evicted], ["/w/0.png"])
    assert.equal(Lru.has(c, "/w/0.png"), false)
    assert.equal(Lru.has(c, "/w/6.png"), true)
    assert.equal(Lru.keys(c)[0], "/w/4.png")
})

test("clear resets all slots to empty", () => {
    const c = Lru.create(4)
    Lru.touch(c, "/w/1.png")
    Lru.touch(c, "/w/2.png")
    Lru.clear(c)
    assert.deepEqual([...Lru.slotKeys(c)], ["", "", "", ""])
    assert.deepEqual([...Lru.keys(c)], [])
})

console.log(`\nAll ${passed} PreviewLru test suites passed!`)
