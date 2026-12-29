#!/usr/bin/env python3
"""
Lumin Music Crate & Library backend for MPD (`mpc`).

Provides fast library indexing, smart "slot-machine" Crate rolls biased away
from recently played tracks, folder/playlist/artist browsing, concurrent album
art extraction (`mpc readpicture` / `mpc albumart` with local disk & ffmpeg
fallback), and playback/queue actions.

Subcommands:
  index [--update]          Outputs full MPD library JSON + playlists + status (optionally runs `mpc update --wait` first).
  roll <count> [exclude]    Outputs a smart rediscovery batch of <count> tracks.
  art <uri1> [uri2 ...]     Extracts/caches cover art concurrently; emits `ART\t<uri>\t<path>`.
  play <json_uris>          Inserts & plays one or more tracks immediately (updates seen log).
  queue-next <json_uris>    Inserts track(s) right after the currently playing song.
  queue-add <json_uris>     Appends track(s) to the end of the queue.
  shuffle-uris <json_uris>  Clears queue, adds URIs, enables random, and plays.
  shuffle-playlist <name>   Clears queue, loads saved MPD playlist, enables random, plays.
  clear-queue               Clears the MPD queue.
"""

from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time

HOME = os.path.expanduser("~")
STATE_DIR = os.path.join(HOME, ".local", "state", "lumin")
SEEN_PATH = os.path.join(STATE_DIR, "music-seen.json")
ART_CACHE = os.path.join(HOME, ".cache", "lumin", "music-art")

COVER_NAMES = (
    "cover.jpg", "cover.jpeg", "cover.png", "cover.webp",
    "folder.jpg", "folder.jpeg", "folder.png", "folder.webp",
    "front.jpg", "front.jpeg", "front.png", "album.jpg", "album.png",
)


def run_mpc(args, timeout=4.0, binary=False, stdin_bytes=None):
    try:
        r = subprocess.run(
            ["mpc"] + args,
            input=stdin_bytes,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=timeout,
        )
        if r.returncode != 0:
            return b"" if binary else ""
        return r.stdout if binary else r.stdout.decode("utf-8", "ignore")
    except Exception:
        return b"" if binary else ""


def title_from_path(uri):
    base = os.path.basename(uri.rstrip("/"))
    stem, _ = os.path.splitext(base)
    return stem or base or "Untitled"


def detect_music_dir():
    """Find MPD's music_directory as a local fallback if mpc readpicture isn't supported."""
    for cfg in (
        os.path.join(HOME, ".config", "mpd", "mpd.conf"),
        os.path.join(HOME, ".mpdconf"),
        "/etc/mpd.conf",
    ):
        if not os.path.isfile(cfg):
            continue
        try:
            with open(cfg, "r", encoding="utf-8", errors="ignore") as f:
                for line in f:
                    s = line.strip()
                    if s.startswith("#"):
                        continue
                    m = re.match(r'^music_directory\s+"([^"]+)"', s)
                    if m:
                        p = os.path.expanduser(m.group(1))
                        if os.path.isdir(p):
                            return p
        except OSError:
            pass
    default_music = os.path.join(HOME, "Music")
    return default_music if os.path.isdir(default_music) else ""


def load_seen():
    if not os.path.isfile(SEEN_PATH):
        return {}
    try:
        with open(SEEN_PATH, "r", encoding="utf-8") as f:
            d = json.load(f)
        if isinstance(d, dict):
            return d
    except Exception:
        pass
    return {}


def mark_seen(uris):
    if not uris:
        return
    os.makedirs(STATE_DIR, exist_ok=True)
    seen = load_seen()
    now = int(time.time())
    for u in uris:
        if u:
            seen[u] = now
    # Keep last 2000 seen tracks so the file stays compact
    if len(seen) > 2000:
        ordered = sorted(seen.items(), key=lambda kv: kv[1], reverse=True)[:2000]
        seen = dict(ordered)
    fd, tmp = tempfile.mkstemp(prefix=".seen-", suffix=".json", dir=STATE_DIR)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(seen, f)
        os.replace(tmp, SEEN_PATH)
    finally:
        if os.path.exists(tmp):
            try:
                os.unlink(tmp)
            except OSError:
                pass


def art_cache_path(uri):
    h = hashlib.sha1(uri.encode("utf-8", "ignore")).hexdigest()[:20]
    return os.path.join(ART_CACHE, h + ".jpg")


