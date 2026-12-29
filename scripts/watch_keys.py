#!/usr/bin/env python3
"""
Captures Linux evdev keyboard events during a Ophelia `@watch` session and writes a
compact, millisecond-accurate typing telemetry & keystroke timeline report.

Stdlib-only (no python-evdev dependency). Requires read access to `/dev/input/event*`
(user in the `input` group). Stops cleanly on SIGINT/SIGTERM or after `duration` seconds
so the output file is always flushed before exiting.

Usage:
    python3 scripts/watch_keys.py <output_path> [duration_sec]
"""

import glob
import json
import math
import os
import select
import signal
import statistics
import struct
import subprocess
import sys
import time

EV_KEY = 1
EVENT_STRUCT = struct.Struct("llHHI")
EVENT_SIZE = EVENT_STRUCT.size

# Standard Linux input-event-codes.h mapping (US QWERTY base names)
KEY_NAMES = {
    1: "Esc",
    2: "1", 3: "2", 4: "3", 5: "4", 6: "5", 7: "6", 8: "7", 9: "8", 10: "9", 11: "0",
    12: "-", 13: "=", 14: "Backspace", 15: "Tab",
    16: "q", 17: "w", 18: "e", 19: "r", 20: "t", 21: "y", 22: "u", 23: "i", 24: "o", 25: "p",
    26: "[", 27: "]", 28: "Enter", 29: "LCtrl",
    30: "a", 31: "s", 32: "d", 33: "f", 34: "g", 35: "h", 36: "j", 37: "k", 38: "l",
    39: ";", 40: "'", 41: "`", 42: "LShift", 43: "\\",
    44: "z", 45: "x", 46: "c", 47: "v", 48: "b", 49: "n", 50: "m",
    51: ",", 52: ".", 53: "/", 54: "RShift", 55: "KP*", 56: "LAlt", 57: "Space",
    58: "CapsLock",
    59: "F1", 60: "F2", 61: "F3", 62: "F4", 63: "F5", 64: "F6",
    65: "F7", 66: "F8", 67: "F9", 68: "F10", 69: "NumLock", 70: "ScrollLock",
    71: "KP7", 72: "KP8", 73: "KP9", 74: "KP-", 75: "KP4", 76: "KP5", 77: "KP6",
    78: "KP+", 79: "KP1", 80: "KP2", 81: "KP3", 82: "KP0", 83: "KP.",
    86: "<>", 87: "F11", 88: "F12", 96: "KPEnter", 97: "RCtrl", 98: "KP/",
    99: "PrintScr", 100: "RAlt", 102: "Home", 103: "Up", 104: "PgUp",
    105: "Left", 106: "Right", 107: "End", 108: "Down", 109: "PgDn",
    110: "Insert", 111: "Delete", 125: "LSuper", 126: "RSuper", 127: "Menu",
}

MOD_KEYS = {"LShift", "RShift", "LCtrl", "RCtrl", "LAlt", "RAlt", "LSuper", "RSuper"}
SHIFT_KEYS = {"LShift", "RShift"}

PRINTABLE_KEYS = set(
    "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./`"
) | {"Space"}

SHIFT_CHAR = {
    "1": "!", "2": "@", "3": "#", "4": "$", "5": "%", "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
    "-": "_", "=": "+", "[": "{", "]": "}", "\\": "|", ";": ":", "'": '"', ",": "<", ".": ">", "/": "?", "`": "~",
}

# Standard touch-typing QWERTY finger assignment
FINGER_MAP = {}
for _f, _keys in [
    ("L-pinky", ["`", "1", "q", "a", "z", "Tab", "CapsLock", "LShift", "LCtrl", "Esc"]),
    ("L-ring", ["2", "w", "s", "x"]),
    ("L-middle", ["3", "e", "d", "c"]),
    ("L-index", ["4", "5", "r", "t", "f", "g", "v", "b"]),
    ("R-index", ["6", "7", "y", "u", "h", "j", "n", "m"]),
    ("R-middle", ["8", "i", "k", ","]),
    ("R-ring", ["9", "o", "l", "."]),
    ("R-pinky", ["0", "-", "=", "p", "[", "]", "\\", ";", "'", "/", "Backspace", "Enter", "RShift", "RCtrl"]),
    ("Thumb", ["Space", "LAlt", "RAlt"]),
]:
    for _k in _keys:
        FINGER_MAP[_k] = _f

