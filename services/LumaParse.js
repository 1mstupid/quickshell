.pragma library

// Pure JS prompt builder, agy JSON response parser, and safe Hyprland Lua move
// generator for Luma (`services/Luma.qml`). Free of QML types so it can be
// inspected and tested directly with plain `node`.

// Matches prompts that ask to organize, move, or set up windows/workspaces.
const WORKSPACE_RE = /\b(workspace|workspaces|ws|window|windows|tidy|clean\s*up|organi[sz]e|arrange|layout|group|move|setup|set\s*up|focus\s*mode|study\s*mode)\b|@windows\b/i

// Matches prompts that benefit from seeing the user's real file paths (shell/ffmpeg
// commands, file lookups, media conversions, notes/vault queries, or explicit @files).
const FILES_RE = /\b(file|files|folder|folders|dir|directory|path|paths|tree|ffmpeg|ffprobe|convert|compress|trim|crop|merge|split|extract|rename|archive|tar|zip|unzip|gs|ghostscript|imagemagick|magick|pdf|video|audio|recording|image|photo|screenshot|download|downloads|document|documents|vault|note|notes|project|projects|script|config)\b|\.(mp4|mkv|webm|mov|avi|mp3|wav|flac|ogg|m4a|pdf|png|jpe?g|webp|gif|svg|md|txt|tex|typ|nix|qml|js|ts|py|rs|sh|zip|tar|gz|7z|csv|json|toml|ya?ml)\b|(?:^|\s)@(?:files|tree)\b/i

// Returns true when the prompt should include the live open-window list.
function needsWindows(prompt) {
    if (typeof prompt !== "string")
        return false
    return WORKSPACE_RE.test(prompt)
}

// Returns true when the prompt should include a compact snapshot of the user's file tree.
function needsFiles(prompt) {
    if (typeof prompt !== "string")
        return false
    return FILES_RE.test(prompt)
}

// Parses a comma-separated list of folders (relative to $HOME, or `~` / absolute paths)
// into resolved directory paths for `fd`.
function parseFileRoots(rootsStr, home) {
    const h = typeof home === "string" ? home.replace(/\/+$/, "") : ""
    if (typeof rootsStr !== "string" || rootsStr.trim() === "")
        return h ? [h] : []
    const out = []
    for (const raw of rootsStr.split(",")) {
        const s = raw.trim().replace(/\/+$/, "")
        if (!s) continue
        if (s === "~") {
            if (h) out.push(h)
        } else if (s.startsWith("~/")) {
            if (h) out.push(h + s.slice(1))
        } else if (s.startsWith("/")) {
            out.push(s)
        } else if (h) {
            out.push(h + "/" + s)
        }
    }
    return out
}

// Formats raw `fd` stdout into a compact `~/...` path list capped to stay token-cheap.
function formatFileTree(stdout, home, maxLines) {
    if (typeof stdout !== "string" || stdout.trim() === "")
        return ""
    const h = typeof home === "string" ? home.replace(/\/+$/, "") : ""
    const cap = maxLines > 0 ? maxLines : 150
    const lines = stdout.split("\n").map(l => l.trim()).filter(Boolean)
    const out = []
    for (let i = 0; i < lines.length && out.length < cap; i++) {
        let p = lines[i]
        if (h && p.startsWith(h + "/"))
            p = "~/" + p.slice(h.length + 1)
        out.push(p)
    }
    return out.join("\n")
}

// Formats live Todo and Schedule markdown into a compact bounded context block.
function formatStudyContext(opts) {
    const o = opts || {}
    const parts = []
    if (typeof o.currentBlock === "string" && o.currentBlock.trim() !== "")
        parts.push("Current scheduled block: " + o.currentBlock.trim())
    if (typeof o.activeFocus === "string" && o.activeFocus.trim() !== "")
        parts.push("Active focus timer: " + o.activeFocus.trim())

    const todoText = typeof o.todoText === "string" ? o.todoText.trim() : ""
    if (todoText !== "") {
        // Keep the tail of todo.md when very long so recent/upcoming dates are never truncated away
        const clipped = todoText.length > 3200 ? ("...\n" + todoText.slice(todoText.length - 3200)) : todoText
        parts.push("todo.md (~/.local/xdg/config/todo.md):\n" + clipped)
    }

    const schedText = typeof o.scheduleText === "string" ? o.scheduleText.trim() : ""
    if (schedText !== "") {
        const clipped = schedText.length > 2600 ? (schedText.slice(0, 2600) + "\n...") : schedText
        parts.push("schedule.md (~/.local/xdg/config/schedule.md):\n" + clipped)
    }
    return parts.join("\n\n")
}