def art_miss_path(uri):
    h = hashlib.sha1(uri.encode("utf-8", "ignore")).hexdigest()[:20]
    return os.path.join(ART_CACHE, h + ".none")


def fetch_all_tracks():
    raw = run_mpc(["listall", "-f", "%file%\t%title%\t%artist%\t%album%\t%time%"], timeout=8.0)
    if not raw.strip():
        return []
    tracks = []
    for line in raw.splitlines():
        if "\t" not in line:
            continue
        parts = line.split("\t")
        if len(parts) < 5:
            continue
        uri = parts[0].strip()
        if not uri:
            continue
        title = parts[1].strip() or title_from_path(uri)
        artist = parts[2].strip()
        album = parts[3].strip()
        dur = parts[4].strip()
        folder = os.path.dirname(uri)
        cp = art_cache_path(uri)
        tracks.append({
            "file": uri,
            "title": title,
            "artist": artist,
            "album": album,
            "duration": dur,
            "folder": folder,
            "art": cp if os.path.isfile(cp) else "",
        })
    return tracks


def fetch_playlists():
    raw = run_mpc(["lsplaylists"], timeout=3.0)
    if not raw.strip():
        return []
    return sorted({ln.strip() for ln in raw.splitlines() if ln.strip()}, key=str.lower)


def cmd_index(update_mpd=False):
    if update_mpd:
        run_mpc(["-q", "update", "--wait"], timeout=30.0)
    tracks = fetch_all_tracks()
    playlists = fetch_playlists()
    ok = bool(tracks or playlists or run_mpc(["status"], timeout=2.0).strip())
    print(json.dumps({
        "ok": ok,
        "tracks": tracks,
        "playlists": playlists,
        "seen": load_seen(),
        "error": "" if ok else "MPD unavailable or empty library",
    }, ensure_ascii=False))


def cmd_roll(count, exclude_raw=""):
    tracks = fetch_all_tracks()
    if not tracks:
        print("[]")
        return
    exclude = set()
    if exclude_raw:
        try:
            ex = json.loads(exclude_raw)
            if isinstance(ex, list):
                exclude = set(ex)
        except Exception:
            pass

    seen = load_seen()
    now = time.time()

    # Score tracks to strongly favor unheard / forgotten songs and artist variety
    pool = [t for t in tracks if t["file"] not in exclude]
    if len(pool) < count:
        pool = tracks[:]

    weights = []
    for t in pool:
        last = seen.get(t["file"], 0)
        if last <= 0:
            w = 5.0
        else:
            age_days = max(0.0, (now - last) / 86400.0)
            w = 0.25 + min(4.75, age_days * 0.6)
        weights.append(w)

    picked = []
    used_artists = {}
    candidates = list(zip(pool, weights))
    random.shuffle(candidates)

    # Weighted sampling without replacement, softly spreading across artists
    while len(picked) < count and candidates:
        adj_weights = []
        for t, w in candidates:
            art_key = (t["artist"] or t["folder"] or "").lower()
            penalty = 0.22 ** used_artists.get(art_key, 0) if art_key else 1.0
            adj_weights.append(w * penalty)
        total = sum(adj_weights)
        if total <= 0:
            idx = random.randrange(len(candidates))
        else:
            r = random.random() * total
            acc = 0.0
            idx = len(candidates) - 1
            for i, aw in enumerate(adj_weights):
                acc += aw
                if acc >= r:
                    idx = i
                    break
        chosen, _ = candidates.pop(idx)
        picked.append(chosen)
        art_key = (chosen["artist"] or chosen["folder"] or "").lower()
        if art_key:
            used_artists[art_key] = used_artists.get(art_key, 0) + 1

    print(json.dumps(picked, ensure_ascii=False))


def save_art_bytes(raw_bytes, dst_path):
    if not raw_bytes or len(raw_bytes) < 64:
        return False
    os.makedirs(ART_CACHE, exist_ok=True)
    fd, tmp_in = tempfile.mkstemp(prefix=".art-in-", dir=ART_CACHE)
    tmp_out = dst_path + ".part.jpg"
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(raw_bytes)
        if shutil.which("magick"):
            r = subprocess.run(
                ["magick", tmp_in + "[0]", "-auto-orient", "-thumbnail", "320x320^",
                 "-gravity", "center", "-extent", "320x320", "-quality", "86", tmp_out],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=6.0,
            )
            if r.returncode == 0 and os.path.isfile(tmp_out) and os.path.getsize(tmp_out) > 64:
                os.replace(tmp_out, dst_path)
                return True
        # Fallback: store raw JPEG/PNG directly (Qt Image reads by magic header regardless of suffix)
        os.replace(tmp_in, dst_path)
        tmp_in = ""
        return True
    except Exception:
        return False
    finally:
        if tmp_in and os.path.exists(tmp_in):
            try:
                os.unlink(tmp_in)
            except OSError:
                pass
        if os.path.exists(tmp_out):
            try:
                os.unlink(tmp_out)
            except OSError:
                pass


