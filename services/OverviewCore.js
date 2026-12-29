.pragma library

// Pure JS core for the native Lumin Overview panel (zero QML imports; Node-testable).
// Handles Hyprland batch JSON parsing, workspace/window normalization, Umbriel-style
// single-letter hint assignment, adaptive grid layout math, 2D spatial navigation,
// and injection-safe Hyprland 0.57 Lua command builders.

// Home-row-first hint alphabet (left-to-right on QWERTY: home row -> top row -> bottom row).
const HINT_KEYS = "asdfghjklqwertyuiopzxcvbnm"

// Validates a hex window address (with optional 0x prefix), returning lowercase hex or "".
function cleanHex(addr) {
    if (addr === null || addr === undefined)
        return ""
    const stripped = String(addr).trim().replace(/^0x/i, "")
    return /^[0-9a-fA-F]+$/.test(stripped) ? stripped.toLowerCase() : ""
}

// Validates a workspace id or special workspace name for safe Lua embedding.
function cleanWorkspace(ws) {
    if (ws === null || ws === undefined)
        return ""
    const s = String(ws).trim()
    if (/^\d+$/.test(s))
        return s
    if (/^special:[A-Za-z0-9_.-]+$/.test(s))
        return s
    if (/^name:[A-Za-z0-9_.-]+$/.test(s))
        return s
    return ""
}

// Parses `hyprctl -j --batch "monitors; workspaces; clients"` output into
// `{ monitors, workspaces, clients }`. Tolerates partial or malformed chunks.
function parseBatchJson(rawText) {
    const empty = { monitors: [], workspaces: [], clients: [] }
    if (typeof rawText !== "string" || rawText.trim() === "")
        return empty
    const parts = rawText.trim().split(/\r?\n\r?\n+/)
    const parsed = []
    for (let i = 0; i < parts.length; i++) {
        const chunk = parts[i].trim()
        if (!chunk) continue
        try {
            const val = JSON.parse(chunk)
            if (Array.isArray(val))
                parsed.push(val)
        } catch (e) {
            // Skip malformed batch chunk safely
        }
    }
    return {
        monitors: parsed[0] || [],
        workspaces: parsed[1] || [],
        clients: parsed[2] || []
    }
}

// Resolves the target monitor geometry and active workspace ID from `monitors`.
function resolveMonitor(monitors, preferredName) {
    const list = Array.isArray(monitors) ? monitors : []
    let mon = null
    if (preferredName)
        mon = list.find(m => m && m.name === preferredName) || null
    if (!mon)
        mon = list.find(m => m && m.focused) || list[0] || null
    if (!mon) {
        return {
            id: 0,
            name: preferredName || "",
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
            scale: 1,
            activeWsId: 1
        }
    }
    const scale = Number(mon.scale) > 0 ? Number(mon.scale) : 1
    // Hyprland reports logical `at`/`size` coordinates in clients relative to scaled logical output size.
    const rawW = Number(mon.width) || 1920
    const rawH = Number(mon.height) || 1080
    const transform = Number(mon.transform) || 0
    const rotated = (transform % 2) === 1
    const logicalW = Math.round((rotated ? rawH : rawW) / scale)
    const logicalH = Math.round((rotated ? rawW : rawH) / scale)
    const activeWsId = mon.activeWorkspace && typeof mon.activeWorkspace.id === "number"
        ? mon.activeWorkspace.id
        : 1
    return {
        id: typeof mon.id === "number" ? mon.id : 0,
        name: mon.name || "",
        x: Number(mon.x) || 0,
        y: Number(mon.y) || 0,
        width: Math.max(1, logicalW),
        height: Math.max(1, logicalH),
        scale: scale,
        activeWsId: activeWsId
    }
}

function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v))
}

