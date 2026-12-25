#!/usr/bin/env python3
"""
Lumin Clipboard History backend.

Stores text, images, and file URI lists in ~/.local/state/lumin/clipboard/
with atomic flock-protected JSON metadata, image files, and large-text blobs.

Subcommands:
  capture             Called by `wl-paste --no-newline --watch`; captures new selection.
  sync                Snapshots the current live clipboard (no stdin required).
  list                Outputs current history JSON (runs one-time cliphist import on first run).
  copy <id> [plain]   Restores entry to Wayland clipboard with exact MIME type.
  pin <id>            Toggles pinned flag on an entry and outputs updated history JSON.
  delete <id>         Deletes an entry (preserves blob/image briefly for Undo) and outputs JSON.
  restore <json>      Restores previously deleted entry/entries and outputs updated history JSON.
  clear-unpinned      Removes all unpinned entries and outputs {"removed": [...], "entries": [...]}.
"""

import fcntl
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote

HOME = os.path.expanduser("~")
BASE_DIR = os.path.join(HOME, ".local", "state", "lumin", "clipboard")
IMAGES_DIR = os.path.join(BASE_DIR, "images")
BLOBS_DIR = os.path.join(BASE_DIR, "blobs")
HISTORY_PATH = os.path.join(BASE_DIR, "history.json")
LOCK_PATH = os.path.join(BASE_DIR, ".lock")

MAX_UNPINNED = 150
MAX_TEXT_BYTES = 2 * 1024 * 1024     # 2 MiB
MAX_IMAGE_BYTES = 25 * 1024 * 1024   # 25 MiB
INLINE_TEXT_LIMIT = 4096

IMAGE_MIMES = (
    "image/png",
    "image/webp",
    "image/jpeg",
    "image/gif",
    "image/bmp",
    "image/tiff",
)
TEXT_MIMES = (
    "text/plain;charset=utf-8",
    "text/plain",
    "UTF8_STRING",
    "STRING",
    "TEXT",
)
SENSITIVE_MIMES = (
    "x-kde-passwordManagerHint",
    "application/x-password",
)

COLOR_RE = re.compile(r"^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$")
URL_RE = re.compile(r"^https?://\S+$", re.I)


def ensure_dirs():
    os.makedirs(IMAGES_DIR, exist_ok=True)
    os.makedirs(BLOBS_DIR, exist_ok=True)


class FileLock:
    def __enter__(self):
        ensure_dirs()
        self.fp = open(LOCK_PATH, "w")
        fcntl.flock(self.fp.fileno(), fcntl.LOCK_EX)
        return self

    def __exit__(self, exc_type, exc, tb):
        try:
            fcntl.flock(self.fp.fileno(), fcntl.LOCK_UN)
        finally:
            self.fp.close()


def load_history():
    if not os.path.isfile(HISTORY_PATH):
        return []
    try:
        with open(HISTORY_PATH, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, list):
            return data
    except Exception:
        pass
    return []


def save_history(entries):
    ensure_dirs()
    fd, tmp = tempfile.mkstemp(prefix=".hist-", suffix=".json", dir=BASE_DIR)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(entries, f, ensure_ascii=False)
        os.replace(tmp, HISTORY_PATH)
    finally:
        if os.path.exists(tmp):
            try:
                os.unlink(tmp)
            except OSError:
                pass


def gc_orphans(entries, grace_sec=120):
    """Remove image/blob files unreferenced by history and older than grace_sec (preserves Undo)."""
    used_images = {e.get("imagePath") for e in entries if e.get("imagePath")}
    used_blobs = {e.get("blobPath") for e in entries if e.get("blobPath")}
    now = time.time()
    for directory, keep in ((IMAGES_DIR, used_images), (BLOBS_DIR, used_blobs)):
        try:
            for name in os.listdir(directory):
                p = os.path.join(directory, name)
                if p in keep:
                    continue
                try:
                    if now - os.path.getmtime(p) > grace_sec:
                        os.unlink(p)
                except OSError:
                    pass
        except OSError:
            pass