// Matches prompts asking Luma to look at what is currently visible on screen.
const SCREEN_RE = /\b(my\s+screen|on\s+(?:the\s+|my\s+)?screen|look\s+at\s+(?:this|my\s+screen|what'?s\s+on)|what'?s\s+on\s+(?:my\s+)?screen|see\s+my\s+screen|read\s+(?:my\s+)?screen|check\s+(?:my\s+)?screen|visible\s+on\s+screen|na\s+(?:minha\s+)?tela|olh[ae]\s+(?:a\s+|minha\s+)?tela)\b|(?:^|\s)@screen(?:shot)?\b/i

// Returns true when the prompt should include a live snapshot of the focused screen.
function needsScreen(prompt) {
    if (typeof prompt !== "string")
        return false
    return SCREEN_RE.test(prompt)
}

// Parses `@watch` or `@watch <N>[s]` from a prompt (default 8s, clamped 2..60s).
// Returns `{ seconds, instruction }` when present, or null otherwise.
function parseWatchRequest(prompt) {
    if (typeof prompt !== "string")
        return null
    const re = /(?:^|\s)@watch(?:(?:\s*[:=]\s*|\s+)(\d+(?:\.\d+)?)\s*(?:s|sec|secs|seconds?)?)?(?=\s|$|[.,!?;:])/i
    const m = prompt.match(re)
    if (!m)
        return null
    const rawSec = m[1] !== undefined ? Number(m[1]) : 8
    const seconds = Math.max(2, Math.min(60, Math.round(isFinite(rawSec) && rawSec > 0 ? rawSec : 8)))
    const instruction = prompt.replace(re, " ").replace(/\s+/g, " ").trim()
    return {
        seconds: seconds,
        instruction: instruction !== ""
            ? instruction
            : "Inspect the screen recording and captured keystrokes carefully, describing what happened and noting any UI issues or typing/workflow optimizations."
    }
}

// Returns true when the prompt requests current clipboard text via `@clip`.
function needsClipboard(prompt) {
    if (typeof prompt !== "string")
        return false
    return /(?:^|\s)@clip(?:\s|$|[.,!?;:])/i.test(prompt)
}

// Strips leading "?" and surrounding whitespace from a raw launcher input.
function stripPrefix(raw) {
    if (typeof raw !== "string")
        return ""
    const s = raw.trim()
    return s.startsWith("?") ? s.slice(1).trim() : s
}

// Normalizes a hex window address to lowercase without the leading `0x`.
function cleanHex(address) {
    if (typeof address !== "string")
        return ""
    return address.trim().replace(/^0x/i, "").replace(/[^0-9a-fA-F]/g, "").toLowerCase()
}

// Validates a workspace name/id so it is safe to embed in a Lua string literal.
function cleanWorkspace(ws) {
    if (typeof ws === "number" && isFinite(ws))
        return String(Math.round(ws))
    if (typeof ws !== "string")
        return ""
    const s = ws.trim()
    return /^[a-zA-Z0-9:_+-]{1,32}$/.test(s) ? s : ""
}

// Decodes a `file://...` URI (from drag-and-drop or text/uri-list) into a local path.
function decodeFileUrl(uri) {
    if (typeof uri !== "string")
        return ""
    const s = uri.trim()
    if (!s)
        return ""
    const raw = s.startsWith("file://") ? s.slice(7) : s
    try {
        return decodeURIComponent(raw)
    } catch (e) {
        return raw
    }
}

// Returns the file's basename for compact attachment chips.
function basenameOf(path) {
    if (typeof path !== "string" || path === "")
        return "file"
    const clean = path.replace(/\/+$/, "")
    const i = clean.lastIndexOf("/")
    return i >= 0 ? clean.slice(i + 1) : clean
}

// True for binary/visual files (images, PDFs, videos) that `agy` should inspect via `read_file`.
function isMediaOrPdf(path) {
    return typeof path === "string" && /\.(png|jpe?g|webp|gif|bmp|pdf|mp4|webm|mov|mkv)$/i.test(path)
}

// True for image files that can show a live thumbnail preview in the attachments tray.
function isImageFile(path) {
    return typeof path === "string" && /\.(png|jpe?g|webp|gif|bmp)$/i.test(path)
}

// Returns the file extension (lowercased, without dot), or "bin".
function extOf(path) {
    if (typeof path !== "string")
        return "bin"
    const m = path.match(/\.([a-zA-Z0-9]{1,8})$/)
    return m ? m[1].toLowerCase() : "bin"
}

// Fast token estimate (~4 characters per token) for the live context meter.
function estimateTokens(str) {
    if (typeof str !== "string" || str.length === 0)
        return 0
    return Math.ceil(str.length / 4)
}

// Formats a token count compactly for UI meters (e.g. 380 -> "380", 2450 -> "2.5k").
function fmtTokens(n) {
    const v = Math.max(0, Math.round(Number(n) || 0))
    if (v >= 1000)
        return (v / 1000).toFixed(v >= 10000 ? 0 : 1) + "k"
    return String(v)
}

// Parses `~/.local/xdg/config/luma-context.md` checklist lines into pin objects:
//   - [x] Active pin   -> { text: "Active pin", enabled: true }
//   - [ ] Paused pin   -> { text: "Paused pin", enabled: false }
function parsePins(markdown) {
    if (typeof markdown !== "string" || markdown.trim() === "")
        return []
    const out = []
    for (const raw of markdown.split("\n")) {
        const m = raw.match(/^\s*-\s*\[([ xX])\]\s+(.+?)\s*$/)
        if (m)
            out.push({ text: m[2].trim(), enabled: m[1].toLowerCase() === "x" })
    }
    return out
}

// Serializes pin objects back to clean plain markdown editable in nvim.
function serializePins(pins) {
    if (!Array.isArray(pins) || pins.length === 0)
        return "# Luma Pinned Context\n\n"
    const lines = ["# Luma Pinned Context", ""]
    for (const p of pins) {
        if (!p || typeof p.text !== "string" || p.text.trim() === "")
            continue
        lines.push("- [" + (p.enabled ? "x" : " ") + "] " + p.text.trim().replace(/\r?\n/g, " "))
    }
    lines.push("")
    return lines.join("\n")
}

// Summarizes one history turn into the compact text sent on follow-up turns.
// Bulky one-shot inputs (file trees, screenshots, @clip dumps) are never re-sent.
function formatTurnForContext(entry) {
    if (!entry || entry.error || !entry.result)
        return ""
    const r = entry.result
    let reply = ""
    if (r.kind === "command")
        reply = (r.answer ? r.answer + " " : "") + "`" + (r.command || "") + "`"
    else if (r.kind === "todo")
        reply = "Todos: " + (r.todos || []).map(t => t.text).join("; ")
    else if (r.kind === "workspaces")
        reply = "Workspaces: " + (r.moves || []).map(m => m.label).join("; ")
    else if (r.kind === "action")
        reply = "Toggles: " + (r.actions || []).map(a => a.label).join("; ")
    else
        reply = r.answer || r.summary || ""
    // Cap individual turn replay so one huge answer can't crowd out the rest of history
    if (reply.length > 1600)
        reply = reply.slice(0, 1597) + "..."
    return "U: " + String(entry.prompt || "").slice(0, 300) + "\nA: " + reply
}

// Selects which non-muted turns fit within `maxTurnTokens`: pinned turns always
// stay first, followed by the most recent turns until the budget is filled.
function selectHistoryTurns(history, maxTurnTokens) {
    if (!Array.isArray(history) || history.length === 0 || maxTurnTokens <= 0)
        return []
    const eligible = []
    for (let i = 0; i < history.length; i++) {
        const h = history[i]
        if (!h || h.muted || h.error || !h.result)
            continue
        const text = formatTurnForContext(h)
        if (!text)
            continue
        eligible.push({ idx: i, entry: h, text: text, tokens: estimateTokens(text) })
    }
    const chosen = {}
    let used = 0
    // Pass 1: pinned turns always get priority
    for (const item of eligible) {
        if (item.entry.pinned) {
            chosen[item.idx] = item
            used += item.tokens
        }
    }
    // Pass 2: newest unpinned turns while under budget
    for (let i = eligible.length - 1; i >= 0; i--) {
        const item = eligible[i]
        if (chosen[item.idx])
            continue
        if (used + item.tokens <= maxTurnTokens) {
            chosen[item.idx] = item
            used += item.tokens
        }
    }
    // Return in chronological order
    return eligible.filter(item => !!chosen[item.idx])
}

// Computes the live token breakdown for the Context Strip and expandable Context Drawer.
function computeContextStats(opts) {
    const o = opts || {}
    const budgetTok = Math.max(1000, Math.round((Number(o.budgetK) || 12) * 1000))
    const systemTok = 380

    const pins = Array.isArray(o.pins) ? o.pins : []
    const activePins = pins.filter(p => p && p.enabled && p.text)
    const pinsText = activePins.map(p => "- " + p.text).join("\n")
    const pinsTok = estimateTokens(pinsText)

    const history = Array.isArray(o.history) ? o.history : []
    const validTurns = history.filter(h => h && !h.error && h.result)
    const maxTurnBudget = Math.max(500, budgetTok - systemTok - pinsTok - 600)
    const selected = o.memoryEnabled ? selectHistoryTurns(history, maxTurnBudget) : []
    let turnsTok = 0
    let pinnedTurns = 0
    for (const s of selected) {
        turnsTok += s.tokens
        if (s.entry.pinned) pinnedTurns++
    }

    let draftTok = estimateTokens(o.draft || "")
    if (o.willClip) draftTok += 350
    if (o.willFiles) draftTok += 1100
    if (o.willWindows) draftTok += 220
    if (o.willScreen) draftTok += 750
    if (o.willStudy) draftTok += Math.max(0, Number(o.studyTokens) || 0)
    const atts = Array.isArray(o.attachments) ? o.attachments : []
    for (const a of atts)
        draftTok += Math.max(0, Number(a?.tokens) || 0)

    const totalTok = systemTok + pinsTok + turnsTok + draftTok
    return {
        systemTok: systemTok,
        pinsTok: pinsTok,
        turnsTok: turnsTok,
        draftTok: draftTok,
        totalTok: totalTok,
        budgetTok: budgetTok,
        ratio: Math.min(1, totalTok / budgetTok),
        activePinsCount: activePins.length,
        totalPinsCount: pins.length,
        includedTurns: selected.length,
        totalTurns: validTurns.length,
        pinnedTurns: pinnedTurns
    }
}

// Builds a compact prompt asking Luma to distill old turns into one short pinned summary.
function buildCompactPrompt(turns) {
    const lines = [
        "Summarize the following assistant session turns into ONE concise memory note (3-5 short bullets, max 420 characters total).",
        "Keep ONLY important facts, decisions, formulas, user preferences, or unfinished goals. Drop chatter and stale details.",
        "Respond ONLY with a single raw JSON object: {\"kind\":\"answer\",\"summary\":\"Compacted memory\",\"answer\":\"<3-5 tight bullets joined with '; '>\"}",
        "IMPORTANT: Do NOT call any tools.",
        "Turns to compact:"
    ]
    for (const t of turns)
        lines.push(t.text)
    return lines.join("\n")
}

// Safely converts lightweight inline markdown (`**bold**`, `` `code` ``, `- ` bullets)
// into Qt `Text.StyledText` HTML. Always escapes raw HTML entities first.
function renderStyledText(raw, accentHex) {
    if (typeof raw !== "string" || raw === "")
        return ""
    const accent = typeof accentHex === "string" && accentHex !== "" ? accentHex : "#58a6ff"
    let s = raw
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
    // Leading markdown bullet dashes -> crisp bullet dot
    s = s.replace(/(^|\n)[ \t]*[-*][ \t]+/g, "$1• ")
    // Inline code backticks
    s = s.replace(/`([^`\n]+)`/g, '<font color="' + accent + '">$1</font>')
    // Bold spans
    s = s.replace(/\*\*([^*\n]+)\*\*/g, "<b>$1</b>")
    // Preserve line breaks
    s = s.replace(/\n/g, "<br/>")
    return s
}

// Default template written to `~/.local/xdg/config/luma-commands.txt` when initialized.
// Controls ONLY commands Luma is allowed to auto-run when you ask it to execute something
// (kind "run" or @run). Commands Luma writes for you to run yourself (kind "command" or @cmd)
// are never auto-run or blocked by this policy.
// `+ prefix` whitelists auto-run; `- prefix` blacklists a command; `- -flag` blacklists a flag anywhere.
function defaultCommandPolicyText() {
    return [
        "# Luma shell command policy (~/.local/xdg/config/luma-commands.txt)",
        "# Applies ONLY when you ask Luma to execute a command (kind \"run\" or @run).",
        "# Commands Luma suggests for YOU to run (kind \"command\" or @cmd) are never auto-run or blocked.",
        "# + <prefix> : allow Luma to auto-run without confirmation (single simple commands only)",
        "# - <prefix> : block a command from Luma execution (always wins over whitelist)",
        "# - -<flag>  : block a dangerous flag anywhere in the command (e.g. - -delete, - -exec, - -y)",
        "# Commands with pipes, chains, or redirects (|, ;, &&, ||, >, <, $(, `) ALWAYS require confirmation.",
        "",
        "# ── Whitelist (commands Luma may auto-run) ───────────────────────────",
        "+ fd",
        "+ find",
        "+ ffprobe",
        "+ xdg-open",
        "+ notify-send",
        "+ magick identify",
        "+ ls",
        "+ df",
        "+ du",
        "+ free",
        "+ uptime",
        "+ file",
        "+ stat",
        "+ wc",
        "+ git status",
        "+ git log",
        "+ git diff",
        "",
        "# ── Blacklist (always require confirmation) ──────────────────────────",
        "- rm",
        "- rmdir",
        "- mv",
        "- cp",
        "- ln",
        "- cat",
        "- echo",
        "- printf",
        "- tee",
        "- touch",
        "- truncate",
        "- chmod",
        "- chown",
        "- dd",
        "- mkfs",
        "- mount",
        "- umount",
        "- sudo",
        "- doas",
        "- su",
        "- kill",
        "- pkill",
        "- killall",
        "- shutdown",
        "- reboot",
        "- poweroff",
        "- systemctl",
        "- nixos-rebuild",
        "- curl",
        "- wget",
        "",
        "# ── Blocked flags (keeps find / fd / ffmpeg safe for auto-run) ───────",
        "- -delete",
        "- -exec",
        "- -execdir",
        "- -ok",
        "- -x",
        "- -X",
        "- --exec",
        "- --exec-batch",
        "- -y",
        ""
    ].join("\n")
}