FINGER_ORDER = [
    "L-pinky", "L-ring", "L-middle", "L-index",
    "R-index", "R-middle", "R-ring", "R-pinky", "Thumb",
]


def hand_of(key_name):
    f = FINGER_MAP.get(key_name, "")
    if f.startswith("L-"):
        return "L"
    if f.startswith("R-"):
        return "R"
    if f == "Thumb":
        return "T"
    return ""


def _has_letter_keys(cap_key_hex):
    """Return True if the evdev key capability bitmask includes standard A-Z letter keys."""
    words = [int(w, 16) for w in cap_key_hex.split()]
    if not words:
        return False
    # Linux sysfs prints unsigned-long words MSB-first; the lowest word holds keys 0..31 or 0..63.
    word_bits = struct.calcsize("L") * 8
    low = words[-1]
    if word_bits == 32 and len(words) >= 2:
        low |= words[-2] << 32
    # Check Q..P (16..25) and A..L (30..38)
    needed = 0
    for code in list(range(16, 26)) + list(range(30, 39)):
        needed |= 1 << code
    return (low & needed) == needed


def find_keyboard_devices():
    devs = []
    for sys_ev in sorted(glob.glob("/sys/class/input/event*")):
        ev_name = os.path.basename(sys_ev)
        dev_path = f"/dev/input/{ev_name}"
        try:
            with open(f"{sys_ev}/device/capabilities/key", "r", encoding="utf-8") as f:
                cap = f.read().strip()
            if not _has_letter_keys(cap):
                continue
            fd = os.open(dev_path, os.O_RDONLY | os.O_NONBLOCK)
            devs.append((fd, dev_path))
        except OSError:
            continue
    return devs


def detect_layout():
    try:
        res = subprocess.run(
            ["hyprctl", "devices", "-j"],
            capture_output=True, text=True, timeout=0.4, check=False,
        )
        if res.returncode == 0 and res.stdout.strip():
            data = json.loads(res.stdout)
            kbds = data.get("keyboards", [])
            main = next((k for k in kbds if k.get("main")), kbds[0] if kbds else None)
            if main:
                lay = main.get("layout", "")
                km = main.get("active_keymap", "")
                if lay and km:
                    return f"{lay} / {km}"
                return km or lay or "unknown"
    except Exception:
        pass
    return "us (assumed)"


def percentile(vals, p):
    if not vals:
        return 0.0
    s = sorted(vals)
    idx = (len(s) - 1) * p
    lo = int(math.floor(idx))
    hi = int(math.ceil(idx))
    if lo == hi:
        return s[lo]
    return s[lo] + (s[hi] - s[lo]) * (idx - lo)


def fmt_key_display(key, mods):
    if key == "Space":
        return "Space"
    # Highlight combos when Ctrl/Alt/Super are held
    non_shift = [m for m in mods if m not in SHIFT_KEYS]
    if non_shift and key not in MOD_KEYS:
        prefix = "+".join(
            m.replace("LCtrl", "Ctrl").replace("RCtrl", "Ctrl")
             .replace("LAlt", "Alt").replace("RAlt", "Alt")
             .replace("LSuper", "Super").replace("RSuper", "Super")
            for m in non_shift
        )
        if any(m in SHIFT_KEYS for m in mods):
            prefix += "+Shift"
        return f"{prefix}+{key}"
    return key