def prune_entries(entries):
    kept = []
    unpinned = 0
    for e in entries:
        if e.get("pinned"):
            kept.append(e)
        elif unpinned < MAX_UNPINNED:
            kept.append(e)
            unpinned += 1
    return kept


def detect_magic_image(data):
    if len(data) < 12:
        return None
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if data.startswith((b"GIF87a", b"GIF89a")):
        return "image/gif"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data[:2] == b"BM":
        return "image/bmp"
    if data[:4] in (b"II*\x00", b"MM\x00*"):
        return "image/tiff"
    return None


def image_dimensions(data):
    """Fast pure-Python dimension parser for PNG, GIF, JPEG, WebP, BMP."""
    try:
        if data.startswith(b"\x89PNG\r\n\x1a\n") and len(data) >= 24:
            w, h = struct.unpack(">II", data[16:24])
            return int(w), int(h)
        if data.startswith((b"GIF87a", b"GIF89a")) and len(data) >= 10:
            w, h = struct.unpack("<HH", data[6:10])
            return int(w), int(h)
        if data.startswith(b"\xff\xd8\xff"):
            i = 2
            n = len(data)
            while i + 4 < n:
                if data[i] != 0xFF:
                    i += 1
                    continue
                while i < n and data[i] == 0xFF:
                    i += 1
                if i >= n:
                    break
                marker = data[i]
                i += 1
                if marker in (0xD8, 0xD9, 0x01) or (0xD0 <= marker <= 0xD7):
                    continue
                if i + 2 > n:
                    break
                seg_len = struct.unpack(">H", data[i:i + 2])[0]
                if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                    if i + 7 <= n:
                        h, w = struct.unpack(">HH", data[i + 3:i + 7])
                        return int(w), int(h)
                    break
                i += seg_len
        if data[:4] == b"RIFF" and data[8:12] == b"WEBP" and len(data) >= 30:
            chunk = data[12:16]
            if chunk == b"VP8X":
                w = 1 + int.from_bytes(data[24:27], "little")
                h = 1 + int.from_bytes(data[27:30], "little")
                return w, h
            if chunk == b"VP8 " and len(data) >= 30:
                w, h = struct.unpack("<HH", data[26:30])
                return w & 0x3FFF, h & 0x3FFF
            if chunk == b"VP8L" and len(data) >= 25:
                bits = struct.unpack("<I", data[21:25])[0]
                return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
        if data[:2] == b"BM" and len(data) >= 26:
            w, h = struct.unpack("<ii", data[18:26])
            return abs(int(w)), abs(int(h))
    except Exception:
        pass
    return 0, 0


def format_size(n):
    if n < 1024:
        return f"{n} B"
    if n < 1024 * 1024:
        v = n / 1024.0
        return f"{v:.1f} KB" if v < 10 else f"{int(round(v))} KB"
    return f"{n / (1024.0 * 1024.0):.1f} MB"


def wl_list_types():
    try:
        r = subprocess.run(
            ["wl-paste", "--list-types"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=1.5,
        )
        if r.returncode != 0:
            return []
        return [line.strip() for line in r.stdout.decode("utf-8", "ignore").splitlines() if line.strip()]
    except Exception:
        return []


def wl_paste_type(mime, limit, no_newline=False):
    cmd = ["wl-paste"]
    if no_newline:
        cmd.append("--no-newline")
    cmd.extend(["--type", mime])
    try:
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=2.5)
        if r.returncode != 0 or not r.stdout or len(r.stdout) > limit:
            return b""
        return r.stdout
    except Exception:
        return b""


def normalize_image_bytes(data, mime):
    """Normalize non-PNG/non-GIF images to PNG via magick for universal Wayland paste support."""
    if mime in ("image/png", "image/gif"):
        return data, mime
    if not shutil.which("magick"):
        return data, mime
    try:
        r = subprocess.run(
            ["magick", "-", "png:-"],
            input=data,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=5.0,
        )
        if r.returncode == 0 and r.stdout.startswith(b"\x89PNG\r\n\x1a\n") and len(r.stdout) <= MAX_IMAGE_BYTES:
            return r.stdout, "image/png"
    except Exception:
        pass
    return data, mime