// Builds the ordered workspace cards, normalized window rectangles, z-order,
// and Umbriel-style sequential letter hints (`a`..`z`).
function buildWorkspaceModel(rawClients, rawWorkspaces, monitor, options) {
    const opts = options || {}
    const hintChars = typeof opts.hintKeys === "string" && opts.hintKeys.length > 0
        ? opts.hintKeys : HINT_KEYS
    const multiMonitor = !!opts.multiMonitor
    const mon = monitor || resolveMonitor([], "")

    const wsMeta = {}
    const wsList = Array.isArray(rawWorkspaces) ? rawWorkspaces : []
    for (let i = 0; i < wsList.length; i++) {
        const w = wsList[i]
        if (!w || typeof w.id !== "number") continue
        wsMeta[w.id] = {
            id: w.id,
            name: String(w.name || w.id),
            monitor: w.monitor || "",
            monitorID: typeof w.monitorID === "number" ? w.monitorID : -1,
            layout: w.tiledLayout || ""
        }
    }

    const clients = Array.isArray(rawClients) ? rawClients : []
    const byWs = {}

    for (let i = 0; i < clients.length; i++) {
        const c = clients[i]
        if (!c || c.mapped === false || c.hidden === true) continue
        const wsObj = c.workspace
        if (!wsObj || typeof wsObj.id !== "number" || wsObj.id === 0) continue
        if (multiMonitor && typeof c.monitor === "number" && c.monitor !== mon.id) continue

        const hex = cleanHex(c.address)
        if (!hex) continue

        const wsId = wsObj.id
        const wsName = String(wsObj.name || wsId)
        if (!byWs[wsId]) {
            const meta = wsMeta[wsId]
            byWs[wsId] = {
                id: wsId,
                name: meta ? meta.name : wsName,
                displayName: wsId < 0 ? wsName.replace(/^special:/, "") : (meta ? meta.name : wsName),
                isSpecial: wsId < 0,
                isNewEmpty: false,
                active: wsId === mon.activeWsId,
                layout: meta ? meta.layout : "",
                windows: []
            }
        }

        const at = Array.isArray(c.at) ? c.at : [mon.x, mon.y]
        const sz = Array.isArray(c.size) ? c.size : [mon.width, mon.height]
        const rawRelX = (Number(at[0]) - mon.x) / mon.width
        const rawRelY = (Number(at[1]) - mon.y) / mon.height
        const rawRelW = Number(sz[0]) / mon.width
        const rawRelH = Number(sz[1]) / mon.height

        const relW = clamp(rawRelW, 0.09, 1.0)
        const relH = clamp(rawRelH, 0.09, 1.0)
        const relX = clamp(rawRelX, 0, Math.max(0, 1.0 - relW))
        const relY = clamp(rawRelY, 0, Math.max(0, 1.0 - relH))

        byWs[wsId].windows.push({
            address: hex,
            rawAddress: "0x" + hex,
            title: String(c.title || c.initialTitle || c.class || "Untitled"),
            appClass: String(c.class || c.initialClass || ""),
            workspaceId: wsId,
            workspaceName: wsName,
            floating: !!c.floating,
            pinned: !!c.pinned,
            fullscreen: Number(c.fullscreen) || 0,
            urgent: !!c.urgent,
            focusHistoryID: typeof c.focusHistoryID === "number" ? c.focusHistoryID : 999,
            relX: relX,
            relY: relY,
            relW: relW,
            relH: relH,
            cx: relX + relW * 0.5,
            cy: relY + relH * 0.5,
            z: 0,
            hint: "",
            globalIndex: -1,
            wsIndex: -1
        })
    }

    // Ensure the currently active normal workspace always appears, even if empty.
    if (mon.activeWsId > 0 && !byWs[mon.activeWsId]) {
        const meta = wsMeta[mon.activeWsId]
        byWs[mon.activeWsId] = {
            id: mon.activeWsId,
            name: meta ? meta.name : String(mon.activeWsId),
            displayName: meta ? meta.name : String(mon.activeWsId),
            isSpecial: false,
            isNewEmpty: false,
            active: true,
            layout: meta ? meta.layout : "",
            windows: []
        }
    }

    const normalWs = []
    const specialWs = []
    const keys = Object.keys(byWs)
    for (let i = 0; i < keys.length; i++) {
        const entry = byWs[keys[i]]
        if (entry.isSpecial) specialWs.push(entry)
        else normalWs.push(entry)
    }

    normalWs.sort((a, b) => a.id - b.id)
    specialWs.sort((a, b) => a.name.localeCompare(b.name))

    // Append one fresh empty "+" workspace at the end unless the trailing normal workspace is already empty.
    const maxNormalId = normalWs.length > 0 ? normalWs[normalWs.length - 1].id : 0
    const lastNormal = normalWs.length > 0 ? normalWs[normalWs.length - 1] : null
    if (!lastNormal || lastNormal.windows.length > 0) {
        const nextId = maxNormalId + 1
        normalWs.push({
            id: nextId,
            name: String(nextId),
            displayName: String(nextId),
            isSpecial: false,
            isNewEmpty: true,
            active: false,
            layout: "",
            windows: []
        })
    }

    const workspaces = normalWs.concat(specialWs)
    const flatWindows = []
    const hintMap = {}
    let hintCursor = 0

    for (let wi = 0; wi < workspaces.length; wi++) {
        const ws = workspaces[wi]
        ws.wsIndex = wi

        // Reading-order sort for deterministic Umbriel letter hints (top-left -> bottom-right).
        const reading = ws.windows.slice().sort((a, b) => {
            const rowA = Math.round(a.relY * 6)
            const rowB = Math.round(b.relY * 6)
            if (rowA !== rowB) return rowA - rowB
            if (Math.abs(a.relX - b.relX) > 0.02) return a.relX - b.relX
            return a.focusHistoryID - b.focusHistoryID
        })

        for (let ri = 0; ri < reading.length; ri++) {
            const w = reading[ri]
            w.wsIndex = wi
            w.globalIndex = flatWindows.length
            if (hintCursor < hintChars.length) {
                const h = hintChars.charAt(hintCursor)
                w.hint = h
                hintMap[h] = w
                hintCursor++
            } else {
                w.hint = ""
            }
            flatWindows.push(w)
        }

        // Visual z-order: tiled windows first, then floating (most recently focused on top), then pinned.
        ws.windows.sort((a, b) => {
            const tierA = (a.pinned ? 2 : 0) + (a.floating ? 1 : 0)
            const tierB = (b.pinned ? 2 : 0) + (b.floating ? 1 : 0)
            if (tierA !== tierB) return tierA - tierB
            return b.focusHistoryID - a.focusHistoryID
        })
        for (let zi = 0; zi < ws.windows.length; zi++)
            ws.windows[zi].z = zi + 1
    }

    return {
        workspaces: workspaces,
        flatWindows: flatWindows,
        hintMap: hintMap,
        monitor: mon
    }
}

