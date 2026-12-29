import assert from "node:assert/strict"
import fs from "node:fs"
import vm from "node:vm"
import path from "node:path"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const src = fs.readFileSync(path.join(__dirname, "../services/FocusLogic.js"), "utf8")
    .replace(/^\.pragma library\s*\n/, "")

const ctx = vm.createContext({})
vm.runInContext(src, ctx)

const {
    normalizeAppList,
    effectiveRestartApps,
    displayNameForApp,
    buildArmSubtitle,
    formatBreaksLeft,
    focusDayKey,
    clampBreakMinutes
} = ctx

let passed = 0
function test(name, fn) {
    fn()
    passed++
    console.log("  ✓ " + name)
}

console.log("FocusLogic tests:")

test("effectiveRestartApps keeps only apps also in [focus] apps when apps is non-empty", () => {
    assert.deepEqual(
        Array.from(effectiveRestartApps(["ghostty", "firefox", "sioyek"], ["firefox", "discord"])),
        ["firefox"]
    )
    assert.deepEqual(
        Array.from(effectiveRestartApps(["ghostty", "sioyek"], ["firefox"])),
        []
    )
    assert.deepEqual(
        Array.from(effectiveRestartApps([], ["firefox"])),
        ["firefox"]
    )
})

test("buildArmSubtitle matches spec copy for blocked apps, empty apps, and browser restart", () => {
    assert.equal(
        buildArmSubtitle(29, ["ghostty", "firefox"], ["firefox"], { firefox: "Firefox" }),
        "Press again: lock 29m, close other apps, restart Firefox"
    )
    assert.equal(
        buildArmSubtitle(29, ["ghostty", "sioyek"], [], {}),
        "Press again: lock 29m, close other apps"
    )
    assert.equal(
        buildArmSubtitle(29, [], [], {}),
        "Press again: lock 29m, no apps blocked"
    )
    assert.equal(
        buildArmSubtitle(29, ["ghostty"], ["firefox"], { firefox: "Firefox" }),
        "Press again: lock 29m, close other apps"
    )
})

test("displayNameForApp prefers desktop map and formats fallback ids", () => {
    assert.equal(displayNameForApp("org.mozilla.firefox", {}), "Firefox")
    assert.equal(displayNameForApp("helium", { helium: "Helium Browser" }), "Helium Browser")
    assert.equal(displayNameForApp("zen-browser", {}), "Zen browser")
})

test("formatBreaksLeft handles singular and plural counts", () => {
    assert.equal(formatBreaksLeft(2), "2 breaks left")
    assert.equal(formatBreaksLeft(1), "1 break left")
    assert.equal(formatBreaksLeft(0), "0 breaks left")
    assert.equal(formatBreaksLeft(-1), "0 breaks left")
})

test("focusDayKey rolls over at 04:00 local time", () => {
    assert.equal(focusDayKey(new Date(2026, 11, 28, 3, 59, 0)), "2026-12-27")
    assert.equal(focusDayKey(new Date(2026, 11, 28, 4, 0, 0)), "2026-12-28")
    assert.equal(focusDayKey(new Date(2026, 11, 28, 23, 30, 0)), "2026-12-28")
})

test("clampBreakMinutes enforces the 10-minute cap", () => {
    assert.equal(clampBreakMinutes(10), 10)
    assert.equal(clampBreakMinutes(30), 10)
    assert.equal(clampBreakMinutes(5), 5)
    assert.equal(clampBreakMinutes(0), 10)
    assert.equal(clampBreakMinutes(-5), 1)
})

console.log("\nAll " + passed + " FocusLogic tests passed!")