def ext_for_mime(mime):
    return {
        "image/png": "png",
        "image/jpeg": "jpg",
        "image/webp": "webp",
        "image/gif": "gif",
        "image/bmp": "bmp",
        "image/tiff": "tiff",
    }.get(mime, "png")


def build_image_entry(raw_bytes, mime):
    if not raw_bytes or len(raw_bytes) > MAX_IMAGE_BYTES:
        return None
    magic = detect_magic_image(raw_bytes)
    if magic:
        mime = magic
    data, mime = normalize_image_bytes(raw_bytes, mime)
    digest = hashlib.sha256(data).hexdigest()[:16]
    ext = ext_for_mime(mime)
    img_path = os.path.join(IMAGES_DIR, f"{digest}.{ext}")
    ensure_dirs()
    if not os.path.isfile(img_path):
        fd, tmp = tempfile.mkstemp(prefix=".img-", suffix="." + ext, dir=IMAGES_DIR)
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(data)
            os.replace(tmp, img_path)
        finally:
            if os.path.exists(tmp):
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
    else:
        try:
            os.utime(img_path, None)
        except OSError:
            pass
    w, h = image_dimensions(data)
    fmt = ext.upper()
    dims = f"{w}×{h}" if (w > 0 and h > 0) else ""
    parts = [fmt]
    if dims:
        parts.append(dims)
    parts.append(format_size(len(data)))
    return {
        "id": digest,
        "kind": "image",
        "mime": mime,
        "imagePath": img_path,
        "width": w,
        "height": h,
        "size": len(data),
        "preview": "Image · " + " · ".join(parts),
        "snippet": "",
        "ts": int(time.time()),
        "pinned": False,
    }


def parse_uri_list(raw_text):
    paths = []
    for line in raw_text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        if s.startswith("file://"):
            try:
                p = unquote(s[7:])
                if p and p not in paths:
                    paths.append(p)
            except Exception:
                continue
    return paths


def build_files_entry(raw_text):
    paths = parse_uri_list(raw_text)
    if not paths:
        return None
    digest = hashlib.sha256(("uri:" + "\n".join(paths)).encode("utf-8")).hexdigest()[:16]
    names = [os.path.basename(p.rstrip("/")) or p for p in paths]
    if len(names) == 1:
        preview = names[0]
    elif len(names) <= 3:
        preview = f"{len(names)} files · " + ", ".join(names)
    else:
        preview = f"{len(names)} files · " + ", ".join(names[:2]) + f" +{len(names) - 2}"
    return {
        "id": digest,
        "kind": "files",
        "mime": "text/uri-list",
        "uriList": raw_text.strip(),
        "paths": paths[:30],
        "fileCount": len(paths),
        "preview": preview,
        "snippet": "\n".join(paths[:12]),
        "ts": int(time.time()),
        "pinned": False,
    }


def build_text_entry(raw_text):
    if not raw_text or not raw_text.strip():
        return None
    raw_bytes = raw_text.encode("utf-8", "ignore")
    if len(raw_bytes) > MAX_TEXT_BYTES:
        return None
    digest = hashlib.sha256(b"txt:" + raw_bytes).hexdigest()[:16]
    stripped = raw_text.strip()
    lines = raw_text.splitlines()
    line_count = max(1, len(lines))

    kind = "text"
    color_val = ""
    if line_count == 1 and COLOR_RE.match(stripped):
        kind = "color"
        color_val = stripped
    elif line_count == 1 and URL_RE.match(stripped):
        kind = "link"

    # Compact single-line preview for list rows
    one_line = " ".join(stripped.split())
    preview = one_line[:180]
    snippet = raw_text[:800]

    blob_path = ""
    inline_text = raw_text
    if len(raw_bytes) > INLINE_TEXT_LIMIT:
        ensure_dirs()
        blob_path = os.path.join(BLOBS_DIR, f"{digest}.txt")
        if not os.path.isfile(blob_path):
            fd, tmp = tempfile.mkstemp(prefix=".txt-", suffix=".txt", dir=BLOBS_DIR)
            try:
                with os.fdopen(fd, "wb") as f:
                    f.write(raw_bytes)
                os.replace(tmp, blob_path)
            finally:
                if os.path.exists(tmp):
                    try:
                        os.unlink(tmp)
                    except OSError:
                        pass
        else:
            try:
                os.utime(blob_path, None)
            except OSError:
                pass
        inline_text = ""

    return {
        "id": digest,
        "kind": kind,
        "mime": "text/plain;charset=utf-8",
        "text": inline_text,
        "blobPath": blob_path,
        "color": color_val,
        "lines": line_count,
        "chars": len(raw_text),
        "preview": preview,
        "snippet": snippet,
        "ts": int(time.time()),
        "pinned": False,
    }


