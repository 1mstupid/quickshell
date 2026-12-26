#!/usr/bin/env python3
"""Static QML audit for Lumin Quickshell.

Checks every .qml file in the repository for:
  1. Broken relative `import "..."` paths
  2. Unbalanced braces / parentheses / brackets (skipping comments, strings, regex literals)
  3. Duplicate property assignments inside QML object blocks
  4. Unknown member accesses on registered QML singletons (`services/qmldir`, `services/data/qmldir`)
  5. Unknown member accesses on locally imported `.pragma library` JS aliases

Run: python3 scripts/qml_audit.py
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def strip_comments_strings_regex(src: str) -> str:
    out = []
    i = 0
    n = len(src)
    prev_sig = ""
    while i < n:
        c = src[i]
        if c == "/" and i + 1 < n and src[i + 1] == "/":
            while i < n and src[i] != "\n":
                out.append(" ")
                i += 1
        elif c == "/" and i + 1 < n and src[i + 1] == "*":
            out.append("  ")
            i += 2
            while i < n and not (src[i] == "*" and i + 1 < n and src[i + 1] == "/"):
                out.append("\n" if src[i] == "\n" else " ")
                i += 1
            if i < n:
                out.append("  ")
                i += 2
        elif c in ('"', "'", "`"):
            q = c
            out.append(q)
            i += 1
            while i < n:
                if src[i] == "\\":
                    out.append("  ")
                    i += 2
                elif src[i] == q:
                    out.append(q)
                    i += 1
                    break
                else:
                    out.append("\n" if src[i] == "\n" else " ")
                    i += 1
            prev_sig = q
        elif c == "/" and prev_sig in ("", "(", "[", "{", ",", "=", ":", "?", "!", "&", "|", ";", "\n"):
            out.append("/")
            i += 1
            in_cls = False
            while i < n and src[i] != "\n":
                if src[i] == "\\":
                    out.append("  ")
                    i += 2
                elif src[i] == "[":
                    in_cls = True
                    out.append(" ")
                    i += 1
                elif src[i] == "]":
                    in_cls = False
                    out.append(" ")
                    i += 1
                elif src[i] == "/" and not in_cls:
                    out.append("/")
                    i += 1
                    break
                else:
                    out.append(" ")
                    i += 1
            prev_sig = "/"
        else:
            out.append(c)
            if not c.isspace():
                prev_sig = c
            elif c == "\n" and prev_sig not in (")", "]", '"', "'", "`"):
                prev_sig = "\n"
            i += 1
    return "".join(out)


def extract_qml_exports(abs_path: str, rel_path: str) -> set:
    with open(abs_path, encoding="utf-8") as f:
        src = f.read()
    syms = {"objectName"}
    for m in re.finditer(
        r"^\s*(?:readonly\s+|default\s+|required\s+)*property\s+[A-Za-z0-9_.<>]+\s+([A-Za-z_][\w]*)\b",
        src,
        re.M,
    ):
        nm = m.group(1)
        syms.update([nm, "on" + nm[0].upper() + nm[1:] + "Changed", nm + "Changed"])
    for m in re.finditer(r"^\s*function\s+([A-Za-z_][\w]*)\s*\(", src, re.M):
        syms.add(m.group(1))
    for m in re.finditer(r"^\s*signal\s+([A-Za-z_][\w]*)\b", src, re.M):
        nm = m.group(1)
        syms.update([nm, "on" + nm[0].upper() + nm[1:]])
    if rel_path == "services/UserSettings.qml":
        settings_js = os.path.join(ROOT, "services/Settings.js")
        if os.path.exists(settings_js):
            with open(settings_js, encoding="utf-8") as sf:
                for m in re.finditer(r'key:\s*"([A-Za-z_][\w]*)"', sf.read()):
                    syms.add(m.group(1))
    return syms


def extract_js_exports(abs_path: str) -> set:
    with open(abs_path, encoding="utf-8") as f:
        src = f.read()
    syms = set()
    for m in re.finditer(r"^\s*function\s+([A-Za-z_$][\w$]*)\s*\(", src, re.M):
        syms.add(m.group(1))
    for m in re.finditer(r"^\s*(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=", src, re.M):
        syms.add(m.group(1))
    return syms


def check_balance(rel: str, clean: str) -> list:
    errs = []
    stack = []
    pairs = {"}": "{", ")": "(", "]": "["}
    line = 1
    for ch in clean:
        if ch == "\n":
            line += 1
        elif ch in "{([":
            stack.append((ch, line))
        elif ch in "})]":
            if not stack or stack[-1][0] != pairs[ch]:
                errs.append(f"{rel}:{line}: unmatched '{ch}'")
            else:
                stack.pop()
    for ch, ln in stack:
        errs.append(f"{rel}:{ln}: unclosed '{ch}'")
    return errs


def check_duplicate_props(rel: str, clean: str) -> list:
    errs = []
    stack = []
    for ln, raw in enumerate(clean.splitlines(), 1):
        s = raw.strip()
        if not s:
            continue
        if stack and stack[-1][0]:
            m = re.match(r"^([a-z_][A-Za-z0-9_.]*)\s*:", s)
            if m and not s.startswith("default:") and not s.startswith("case "):
                prop = m.group(1)
                if not prop.startswith("on") and prop not in (
                    "id",
                    "anchors",
                    "font",
                    "border",
                    "margins",
                    "Layout",
                ):
                    if prop in stack[-1][1]:
                        errs.append(
                            f"{rel}:{ln}: duplicate property '{prop}' (first at line {stack[-1][1][prop]})"
                        )
                    else:
                        stack[-1][1][prop] = ln
        for idx, ch in enumerate(s):
            if ch == "{":
                pref = s[:idx].strip()
                is_obj = bool(
                    re.match(r"^(?:component\s+\w+\s*:\s*)?[A-Z][A-Za-z0-9_.]*$", pref)
                ) or pref in ("anchors", "margins", "font", "border")
                stack.append((is_obj, {}, ln))
            elif ch == "}" and stack:
                stack.pop()
    return errs


def main() -> int:
    all_qml = []
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if not d.startswith(".")]
        for fn in sorted(filenames):
            if fn.endswith(".qml"):
                all_qml.append(os.path.relpath(os.path.join(dirpath, fn), ROOT))

    singleton_exports = {}
    for qmldir in ("services/qmldir", "services/data/qmldir"):
        qpath = os.path.join(ROOT, qmldir)
        if not os.path.exists(qpath):
            continue
        base = os.path.dirname(qmldir)
        with open(qpath, encoding="utf-8") as f:
            for line in f:
                m = re.match(r"^\s*singleton\s+(\w+)\s+(\S+)", line)
                if m:
                    rel_target = os.path.join(base, m.group(2))
                    abs_target = os.path.join(ROOT, rel_target)
                    if os.path.exists(abs_target):
                        singleton_exports[m.group(1)] = extract_qml_exports(abs_target, rel_target)

    js_cache = {}
    errors = []

    for rel in all_qml:
        abs_p = os.path.join(ROOT, rel)
        with open(abs_p, encoding="utf-8") as f:
            src = f.read()

        js_aliases = {}
        for m in re.finditer(r'^\s*import\s+"([^"]+)"(?:\s+as\s+(\w+))?', src, re.M):
            imp, alias = m.group(1), m.group(2)
            resolved = os.path.normpath(os.path.join(os.path.dirname(abs_p), imp))
            if not os.path.exists(resolved):
                errors.append(f"{rel}: broken import '{imp}'")
            elif alias and resolved.endswith(".js"):
                if resolved not in js_cache:
                    js_cache[resolved] = extract_js_exports(resolved)
                js_aliases[alias] = js_cache[resolved]

        clean = strip_comments_strings_regex(src)
        errors.extend(check_balance(rel, clean))
        errors.extend(check_duplicate_props(rel, clean))

        for sname, syms in singleton_exports.items():
            for m in re.finditer(r"(?<![.\w])" + re.escape(sname) + r"\.([A-Za-z_][\w]*)", clean):
                if m.group(1) not in syms:
                    ln = clean[: m.start()].count("\n") + 1
                    errors.append(f"{rel}:{ln}: unknown singleton member {sname}.{m.group(1)}")

        for alias, syms in js_aliases.items():
            for m in re.finditer(r"(?<![.\w])" + re.escape(alias) + r"\.([A-Za-z_$][\w$]*)", clean):
                if m.group(1) not in syms:
                    ln = clean[: m.start()].count("\n") + 1
                    errors.append(f"{rel}:{ln}: unknown JS import member {alias}.{m.group(1)}")

    if errors:
        print("QML AUDIT FAILED:")
        for e in errors:
            print("  ✗", e)
        return 1

    print(f"QML audit passed across all {len(all_qml)} files (0 errors).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
