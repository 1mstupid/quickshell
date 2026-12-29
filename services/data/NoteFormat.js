.pragma library

// Pure JS markdown-lite formatter for Planner notes (Qt RichText HTML).
// Keeps raw plain text untouched in planner.json and the editor while rendering
// headings, section labels (e.g. "Ingredients:", "Curry:"), bullets, checklists,
// numbered steps, inline emphasis/code, and clickable links cleanly.

function escapeHtml(str) {
    return String(str || "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;")
}

// Formats inline spans: `code`, **bold**, *italic*, and http(s) links.
// Input must already be plain text (HTML escaping is applied inside).
function formatInline(raw, opts) {
    const fg = opts.fg || "#e8e8ec"
    const accent = opts.accent || "#e5b567"
    const codeBg = opts.codeBg || "rgba(255,255,255,0.08)"

    // Extract inline code spans first so emphasis/URLs inside code stay literal.
    const tokens = []
    const placeholder = idx => "\u0000CODE" + idx + "\u0000"
    let s = escapeHtml(raw).replace(/`([^`\n]+)`/g, (_, code) => {
        const idx = tokens.length
        tokens.push(
            '<span style="font-family:monospace;color:' + fg + ';background-color:' + codeBg + ';">&nbsp;' +
            code + "&nbsp;</span>"
        )
        return placeholder(idx)
    })

    // Autolink http(s) URLs (trimming trailing punctuation that belongs to the sentence).
    s = s.replace(/(https?:\/\/[^\s<]+?)([.,;:!?\)\]]*)(?=\s|$)/g, (_, url, trail) => {
        return '<a href="' + url + '" style="color:' + accent + ';text-decoration:underline;">' +
            url + "</a>" + trail
    })

    // **bold** and *italic* (avoid matching inside HTML attributes by excluding < >).
    s = s.replace(/\*\*([^*\n<>]+)\*\*/g, '<b style="color:' + fg + ';">$1</b>')
    s = s.replace(/(^|[^*\w])\*([^*\n<>]+)\*(?!\*)/g, "$1<i>$2</i>")

    // Restore inline code spans.
    s = s.replace(/\u0000CODE(\d+)\u0000/g, (_, idx) => tokens[Number(idx)] || "")
    return s
}

// Detects standalone plain-text section headers like "Ingredients:", "Curry:", "To serve:".
function isSectionLabel(trimmed, prevTrimmed, nextTrimmed) {
    if (!trimmed || trimmed.length > 52)
        return false
    if (!trimmed.endsWith(":"))
        return false
    // Exclude URLs, bullets, numbered steps, or key: value lines with trailing text.
    if (/^([-*•+]|\d+[.)]|#|https?:)/.test(trimmed))
        return false
    if (trimmed.indexOf("://") >= 0)
        return false
    const startsBlock = prevTrimmed === "" || prevTrimmed === null
    const followedByList = nextTrimmed !== null && /^([-*•+]|\d+[.)])/.test(nextTrimmed)
    const followedBySubheader = nextTrimmed !== null && nextTrimmed === ""
    return startsBlock || followedByList || followedBySubheader
}

// Converts raw plain-text notes into Qt RichText HTML.
// `palette`: { fg, fgMuted, fgFaint, accent, codeBg } (CSS hex or rgba strings).
function toRichHtml(raw, palette) {
    const src = String(raw || "").replace(/\r\n?/g, "\n").trim()
    if (src === "")
        return ""

    const p = palette || {}
    const fg = p.fg || "#f0f0f4"
    const fgMuted = p.fgMuted || "#c4c4cc"
    const fgFaint = p.fgFaint || "#888894"
    const accent = p.accent || "#e5b567"
    const codeBg = p.codeBg || "rgba(255,255,255,0.09)"
    const inlineOpts = { fg: fg, accent: accent, codeBg: codeBg }

    const lines = src.split("\n")
    const out = []
    let prevBlank = true

    for (let i = 0; i < lines.length; i++) {
        const rawLine = lines[i]
        const trimmed = rawLine.trim()

        if (trimmed === "") {
            if (!prevBlank && out.length > 0)
                out.push('<p style="margin:0;line-height:55%;">&nbsp;</p>')
            prevBlank = true
            continue
        }

        const prevTrimmed = i > 0 ? lines[i - 1].trim() : null
        const nextTrimmed = i + 1 < lines.length ? lines[i + 1].trim() : null
        const indentSpaces = (rawLine.match(/^(\s*)/)[1] || "").replace(/\t/g, "  ").length
        const indentPx = Math.min(36, Math.floor(indentSpaces / 2) * 12)
        const topGap = (out.length > 0 && prevBlank) ? 2 : 0

        // Horizontal divider (--- / ***)
        if (/^([-*_])\1{2,}$/.test(trimmed)) {
            out.push('<p style="margin:6px 0;color:' + fgFaint + ';">────────────────────</p>')
            prevBlank = false
            continue
        }

        // Markdown heading (# / ## / ###)
        const hMatch = /^(#{1,3})\s+(.+)$/.exec(trimmed)
        if (hMatch) {
            const level = hMatch[1].length
            const color = level === 1 ? accent : fg
            const size = level === 1 ? "115%" : (level === 2 ? "106%" : "100%")
            const mt = out.length > 0 ? (level === 1 ? 8 : 5) : 0
            out.push(
                '<p style="margin:' + mt + 'px 0 2px 0;font-size:' + size + ';font-weight:600;color:' + color + ';">' +
                formatInline(hMatch[2], inlineOpts) + "</p>"
            )
            prevBlank = false
            continue
        }

        // Standalone section label ("Ingredients:", "Curry:", "Instructions:")
        if (isSectionLabel(trimmed, prevTrimmed, nextTrimmed)) {
            // Major section if followed by blank line or starts the note; sub-section otherwise
            const isMajor = nextTrimmed === "" || i === 0 || (prevTrimmed === "" && nextTrimmed !== null && nextTrimmed.endsWith(":"))
            const color = isMajor ? accent : fg
            const mt = out.length > 0 ? (isMajor ? 7 : 4) : 0
            out.push(
                '<p style="margin:' + mt + 'px 0 2px 0;font-weight:600;color:' + color + ';">' +
                formatInline(trimmed, inlineOpts) + "</p>"
            )
            prevBlank = false
            continue
        }

        // Checklist item (- [ ] / - [x])
        const chkMatch = /^[-*•]\s+\[([ xX])\]\s+(.+)$/.exec(trimmed)
        if (chkMatch) {
            const checked = chkMatch[1].toLowerCase() === "x"
            const glyph = checked ? "☑" : "☐"
            const textColor = checked ? fgFaint : fgMuted
            const body = checked
                ? '<span style="text-decoration:line-through;color:' + fgFaint + ';">' + formatInline(chkMatch[2], inlineOpts) + "</span>"
                : formatInline(chkMatch[2], inlineOpts)
            out.push(
                '<p style="margin:' + topGap + 'px 0 2px ' + (4 + indentPx) + 'px;color:' + textColor + ';">' +
                '<span style="color:' + (checked ? accent : fgFaint) + ';">' + glyph + "&nbsp;</span>" +
                body + "</p>"
            )
            prevBlank = false
            continue
        }

        // Unordered bullet (- / * / •)
        const bulMatch = /^[-*•]\s+(.+)$/.exec(trimmed)
        if (bulMatch) {
            out.push(
                '<p style="margin:' + topGap + 'px 0 2px ' + (4 + indentPx) + 'px;color:' + fgMuted + ';">' +
                '<span style="color:' + accent + ';font-weight:600;">•&nbsp;</span>' +
                formatInline(bulMatch[1], inlineOpts) + "</p>"
            )
            prevBlank = false
            continue
        }

        // Numbered step (1. / 2))
        const numMatch = /^(\d+)[.)]\s+(.+)$/.exec(trimmed)
        if (numMatch) {
            out.push(
                '<p style="margin:' + topGap + 'px 0 3px ' + (2 + indentPx) + 'px;color:' + fgMuted + ';">' +
                '<span style="color:' + accent + ';font-weight:600;">' + numMatch[1] + ".&nbsp;</span>" +
                formatInline(numMatch[2], inlineOpts) + "</p>"
            )
            prevBlank = false
            continue
        }

        // Regular paragraph line
        out.push(
            '<p style="margin:' + topGap + 'px 0 2px ' + indentPx + 'px;color:' + fgMuted + ';">' +
            formatInline(trimmed, inlineOpts) + "</p>"
        )
        prevBlank = false
    }

    return '<div style="line-height:132%;">' + out.join("") + "</div>"
}

// Lightweight stats for the Notes card header pill.
function noteStats(raw) {
    const s = String(raw || "").trim()
    if (s === "")
        return { lines: 0, words: 0, chars: 0 }
    const lines = s.split(/\r\n?|\n/).length
    const words = s.split(/\s+/).filter(Boolean).length
    return { lines: lines, words: words, chars: s.length }
}