def upsert_entry(new_entry):
    if not new_entry:
        return False
    with FileLock():
        entries = load_history()
        # Deduplicate simultaneous text/image watcher events within 2s
        if entries and entries[0].get("id") == new_entry["id"]:
            if abs(int(new_entry.get("ts") or 0) - int(entries[0].get("ts") or 0)) <= 2:
                return False
        pinned = False
        remaining = []
        for e in entries:
            if e.get("id") == new_entry["id"]:
                pinned = bool(e.get("pinned"))
            else:
                remaining.append(e)
        new_entry["pinned"] = pinned
        updated = prune_entries([new_entry] + remaining)
        save_history(updated)
        gc_orphans(updated)
    return True


IMG_URL_RE = re.compile(r"^https?://\S+\.(?:png|jpe?g|webp|gif|bmp)(?:\?\S*)?$", re.I)


def should_prefer_image(type_set, avail_img, avail_txt, has_uri, txt_sample=""):
    """Single deterministic routing decision shared by text watcher, image watcher, and sync."""
    if not avail_img:
        return False
    if has_uri and not avail_txt:
        return True
    if not avail_txt:
        return True
    # Some browsers/Electron apps put an empty string or the image's own URL in text/plain alongside image/png
    s = txt_sample.strip()
    if not s:
        return True
    if IMG_URL_RE.match(s) and "text/html" in type_set:
        return True
    return False