def extract_one_art(uri, music_dir):
    dst = art_cache_path(uri)
    if os.path.isfile(dst):
        return uri, dst
    miss = art_miss_path(uri)
    # Cache misses for 6 hours so missing-art tracks don't repeatedly spawn mpc/ffmpeg
    if os.path.isfile(miss) and (time.time() - os.path.getmtime(miss) < 21600):
        return uri, ""

    # 1. Embedded cover via MPD (`mpc readpicture`)
    data = run_mpc(["readpicture", uri], timeout=4.0, binary=True)
    if data and save_art_bytes(data, dst):
        return uri, dst

    # 2. Folder cover via MPD (`mpc albumart`)
    data = run_mpc(["albumart", uri], timeout=4.0, binary=True)
    if data and save_art_bytes(data, dst):
        return uri, dst

    # 3. Local filesystem fallback (folder cover image or ffmpeg embedded cover)
    if music_dir:
        full = os.path.join(music_dir, uri)
        folder = os.path.dirname(full)
        if os.path.isdir(folder):
            try:
                low_map = {n.lower(): os.path.join(folder, n) for n in os.listdir(folder)}
                for cand in COVER_NAMES:
                    if cand in low_map and os.path.isfile(low_map[cand]):
                        with open(low_map[cand], "rb") as f:
                            if save_art_bytes(f.read(), dst):
                                return uri, dst
            except OSError:
                pass
        if os.path.isfile(full) and shutil.which("ffmpeg"):
            os.makedirs(ART_CACHE, exist_ok=True)
            tmp_out = dst + ".ff.jpg"
            try:
                r = subprocess.run(
                    ["ffmpeg", "-v", "error", "-y", "-an", "-i", full,
                     "-frames:v", "1", "-vf", "scale=320:-2", tmp_out],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=6.0,
                )
                if r.returncode == 0 and os.path.isfile(tmp_out) and os.path.getsize(tmp_out) > 64:
                    os.replace(tmp_out, dst)
                    return uri, dst
            except Exception:
                pass
            finally:
                if os.path.exists(tmp_out):
                    try:
                        os.unlink(tmp_out)
                    except OSError:
                        pass

    try:
        os.makedirs(ART_CACHE, exist_ok=True)
        with open(miss, "w") as f:
            f.write("")
    except OSError:
        pass
    return uri, ""


def cmd_art(uris):
    os.makedirs(ART_CACHE, exist_ok=True)
    music_dir = detect_music_dir()
    unique = []
    seen = set()
    for u in uris:
        if u and u not in seen:
            seen.add(u)
            unique.append(u)
    if not unique:
        return
    with ThreadPoolExecutor(max_workers=4) as ex:
        futs = [ex.submit(extract_one_art, u, music_dir) for u in unique]
        for fut in as_completed(futs):
            try:
                uri, path = fut.result()
                sys.stdout.write(f"ART\t{uri}\t{path}\n")
                sys.stdout.flush()
            except Exception:
                pass


def parse_uri_arg(raw):
    try:
        arr = json.loads(raw)
        if isinstance(arr, list):
            return [str(x) for x in arr if x]
        if isinstance(arr, str) and arr:
            return [arr]
    except Exception:
        if raw:
            return [raw]
    return []


def _playlist_entries():
    raw = run_mpc(["playlist", "-f", "%id%\t%position%\t%file%"], timeout=3.0)
    entries = []
    for line in raw.splitlines():
        parts = line.split("\t", 2)
        if len(parts) == 3:
            entries.append((parts[0].strip(), parts[1].strip(), parts[2].strip()))
    return entries


