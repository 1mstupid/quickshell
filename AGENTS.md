# Lumin Quickshell — Agent Guidelines

Quickshell desktop shell in QML/JS for NixOS + Hyprland. Single-user setup; optimize for keyboard speed, visual cleanliness, and zero reload regressions.

## Design & UX
- **Keyboard-first, mouse-optional:** Every panel and overlay must be 100% operable via keyboard (`h/j/k/l` + arrows, `Tab`/`Shift+Tab`, `1`–`N`, `Space`/`Enter`, `Esc`, `Ctrl+z`/`u` undo). Never add hover-only interactions or desktop widgets that require pointer clicks to use.
- **No inline keybind clutter:** Do not render shortcut hints (`[Esc]`, `(Enter)`, `^k`, keycap badges) inside panel footers, headers, or buttons. Document all bindings and `qs ipc call` targets in `KEYBINDINGS.md`.
- **Consistent bindings:** `y` / `Ctrl+y` yanks or copies (`text/uri-list` or primary content), `Shift+Y` / `Ctrl+Shift+Y` copies plain path/text, `a` or `/` focuses add/search, `Esc` steps back one level at a time, and destructive actions either arm on double-tap or provide a 5-second undo.
- **Pragmatic bloat removal:** Prefer cleanly deleting unused widgets, pages, and singletons over leaving dead legacy toggles behind.

## Architecture & NixOS
- **Pure JS cores + thin QML views:** Keep parsing, sorting, analytics, and state mutations in `.pragma library` `.js` files (`services/data/PlannerCore.js`, `PlannerMath.js`, `services/OpheliaParse.js`, `BarLayout.js`, `widgets/app_launcher/Query.js`) with **zero QML imports** so they run directly under Node (`node tests/*.test.mjs`).
- **Dependency direction:** `services/` must never import `widgets/`. Communicate via signals or state singletons (`PillState`, `DrawerState`). All overlays must coordinate exclusivity through `PillState.claim("<name>")` and respect `FocusMode.active`.
- **Paired settings:** Every setting is declared in both `services/Settings.js` (schema) and `services/UserSettings.qml` (typed property). Keep them in sync when adding or removing keys.
- **Terminals & editors (NixOS):** Always use `UserSettings.openTerminal(dir, cmdArgs)` or `UserSettings.openInEditor(path, seedText)`. Never spawn raw `ghostty -e ...` — NixOS wraps `ghostty` with `--config-file=...` which clobbers `-e`, and daemonized Ghostty has a minimal `PATH`. Never hardcode `/usr/bin/...`.
- **State & migrations:** Persist shell state atomically under `~/.local/state/lumin/*.json` (`FileView` with `atomicWrites: true`, `watchChanges: true`). Legacy migrations (`todo.md`, `schedule.md`, `habits.json`) must remain one-time and strictly non-destructive.

## QML / Quickshell Footguns
- `FileView`, `Process`, `IpcHandler`, and `StdioCollector` require `import Quickshell.Io`.
- Never assign the same property twice in a QML object block, write to a `readonly property`, or attach `onFooChanged` for a non-existent property.
- Reference a reactive counter (e.g. `Planner.revision`) inside QML bindings that call JS helper functions over nested state objects/arrays.
- Every `TextInput` inside a keyboard-driven panel must set `event.accepted = true` in `Keys.onEscapePressed`, expose a `textInputActive` flag to its parent `keyHost`, and call `reclaimFocus()` on commit/cancel.
- Re-assert focus via `Qt.callLater(...)` when handing off between exclusive-focus overlays (e.g. Launcher → Quota/Planner) so keystrokes never leak to the terminal underneath.
- Keep Nerd Font icon glyphs in `Theme.fontFamily` and digits in `Theme.fontFamilyNum` (`font.features: ({ "tnum": 1 })`) — never mix glyphs into `fontFamilyNum`.
- Support both `default` (Soft) and `16bit` skins (`Theme.r()`, `Theme.bw()`, `Theme.fs()`, `Theme.outlined`, `Theme.surfaceElevated`, `Theme.surfaceRecessed`).
- When deleting or renaming a widget, page, or singleton, update `shell.qml`, `services/WidgetLayout.qml`, `services/Settings.js`, `services/UserSettings.qml`, `services/qmldir`, `services/data/qmldir`, and grep all callers (including `notch.*` properties).

## Verification
Headless environments cannot render `quickshell -p ./`, so run these checks before finishing any edit:
```sh
node tests/planner.test.mjs && node tests/ophelia_planner.test.mjs && python3 scripts/qml_audit.py
```
- Add or update unit tests in `tests/` whenever changing `.pragma library` logic.
- Update `KEYBINDINGS.md` whenever shortcuts or `qs ipc call` targets change.
- Remind the user to verify live visuals/interactions with `quickshell -p ./`.

## Git & GitHub (`gh`)
- **Never commit, amend, reset, or push unless the user explicitly asks.** Leave changes uncommitted so the user can live-test first.
- **Branching & pushing:** Primary branch is `main` (single-user repo — push directly to `main` when asked, unless a feature branch/PR is requested). Never force-push or rewrite pushed history without explicit permission.
- **Commit hygiene:** Check `git status` and `git diff --stat` before staging. Never commit logs (`*.qslog`, `*.log`), temp/scratch files, secrets, or local user state. Use concise conventional commits (`feat(planner): ...`, `fix(launcher): ...`, `refactor(notch): ...`, `chore: ...`) split logically when multiple areas changed.
- **GitHub CLI (`gh`):** Prefer `gh` (`gh repo view`, `gh pr list`, `gh pr create`) over raw API calls. When pruning remote branches, protect `main`, `master`, and `develop`, and only delete `--state merged` branches unless explicitly instructed otherwise.