def capture_selection(stdin_bytes=None, mode="auto"):
    state = os.environ.get("CLIPBOARD_STATE", "")
    if state in ("sensitive", "clear", "nil"):
        return False

    types = wl_list_types()
    type_set = set(types)

    for s_mime in SENSITIVE_MIMES:
        if s_mime in type_set:
            return False

    stdin_magic = detect_magic_image(stdin_bytes) if stdin_bytes else None
    avail_img = next((m for m in IMAGE_MIMES if m in type_set), None)
    avail_txt = next((m for m in TEXT_MIMES if m in type_set), None)
    has_uri = "text/uri-list" in type_set

    # Probe small text sample only when both image and plain text are offered simultaneously
    txt_probe = ""
    if avail_img and avail_txt:
        if mode == "text" and stdin_bytes and not stdin_magic and not (
            "text/html" in type_set and stdin_bytes.lstrip().startswith(b"<")
        ):
            txt_probe = stdin_bytes[:4096].decode("utf-8", "ignore")
        else:
            raw_probe = wl_paste_type(avail_txt, 4096, no_newline=True)
            txt_probe = raw_probe.decode("utf-8", "ignore") if raw_probe else ""

    prefer_img = should_prefer_image(type_set, avail_img, avail_txt, has_uri, txt_probe)

    if mode == "image":
        if not prefer_img and not (stdin_magic and not avail_txt):
            return False
        if stdin_magic:
            return upsert_entry(build_image_entry(stdin_bytes, stdin_magic))
        if avail_img:
            img_bytes = wl_paste_type(avail_img, MAX_IMAGE_BYTES)
            if img_bytes:
                return upsert_entry(build_image_entry(img_bytes, avail_img))
        return False

    if mode == "text" and prefer_img:
        return False

    # 1. Image capture (auto / sync mode, or raw image bytes on stdin):
    if stdin_magic or prefer_img:
        if stdin_magic:
            return upsert_entry(build_image_entry(stdin_bytes, stdin_magic))
        img_bytes = wl_paste_type(avail_img, MAX_IMAGE_BYTES)
        if img_bytes:
            return upsert_entry(build_image_entry(img_bytes, avail_img))

    # 2. File URI list (e.g. TrayPanel, AppLauncher, Nautilus, Thunar):
    if has_uri:
        uri_bytes = wl_paste_type("text/uri-list", MAX_TEXT_BYTES)
        if uri_bytes:
            uri_text = uri_bytes.decode("utf-8", "ignore")
            entry = build_files_entry(uri_text)
            if entry:
                return upsert_entry(entry)

    # 3. Plain text (and XWayland UTF8_STRING / STRING):
    txt_bytes = b""
    if avail_txt:
        if stdin_bytes and not stdin_magic and not (
            "text/html" in type_set and stdin_bytes.lstrip().startswith(b"<")
        ):
            txt_bytes = stdin_bytes
        else:
            txt_bytes = wl_paste_type(avail_txt, MAX_TEXT_BYTES, no_newline=True)
            if not txt_bytes and stdin_bytes and not stdin_magic:
                txt_bytes = stdin_bytes
    elif stdin_bytes and not stdin_magic:
        txt_bytes = stdin_bytes

    if txt_bytes:
        txt_str = txt_bytes.decode("utf-8", "ignore")
        if has_uri:
            f_entry = build_files_entry(txt_str)
            if f_entry:
                return upsert_entry(f_entry)
        return upsert_entry(build_text_entry(txt_str))

    return False