// Computes the optimal responsive grid (cols x rows) and workspace canvas dimensions
// that maximize legibility while framing 1-2 workspaces cleanly (~52% max zoom like Umbriel).
function computeGridLayout(wsCount, viewportW, viewportH, aspect) {
    const count = Math.max(1, Math.floor(wsCount || 1))
    const vw = Math.max(320, Number(viewportW) || 1920)
    const vh = Math.max(240, Number(viewportH) || 1080)
    const ratio = (Number(aspect) > 0.4 && Number(aspect) < 4.0) ? Number(aspect) : (16 / 9)

    const padX = Math.max(32, Math.round(vw * 0.04))
    const padY = Math.max(32, Math.round(vh * 0.05))
    const gapX = count <= 4 ? 26 : 20
    const gapY = count <= 4 ? 26 : 20
    const headerH = 30

    const availW = Math.max(200, vw - padX * 2)
    const availH = Math.max(160, vh - padY * 2)

    const maxCardW = Math.round(vw * 0.54)
    const maxCardH = Math.round(vh * 0.54)

    let best = null
    for (let cols = 1; cols <= Math.min(count, 5); cols++) {
        const rows = Math.ceil(count / cols)
        const cellMaxW = (availW - gapX * (cols - 1)) / cols
        const cellMaxH = (availH - gapY * (rows - 1)) / rows - headerH
        if (cellMaxW <= 80 || cellMaxH <= 50) continue

        let cardW = Math.min(cellMaxW, maxCardW)
        let cardH = cardW / ratio
        if (cardH > Math.min(cellMaxH, maxCardH)) {
            cardH = Math.min(cellMaxH, maxCardH)
            cardW = cardH * ratio
        }

        // Mild preference against trailing sparse rows when area is nearly tied
        const emptySlots = cols * rows - count
        const score = cardW * cardH * (1 - emptySlots * 0.04)

        if (!best || score > best.score) {
            best = {
                score: score,
                cols: cols,
                rows: rows,
                cardW: Math.floor(cardW),
                cardH: Math.floor(cardH),
                headerH: headerH,
                gapX: gapX,
                gapY: gapY
            }
        }
    }

    if (!best) {
        const cardW = Math.floor(Math.min(availW, maxCardW))
        const cardH = Math.floor(cardW / ratio)
        best = { cols: 1, rows: 1, cardW: cardW, cardH: cardH, headerH: headerH, gapX: gapX, gapY: gapY }
    }

    const cellW = best.cardW
    const cellH = best.cardH + best.headerH
    return {
        cols: best.cols,
        rows: best.rows,
        cardW: best.cardW,
        cardH: best.cardH,
        headerH: best.headerH,
        cellW: cellW,
        cellH: cellH,
        gapX: best.gapX,
        gapY: best.gapY,
        gridW: best.cols * cellW + (best.cols - 1) * best.gapX,
        gridH: best.rows * cellH + (best.rows - 1) * best.gapY
    }
}

