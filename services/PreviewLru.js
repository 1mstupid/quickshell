.pragma library

// Pure JS fixed-slot LRU cache for neighbor wallpaper preloading.
// Free of QML imports so it runs directly under Node (`node tests/preview_lru.test.mjs`)
// and keeps QML `Repeater` preload slots stable (fixed indices, zero delegate churn).

var DEFAULT_CAPACITY = 8

function create(capacity) {
    const cap = (typeof capacity === "number" && isFinite(capacity) && capacity >= 1)
        ? Math.floor(capacity)
        : DEFAULT_CAPACITY
    const slots = []
    for (let i = 0; i < cap; i++)
        slots.push({ key: "", lastUsed: 0 })
    return {
        capacity: cap,
        tick: 0,
        slots: slots
    }
}

function slotOf(cache, key) {
    if (!cache || !cache.slots || typeof key !== "string" || key === "")
        return -1
    for (let i = 0; i < cache.slots.length; i++) {
        if (cache.slots[i].key === key)
            return i
    }
    return -1
}

function has(cache, key) {
    return slotOf(cache, key) >= 0
}

// Inserts or promotes `key` to most-recently-used while keeping existing slot indices
// stable. Evicts the least-recently-used slot only when full.
function touch(cache, key) {
    if (!cache || !cache.slots || typeof key !== "string" || key === "")
        return { index: -1, evicted: "", hit: false }

    const existing = slotOf(cache, key)
    cache.tick += 1
    if (existing >= 0) {
        cache.slots[existing].lastUsed = cache.tick
        return { index: existing, evicted: "", hit: true }
    }

    // Prefer the first empty slot before evicting.
    for (let i = 0; i < cache.slots.length; i++) {
        if (cache.slots[i].key === "") {
            cache.slots[i].key = key
            cache.slots[i].lastUsed = cache.tick
            return { index: i, evicted: "", hit: false }
        }
    }

    // Evict the least-recently-used slot.
    let lruIdx = 0
    let lruTick = cache.slots[0].lastUsed
    for (let i = 1; i < cache.slots.length; i++) {
        if (cache.slots[i].lastUsed < lruTick) {
            lruTick = cache.slots[i].lastUsed
            lruIdx = i
        }
    }
    const evicted = cache.slots[lruIdx].key
    cache.slots[lruIdx].key = key
    cache.slots[lruIdx].lastUsed = cache.tick
    return { index: lruIdx, evicted: evicted, hit: false }
}

// Returns fixed-length array of slot keys (preserving slot indices for QML Repeater).
function slotKeys(cache) {
    if (!cache || !cache.slots)
        return []
    const out = []
    for (let i = 0; i < cache.slots.length; i++)
        out.push(cache.slots[i].key)
    return out
}

// Returns active non-empty keys ordered from most-recently-used to least-recently-used.
function keys(cache) {
    if (!cache || !cache.slots)
        return []
    const active = []
    for (let i = 0; i < cache.slots.length; i++) {
        if (cache.slots[i].key !== "")
            active.push(cache.slots[i])
    }
    active.sort((a, b) => b.lastUsed - a.lastUsed)
    const out = []
    for (let i = 0; i < active.length; i++)
        out.push(active[i].key)
    return out
}

function clear(cache) {
    if (!cache || !cache.slots)
        return
    cache.tick = 0
    for (let i = 0; i < cache.slots.length; i++) {
        cache.slots[i].key = ""
        cache.slots[i].lastUsed = 0
    }
}

// Computes unique neighbor paths around `centerIndex` in priority order (+1, -1, +2, -2, ...).
function neighborPaths(list, centerIndex, radius) {
    if (!list || !list.length)
        return []
    const r = (typeof radius === "number" && isFinite(radius) && radius >= 1)
        ? Math.floor(radius)
        : 2
    const idx = Math.max(0, Math.min(list.length - 1, Math.floor(centerIndex || 0)))
    const center = list[idx] || ""
    const out = []
    const seen = {}
    if (center !== "")
        seen[center] = true
    for (let d = 1; d <= r; d++) {
        const right = idx + d < list.length ? list[idx + d] : ""
        if (typeof right === "string" && right !== "" && !seen[right]) {
            seen[right] = true
            out.push(right)
        }
        const left = idx - d >= 0 ? list[idx - d] : ""
        if (typeof left === "string" && left !== "" && !seen[left]) {
            seen[left] = true
            out.push(left)
        }
    }
    return out
}

// Warms the neighbor window (±1..±radius) and center entry into `cache`, touching
// farthest neighbors first so center and ±1 stay most-recently-used.
function warmNeighbors(cache, list, centerIndex, radius) {
    if (!cache || !list || !list.length)
        return { slotKeys: slotKeys(cache), added: [], evicted: [] }
    const idx = Math.max(0, Math.min(list.length - 1, Math.floor(centerIndex || 0)))
    const neighbors = neighborPaths(list, idx, radius)
    const added = []
    const evicted = []

    // Touch farthest neighbors first, then closest, then center last so center & ±1 have highest recency.
    for (let i = neighbors.length - 1; i >= 0; i--) {
        const res = touch(cache, neighbors[i])
        if (!res.hit && res.index >= 0)
            added.push(neighbors[i])
        if (res.evicted !== "")
            evicted.push(res.evicted)
    }
    const center = list[idx]
    if (typeof center === "string" && center !== "") {
        const res = touch(cache, center)
        if (!res.hit && res.index >= 0)
            added.push(center)
        if (res.evicted !== "")
            evicted.push(res.evicted)
    }
    return {
        slotKeys: slotKeys(cache),
        added: added,
        evicted: evicted
    }
}