// Parses `~/.local/xdg/config/luma-commands.txt` into `{ allow: [...], deny: [...] }`.
// Also accepts a JSON object `{ "whitelist": [...], "blacklist": [...] }` if the user prefers JSON.
function parseCommandPolicy(raw) {
    const allow = []
    const deny = []
    if (typeof raw !== "string" || raw.trim() === "")
        return { allow: allow, deny: deny }

    const trimmed = raw.trim()
    if (trimmed.startsWith("{")) {
        try {
            const doc = JSON.parse(trimmed)
            const wl = doc.whitelist || doc.allow || []
            const bl = doc.blacklist || doc.deny || []
            if (Array.isArray(wl))
                for (const s of wl) if (typeof s === "string" && s.trim()) allow.push(s.trim())
            if (Array.isArray(bl))
                for (const s of bl) if (typeof s === "string" && s.trim()) deny.push(s.trim())
            return { allow: allow, deny: deny }
        } catch (e) {}
    }

    for (const line of trimmed.split("\n")) {
        const s = line.trim()
        if (!s || s.startsWith("#"))
            continue
        if (s.startsWith("+")) {
            const pat = s.slice(1).trim()
            if (pat) allow.push(pat)
        } else if (s.startsWith("-")) {
            const pat = s.slice(1).trim()
            if (pat) deny.push(pat)
        }
    }
    return { allow: allow, deny: deny }
}