// Cycles selection forward/backward through `flatWindows` (for Tab / Shift+Tab).
function stepWindow(flatWindows, selectedAddr, delta) {
    if (!Array.isArray(flatWindows) || flatWindows.length === 0)
        return null
    const curIdx = flatWindows.findIndex(w => w.address === selectedAddr)
    if (curIdx < 0)
        return delta >= 0 ? flatWindows[0] : flatWindows[flatWindows.length - 1]
    const nextIdx = (curIdx + delta + flatWindows.length) % flatWindows.length
    return flatWindows[nextIdx]
}

// Finds the best window inside `ws` when entering from `direction` ("left"|"right"|"up"|"down")
// aligned near `(refX, refY)`.
function pickEntryWindow(ws, direction, refX, refY) {
    if (!ws || !Array.isArray(ws.windows) || ws.windows.length === 0)
        return null
    let best = null
    let bestScore = Infinity
    for (let i = 0; i < ws.windows.length; i++) {
        const w = ws.windows[i]
        let edgeDist = 0
        let perpDist = 0
        if (direction === "right") {
            edgeDist = w.cx
            perpDist = Math.abs(w.cy - refY)
        } else if (direction === "left") {
            edgeDist = 1 - w.cx
            perpDist = Math.abs(w.cy - refY)
        } else if (direction === "down") {
            edgeDist = w.cy
            perpDist = Math.abs(w.cx - refX)
        } else {
            edgeDist = 1 - w.cy
            perpDist = Math.abs(w.cx - refX)
        }
        const score = edgeDist * 2.0 + perpDist
        if (score < bestScore) {
            bestScore = score
            best = w
        }
    }
    return best
}