def import_cliphist_once():
    """One-time migration of up to 40 recent cliphist entries on first run."""
    if os.path.isfile(HISTORY_PATH) or not shutil.which("cliphist"):
        return []
    try:
        r = subprocess.run(["cliphist", "list"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3.0)
        if r.returncode != 0:
            return []
        lines = [ln for ln in r.stdout.decode("utf-8", "ignore").splitlines() if "\t" in ln][:40]
    except Exception:
        return []

    imported = []
    seen = set()
    now = int(time.time())
    for idx, line in enumerate(lines):
        try:
            d = subprocess.run(
                ["cliphist", "decode"],
                input=(line + "\n").encode("utf-8"),
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                timeout=2.0,
            )
            if d.returncode != 0 or not d.stdout:
                continue
            magic = detect_magic_image(d.stdout)
            if magic:
                entry = build_image_entry(d.stdout, magic)
            else:
                preview = line.split("\t", 1)[1]
                if preview.startswith("[[ binary"):
                    continue
                entry = build_text_entry(d.stdout.decode("utf-8", "ignore"))
            if entry and entry["id"] not in seen:
                seen.add(entry["id"])
                entry["ts"] = now - idx
                imported.append(entry)
        except Exception:
            continue
    return imported


def read_full_text(entry):
    if entry.get("text"):
        return entry["text"]
    bp = entry.get("blobPath", "")
    if bp and os.path.isfile(bp):
        try:
            with open(bp, "r", encoding="utf-8", errors="ignore") as f:
                return f.read()
        except Exception:
            pass
    return entry.get("snippet") or entry.get("preview") or ""


def cmd_list():
    with FileLock():
        if not os.path.isfile(HISTORY_PATH):
            entries = import_cliphist_once()
            save_history(entries)
        else:
            entries = load_history()
    print(json.dumps(entries, ensure_ascii=False))


def cmd_copy(entry_id, plain_mode=False):
    with FileLock():
        entries = load_history()
        target = next((e for e in entries if e.get("id") == entry_id), None)
        if not target:
            sys.exit(1)
        # Bump to top immediately for instant UI responsiveness
        target["ts"] = int(time.time())
        reordered = [target] + [e for e in entries if e.get("id") != entry_id]
        save_history(reordered)

    kind = target.get("kind", "text")
    if kind == "image":
        img_path = target.get("imagePath", "")
        if not img_path or not os.path.isfile(img_path):
            sys.exit(1)
        mime = target.get("mime") or "image/png"
        with open(img_path, "rb") as f:
            subprocess.run(
                ["wl-copy", "--type", mime],
                stdin=f,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=4.0,
            )
    elif kind == "files":
        if plain_mode:
            payload = "\n".join(target.get("paths") or []).encode("utf-8")
            cmd = ["wl-copy"]
        else:
            payload = (target.get("uriList") or "").encode("utf-8")
            cmd = ["wl-copy", "--type", "text/uri-list"]
        subprocess.run(
            cmd,
            input=payload,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3.0,
        )
    else:
        txt = read_full_text(target)
        if plain_mode:
            txt = " ".join(txt.split())
        subprocess.run(
            ["wl-copy"],
            input=txt.encode("utf-8"),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3.0,
        )


def cmd_pin(entry_id):
    with FileLock():
        entries = load_history()
        for e in entries:
            if e.get("id") == entry_id:
                e["pinned"] = not bool(e.get("pinned"))
                break
        save_history(entries)
    print(json.dumps(entries, ensure_ascii=False))


def cmd_delete(entry_id):
    removed = None
    with FileLock():
        entries = load_history()
        kept = []
        for e in entries:
            if e.get("id") == entry_id and removed is None:
                removed = e
            else:
                kept.append(e)
        save_history(kept)
    print(json.dumps({"removed": removed, "entries": kept}, ensure_ascii=False))


def cmd_restore(raw_json):
    try:
        items = json.loads(raw_json)
        if isinstance(items, dict):
            items = [items]
        if not isinstance(items, list):
            items = []
    except Exception:
        items = []
    with FileLock():
        entries = load_history()
        existing = {e.get("id") for e in entries}
        to_add = [it for it in items if isinstance(it, dict) and it.get("id") and it.get("id") not in existing]
        merged = to_add + entries
        merged.sort(key=lambda e: int(e.get("ts") or 0), reverse=True)
        merged = prune_entries(merged)
        save_history(merged)
    print(json.dumps(merged, ensure_ascii=False))


def cmd_clear_unpinned():
    with FileLock():
        entries = load_history()
        kept = [e for e in entries if e.get("pinned")]
        removed = [e for e in entries if not e.get("pinned")]
        save_history(kept)
    print(json.dumps({"removed": removed, "entries": kept}, ensure_ascii=False))


def main():
    if len(sys.argv) < 2:
        sys.exit(2)
    cmd = sys.argv[1]
    if cmd in ("capture", "capture-text", "capture-image"):
        # Always drain stdin first so single-threaded Wayland clients never stall
        stdin_bytes = sys.stdin.buffer.read(MAX_IMAGE_BYTES + 1)
        mode = "text" if cmd == "capture-text" else "image" if cmd == "capture-image" else "auto"
        if capture_selection(stdin_bytes, mode):
            sys.stdout.write("UPDATED\n")
            sys.stdout.flush()
    elif cmd == "sync":
        if capture_selection(None, "auto"):
            sys.stdout.write("UPDATED\n")
            sys.stdout.flush()
    elif cmd == "list":
        cmd_list()
    elif cmd == "copy" and len(sys.argv) >= 3:
        cmd_copy(sys.argv[2], len(sys.argv) >= 4 and sys.argv[3] == "plain")
    elif cmd == "pin" and len(sys.argv) >= 3:
        cmd_pin(sys.argv[2])
    elif cmd == "delete" and len(sys.argv) >= 3:
        cmd_delete(sys.argv[2])
    elif cmd == "restore" and len(sys.argv) >= 3:
        cmd_restore(sys.argv[2])
    elif cmd == "clear-unpinned":
        cmd_clear_unpinned()
    else:
        sys.exit(2)


if __name__ == "__main__":
    main()
