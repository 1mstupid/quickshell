.pragma library

// The skins the `skin` setting offers: the shape and type of the shell, apart from its colours
// (see Colorschemes.js). A skin sets how much every corner is rounded and every outline
// thickened (Theme.r and Theme.bw multiply by these), and may name its own fonts. A skin with an
// empty `font` keeps the bodyFont and displayFont settings. `pill` says whether pills and dots
// stay fully round (Theme.full), and `glow` whether the soft glow is allowed. `outline` gives surfaces a solid border
// (Theme.outlineColor) in place of the glow. `fontSteps` are
// the pixel sizes a bitmap font is drawn at: text snaps to the nearest multiple of one of them
// (Theme.fs), and an empty list leaves every size as it is. "default" is the look the shell
// had before skins, so it is the one to fall back to. No QML types, so the list can be checked
// with plain node.
const SKINS = [
    {
        // Tactile iOS/Needt-inspired default: tonal surface ladder derived from the active
        // colourscheme, crisp 1px hairlines and a subtle top rim ("depth without shadows"),
        // obsidian bar/panel base with elevated inner cards, and SF Rounded defaults.
        // Leaves `font` empty so the Body/Display font settings remain editable.
        id: "default", name: "Default",
        radiusScale: 1.15, borderScale: 1, pill: true, glow: true, outline: false, soft: true, shadow: true,
        fontSteps: [], font: "", displayFont: ""
    },
    {
        // square boxes and thick outlines in a bitmap font. Gohufont is drawn at 11 and 14 px
        // and is only sharp at those sizes (or multiples of them)
        id: "16bit", name: "16-bit",
        radiusScale: 0, borderScale: 2, pill: false, glow: false, outline: true, soft: false, shadow: false,
        fontSteps: [11, 14],
        font: "GohuFont 11 Nerd Font", displayFont: "GohuFont 14 Nerd Font"
    }
]

// `px` moved to the nearest multiple of any of `steps` (the smaller on a tie), or `px` itself
// for no steps. 12 gives 11, 13 gives 14, 20 gives 22 for the steps 11 and 14.
function snap(px, steps) {
    if (!steps || steps.length === 0 || px <= 0)
        return px
    let best = px
    let bestDist = Infinity
    for (const st of steps) {
        const m = Math.max(1, Math.round(px / st)) * st
        const d = Math.abs(m - px)
        if (d < bestDist || (d === bestDist && m < best)) {
            best = m
            bestDist = d
        }
    }
    return best
}

// the skin with this id, or the default for an unknown one
function find(id) {
    return SKINS.find(s => s.id === id) ?? SKINS[0]
}