// True when `cmd` starts with `prefix` at a clean word boundary.
function matchesCommandPrefix(cmd, prefix) {
    const c = cmd.toLowerCase()
    const p = prefix.toLowerCase()
    return c === p || c.startsWith(p + " ") || c.startsWith(p + "\t")
}

// True when `cmd` contains the flag token `flag` (e.g. `-delete`, `-exec`, `-y`).
function matchesFlagToken(cmd, flag) {
    const tokens = cmd.toLowerCase().split(/\s+/)
    const target = flag.toLowerCase()
    for (let i = 1; i < tokens.length; i++)
        if (tokens[i] === target)
            return true
    return false
}

// Evaluates a proposed shell command against `{ allow, deny }`.
// Returns `{ decision: "allow"|"blocked"|"confirm", reason: string }`.
// Chained/piped/redirected commands NEVER auto-run, and blacklist ALWAYS wins.
function evaluateCommandPolicy(command, policy) {
    const cmd = typeof command === "string" ? command.trim() : ""
    if (cmd === "")
        return { decision: "confirm", reason: "empty" }

    // Reject shell chaining, pipes, command substitution, subshells, and redirections
    if (/[;&|`<>()\n\r]|\$\(/.test(cmd))
        return { decision: "confirm", reason: "shell operators require confirmation" }

    const p = policy || { allow: [], deny: [] }
    const deny = Array.isArray(p.deny) ? p.deny : []
    for (const rule of deny) {
        const hit = rule.startsWith("-") ? matchesFlagToken(cmd, rule) : matchesCommandPrefix(cmd, rule)
        if (hit)
            return { decision: "blocked", reason: "blacklisted (" + rule + ")" }
    }

    const allow = Array.isArray(p.allow) ? p.allow : []
    for (const rule of allow) {
        if (matchesCommandPrefix(cmd, rule))
            return { decision: "allow", reason: "whitelisted (" + rule + ")" }
    }

    return { decision: "confirm", reason: "not whitelisted" }
}

// Explicit user directives to force command intent:
//   `@run` -> ask Luma to execute the command (still gated by luma-commands.txt policy)
//   `@cmd` -> ask Luma for a command snippet for the user to run themselves (never auto-run)
const RUN_TAG_RE = /(?:^|\s)@run(?=\s|$|[.,!?;:])/i
const CMD_TAG_RE = /(?:^|\s)@cmd(?=\s|$|[.,!?;:])/i

function parseCommandDirective(prompt) {
    if (typeof prompt !== "string")
        return ""
    if (CMD_TAG_RE.test(prompt))
        return "suggest"
    if (RUN_TAG_RE.test(prompt))
        return "run"
    return ""
}

// Matches prompts clearly asking for a command snippet/how-to rather than asking Luma to run something.
const SUGGEST_PROMPT_RE = /\b(how\s+(?:do\s+i|to|can\s+i)|what(?:'s|\s+is)\s+(?:the\s+)?command|give\s+me\s+(?:a|the)\s+command|show\s+me\s+(?:a|the)\s+command|command\s+(?:to|for)|one-?liner\s+(?:to|for)|syntax\s+(?:for|to)|example\s+command|como\s+(?:fa(?:ço|zer)|posso)|qual\s+(?:é\s+)?(?:o\s+)?comando|comando\s+para)\b/i

// Matches placeholder tokens that indicate a template command meant for the user to edit before running.
const PLACEHOLDER_TOKEN_RE = /<[a-zA-Z][a-zA-Z0-9_.:-]*>|\bYOUR_[A-Z0-9_]+\b|\bFILE_PATH\b|(?:^|[\s"'=])\/?path\/to\//i
const PLACEHOLDER_IO_RE = /\b(?:input|output)\.(?:mp4|mkv|webm|mov|avi|mp3|wav|flac|m4a|ogg|pdf|png|jpe?g|webp|gif|txt|csv|json|zip|tar)\b/ig

// Resolves whether a parsed `command` result is meant for Luma to execute (`true`)
// or is a suggested command for the user to run themselves (`false`).
// Defensively downgrades recipes and placeholder commands to suggest-only unless `@run` was given.
function resolveCommandIntent(userPrompt, parsed) {
    if (!parsed || parsed.kind !== "command" || !parsed.command)
        return false
    const prompt = typeof userPrompt === "string" ? userPrompt : ""
    const dir = parseCommandDirective(prompt)
    if (dir === "suggest")
        return false
    if (dir === "run")
        return true
    if (!parsed.run)
        return false
    if (SUGGEST_PROMPT_RE.test(prompt))
        return false
    const cmd = String(parsed.command)
    if (PLACEHOLDER_TOKEN_RE.test(cmd))
        return false
    const ioMatches = cmd.match(PLACEHOLDER_IO_RE) || []
    for (const tok of ioMatches) {
        if (prompt.toLowerCase().indexOf(tok.toLowerCase()) < 0)
            return false
    }
    return true
}

// Escapes a string for safe inclusion inside double-quoted Lua literals.
function luaEscape(s) {
    return String(s).replace(/\\/g, "\\\\").replace(/"/g, "\\\"").replace(/\r|\n/g, " ")
}

// Builds the full prompt passed to `agy -p`. Instructs the model to return one
// compact JSON object matching Luma's action schema so the launcher can render
// structured cards without executing anything automatically.
function buildPrompt(userPrompt, ctx) {
    const c = ctx || {}
    const today = typeof c.today === "string" && c.today !== "" ? c.today : ""
    const nowTime = typeof c.nowTime === "string" && c.nowTime !== "" ? c.nowTime : ""
    const style = typeof c.style === "string" ? c.style : "concise"
    const styleRule = style === "detailed"
        ? "Give a clear, structured explanation with steps when helpful."
        : style === "socratic"
        ? "For study/homework questions, guide with a concise hint and next step instead of spoiling the full solution unless asked."
        : "Keep `answer` crisp (2-6 short lines unless detail is requested)."
    const screenImg = typeof c.screenImage === "string" ? c.screenImage.trim() : ""
    const watchVideo = typeof c.watchVideo === "string" ? c.watchVideo.trim() : ""
    const watchSeconds = Number(c.watchSeconds) > 0 ? Math.round(Number(c.watchSeconds)) : 0
    const watchKeys = typeof c.watchKeys === "string" ? c.watchKeys.trim() : ""
    const watchKeysPath = typeof c.watchKeysPath === "string" ? c.watchKeysPath.trim() : ""
    const mediaFiles = []
    if (watchVideo !== "")
        mediaFiles.push(watchVideo)
    if (screenImg !== "")
        mediaFiles.push(screenImg)
    if (Array.isArray(c.mediaFiles)) {
        for (const mf of c.mediaFiles)
            if (typeof mf === "string" && mf.trim() !== "" && mediaFiles.indexOf(mf.trim()) < 0)
                mediaFiles.push(mf.trim())
    }
    const toolRule = mediaFiles.length > 0
        ? ("IMPORTANT: Call ONLY the `read_file` tool on each of these attached file path(s): " + mediaFiles.join(", ")
            + ". Do NOT call any other tools, do NOT search the web, and do NOT run commands. After viewing them, respond with ONLY the JSON object.")
        : "IMPORTANT: Do NOT call any tools, do NOT search the web, and do NOT inspect or read files. Answer immediately in a single turn."
    const cmdDirective = parseCommandDirective(userPrompt)
    const lines = [
        "You are Luma, a concise desktop assistant embedded in a Linux (NixOS + Hyprland) quick launcher for a student.",
        toolRule,
        "Respond ONLY with a single raw JSON object (no markdown fences, no commentary outside the JSON).",
        "Pick the single best `kind` for the user's request:",
        '1. "answer": quick explanation, concept check, translation, or study question. ' + styleRule,
        '2. "command": user wants a shell/CLI command snippet to copy, edit, or run THEMSELVES (recipes, syntax, "how do I...", "ffmpeg trim...", nix/git one-liners, or anything with placeholder arguments). Put the command in `command` and a 1-line explanation in `answer`. Luma will NOT run it.',
        '3. "run": user is explicitly asking Luma to EXECUTE a shell command on their machine RIGHT NOW to inspect, search, or open something real (e.g. "check disk space", "open ~/notes.pdf", "run git status in ~/Projects/quickshell", "find pdfs in ~/Downloads", or prompts with `@run`). Put the exact single command with real paths in `command` and a 1-line description in `answer`. NEVER use "run" for how-to questions, recipes, or placeholder filenames.',
        '4. "todo": user wants to add task(s) to todo.md. Put items in `todos` as [{"due":"YYYY-MM-DD","text":"Task title @HH:MM p1"}]. Omit @HH:MM or pN unless implied.',
        '5. "workspaces": user wants to organize/tidy/move open Hyprland windows. Put moves in `moves` as [{"address":"<exact hex from Open windows>","workspace":"<id or name>","label":"App -> WS N"}]. Only move windows that actually change workspace.',
        '6. "action": user wants to toggle a built-in Lumin shell control. Put items in `actions` using ONLY these targets: {"target":"nightLight","value":true|false}, {"target":"caffeine","value":true|false}, {"target":"dnd","value":true|false}, {"target":"pomodoro","value":"start"|"pause"|"resume"|"stop"|"toggle"}, {"target":"powerProfile","value":"performance"|"balanced"|"power-saver"}.',
        "Schema:",
        '{"kind":"answer|command|run|todo|workspaces|action","summary":"<=60 char title","answer":"short text","command":"","todos":[],"moves":[],"actions":[]}',
        "Rules: match the user's language; never invent window addresses; keep `summary` punchy for a desktop notification."
    ]
    if (cmdDirective === "run")
        lines.push('Directive `@run` is present: if a shell command fulfills the request, use `"kind":"run"` (Luma will enforce the user\'s command policy before running).')
    else if (cmdDirective === "suggest")
        lines.push('Directive `@cmd` is present: return `"kind":"command"` for the user to run themselves; do NOT use `"kind":"run"`.')

    if (today !== "" || nowTime !== "")
        lines.push("Current local date/time: " + today + (nowTime !== "" ? " " + nowTime : ""))

    if (Array.isArray(c.pins) && c.pins.length > 0) {
        lines.push("Pinned user context (always respect these):")
        for (const p of c.pins)
            lines.push("- " + p)
    }

    if (Array.isArray(c.turns) && c.turns.length > 0) {
        lines.push("Recent conversation context:")
        for (const t of c.turns)
            lines.push(t.text)
    }

    if (typeof c.studyContext === "string" && c.studyContext.trim() !== "") {
        lines.push("User's current tasks & study schedule (avoid duplicating existing todos when adding new ones):")
        lines.push(c.studyContext.slice(0, 6200))
    }

    if (Array.isArray(c.windows) && c.windows.length > 0) {
        lines.push("Open Hyprland windows:")
        for (const w of c.windows) {
            const addr = cleanHex(w.address)
            if (!addr) continue
            const app = String(w.appId || "unknown").slice(0, 40)
            const title = String(w.title || "").replace(/\s+/g, " ").slice(0, 70)
            const ws = String(w.workspace || "?")
            lines.push("- addr=" + addr + " ws=" + ws + " app=" + app + " title=\"" + title + "\"")
        }
    }

    if (typeof c.files === "string" && c.files.trim() !== "") {
        lines.push("User file tree (use exact ~/... paths from here when writing commands or referencing files):")
        lines.push(c.files.slice(0, 6000))
    }

    if (Array.isArray(c.inlineAttachments) && c.inlineAttachments.length > 0) {
        lines.push("Attached snippets / files:")
        for (const att of c.inlineAttachments) {
            if (!att || !att.content) continue
            lines.push("--- " + (att.label || "Attachment") + " ---")
            lines.push(String(att.content).slice(0, 12000))
        }
    }

    if (typeof c.clipboard === "string" && c.clipboard.trim() !== "") {
        lines.push("Clipboard content (@clip):")
        lines.push(c.clipboard.slice(0, 4000))
    }

    if (watchVideo !== "") {
        lines.push("Attached screen recording (" + (watchSeconds > 0 ? (watchSeconds + "s, ") : "")
            + "video-only capture of the user's display via @watch): inspect the clip carefully and mention approximate timestamps when describing UI behavior, animation issues, clipping, or bugs.")
    }

    if (watchKeys !== "") {
        lines.push("Captured keyboard strokes during @watch (synced to t=0.000s of the recording"
            + (watchKeysPath !== "" ? (", exported to " + watchKeysPath) : "") + "):")
        lines.push(watchKeys.slice(0, 10000))
        lines.push("Use the exact millisecond keystroke telemetry above (WPM, burst speed, IKI cadence, dwell time, key rollover %, hand alternation vs same-finger bigrams, per-finger timing, Shift-hand pairing, correction patterns, and hesitation pauses) together with the video. When asked about typing speed or technique, cite the concrete numbers, weak fingers, slow bigrams, and specific actionable drills to optimize typing speed.")
    }

    lines.push("User request:")
    lines.push(userPrompt)
    return lines.join("\n")
}

// Builds the prompt for a cropped screenshot sent to `agy -p`.
// Instructs the model to inspect ONLY the cropped image via `read_file` and return
// a single JSON object (`kind: "lens"`) so the Study Lens card renders cleanly.
function buildVisionPrompt(imagePath, mode, customPrompt, style) {
    const m = typeof mode === "string" ? mode.trim().toLowerCase() : "explain"
    const s = typeof style === "string" ? style : "concise"
    let taskRule = ""
    if (m === "hint") {
        taskRule = "Give a Socratic study hint: briefly name the concept/approach and give ONLY the next concrete step or formula needed. Do NOT spoil the final numerical/symbolic answer."
    } else if (m === "latex") {
        taskRule = "Transcribe all equations, tables, and text from the image accurately. Format math in clean LaTeX ($...$ inline, $$...$$ display) and tables in Markdown. Put ONLY the clean transcription in `answer` with zero extra commentary."
    } else if (m === "ask" && typeof customPrompt === "string" && customPrompt.trim() !== "") {
        taskRule = "Answer the user's specific question about the image concisely: " + customPrompt.trim()
    } else {
        taskRule = s === "detailed"
            ? "Explain what is shown step-by-step clearly and thoroughly."
            : "Explain what is shown concisely in clear, short steps (3-8 lines unless the problem needs more)."
    }

    return [
        "You are Luma, a visual study helper inside a Linux desktop shell.",
        "Call ONLY the `read_file` tool once on this exact image path: " + imagePath,
        "Do NOT call any other tools, do NOT search the web, and do NOT run commands.",
        "After viewing the image, respond ONLY with a single raw JSON object (no markdown fences, no text outside the JSON):",
        '{"kind":"lens","summary":"<=55 char title","answer":"your response"}',
        "Task: " + taskRule,
        "Match the language used in the image or prompt."
    ].join("\n")
}

// Extracts the model's text reply from `agy -p ... --output-format json` stdout.
// Handles both single JSON envelopes and NDJSON lines, or plain text fallback.
function parseAgyOutput(stdout) {
    if (typeof stdout !== "string" || stdout.trim() === "")
        return { ok: false, error: "empty response from agy", text: "" }

    const trimmed = stdout.trim()
    let doc = null
    try {
        doc = JSON.parse(trimmed)
    } catch (e) {
        // Some CLI versions emit log lines before the final JSON line; try the last line.
        const lines = trimmed.split("\n").map(l => l.trim()).filter(Boolean)
        for (let i = lines.length - 1; i >= 0; i--) {
            try {
                doc = JSON.parse(lines[i])
                break
            } catch (e2) {
                doc = null
            }
        }
    }

    if (doc && typeof doc === "object" && !Array.isArray(doc)) {
        const u = doc.usage && typeof doc.usage === "object" ? {
            input: Number(doc.usage.input_tokens ?? doc.usage.prompt_tokens ?? doc.usage.input ?? 0) || 0,
            output: Number(doc.usage.output_tokens ?? doc.usage.completion_tokens ?? doc.usage.output ?? 0) || 0,
            total: Number(doc.usage.total_tokens ?? doc.usage.total ?? 0) || 0
        } : null
        if (u && u.total === 0)
            u.total = u.input + u.output

        if (typeof doc.status === "string" && doc.status !== "SUCCESS" && doc.status !== "OK") {
            const msg = typeof doc.error === "string" && doc.error !== ""
                ? doc.error : ("agy " + doc.status.toLowerCase())
            return { ok: false, error: msg, text: "", usage: u }
        }
        const candidates = [doc.response, doc.result, doc.output, doc.text, doc.message]
        for (const c of candidates) {
            if (typeof c === "string" && c.trim() !== "")
                return { ok: true, error: "", text: c.trim(), usage: u }
        }
        // If agy returned our own structured object directly without an outer envelope
        if (typeof doc.kind === "string")
            return { ok: true, error: "", text: JSON.stringify(doc), usage: u }
        return { ok: false, error: "missing response text", text: "", usage: u }
    }

    return { ok: true, error: "", text: trimmed, usage: null }
}

// Tries to extract a JSON object from raw model text (handles ```json fences
// or stray leading/trailing prose).
function extractJsonObject(raw) {
    if (typeof raw !== "string")
        return null
    const trimmed = raw.trim()

    // Direct JSON object
    if (trimmed.startsWith("{") && trimmed.endsWith("}")) {
        try { return JSON.parse(trimmed) } catch (e) {}
    }

    // Fenced JSON block
    const fence = trimmed.match(/```(?:json)?\s*([\s\S]*?)```/i)
    if (fence) {
        try { return JSON.parse(fence[1].trim()) } catch (e) {}
    }

    // Outermost braces fallback
    const first = trimmed.indexOf("{")
    const last = trimmed.lastIndexOf("}")
    if (first >= 0 && last > first) {
        try { return JSON.parse(trimmed.slice(first, last + 1)) } catch (e) {}
    }
    return null
}

// Creates a short single-line title from arbitrary text when `summary` is absent.
function fallbackSummary(text, fallback) {
    const line = String(text || "").split("\n").map(l => l.trim()).find(Boolean) || fallback || "Luma"
    return line.length > 60 ? line.slice(0, 57) + "..." : line
}

// Parses and validates the model's structured payload. Any malformed output falls
// back cleanly to a plain `answer` card so the UI never crashes or blanks out.
function parseResponse(rawText, validWindows, today) {
    const text = typeof rawText === "string" ? rawText.trim() : ""
    const obj = extractJsonObject(text)
    const fallbackDue = typeof today === "string" && /^\d{4}-\d{2}-\d{2}$/.test(today) ? today : ""

    if (!obj || typeof obj !== "object" || Array.isArray(obj)) {
        return {
            kind: "answer",
            summary: fallbackSummary(text, "Answer"),
            answer: text,
            command: "",
            run: false,
            todos: [],
            moves: [],
            actions: []
        }
    }

    const rawKind = typeof obj.kind === "string" ? obj.kind.trim().toLowerCase() : "answer"
    const answer = typeof obj.answer === "string" ? obj.answer.trim() : ""
    const command = typeof obj.command === "string" ? obj.command.trim() : ""

    // Validate todos
    const todos = []
    if (Array.isArray(obj.todos)) {
        for (const item of obj.todos) {
            if (!item || typeof item !== "object") continue
            const t = typeof item.text === "string" ? item.text.trim().replace(/^-\s*\[[ xX]\]\s*/, "") : ""
            if (t === "") continue
            const due = typeof item.due === "string" && /^\d{4}-\d{2}-\d{2}$/.test(item.due.trim())
                ? item.due.trim() : fallbackDue
            todos.push({ due: due, text: t })
        }
    }

    // Validate workspace moves strictly against real open windows
    const winMap = {}
    if (Array.isArray(validWindows)) {
        for (const w of validWindows) {
            const hex = cleanHex(w.address)
            if (hex) winMap[hex] = w
        }
    }
    const moves = []
    const seen = {}
    if (Array.isArray(obj.moves)) {
        for (const m of obj.moves) {
            if (!m || typeof m !== "object") continue
            const hex = cleanHex(m.address)
            const ws = cleanWorkspace(m.workspace)
            const cur = winMap[hex]
            if (!hex || !ws || !cur || seen[hex]) continue
            // Skip no-op moves where the window is already on the target workspace
            if (String(cur.workspace) === ws) continue
            seen[hex] = true
            const appLabel = cur.appId || cur.title || hex.slice(0, 6)
            const label = typeof m.label === "string" && m.label.trim() !== ""
                ? m.label.trim() : (appLabel + " -> WS " + ws)
            moves.push({
                address: hex,
                workspace: ws,
                fromWorkspace: String(cur.workspace || ""),
                label: label
            })
        }
    }

    // Validate whitelisted reversible Lumin shell actions
    const actions = []
    const validPomo = { start: true, pause: true, resume: true, stop: true, toggle: true }
    const validProfile = { performance: true, balanced: true, "power-saver": true }
    if (Array.isArray(obj.actions)) {
        for (const a of obj.actions) {
            if (!a || typeof a !== "object" || typeof a.target !== "string") continue
            const target = a.target.trim()
            if ((target === "nightLight" || target === "caffeine" || target === "dnd") && typeof a.value === "boolean") {
                const name = target === "nightLight" ? "Night light"
                    : target === "caffeine" ? "Keep awake" : "Do Not Disturb"
                actions.push({ target: target, value: a.value, label: name + " → " + (a.value ? "On" : "Off") })
            } else if (target === "pomodoro" && typeof a.value === "string" && validPomo[a.value.trim()]) {
                const v = a.value.trim()
                actions.push({ target: target, value: v, label: "Pomodoro → " + v })
            } else if (target === "powerProfile" && typeof a.value === "string" && validProfile[a.value.trim()]) {
                const v = a.value.trim()
                actions.push({ target: target, value: v, label: "Power profile → " + v })
            }
        }
    }

    // Pick the final kind, downgrading to "answer" if an action payload came back empty.
    // `"run"` normalizes to `kind: "command"` with `run: true` (subject to luma-commands.txt policy);
    // `"command"` always keeps `run: false` (suggested for the user to run themselves).
    let kind = "answer"
    let run = false
    if (rawKind === "lens")
        kind = "lens"
    else if (rawKind === "run" && command !== "") {
        kind = "command"
        run = true
    } else if (rawKind === "command" && command !== "") {
        kind = "command"
        run = false
    } else if (rawKind === "todo" && todos.length > 0)
        kind = "todo"
    else if (rawKind === "workspaces" && moves.length > 0)
        kind = "workspaces"
    else if (rawKind === "action" && actions.length > 0)
        kind = "action"

    const defaultTitle = kind === "command" ? (run ? "Run command" : "Shell command")
        : kind === "todo" ? ("Add " + todos.length + (todos.length === 1 ? " task" : " tasks"))
        : kind === "workspaces" ? ("Move " + moves.length + (moves.length === 1 ? " window" : " windows"))
        : kind === "action" ? actions[0].label
        : fallbackSummary(answer || text, "Answer")

    const summary = typeof obj.summary === "string" && obj.summary.trim() !== ""
        ? obj.summary.trim().slice(0, 80) : defaultTitle

    const body = answer !== "" ? answer
        : (kind === "command" ? command
            : kind === "todo" ? todos.map(t => t.text).join("\n")
            : kind === "workspaces" ? moves.map(m => m.label).join("\n")
            : kind === "action" ? actions.map(a => a.label).join("\n")
            : text)

    return {
        kind: kind,
        summary: summary,
        answer: body,
        command: command,
        run: run,
        todos: todos,
        moves: moves,
        actions: actions
    }
}

// Builds a single `hyprctl eval` Lua snippet to move windows silently without
// following focus. Every address and workspace is re-sanitized defensively.
function buildMoveLua(moves) {
    if (!Array.isArray(moves) || moves.length === 0)
        return ""
    const pairs = []
    for (const m of moves) {
        const hex = cleanHex(m.address)
        const ws = cleanWorkspace(m.workspace)
        if (!hex || !ws) continue
        pairs.push("[\"" + hex + "\"]=\"" + luaEscape(ws) + "\"")
    }
    if (pairs.length === 0)
        return ""
    return "local t={" + pairs.join(",") + "} "
        + "for _,w in pairs(hl.get_windows()) do "
        + "local k=tostring(w.address):gsub(\"^0x\",\"\"):lower() "
        + "local ws=t[k] "
        + "if ws then hl.dispatch(hl.dsp.window.move({window=w,workspace=ws,follow=false})) end end"
}

// Formats a clean notification preview body for a completed Luma response.
function notifyBody(res) {
    if (!res) return ""
    let body = ""
    if (res.kind === "command")
        body = res.command || res.answer
    else if (res.kind === "todo")
        body = res.todos.map(t => "• " + t.text).join("\n")
    else if (res.kind === "workspaces")
        body = res.moves.map(m => "• " + m.label).join("\n")
    else if (res.kind === "action")
        body = res.actions.map(a => "• " + a.label).join("\n")
    else
        body = res.answer || ""
    body = body.trim()
    return body.length > 180 ? body.slice(0, 177) + "..." : body
}

// Picks the fastest available Flash model identifier from `agy models` output
// (supports both plain-text listings and JSON output). Returns "" if none found.
function pickFlashModel(stdout) {
    if (typeof stdout !== "string" || stdout.trim() === "")
        return ""
    const ids = []
    const seen = {}
    const pushId = s => {
        if (typeof s !== "string") return
        const clean = s.trim()
        if (!clean || seen[clean]) return
        seen[clean] = true
        ids.push(clean)
    }

    // Try JSON first in case `agy models --output-format json` or JSON array is emitted
    try {
        const doc = JSON.parse(stdout)
        const list = Array.isArray(doc) ? doc
            : Array.isArray(doc?.models) ? doc.models
            : Array.isArray(doc?.data) ? doc.data : []
        for (const item of list) {
            if (typeof item === "string") pushId(item)
            else if (item && typeof item === "object") pushId(item.id || item.name || item.model)
        }
    } catch (e) {}

    // Also scan plain text for model slugs (e.g. `gemini-3-flash`, `gemini-2.5-flash-low`)
    const matches = stdout.match(/\b(?:gemini-[a-z0-9._-]+|flash[_a-z0-9-]*)\b/gi) || []
    for (const m of matches)
        pushId(m)

    const flashes = ids.filter(id => /flash/i.test(id))
    if (flashes.length === 0)
        return ""

    // Prefer lowest-latency variants first (low / lite / plain flash), avoiding high/xhigh thinking tiers.
    const score = id => {
        const l = id.toLowerCase()
        let s = 0
        if (l.includes("low")) s += 30
        else if (l.includes("lite")) s += 25
        else if (!l.includes("high") && !l.includes("medium")) s += 20
        else if (l.includes("medium")) s += 10
        if (l.includes("xhigh")) s -= 30
        else if (l.includes("high")) s -= 15
        return s
    }
    flashes.sort((a, b) => score(b) - score(a))
    return flashes[0]
}

// Formats a Luma response as a standalone markdown note for the Journal vault.
function formatVaultNote(prompt, res, timestamp) {
    const lines = [
        "# " + (res?.summary || "Luma note"),
        "",
        "> " + String(prompt || "").replace(/\n+/g, " "),
        ""
    ]
    if (timestamp)
        lines.push("_" + timestamp + "_", "")
    if (res?.kind === "command" && res.command) {
        if (res.answer && res.answer !== res.command)
            lines.push(res.answer, "")
        lines.push("```sh", res.command, "```", "")
    } else if (res?.answer) {
        lines.push(res.answer, "")
    }
    return lines.join("\n")
}