def cmd_play(uris):
    if not uris:
        return
    before = _playlist_entries()
    # Check if the first track is already in the current queue; if single track, jump right to it!
    if len(uris) == 1:
        for _, pos, path in before:
            if path == uris[0]:
                run_mpc(["-q", "play", pos], timeout=3.0)
                mark_seen(uris)
                return
    # Otherwise insert right after current (or append if empty), then resolve the exact
    # inserted position from MPD — when `random` is enabled, `mpc insert` places songs in
    # MPD's shuffled order rather than at `cur_pos + 1`.
    before_ids = {sid for sid, _, _ in before}
    cur_raw = run_mpc(["-f", "%position%", "current"], timeout=2.0).strip()
    cur_pos = int(cur_raw) if cur_raw.isdigit() else 0
    payload = ("\n".join(uris) + "\n").encode("utf-8")
    if cur_pos > 0:
        run_mpc(["-q", "insert"], timeout=4.0, stdin_bytes=payload)
    else:
        run_mpc(["-q", "add"], timeout=4.0, stdin_bytes=payload)
    after = _playlist_entries()
    target_pos = ""
    for sid, pos, path in after:
        if sid not in before_ids and path == uris[0]:
            target_pos = pos
            break
    if not target_pos:
        for _, pos, path in reversed(after):
            if path == uris[0]:
                target_pos = pos
                break
    if not target_pos:
        target_pos = str(cur_pos + 1 if cur_pos > 0 else len(before) + 1)
    run_mpc(["-q", "play", target_pos], timeout=3.0)
    mark_seen(uris)


def cmd_queue_next(uris):
    if not uris:
        return
    cur_raw = run_mpc(["-f", "%position%", "current"], timeout=2.0).strip()
    payload = ("\n".join(uris) + "\n").encode("utf-8")
    if cur_raw.isdigit():
        run_mpc(["-q", "insert"], timeout=4.0, stdin_bytes=payload)
    else:
        run_mpc(["-q", "add"], timeout=4.0, stdin_bytes=payload)
    mark_seen(uris)


def cmd_queue_add(uris):
    if not uris:
        return
    payload = ("\n".join(uris) + "\n").encode("utf-8")
    run_mpc(["-q", "add"], timeout=4.0, stdin_bytes=payload)
    mark_seen(uris)


def cmd_shuffle_uris(uris):
    if not uris:
        return
    shuffled = uris[:]
    random.shuffle(shuffled)
    run_mpc(["-q", "clear"], timeout=3.0)
    payload = ("\n".join(shuffled) + "\n").encode("utf-8")
    run_mpc(["-q", "add"], timeout=5.0, stdin_bytes=payload)
    run_mpc(["-q", "random", "on"], timeout=2.0)
    run_mpc(["-q", "play", "1"], timeout=3.0)
    mark_seen(shuffled[:12])


def cmd_shuffle_playlist(name):
    if not name:
        return
    run_mpc(["-q", "clear"], timeout=3.0)
    run_mpc(["-q", "load", name], timeout=4.0)
    run_mpc(["-q", "shuffle"], timeout=3.0)
    run_mpc(["-q", "random", "on"], timeout=2.0)
    run_mpc(["-q", "play", "1"], timeout=3.0)


def main():
    if len(sys.argv) < 2:
        sys.exit(2)
    cmd = sys.argv[1]
    if cmd == "index":
        cmd_index(update_mpd=("--update" in sys.argv[2:]))
    elif cmd == "roll":
        count = int(sys.argv[2]) if len(sys.argv) >= 3 and sys.argv[2].isdigit() else 16
        excl = sys.argv[3] if len(sys.argv) >= 4 else ""
        cmd_roll(count, excl)
    elif cmd == "art":
        cmd_art(sys.argv[2:])
    elif cmd == "play" and len(sys.argv) >= 3:
        cmd_play(parse_uri_arg(sys.argv[2]))
    elif cmd == "queue-next" and len(sys.argv) >= 3:
        cmd_queue_next(parse_uri_arg(sys.argv[2]))
    elif cmd == "queue-add" and len(sys.argv) >= 3:
        cmd_queue_add(parse_uri_arg(sys.argv[2]))
    elif cmd == "shuffle-uris" and len(sys.argv) >= 3:
        cmd_shuffle_uris(parse_uri_arg(sys.argv[2]))
    elif cmd == "shuffle-playlist" and len(sys.argv) >= 3:
        cmd_shuffle_playlist(sys.argv[2])
    elif cmd == "clear-queue":
        run_mpc(["-q", "clear"], timeout=3.0)
    else:
        sys.exit(2)


if __name__ == "__main__":
    main()