def render_typed_char(key, mods):
    if any(m in mods for m in ("LCtrl", "RCtrl", "LAlt", "RAlt", "LSuper", "RSuper")):
        if key == "Backspace" and ("LCtrl" in mods or "RCtrl" in mods):
            return "[C-BS]"
        if key == "w" and ("LCtrl" in mods or "RCtrl" in mods):
            return "[C-W]"
        return ""
    if key == "Backspace":
        return "[BS]"
    if key == "Enter":
        return "[RET]"
    if key == "Tab":
        return "[TAB]"
    if key == "Space":
        return " "
    if key not in PRINTABLE_KEYS:
        return ""
    shifted = ("LShift" in mods or "RShift" in mods)
    if len(key) == 1 and "a" <= key <= "z":
        return key.upper() if shifted else key
    if shifted and key in SHIFT_CHAR:
        return SHIFT_CHAR[key]
    return key


def build_report(events, capture_sec, layout, device_count):
    """
    events: list of dicts:
      { "t": rel_sec, "key": str, "code": int, "mods": tuple, "hold_ms": float|None }
    Only physical keydowns (auto-repeats excluded).
    """
    n_total = len(events)
    lines = [
        f"# Watch Keystroke Export ({n_total} keydowns, {capture_sec:.1f}s, layout: {layout})"
    ]
    if device_count == 0:
        lines.append("Note: no readable keyboard device under /dev/input/event*.")
        return "\n".join(lines) + "\n"
    if n_total == 0:
        lines.append("No keystrokes captured during this recording.")
        return "\n".join(lines) + "\n"

    # Separate typing flow events (printable keys without Ctrl/Alt/Super) vs corrections/shortcuts.
    # `seg` increments across corrections/nav/shortcuts so bigrams & IKI never bridge a Backspace or Enter.
    typing_ev = []
    seg = 0
    bs_count = 0
    word_del_count = 0
    del_count = 0
    non_typing_counts = {}
    shortcut_counts = {}
    shift_counts = {"LShift": 0, "RShift": 0}
    same_hand_shifts = []
    opp_hand_shifts = 0
    shift_overheads = []
    corrected_keys = {}
    typed_flow_chars = []
    recent_typed_stack = []

    last_shift_down = None  # (t, "LShift"|"RShift")

    for ev in events:
        k = ev["key"]
        mods = ev["mods"]
        t = ev["t"]
        has_cmd_mod = any(m in mods for m in ("LCtrl", "RCtrl", "LAlt", "RAlt", "LSuper", "RSuper"))

        ch = render_typed_char(k, mods)
        if ch:
            typed_flow_chars.append(ch)

        if k in SHIFT_KEYS:
            shift_counts[k] += 1
            last_shift_down = (t, k)
            continue

        if k in MOD_KEYS:
            continue

        if has_cmd_mod:
            seg += 1
            combo = fmt_key_display(k, mods)
            shortcut_counts[combo] = shortcut_counts.get(combo, 0) + 1
            if (k == "Backspace" or k == "w") and ("LCtrl" in mods or "RCtrl" in mods):
                word_del_count += 1
                # Pop last word from stack
                while recent_typed_stack and recent_typed_stack[-1] == "Space":
                    recent_typed_stack.pop()
                while recent_typed_stack and recent_typed_stack[-1] != "Space":
                    recent_typed_stack.pop()
            continue

        if k == "Backspace":
            seg += 1
            bs_count += 1
            non_typing_counts[k] = non_typing_counts.get(k, 0) + 1
            if recent_typed_stack:
                bad = recent_typed_stack.pop()
                corrected_keys[bad] = corrected_keys.get(bad, 0) + 1
            continue

        if k == "Delete":
            seg += 1
            del_count += 1
            non_typing_counts[k] = non_typing_counts.get(k, 0) + 1
            continue

        if k in PRINTABLE_KEYS:
            typing_ev.append((ev, seg))
            recent_typed_stack.append(k)
            # Check shift-hand pairing
            used_shift = "LShift" if "LShift" in mods else ("RShift" if "RShift" in mods else "")
            if used_shift:
                kh = hand_of(k)
                sh = "L" if used_shift == "LShift" else "R"
                if kh in ("L", "R"):
                    if kh == sh:
                        same_hand_shifts.append(f"{used_shift}+{k}")
                    else:
                        opp_hand_shifts += 1
                if last_shift_down and last_shift_down[1] == used_shift:
                    dt_ms = (t - last_shift_down[0]) * 1000.0
                    if 0 <= dt_ms <= 800:
                        shift_overheads.append(dt_ms)
                    last_shift_down = None
        else:
            seg += 1
            non_typing_counts[k] = non_typing_counts.get(k, 0) + 1

    # Compute WPM & cadence metrics on typing_ev
    n_typing = len(typing_ev)
    lines.append("## Typing Summary")
    if n_typing >= 2:
        active_sec = max(0.05, typing_ev[-1][0]["t"] - typing_ev[0][0]["t"])
        gross_wpm = (n_typing / 5.0) / (active_sec / 60.0)
        # Approximate net chars: subtract 1 per Backspace or 5 per word delete
        net_chars = max(0, n_typing - bs_count - 5 * word_del_count)
        net_wpm = (net_chars / 5.0) / (active_sec / 60.0)

        # Peak 3-second sliding burst WPM
        peak_wpm = gross_wpm
        if active_sec >= 2.5:
            j = 0
            for i in range(n_typing):
                while typing_ev[i][0]["t"] - typing_ev[j][0]["t"] > 3.0:
                    j += 1
                span = typing_ev[i][0]["t"] - typing_ev[j][0]["t"]
                if span >= 1.5 and (i - j + 1) >= 8:
                    wpm = ((i - j + 1) / 5.0) / (span / 60.0)
                    if wpm > peak_wpm:
                        peak_wpm = wpm

        lines.append(
            f"- Active typing: {active_sec:.1f}s | Typing keys: {n_typing} | "
            f"Gross WPM: {gross_wpm:.1f} | Net WPM: {net_wpm:.1f} | Peak 3s burst: {peak_wpm:.1f} WPM"
        )
    else:
        lines.append(f"- Typing keys: {n_typing} (too few for WPM)")

    total_corr = bs_count + word_del_count + del_count
    if total_corr > 0 or n_typing > 0:
        corr_pct = (100.0 * (bs_count + word_del_count) / max(1, n_typing))
        corr_summary = f"- Corrections: {bs_count} Backspace"
        if word_del_count:
            corr_summary += f", {word_del_count} word-delete (Ctrl+BS/W)"
        if del_count:
            corr_summary += f", {del_count} Delete"
        corr_summary += f" ({corr_pct:.1f}% correction rate)"
        if corrected_keys:
            top_corr = sorted(corrected_keys.items(), key=lambda x: (-x[1], x[0]))[:8]
            corr_summary += " | Most corrected: " + ", ".join(f"{k}({c})" for k, c in top_corr)
        lines.append(corr_summary)

    # Inter-key intervals, dwell, rollover, bigrams, hand alternation, per-finger stats
    ikis = []
    dwells = [ev["hold_ms"] for ev, _ in typing_ev if ev["hold_ms"] is not None and 5 <= ev["hold_ms"] <= 1000]
    flight_gaps = []
    rollover_count = 0
    rollover_total = 0

    alt_ikis = []
    same_hand_ikis = []
    sfb_ikis = []
    bigram_ikis = {}
    key_ikis = {}
    finger_ikis = {}
    finger_dwells = {}
    pauses = []

    for ev, _ in typing_ev:
        f = FINGER_MAP.get(ev["key"], "")
        if f and ev["hold_ms"] is not None and 5 <= ev["hold_ms"] <= 1000:
            finger_dwells.setdefault(f, []).append(ev["hold_ms"])

    for i in range(1, n_typing):
        prev, prev_seg = typing_ev[i - 1]
        cur, cur_seg = typing_ev[i]
        if prev_seg != cur_seg:
            continue
        dt_ms = (cur["t"] - prev["t"]) * 1000.0
        if dt_ms <= 0:
            continue
        if dt_ms <= 1500.0:
            ikis.append(dt_ms)
            k1, k2 = prev["key"], cur["key"]
            bg = f"{k1}->{k2}"
            bigram_ikis.setdefault(bg, []).append(dt_ms)
            key_ikis.setdefault(k2, []).append(dt_ms)
            f1, f2 = FINGER_MAP.get(k1, ""), FINGER_MAP.get(k2, "")
            if f2:
                finger_ikis.setdefault(f2, []).append(dt_ms)
            h1, h2 = hand_of(k1), hand_of(k2)
            if h1 in ("L", "R") and h2 in ("L", "R"):
                if h1 != h2:
                    alt_ikis.append(dt_ms)
                else:
                    same_hand_ikis.append(dt_ms)
                    if f1 and f1 == f2 and k1 != k2:
                        sfb_ikis.append(dt_ms)

            # Rollover / flight gap (press_i - release_{i-1})
            if prev["hold_ms"] is not None and prev["hold_ms"] <= 1000:
                gap = dt_ms - prev["hold_ms"]
                flight_gaps.append(gap)
                rollover_total += 1
                if gap < 0:
                    rollover_count += 1

        if dt_ms <= 5000.0:
            pauses.append((dt_ms, cur["t"], prev["key"], cur["key"]))

    if ikis:
        med_iki = statistics.median(ikis)
        mean_iki = statistics.mean(ikis)
        p75 = percentile(ikis, 0.75)
        p90 = percentile(ikis, 0.90)
        sd = statistics.stdev(ikis) if len(ikis) >= 2 else 0.0
        lines.append(
            f"- Cadence (IKI): median {med_iki:.0f}ms, mean {mean_iki:.0f}ms, "
            f"p75 {p75:.0f}ms, p90 {p90:.0f}ms, stdev {sd:.0f}ms"
        )
    else:
        med_iki = 0.0

    if dwells:
        lines.append(
            f"- Dwell (hold): median {statistics.median(dwells):.0f}ms, "
            f"mean {statistics.mean(dwells):.0f}ms, p90 {percentile(dwells, 0.90):.0f}ms"
        )

    if rollover_total > 0:
        ro_pct = 100.0 * rollover_count / rollover_total
        med_gap = statistics.median(flight_gaps)
        lines.append(
            f"- Rollover (key overlap): {ro_pct:.0f}% ({rollover_count}/{rollover_total}) | "
            f"median flight gap: {med_gap:+.0f}ms (negative = overlap)"
        )

    hand_parts = []
    if alt_ikis:
        hand_parts.append(f"alternating {statistics.median(alt_ikis):.0f}ms (n={len(alt_ikis)})")
    if same_hand_ikis:
        hand_parts.append(f"same-hand {statistics.median(same_hand_ikis):.0f}ms (n={len(same_hand_ikis)})")
    if sfb_ikis:
        hand_parts.append(f"same-finger SFB {statistics.median(sfb_ikis):.0f}ms (n={len(sfb_ikis)})")
    if hand_parts:
        lines.append("- Hand flow: " + " | ".join(hand_parts))

    total_shifts = shift_counts["LShift"] + shift_counts["RShift"]
    if total_shifts > 0:
        sh_line = f"- Shift usage: LShift={shift_counts['LShift']}, RShift={shift_counts['RShift']}"
        sh_total_paired = len(same_hand_shifts) + opp_hand_shifts
        if sh_total_paired > 0:
            sh_line += f" | same-hand Shift: {len(same_hand_shifts)}/{sh_total_paired}"
            if same_hand_shifts:
                sample = ", ".join(same_hand_shifts[:5])
                sh_line += f" (e.g. {sample})"
        if shift_overheads:
            sh_line += f" | Shift->char overhead: {statistics.median(shift_overheads):.0f}ms"
        lines.append(sh_line)

    if shortcut_counts:
        top_sc = sorted(shortcut_counts.items(), key=lambda x: (-x[1], x[0]))[:8]
        lines.append("- Shortcuts: " + ", ".join(f"{k}({c})" for k, c in top_sc))

    if non_typing_counts:
        top_nt = sorted(non_typing_counts.items(), key=lambda x: (-x[1], x[0]))[:8]
        lines.append("- Nav/edit keys: " + ", ".join(f"{k}={c}" for k, c in top_nt))

    # Per-finger breakdown
    finger_lines = []
    for f in FINGER_ORDER:
        fi = finger_ikis.get(f, [])
        fd = finger_dwells.get(f, [])
        if not fi and not fd:
            continue
        parts = []
        if fi:
            parts.append(f"IKI {statistics.median(fi):.0f}ms (n={len(fi)})")
        if fd:
            parts.append(f"dwell {statistics.median(fd):.0f}ms")
        finger_lines.append(f"- {f}: " + ", ".join(parts))
    if finger_lines:
        lines.append("")
        lines.append("## Per-Finger Timing (QWERTY standard map)")
        lines.extend(finger_lines)

    # Slowest & fastest bigrams
    if bigram_ikis:
        scored = []
        for bg, vals in bigram_ikis.items():
            k1, k2 = bg.split("->", 1)
            f1, f2 = FINGER_MAP.get(k1, ""), FINGER_MAP.get(k2, "")
            is_sfb = bool(f1 and f1 == f2 and k1 != k2)
            scored.append((statistics.median(vals), len(vals), bg, is_sfb))
        scored.sort(key=lambda x: (-x[0], -x[1]))
        lines.append("")
        lines.append("## Slowest Bigrams (median IKI)")
        for med, cnt, bg, is_sfb in scored[:10]:
            tag = " [SFB]" if is_sfb else ""
            lines.append(f"- {bg}{tag}: {med:.0f}ms (n={cnt})")

        if len(scored) >= 6:
            fastest = sorted(scored, key=lambda x: (x[0], -x[1]))[:5]
            lines.append("- Fastest bigrams: " + ", ".join(f"{bg} {med:.0f}ms" for med, _, bg, _ in fastest))

    # Slowest individual keys (incoming IKI)
    if key_ikis:
        k_scored = sorted(
            ((statistics.median(v), len(v), k) for k, v in key_ikis.items()),
            key=lambda x: (-x[0], -x[1]),
        )[:8]
        lines.append("")
        lines.append("## Slowest Keys (median incoming IKI)")
        lines.append("- " + ", ".join(f"{k}: {med:.0f}ms (n={cnt})" for med, cnt, k in k_scored))

    # Hesitation pauses
    pause_thresh = max(350.0, 2.5 * med_iki) if med_iki > 0 else 400.0
    big_pauses = [p for p in pauses if p[0] >= pause_thresh]
    big_pauses.sort(key=lambda x: -x[0])
    if big_pauses:
        lines.append("")
        lines.append(f"## Hesitation Pauses (>={pause_thresh:.0f}ms)")
        for dt_ms, ts, k1, k2 in big_pauses[:8]:
            lines.append(f"- t={ts:.2f}s: {k1} -> {k2} ({dt_ms:.0f}ms)")

    # Reconstructed typed flow (compact, capped)
    if typed_flow_chars:
        flow = "".join(typed_flow_chars)
        if len(flow) > 500:
            flow = flow[:497] + "..."
        lines.append("")
        lines.append("## Typed Flow")
        lines.append(flow)

    # Compact timestamped timeline (synced to t=0.000s of video, capped to stay token-efficient)
    lines.append("")
    cap = 220
    header_suffix = f" (showing first {cap} of {n_total})" if n_total > cap else ""
    lines.append(f"## Keystroke Timeline{header_suffix}")
    prev_t = None
    for ev in events[:cap]:
        t = ev["t"]
        label = fmt_key_display(ev["key"], ev["mods"])
        iki_str = f"+{(t - prev_t) * 1000.0:.0f}ms" if prev_t is not None else "+0ms"
        prev_t = t
        hold_str = f", hold {ev['hold_ms']:.0f}ms" if ev["hold_ms"] is not None else ""
        lines.append(f"+{t:.3f}s {label} ({iki_str}{hold_str})")

    return "\n".join(lines) + "\n"


