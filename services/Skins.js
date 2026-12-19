.pragma library

// The skins the `skin` setting offers: the shape and type of the shell, apart from its colours
// (see Colorschemes.js). A skin sets how much every corner is rounded and every outline
// thickened (Theme.r and Theme.bw multiply by these), and may name its own fonts. A skin with an
// empty `font` keeps the bodyFont and displayFont settings. `pill` says whether pills and dots
// stay fully round (Theme.full), and `glow` whether the soft glow is allowed. "default" is the look the shell
// had before skins, so it is the one to fall back to. No QML types, so the list can be checked
// with plain node.
const SKINS = [
    {
        id: "default", name: "Default",
        radiusScale: 1, borderScale: 1, pill: true, glow: true, font: "", displayFont: ""
    },
    {
        // square boxes and thick outlines in a bitmap font. Gohufont is drawn at 11 and 14 px
        // and is only sharp at those sizes (or multiples of them)
        id: "16bit", name: "16-bit",
        radiusScale: 0, borderScale: 2, pill: false, glow: false,
        font: "GohuFont 11 Nerd Font", displayFont: "GohuFont 14 Nerd Font"
    }
]

// the skin with this id, or the default for an unknown one
function find(id) {
    return SKINS.find(s => s.id === id) ?? SKINS[0]
}
