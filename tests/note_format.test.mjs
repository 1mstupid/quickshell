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
    const ctx = vm.createContext({ Math, Date, Number, String, Array, Object, JSON, RegExp })
    vm.runInContext(src, ctx, { filename: abs })
    return ctx
}

const NoteFormat = loadPragmaLib("services/data/NoteFormat.js")

let passed = 0
function test(name, fn) {
    fn()
    passed++
    console.log("  ✓", name)
}

console.log("NoteFormat tests:")

test("escapes HTML and preserves literal code spans", () => {
    const html = NoteFormat.toRichHtml("Use `<script>alert(1)</script>` & **bold** <tag>")
    assert.ok(!html.includes("<script>"))
    assert.ok(html.includes("&lt;script&gt;alert(1)&lt;/script&gt;"))
    assert.ok(html.includes("&amp;"))
    assert.ok(html.includes("&lt;tag&gt;"))
    assert.ok(html.includes("<b "))
})

test("formats structured recipe notes with sections, bullets, and numbered steps", () => {
    const recipe = [
        "Ingredients:",
        "",
        "Curry:",
        "- 1 large onion, in chunks",
        "- ½ box S&B Golden Curry",
        "",
        "Instructions:",
        "1. Cook onion in oil ~4 min.",
        "2. Add water and simmer 15–20 min."
    ].join("\n")
    const html = NoteFormat.toRichHtml(recipe, { fg: "#fff", fgMuted: "#ccc", fgFaint: "#888", accent: "#fa0" })
    assert.ok(html.includes('color:#fa0;">Ingredients:</p>'))
    assert.ok(html.includes('color:#fff;">Curry:</p>'))
    assert.ok(html.includes("•&nbsp;</span>1 large onion, in chunks"))
    assert.ok(html.includes("S&amp;B Golden Curry"))
    assert.ok(html.includes("1.&nbsp;</span>Cook onion in oil ~4 min."))
})

test("formats markdown headings, checklists, and autolinks", () => {
    const md = [
        "# Study Plan",
        "- [x] Review chapter 1",
        "- [ ] Read https://example.com/notes.",
    ].join("\n")
    const html = NoteFormat.toRichHtml(md, { accent: "#fa0", fg: "#fff", fgMuted: "#ccc", fgFaint: "#888" })
    assert.ok(html.includes("Study Plan"))
    assert.ok(html.includes("☑&nbsp;"))
    assert.ok(html.includes("☐&nbsp;"))
    assert.ok(html.includes('href="https://example.com/notes"'))
    assert.ok(html.includes("</a>."))
})

test("noteStats counts lines, words, and handles empty strings", () => {
    assert.deepEqual({ ...NoteFormat.noteStats("") }, { lines: 0, words: 0, chars: 0 })
    const st = NoteFormat.noteStats("Line one\nLine two three")
    assert.equal(st.lines, 2)
    assert.equal(st.words, 5)
})

console.log(`\n${passed} passed`)