def main():
    if len(sys.argv) < 2:
        sys.stderr.write("Usage: watch_keys.py <output_path> [duration_sec]\n")
        return 2

    out_path = sys.argv[1]
    duration = float(sys.argv[2]) if len(sys.argv) >= 3 else 8.0
    duration = max(1.0, min(120.0, duration))

    stop = False

    def _on_sig(_signum, _frame):
        nonlocal stop
        stop = True

    signal.signal(signal.SIGINT, _on_sig)
    signal.signal(signal.SIGTERM, _on_sig)

    devs = find_keyboard_devices()
    fds = [fd for fd, _ in devs]
    t0_mono = time.monotonic()
    t0_wall = time.time()
    deadline = t0_mono + duration

    events = []
    # Map code -> (index in `events`, press relative time in sec)
    active_downs = {}
    held_mods = set()
    last_ev_by_key = {}  # (code, value) -> (ts, fd) for cross-device dedup

    try:
        while not stop:
            now_mono = time.monotonic()
            rem = deadline - now_mono
            if rem <= 0:
                break
            if not fds:
                time.sleep(min(0.1, rem))
                continue
            try:
                ready, _, _ = select.select(fds, [], [], min(0.1, rem))
            except (InterruptedError, OSError):
                if stop:
                    break
                continue
            for fd in ready:
                while True:
                    try:
                        chunk = os.read(fd, EVENT_SIZE * 32)
                    except BlockingIOError:
                        break
                    except OSError:
                        break
                    if not chunk:
                        break
                    now_wall = time.time()
                    now_rel_mono = time.monotonic() - t0_mono
                    for off in range(0, len(chunk) - (len(chunk) % EVENT_SIZE), EVENT_SIZE):
                        tv_sec, tv_usec, ev_type, code, value = EVENT_STRUCT.unpack_from(chunk, off)
                        if ev_type != EV_KEY or value not in (0, 1):
                            continue
                        # Use kernel microsecond evdev timestamp when on CLOCK_REALTIME
                        ev_wall = tv_sec + tv_usec * 1e-6
                        ev_t = (ev_wall - t0_wall) if abs(ev_wall - now_wall) < 60.0 else now_rel_mono
                        ev_t = max(0.0, ev_t)
                        # Deduplicate identical key event from mirror HID nodes within 2ms
                        prev_seen = last_ev_by_key.get((code, value))
                        if prev_seen and prev_seen[1] != fd and abs(ev_t - prev_seen[0]) < 0.002:
                            continue
                        last_ev_by_key[(code, value)] = (ev_t, fd)

                        name = KEY_NAMES.get(code, f"KEY_{code}")
                        if value == 1:
                            rec = {
                                "t": ev_t,
                                "key": name,
                                "code": code,
                                "mods": tuple(sorted(held_mods)),
                                "hold_ms": None,
                            }
                            idx = len(events)
                            events.append(rec)
                            active_downs[code] = (idx, ev_t)
                            if name in MOD_KEYS:
                                held_mods.add(name)
                        elif value == 0:
                            if name in MOD_KEYS:
                                held_mods.discard(name)
                            down_info = active_downs.pop(code, None)
                            if down_info is not None:
                                idx, down_t = down_info
                                events[idx]["hold_ms"] = max(0.0, (ev_t - down_t) * 1000.0)
    finally:
        for fd, _ in devs:
            try:
                os.close(fd)
            except OSError:
                pass

    elapsed = max(0.1, time.monotonic() - t0_mono)
    layout = detect_layout()
    report = build_report(events, elapsed, layout, len(devs))

    tmp_path = out_path + ".tmp"
    with open(tmp_path, "w", encoding="utf-8") as f:
        f.write(report)
    os.replace(tmp_path, out_path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