// Smart 2D directional navigation across windows within a workspace and across workspaces in the grid.
// Returns `{ wsIndex, address }` (address is "" when selecting an empty workspace card).
function navigateDirection(workspaces, selectedWsIdx, selectedAddr, direction, cols) {
    if (!Array.isArray(workspaces) || workspaces.length === 0)
        return { wsIndex: 0, address: "" }

    const colCount = Math.max(1, Math.floor(cols || 1))
    let wi = clamp(typeof selectedWsIdx === "number" ? selectedWsIdx : 0, 0, workspaces.length - 1)

    // Locate current window if selectedAddr is provided
    let curWin = null
    if (selectedAddr) {
        for (let i = 0; i < workspaces.length; i++) {
            const hit = workspaces[i].windows.find(w => w.address === selectedAddr)
            if (hit) {
                wi = i
                curWin = hit
                break
            }
        }
    }

    const curWs = workspaces[wi]
    const refX = curWin ? curWin.cx : 0.5
    const refY = curWin ? curWin.cy : 0.5

    // 1. Try moving to another window inside the same workspace in `direction`.
    if (curWin && curWs.windows.length > 1) {
        let bestInWs = null
        let bestDist = Infinity
        for (let i = 0; i < curWs.windows.length; i++) {
            const cand = curWs.windows[i]
            if (cand.address === curWin.address) continue
            const dx = cand.cx - curWin.cx
            const dy = cand.cy - curWin.cy
            let primary = 0
            let secondary = 0
            if (direction === "right") {
                if (dx <= 0.03) continue
                primary = dx; secondary = Math.abs(dy)
            } else if (direction === "left") {
                if (dx >= -0.03) continue
                primary = -dx; secondary = Math.abs(dy)
            } else if (direction === "down") {
                if (dy <= 0.03) continue
                primary = dy; secondary = Math.abs(dx)
            } else if (direction === "up") {
                if (dy >= -0.03) continue
                primary = -dy; secondary = Math.abs(dx)
            } else {
                continue
            }
            const dist = primary + secondary * 1.4
            if (dist < bestDist) {
                bestDist = dist
                bestInWs = cand
            }
        }
        if (bestInWs)
            return { wsIndex: wi, address: bestInWs.address }
    }

    // 2. Otherwise step to the neighboring workspace in the grid.
    const row = Math.floor(wi / colCount)
    const col = wi % colCount
    let nextWi = wi
    if (direction === "right") {
        nextWi = (wi + 1) % workspaces.length
    } else if (direction === "left") {
        nextWi = (wi - 1 + workspaces.length) % workspaces.length
    } else if (direction === "down") {
        const cand = (row + 1) * colCount + col
        if (cand < workspaces.length) nextWi = cand
        else if ((row + 1) * colCount < workspaces.length) nextWi = workspaces.length - 1
        else nextWi = col < workspaces.length ? col : 0
    } else if (direction === "up") {
        if (row > 0) {
            nextWi = (row - 1) * colCount + col
        } else {
            const lastRow = Math.floor((workspaces.length - 1) / colCount)
            nextWi = Math.min(workspaces.length - 1, lastRow * colCount + col)
        }
    }

    const nextWs = workspaces[nextWi]
    const entry = pickEntryWindow(nextWs, direction, refX, refY)
    return {
        wsIndex: nextWi,
        address: entry ? entry.address : ""
    }
}

// Looks up an Umbriel single-letter hint target (case-insensitive).
function findHintTarget(hintMap, keyText) {
    if (!hintMap || typeof keyText !== "string")
        return null
    const k = keyText.trim().toLowerCase()
    if (k.length !== 1) return null
    return hintMap[k] || null
}

// Builds a Hyprland.dispatch() Lua snippet to focus a window by hex address.
function buildFocusWindowDispatch(addr) {
    const hex = cleanHex(addr)
    if (!hex) return ""
    return 'hl.dsp.focus({ window = "address:0x' + hex + '" })'
}

// Builds a Hyprland.dispatch() Lua snippet to switch to a workspace by numeric id or name.
function buildFocusWorkspaceDispatch(ws) {
    const clean = cleanWorkspace(ws)
    if (!clean) return ""
    return 'hl.dsp.focus({ workspace = "' + clean + '" })'
}

// Builds a `hyprctl eval` Lua snippet to move a window silently to `targetWs` without following.
function buildMoveWindowLua(addr, targetWs) {
    const hex = cleanHex(addr)
    const ws = cleanWorkspace(targetWs)
    if (!hex || !ws) return ""
    return 'for _,w in pairs(hl.get_windows()) do '
        + 'if tostring(w.address):gsub("^0x",""):lower() == "' + hex + '" then '
        + 'hl.dispatch(hl.dsp.window.move({ window = w, workspace = "' + ws + '", follow = false })) break end end'
}

// Builds a `hyprctl eval` Lua snippet to close a window cleanly by hex address.
function buildCloseWindowLua(addr) {
    const hex = cleanHex(addr)
    if (!hex) return ""
    return 'for _,w in pairs(hl.get_windows()) do '
        + 'if tostring(w.address):gsub("^0x",""):lower() == "' + hex + '" then '
        + 'hl.dispatch(hl.dsp.window.close({ window = w })) break end end'
}
