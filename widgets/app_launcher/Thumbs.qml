pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../focus_notch/TrayGlyphs.js" as TrayGlyphs

// Cached thumbnail generator shared by TrayPanel and AppLauncher.
// Generates 320px PNG previews one at a time in ~/.cache/lumin/tray-thumbs/ with atomic
// writes and mtime freshness checks. Supports:
//   - Video frames & audio embedded cover art (ffmpeg)
//   - PDF / PS / EPS / AI first page (pdftoppm -> magick fallback)
//   - EPUB / CBZ / DOCX / PPTX / XLSX / ODT / ODS / ODP / KRA / ORA embedded covers/thumbs (python3 + magick)
//   - PSD / XCF / TIFF / HEIC / AVIF / JXL / ICO / RAW images (magick)
//   - Fonts TTF / OTF / WOFF / WOFF2 live "Aa Bb" specimen card (magick)
Singleton {
    id: root

    readonly property string dir: Quickshell.env("HOME") + "/.cache/lumin/tray-thumbs"
    // path -> whether a thumbnail succeeded, for paths requested so far
    property var done: ({})
    property var queue: []

    function urlOf(path) { return "file://" + dir + "/" + TrayGlyphs.thumbName(path) }

    function request(path) {
        if (!path || done[path] !== undefined || queue.indexOf(path) >= 0 || (proc.running && proc.path === path))
            return
        if (!TrayGlyphs.isThumbable(path))
            return
        queue = queue.concat([path])
        next()
    }

    // asked afresh on each opening, so a file that has changed since is looked at again
    function forget() {
        queue = []
        done = ({})
    }

    function next() {
        if (proc.running || queue.length === 0)
            return
        proc.path = queue[0]
        queue = queue.slice(1)
        const outFile = dir + "/" + TrayGlyphs.thumbName(proc.path)
        const kind = TrayGlyphs.thumbKind(proc.path)

        if (kind === "video" || kind === "audio") {
            const audio = kind === "audio"
            proc.command = ["sh", "-c",
                "[ \"$2\" -nt \"$1\" ] && exit 0\n"
                + "mkdir -p \"$(dirname \"$2\")\" || exit 1\n"
                + "for at in " + (audio ? "0" : "1 0") + "; do\n"
                + "  timeout 8 ffmpeg -v error -y " + (audio ? "-an" : "-ss $at") + " -i \"$1\" -frames:v 1 -vf scale=320:-2 \"$2.part.png\""
                + " && [ -s \"$2.part.png\" ] && exec mv -f \"$2.part.png\" \"$2\"\n"
                + "done\n"
                + "rm -f \"$2.part.png\"\n"
                + "exit 1",
                "sh", proc.path, outFile]
        } else if (kind === "pdf") {
            proc.command = ["sh", "-c",
                "[ \"$2\" -nt \"$1\" ] && exit 0\n"
                + "mkdir -p \"$(dirname \"$2\")\" || exit 1\n"
                + "if command -v pdftoppm >/dev/null 2>&1; then\n"
                + "  timeout 8 pdftoppm -png -f 1 -l 1 -scale-to 320 -singlefile \"$1\" \"$2.part\" 2>/dev/null"
                + " && [ -s \"$2.part.png\" ] && exec mv -f \"$2.part.png\" \"$2\"\n"
                + "fi\n"
                + "if command -v magick >/dev/null 2>&1; then\n"
                + "  timeout 8 magick -density 120 \"$1[0]\" -background white -alpha remove -thumbnail 320x320 \"$2.part.png\" 2>/dev/null"
                + " && [ -s \"$2.part.png\" ] && exec mv -f \"$2.part.png\" \"$2\"\n"
                + "fi\n"
                + "rm -f \"$2.part.png\"\n"
                + "exit 1",
                "sh", proc.path, outFile]
        } else if (kind === "image") {
            proc.command = ["sh", "-c",
                "[ \"$2\" -nt \"$1\" ] && exit 0\n"
                + "mkdir -p \"$(dirname \"$2\")\" || exit 1\n"
                + "command -v magick >/dev/null 2>&1 || exit 1\n"
                + "timeout 8 magick \"$1[0]\" -auto-orient -thumbnail 320x320 \"$2.part.png\" 2>/dev/null"
                + " && [ -s \"$2.part.png\" ] && exec mv -f \"$2.part.png\" \"$2\"\n"
                + "rm -f \"$2.part.png\"\n"
                + "exit 1",
                "sh", proc.path, outFile]
        } else if (kind === "font") {
            proc.command = ["sh", "-c",
                "[ \"$2\" -nt \"$1\" ] && exit 0\n"
                + "mkdir -p \"$(dirname \"$2\")\" || exit 1\n"
                + "command -v magick >/dev/null 2>&1 || exit 1\n"
                + "timeout 8 magick -size 320x200 'xc:#18181d' -fill '#f0f2f5' -font \"$1\" -pointsize 74 -gravity center -annotate +0+0 'Aa Bb' \"$2.part.png\" 2>/dev/null"
                + " && [ -s \"$2.part.png\" ] && exec mv -f \"$2.part.png\" \"$2\"\n"
                + "rm -f \"$2.part.png\"\n"
                + "exit 1",
                "sh", proc.path, outFile]
        } else if (kind === "zip") {
            proc.command = ["timeout", "8", "python3", "-c", `
import os, re, shutil, subprocess, sys, tempfile, zipfile

src, dst = sys.argv[1], sys.argv[2]
if os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
    sys.exit(0)
os.makedirs(os.path.dirname(dst), exist_ok=True)

IMG_RE = re.compile(r"\\.(png|jpe?g|webp|gif|bmp)$", re.I)

def pick_member(zf, ext):
    names = zf.namelist()
    low = {n.lower(): n for n in names}
    # OpenDocument / Krita / OpenRaster embedded preview
    for exact in ("thumbnails/thumbnail.png", "mergedimage.png", "preview.png",
                  "docprops/thumbnail.jpeg", "docprops/thumbnail.jpg", "docprops/thumbnail.png"):
        if exact in low:
            return low[exact]
    # EPUB cover heuristic: prefer filenames containing "cover"
    imgs = [n for n in names if IMG_RE.search(n) and not os.path.basename(n).startswith(".")]
    if not imgs:
        return None
    if ext == ".epub":
        covers = [n for n in imgs if "cover" in os.path.basename(n).lower()]
        if covers:
            return covers[0]
        # Otherwise pick largest image by uncompressed size
        imgs.sort(key=lambda n: zf.getinfo(n).file_size, reverse=True)
        return imgs[0]
    # CBZ / Office media fallback: first sorted image
    imgs.sort()
    return imgs[0]

ext = os.path.splitext(src)[1].lower()
try:
    with zipfile.ZipFile(src, "r") as zf:
        member = pick_member(zf, ext)
        if not member:
            sys.exit(1)
        data = zf.read(member)
        if not data:
            sys.exit(1)
        mext = os.path.splitext(member)[1].lower() or ".bin"
        fd, raw = tempfile.mkstemp(suffix=mext, dir=os.path.dirname(dst))
        part = dst + ".part.png"
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(data)
            if shutil.which("magick"):
                r = subprocess.run(["magick", raw, "-thumbnail", "320x320", part],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                if r.returncode == 0 and os.path.exists(part) and os.path.getsize(part) > 0:
                    os.replace(part, dst)
                    sys.exit(0)
            # Fallback without magick if already PNG/JPEG
            if mext in (".png", ".jpg", ".jpeg", ".webp"):
                os.replace(raw, dst)
                raw = ""
                sys.exit(0)
        finally:
            if raw and os.path.exists(raw):
                os.unlink(raw)
            if os.path.exists(part):
                os.unlink(part)
except Exception:
    pass
sys.exit(1)
`, proc.path, outFile]
        } else {
            const d = Object.assign({}, root.done)
            d[proc.path] = false
            root.done = d
            Qt.callLater(next)
            return
        }
        proc.running = true
    }

    Process {
        id: proc
        property string path: ""
        onExited: code => {
            const d = Object.assign({}, root.done)
            d[path] = code === 0
            root.done = d
            root.next()
        }
    }
}
