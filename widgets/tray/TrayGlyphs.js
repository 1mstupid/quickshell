.pragma library

// the glyph of a tray card: a folder, or a file by its extension. Unknown
// extensions, and a file with none, get the plain file glyph.
const FOLDER = "󰉋"
const FILE = "󰈔"
const BY_EXT = {
    png: "󰋩", jpg: "󰋩", jpeg: "󰋩", gif: "󰋩", webp: "󰋩", bmp: "󰋩", svg: "󰋩",
    avif: "󰋩", heic: "󰋩", heif: "󰋩", tif: "󰋩", tiff: "󰋩", jxl: "󰋩", ico: "󰋩",
    psd: "󰋩", xcf: "󰋩", kra: "󰋩", ora: "󰋩", tga: "󰋩", exr: "󰋩", hdr: "󰋩",
    cr2: "󰋩", nef: "󰋩", arw: "󰋩", dng: "󰋩", raf: "󰋩", orf: "󰋩",
    mp4: "󰕧", mkv: "󰕧", webm: "󰕧", mov: "󰕧", avi: "󰕧", m4v: "󰕧",
    flv: "󰕧", wmv: "󰕧", mpg: "󰕧", mpeg: "󰕧", ogv: "󰕧", "3gp": "󰕧",
    mp3: "󰎆", flac: "󰎆", ogg: "󰎆", wav: "󰎆", m4a: "󰎆", opus: "󰎆", aac: "󰎆", alac: "󰎆", wma: "󰎆",
    pdf: "󰈦", ps: "󰈦", eps: "󰈦", ai: "󰈦",
    epub: "󰂺", cbz: "󰂺",
    ttf: "󰛖", otf: "󰛖", woff: "󰛖", woff2: "󰛖",
    zip: "󰗄", tar: "󰗄", gz: "󰗄", xz: "󰗄", bz2: "󰗄", "7z": "󰗄", rar: "󰗄", zst: "󰗄",
    js: "󰅩", ts: "󰅩", qml: "󰅩", py: "󰅩", sh: "󰅩", nix: "󰅩", rs: "󰅩", go: "󰅩",
    c: "󰅩", cpp: "󰅩", h: "󰅩", java: "󰅩", json: "󰅩", yaml: "󰅩", yml: "󰅩", toml: "󰅩",
    html: "󰅩", css: "󰅩",
    txt: "󰈙", md: "󰈙", log: "󰈙", rst: "󰈙", doc: "󰈙", docx: "󰈙", odt: "󰈙",
    ppt: "󰈧", pptx: "󰈧", odp: "󰈧", xls: "󰈛", xlsx: "󰈛", ods: "󰈛"
}

function extOf(path) {
    if (!path)
        return ""
    const s = String(path)
    const slash = s.lastIndexOf("/")
    const dot = s.lastIndexOf(".")
    // a dot that starts the name ("." files) is not an extension
    if (dot <= slash + 1)
        return ""
    return s.slice(dot + 1).toLowerCase()
}

function glyphFor(path, isDir) {
    if (isDir)
        return FOLDER
    const ext = extOf(path)
    return ext !== "" ? (BY_EXT[ext] ?? FILE) : FILE
}

const VIDEO = ["mp4", "mkv", "webm", "mov", "avi", "m4v", "flv", "wmv", "mpg", "mpeg", "ogv", "3gp"]
const AUDIO = ["mp3", "m4a", "flac", "ogg", "opus", "wav", "aac", "alac", "wma"]
const DOC_PDF = ["pdf", "ps", "eps", "ai"]
const ZIP_THUMB = ["epub", "cbz", "odt", "ods", "odp", "docx", "pptx", "xlsx", "kra", "ora"]
const RICH_IMAGE = ["psd", "xcf", "tif", "tiff", "heic", "heif", "avif", "jxl", "ico", "tga", "dds", "exr", "hdr", "cr2", "nef", "arw", "dng", "raf", "orf"]
const FONT = ["ttf", "otf", "woff", "woff2"]

function isAudio(path) {
    return AUDIO.indexOf(extOf(path)) >= 0
}

function isVideo(path) {
    return VIDEO.indexOf(extOf(path)) >= 0
}

// a clip has a frame to show: a video's, or an audio file's cover art
function isMedia(path) {
    return isVideo(path) || isAudio(path)
}

// Thumbnail generator category for Thumbs.qml ("" if not externally thumbnailed)
function thumbKind(path) {
    const ext = extOf(path)
    if (ext === "")
        return ""
    if (VIDEO.indexOf(ext) >= 0) return "video"
    if (AUDIO.indexOf(ext) >= 0) return "audio"
    if (DOC_PDF.indexOf(ext) >= 0) return "pdf"
    if (ZIP_THUMB.indexOf(ext) >= 0) return "zip"
    if (RICH_IMAGE.indexOf(ext) >= 0) return "image"
    if (FONT.indexOf(ext) >= 0) return "font"
    return ""
}

function isThumbable(path) {
    return thumbKind(path) !== ""
}

// the cached thumbnail's file name: a 32-bit FNV-1a hash of the path, so it is the same each time
function thumbName(path) {
    let h = 0x811c9dc5
    for (let i = 0; i < path.length; i++) {
        h ^= path.charCodeAt(i)
        h = Math.imul(h, 0x01000193)
    }
    return (h >>> 0).toString(16) + ".png"
}
