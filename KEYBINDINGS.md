# Lumin Quickshell Keybindings & IPC Reference

Complete keyboard shortcut and `qs ipc call` reference for every panel and widget in Lumin.

---

## Global IPC Commands (`qs ipc call …`)

| Command | Action |
|---|---|
| `qs ipc call applauncher toggle` | Toggle App Launcher |
| `qs ipc call clipboard toggle` | Toggle Clipboard History |
| `qs ipc call tray toggle` | Toggle Tray Panel |
| `qs ipc call music toggle` \| `crate` \| `queue` \| `rescan` | Toggle Music Panel (or jump to Crate / Queue, or update & rescan MPD DB) |
| `qs ipc call planner toggle` \| `openTab <tab>` \| `openProject <id>` \| `openTask <id>` \| `quickAdd <text>` | Toggle Planner Panel, jump to tab/project/task, or quick-add a task |
| `qs ipc call rss toggle` \| `openView <today\|readLater\|annotated\|timeline>` \| `refresh` | Toggle RSS Reader Panel, jump to a view, or refresh Miniflux feeds |
| `qs ipc call ophelia toggle` \| `toggleWindow` | Toggle Ophelia overlay panel / floating window |
| `qs ipc call screenshot capture` | Start frozen Screenshot & Study Lens overlay |
| `qs ipc call wallpapers toggle` \| `random` | Toggle Wallpaper Picker / apply random wallpaper |
| `qs ipc call colorschemes toggle` \| `toggleMode` | Toggle Colorscheme Picker / flip Light & Dark mode |
| `qs ipc call drawer toggle` | Toggle Control Center Drawer |
| `qs ipc call powermenu toggle` | Toggle Power Menu |
| `qs ipc call settings toggle` \| `show` \| `hide` | Toggle Settings Window |
| `qs ipc call layout toggle` | Toggle Desktop & Edge Widget Layout Editor |
| `qs ipc call recorder panel` \| `toggle` \| `start` \| `stop` | Toggle Screen Recorder Panel, or start/stop recording |
| `qs ipc call notifications toggle` \| `toggleMute` \| `clear` | Toggle Notifications Panel, DND mute, or clear all |
| `qs ipc call quota inspect` \| `next` \| `toggle` \| `refresh` | Inspect AI Quota callout / cycle rings / show-hide / refresh |
| `qs ipc call bar toggle` | Show or hide the bar |
| `qs ipc call pill toggle` | Switch bar style between `notch` and `pill` |
| `qs ipc call overview toggle` \| `show` \| `hide` | Toggle native Workspace Overview (`Super+O`) |
| `qs ipc call focusmode toggle` \| `on` \| `off` | Control distraction-free Focus Mode |
| `qs ipc call power brightnessUp` \| `brightnessDown` | Step screen brightness up / down and show vertical edge OSD |
| `qs ipc call osd volume` \| `brightness` \| `hide` | Show or hide the vertical edge OSD |
| `qs ipc call lock lock` | Lock the session |

---

## App Launcher

Prefixes (every provider is toggleable in **Settings → Launcher**):
- `:` emoji · `>` shell command (+ history) · `?` Ophelia AI · `+` Planner quick-capture · `!` shell actions & custom aliases
- `@` open windows & Helium tabs · `t ` Helium tabs only · `#` MPD music · `%` clipboard history · `f ` file picker & search · `~/` or `/` live path browse
- `<bang> <query>` web search (`g`, `ddg`, `k`, `br`, `yt`, `gh`, `nix`, `no`, `hm`, `aw`, `w`, `r`, `mdn`, `cr`, `npm`, `maps`, `tr`, plus `~/.local/xdg/config/launcher-bangs.json`) · direct URLs (`github.com`, `100.x.x.x:8085`, `r/sub`, `gh/user/repo`) · Helium bookmarks & recent links · math (`qalc`)

| Key | Action |
|---|---|
| `↑` / `↓`, `Tab` / `Shift+Tab`, `Ctrl+j/k`, `Ctrl+n/p` | Move selection |
| `PgUp` / `PgDn`, `Ctrl+d`, `Ctrl+u` (empty input) | Jump a page (`Ctrl+u` with text clears before cursor) |
| `Home` / `End` (empty or with `Ctrl`) | Jump to top / bottom |
| `Enter` | Primary action (launch app / focus window / browse into folder or open file / play music / copy clip, calc or emoji / run action or command / open URL or bookmark / ask Ophelia / quick-add task) |
| `Shift+Enter` | Secondary action (new app instance on window / queue next on music / copy plain on clipboard / open in terminal on file or folder / search text instead of opening URL / ask Ophelia in background / add task & open Planner) |
| `Ctrl+Enter` | Open folder in external file manager / browse file's parent folder or Tray folder / append track to music queue / open clipboard item externally |
| `Ctrl+l` / `Ctrl+h` | Drill into selected folder (or file's parent) / go up one directory in browse mode |
| `Ctrl+x` (on browser tab) | Close selected Helium tab directly (stays in launcher) |
| `Ctrl+y` / `Ctrl+c` (no text selected) | Copy file URI (`text/uri-list`), clipboard item, Tray shelf files, URL/tab URL, calc, or emoji |
| `Ctrl+Shift+Y` | Copy plain file path or plain text |
| `Ctrl+t` | Stage file or clipboard image/files in Tray `Drops` |
| `Ctrl+e` (on file) | Open file in `nvim` (via default terminal) |
| `Ctrl+o` (on file) | Open file's directory in default terminal (`ghostty`) |
| `Ctrl+Shift+P` | Toggle split preview pane live |
| `Backspace` (in browse mode, empty query) | Go up one directory |
| `Esc` | Leave folder browse mode, or close launcher |

---

## Clipboard History

| Key | Action |
|---|---|
| Type | Live search across previews, snippets, and item kinds |
| `↑` / `↓`, `Ctrl+j/k`, `Ctrl+n/p` | Move selection |
| `PgUp` / `PgDn`, `Ctrl+d`, `Ctrl+u` | Page down / up (`Ctrl+u` with text clears query) |
| `Home` / `End` (empty or with `Ctrl`) | Jump to first / last entry |
| `Tab` / `Shift+Tab` | Cycle filter tabs (`All` / `Text` / `Images` / `Pinned`) |
| `Ctrl+1`–`4` | Jump directly to filter tab 1–4 |
| `Enter` / `Ctrl+y` | Copy selected entry back to clipboard (preserving MIME/file URI/image) |
| `Shift+Enter` / `Ctrl+Shift+Y` | Copy plain text/paths (`Shift+Enter` opens external for images) |
| `Ctrl+b` | Pin / unpin selected entry |
| `Ctrl+t` | Stage selected image or files to Tray `Drops` |
| `Ctrl+o` | Open selected image, link, or files externally |
| `Ctrl+r` | Sync and restart Wayland clipboard watchers |
| `Ctrl+Del` / `Ctrl+Backspace` (empty query) | Delete selected entry |
| `Ctrl+Shift+Del` (twice) | Arm & confirm Clear Unpinned |
| `Ctrl+z` (empty query) / `Ctrl+Shift+z` | Undo recent delete / clear (5s window) |
| `Esc` | Disarm clear, clear search, or close panel |

---

## Tray Panel

| Key | Action |
|---|---|
| `h/j/k/l` or Arrows | Navigate shelves, Recent strip, or 2D file grid |
| `Shift` + `h/j/k/l` / Arrows | Range-select files in grid |
| `g` / `G` (`Home` / `End`), `PgUp` / `PgDn` / `Ctrl+u` | Jump to start / end / page |
| `1`–`9` | Jump straight into Folder / Shelf #1–#9 |
| `Tab` / `Shift+Tab` | Swap Folders ↔ Recent (overview), or cycle shelves (drill-in) |
| `/` or `Ctrl+f` | Focus search bar |
| `Space` | Toggle multi-select on file or folder & advance cursor (opens card on Folders) |
| `Enter` / `o` | Open folder/shelf, enter subdir (preserving multi-select), or open files |
| `Shift+O` | Open current folder/card in external file manager |
| `Backspace` / `-` | Step up one directory or return to overview |
| `y` | **Yank** selected (or focused) files/folders into copy register + sync `text/uri-list` clipboard (stays open for `p`) |
| `x` | **Cut** selected (or focused) files/folders into move register |
| `p` | **Paste** yanked (copy) or cut (move) items into open folder/subdir/shelf or focused overview card |
| `c` | Clear active yank/cut register |
| `Ctrl+y` / `Ctrl+c` | Quick-copy selected (or focused) files as `text/uri-list` and close (`Ctrl+y` also works in search) |
| `Shift+Y` / `Ctrl+Shift+Y` | Copy plain file paths |
| `d` / `Ctrl+d` | Stage selected files into `Drops` |
| `m` | Open Send-to-folder/shelf popover (`Tab` toggles Copy/Move, `1`–`9` picks target) |
| `t` | Send selected files via Taildrop |
| `a` / `Ctrl+a` | Select all visible files |
| `u` | Clear multi-selection |
| `f` | Toggle Media-only filter |
| `s` | Cycle sort mode |
| `Shift+P` / `Ctrl+p` | Pin / unpin Tray panel open |
| `r` | Refresh folders |
| `+` / `n` | Open Pin Folder popover (`Tab` completes directory path / switches to New Shelf) |
| `Shift+N` | Open New Drop Shelf popover |
| `Shift+D` / `Del` | Remove from shelf, or two-tap arm & confirm Trash / unpin folder / delete shelf |
| `Ctrl+z` | Undo recent disk move, shelf paste, removal, or unpin (5s window) |
| `Esc` | Close popover, disarm trash, step up directory, clear selection, or hide panel |

---

## Music Crate & Library

| Key | Action |
|---|---|
| `1`–`4`, `Tab` / `Shift+Tab` | Switch tabs (`Crate`, `Folders`, `Artists`, `Queue`) |
| `/` or `Ctrl+f` | Focus search / queue filter |
| `h/j/k/l` or Arrows | Navigate cover grid or track list |
| `r` | Re-roll fresh Crate selection (weighted away from recent tracks) |
| `Ctrl+r` | Update MPD database (`mpc update --wait`) & re-index library |
| `Shift+S` | Shuffle-mix current context into queue |
| `v` | Toggle Grid ↔ List view |
| `Space` | Toggle multi-select on track & advance cursor |
| `u` | Clear multi-selection |
| `Enter` / `o` | Play track or enter folder / artist |
| `a` / `Shift+Enter` | Queue next |
| `e` | Append to end of queue |
| `Shift+A` / `b` / `f` | Jump to focused track's Artist / Album (or folder if untagged) / Folder |
| `Ctrl+a` / `Shift+B` / `Shift+F` | Jump directly to currently playing song's Artist / Album / Folder |
| `Backspace` / `-` | Exit album view / go up folder / back to artists list |
| `p` | Play / Pause |
| `[` / `]` | Previous / Next track |
| `<` / `>` (`Shift+,` / `Shift+.`) | Seek −10s / +10s |
| `z` / `Shift+R` | Toggle MPD Random / Repeat |
| `.` / `c` (Queue tab) | Jump to currently playing track |
| `x` / `d` / `Del` (Queue tab) | Remove focused track from queue |
| `Shift+X` (Queue tab, twice) | Arm & confirm Clear Queue |
| `Shift+J` / `Shift+K` (Queue tab) | Reorder track down / up in queue |
| `Esc` | Clear search, step up, clear selection, or close panel |

---

## Planner Panel (`Today`, `Schedule`, `Projects & Goals`, `Habits`, `Inbox`)

Inline task tokens (in Quick-Add, Inbox, and Launcher `+`):
- `@HH:MM` or `@HH:MM-HH:MM` time / time-block · `p1`–`p3` priority · `=45m` / `=1h30m` estimate
- `#project` match active project · `+tag` label · `^today` / `^tom` / `^mon` / `^+3d` / `^YYYY-MM-DD` / `^inbox` due date
- `every:daily` | `weekdays` | `weekly` | `monthly` | `mon,wed,fri` recurrence

| Key | Action |
|---|---|
| `Tab` / `Shift+Tab`, `1`–`5` (`Ctrl+1`–`5` on Inbox) | Switch tabs (`Today`, `Schedule`, `Projects`, `Habits`, `Inbox`) |
| `j` / `k` or `↑` / `↓` | Move selection |
| `a` / `/` | Focus quick-add / add-task / new-habit input |
| `Space` (`Shift+Space`) | Tick / untick task (force-tick timed routine block) |
| `Enter` / `o` | Open dedicated **Task Focus** page (visualize subtasks, scrub/step progress, notes & timer) |
| `f` (`Shift+F`) | Start / pause `TaskFocus` on selected task (`Shift+F` opens active focused task's page) |
| **In Task Focus page:** `j/k`, `Shift+J/K`, `Space`/`Enter` | Navigate subtasks, reorder subtasks, toggle subtask (or task/timer when empty) |
| **In Task Focus page:** `+`/`-` or `l`/`h` | Step counted subtask (`4x8`, `0/10`) ±1, or step manual task progress ±10% (`Shift` = ±25%) |
| **In Task Focus page:** `a`/`/`, `e`/`Shift+E`, `n`/`Shift+N`, `Ctrl+d`/`Ctrl+u`, `s`, `f`/`Shift+F`, `g` | Rapid-add steps, edit task/subtask, edit note (`Ctrl+Enter` save) / expand Notes full-width, scroll notes, time-block, toggle/stop focus timer, jump to parent Project |
| **In Task Focus page:** `Backspace` / `Esc` | Return to parent tab |
| `l` / `→` (`h` / `←`) | Expand / collapse subtasks (or enter / exit Project, Goal, or Habit detail pane) |
| **In expanded subtasks:** `j/k`, `Shift+J/K`, `Space`, `+`/`-`, `d`/`x` | Navigate, reorder, toggle, step set/count counters, remove step |
| `e` / `s` / `n` (`Shift+N`) | Inline edit title/tokens, time-block, toggle or edit task note |
| `t` / `m` / `[` / `]` (Today) | Reschedule to Today, Tomorrow, −1 day, +1 day |
| `p` (Today / Projects) | Cycle priority (`p0`–`p3`) |
| `c` (Today) | Toggle Completed Today section |
| `d` / `x` / `Del` | Delete task / subtask / milestone / event / habit / goal (or un-block task from Schedule Day view) |
| `u` / `Ctrl+z` | Undo recent deletion (5s window) |
| **Schedule:** `[` / `]` | Cycle `Day` / `Week` / `Routine` sub-views |
| **Schedule Day:** `h`/`l` (`0`/`t`), `n`/`a`, `b`, `o`, `r`, `+`/`-` | Step day (jump Today), add event, time-block task, skip/restore routine block, reset override, shift ±15m |
| **Schedule Week:** `h`/`l` (`0`/`t`), `j`/`k`, `Enter` | Step week (jump Today), pick weekday, open its Day timeline |
| **Schedule Routine:** `g`, `a`/`n`, `e`/`Enter`, `p`, `d`/`x` | Swap Clock Blocks ↔ Mon–Sun Grid, add/edit block or cell, toggle Task/Fixed, delete/clear |
| **Projects & Goals:** `[` / `]`, `v` | Toggle `Projects` ↔ `Goals` view, toggle Active ↔ Archived items |
| **Projects:** `Shift+N`, `Shift+E`, `Shift+M`, `Shift+P`, `Shift+A`, `Shift+D`, `+`/`-` | New/Edit project (`Name [50h or 20/unit] [^YYYY-MM-DD]`), add Milestone (`d`/`x`/`Del` deletes focused milestone, `a` adds task to it), pin to ProgressWidget, archive, delete, step metric/hours |
| **Goals:** `Shift+N`/`a`, `e`, `n`, `Shift+P`, `Shift+A`, `Shift+D`, `+`/`-` (`Shift` = ±5), `Space`/`o` | New/Edit goal (`Name [24/books \| YYYY-MM-DD..YYYY-MM-DD \| MM-DD] [^YYYY-MM-DD]`), note, pin to ProgressWidget, archive, delete, step numeric target, toggle/jump linked projects & habits |
| **Habits:** `j`/`k`, `Space`/`Enter`, `l`/`→`, `h/j/k/l` (calendar), `[`/`]`, `0`, `t`, `v`, `a`/`Shift+N`, `e`, `Shift+A`, `d`/`x` | Select habit, toggle today (or focused calendar day), enter/navigate monthly calendar (`Backspace` or `h` on Mon returns to list), step/reset month, toggle today, toggle archived, new/edit (`Name [5/w]`), archive, delete |
| **Inbox:** `t`, `m`, `p`, `s`, `1`–`3`, `e`, `n`, `d` | Send to Today, Tomorrow, cycle Project, time-block Today, set priority `p1`–`p3`, edit, note, delete |
| `Esc` | Cancel active input, or close Planner panel |

---

## Ophelia Assistant

Inline directives in prompt: `@clip` · `@screen` · `@watch 8s` · `@run` · `@cmd`.

| Key | Action |
|---|---|
| `Enter` | Send prompt, or confirm & run a pending step or command list when prompt is empty |
| `Shift+Enter` | Insert newline |
| `↑` / `↓` (empty prompt) | Scroll conversation feed |
| `Ctrl+v` | Smart paste (files, images, or long text attach as chips) |
| `Ctrl+Shift+v` | Force-attach clipboard as chip |
| `Ctrl+k` | Toggle Context Inspector & Pinned Memory drawer |
| `Ctrl+d` | Detach to floating Hyprland window / dock back to panel |
| `Ctrl+y` / `Ctrl+c` (no text selected) | Copy latest answer |
| `Ctrl+s` | Save latest answer as a note to vault |
| `Ctrl+z` (empty prompt) / `Ctrl+Shift+z` | Undo last applied action (todo/workspaces/toggle) |
| `Ctrl+l` (twice) | Arm & confirm Clear conversation |
| `Ctrl+x` (while active or waiting) | Stop active task |
| `Esc` | Close context drawer, or hide overlay panel (task keeps running) |

---

## Workspace Overview (`Super+O`)

| Key / Pointer | Action |
|---|---|
| `a` `s` `d` `f` `g` `h` `j` `k` `l` (then `q`–`p`, `z`–`m`) | Instant jump to the window with that home-row-first shortcut badge |
| `1`–`9` | Jump directly to workspace 1–9 |
| `Ctrl+1`–`9` / `Shift+1`–`9` | Move selected window to workspace 1–9 (stays in Overview) |
| `Ctrl+h/j/k/l` or `←` / `→` / `↑` / `↓` | 2D spatial navigation across windows & workspace cards |
| `Ctrl+Shift+h/l` or `Ctrl+←` / `Ctrl+→` | Move selected window to previous / next workspace card |
| `Tab` / `Shift+Tab` | Cycle through all open windows across workspaces |
| `Enter` / `Space` | Focus selected window or switch to selected workspace |
| `Ctrl+x` / `Delete` / `Backspace` / Middle-click | Close selected window (stays in Overview) |
| Drag window → workspace card | Move window to target workspace live |
| `Esc` / Click backdrop | Close Overview |

---

## Screenshot & Study Lens

| Key | Action |
|---|---|
| `r` / `w` / `s` | Switch mode: Region / Window / Full Screen |
| `g` | Enter 2×2 Quadrant Bisect mode (`1`–`4` narrow, `Backspace` pop, `g`/`Enter`/`Space` lock box) |
| `h/j/k/l` or Arrows | Move selection box (Region) or cycle windows (Window mode) |
| `Alt` + `h/j/k/l` or Arrows | Resize selection box (`Shift` = 8px fine, default = 24px, `Ctrl` = 96px coarse) |
| `Tab` / `Shift+Tab` | Cycle open windows on active screen |
| `m` / `]` / `[` | Switch active monitor (multi-screen) |
| `Enter` | Save screenshot |
| `c` / `y` | Copy screenshot to clipboard |
| `e` | Open screenshot in editor |
| `a` / `?` / `/` | Open inline custom question prompt for Ophelia (`Enter` send, `Esc` back) |
| `Esc` | Exit quadrant grid, or cancel screenshot |

---

## Wallpaper & Colorscheme Pickers

| Key | Action |
|---|---|
| Type | Live fuzzy search (no focus click needed) |
| `←` / `→` (or `↑` / `↓`), `Ctrl+h/j/k/l`, `Ctrl+n/p` | Move selection with live preview |
| `Home` / `End` | Jump to first / last match |
| `Backspace` / `Ctrl+Backspace` | Delete char / delete word |
| `Enter` | Apply selected wallpaper or colorscheme |
| `Ctrl+m` / `Ctrl+t` | Toggle Light / Dark live preview |
| `Tab` / `Ctrl+g` (Wallpaper) | Toggle Carousel / Grid view |
| `Ctrl+a` (Wallpaper) | Toggle active scheme folder / all wallpapers in current mode |
| `Ctrl+r` (Wallpaper) | Apply random wallpaper from active pool |
| `Ctrl+y` / `Ctrl+Shift+Y` (Wallpaper) | Copy highlighted wallpaper file URI / plain path and close |
| `Esc` | Clear search query, or cancel & restore snapshot |

---

## Power Menu

| Key | Action |
|---|---|
| `↑` / `↓`, `j` / `k`, `Tab` / `Shift+Tab` | Move selection (`Suspend`, `Lock`, `Reboot`, `Power off`) |
| `Enter` / `Space` | Trigger `Lock` immediately; hold 1s (or tap twice within 3s) for `Suspend` / `Reboot` / `Power off` |
| `Esc` | Disarm pending confirmation, or close menu |

---

## Control Center Drawer

| Key | Action |
|---|---|
| `1`–`5` | Jump to section: Stateful rows / Quick toggles / Sliders / Power profile / Now Playing |
| `h/j/k/l` or Arrows | Navigate controls, adjust sliders/profile, or prev/next MPRIS track |
| `Enter` / `Space` | Toggle/activate control, switch default audio output sink, or play/pause media |
| `→` / `l` / `e` / `o` | Expand sub-panel (Wi-Fi, Bluetooth, VPN, Focus, Audio outputs & per-app mixer) |
| `>` / `<` (`Shift+.` / `Shift+,`) | Seek MPRIS media +10s / −10s |
| `m` | Mute / unmute audio |
| `r` / `p` (Wi-Fi sub-panel) | Rescan nearby networks / toggle Wi-Fi radio |
| `s` / `p` (Bluetooth sub-panel) | Scan for new devices / toggle Bluetooth power |
| `Enter` / `Space` (Focus sub-panel) | Arm & confirm 29m Focus lock or DNS Lock (second press), Break/Resume DNS shield, or toggle Mute/Backdrop (`b` Break, `r` Resume) |
| `Backspace` / `←` / `h` / `Esc` | Leave sub-panel (bind-only for Wi-Fi, Bluetooth, VPN; `Backspace`/`Esc` disarms or leaves Focus), or close drawer |

---

## Screen Recorder Panel

| Key | Action |
|---|---|
| `1` / `2` / `3` / `4` | Capture mode: Screen / Window / Workspace / Region |
| `t` | Switch right pane between live Targets and recent Clips |
| `a` / `m` / `c` | Toggle system audio / microphone / cursor |
| `f` / `q` / `e` / `d` | Cycle FPS / quality / container (`MP4`/`MKV`) / start delay |
| `j` / `k` or `↓` / `↑` | Select target or recent clip |
| `Space` / `r` | Start / stop recording (or cancel countdown) |
| `Enter` | Start recording target, or play selected clip |
| `y` / `Shift+Y` | Copy selected clip as `text/uri-list` / plain path |
| `l` | Send selected clip to Ophelia |
| `o` | Open `~/Videos/Recordings` folder |
| `x` / `Del` (twice) | Arm & confirm delete clip |
| `Esc` | Close recorder panel |

---

## Notifications Panel

| Key | Action |
|---|---|
| `j` / `k` or `↓` / `↑`, `g` / `G` | Navigate notifications |
| `Enter` / `Space` | Invoke default action (if any) and dismiss |
| `d` / `x` / `Del` | Dismiss selected notification |
| `c` (twice) | Arm & confirm Clear All notifications |
| `m` | Toggle Do Not Disturb mute |
| `Esc` | Disarm clear, or close notifications panel |

---

## Settings Window & Bar Layout (`BarOrder`)

| Key | Action |
|---|---|
| `Tab` / `Shift+Tab` | Switch settings pages |
| `j` / `k` or `↑` / `↓` | Move between setting & action rows (on **Bar & Island**, stepping past the last row enters **Module order**; on **Window Manager**, includes `Reset defaults` and `Open hypr-overrides.lua`) |
| `h` / `l` or `←` / `→` | Step choices / sliders (`Shift` = 5× slider step) |
| `Enter` / `Space` | Toggle switch, cycle choice, focus text input, or trigger action row (`Reset defaults` arms on first press and confirms on second) |
| `r` | Reset focused setting to default |
| `Ctrl+z` | Undo recent setting reset (5s window) |
| `m` (Bar & Island page) | Toggle focus between settings list and **Module order** |
| **In Module order:** `h/l` / `j/k` | Select chip in lane / jump between `Left`, `Center`, `Right` lanes |
| **In Module order:** `Space` / `Enter` | Grab or drop chip (`h/l` reorders, `j/k` or `1`–`3` switches lane) |
| **In Module order:** `Shift+h/j/k/l` or `1`–`3` | Instant reorder or move chip to `Left` / `Center` / `Right` |
| **In Module order:** `r` / `Shift+R` | Reset focused module's side to `auto` / reset full `barOrder` to `auto` |
| `Esc` | Disarm reset confirmation, drop grabbed chip in Module order, exit text input, or close Settings |

---

## Desktop & Edge Widget Layout Editor

| Key | Action |
|---|---|
| `d` | Toggle focus between Canvas (placed widgets) and Toggle Dock |
| `Tab` / `Shift+Tab` | Cycle visible widgets (Canvas) or dock items (Dock) |
| `h/j/k/l` or Arrows | Move desktop widget (`Shift` = 5×); on **edge widgets**, `h/l` flips Left/Right edge and `j/k` slides vertically |
| `1`–`4` | Snap to corners (`top-left`, `top-right`, `bottom-left`, `bottom-right`), or top/bottom of Left/Right edge |
| `+` / `-` | Scale scalable widgets (`clock`, `lyrics`, `media`, image frames) |
| `s` | Cycle widget shape (`media`, `clock`, `progress`, image frames) |
| `f` / `p` | Add image frame from clipboard / replace image on focused frame |
| `x` / `Del` | Hide widget or remove image frame |
| `Ctrl+z` / `u` | Undo removed image frame (5s window) |
| `Esc` | Exit Layout Editor |

---

## AI Quota Edge Widget

Trigger via `qs ipc call quota inspect` (toggle) or `qs ipc call quota next` (open & cycle).

| Key | Action |
|---|---|
| `j` / `k`, `↑` / `↓`, `Tab` / `Shift+Tab` | Step between model group rings |
| `1`–`9` | Jump directly to ring #1–#9 |
| `r` | Refresh quota snapshot |
| `Esc` / `Enter` / `q` | Dismiss callout |

---

## RSS Reader Panel (`Today`, `Read Later`, `Annotated`, `Timeline`)

Trigger via `qs ipc call rss toggle`, `qs ipc call rss openView <view>`, or `qs ipc call rss refresh`.

| Key | Action |
|---|---|
| `1`–`4` | Jump to `Today`, `Read Later`, `Annotated`, or `Timeline` |
| `j` / `k` or `↑` / `↓` | Navigate feeds/articles, or scroll open article in reader |
| `g` / `G` | Jump to top / bottom of article list |
| `h` / `l` or `←` / `→`, `Tab` / `Shift+Tab` | Switch focus between Feeds sidebar and article list (`h`/`←`/`Backspace` closes open reader) |
| `b` | Toggle collapsible Feeds sidebar |
| `v` | Toggle `Cards` ↔ `Timeline` view |
| `d` / `w` / `m` (Timeline) | Switch Timeline range (`Day` / `Week` / `Month`) |
| `u` | Toggle Unread-only filter |
| `Enter` | Open focused article in in-panel reader (or select category/feed in sidebar) |
| `Space` | Mark focused/open article read/unread (or collapse/expand category in sidebar) |
| `s` | Toggle Read Later bookmark |
| `n` | Open inline annotation editor (`Ctrl+Enter` saves, `Esc` cancels) |
| `o` | Open focused/open article in browser (`xdg-open`) and close panel |
| `p` | Play focused/open entry/video URL in `mpv` and close panel |
| `y` | Copy article URL to clipboard |
| `r` / `Shift+R` | Sync entries from Miniflux / trigger Miniflux server feed refresh |
| `Shift+M` (twice) | Arm & confirm mark focused/open feed as all read |
| `a` | Open Add Feeds popover (one RSS/Atom URL or YouTube `@handle` per line; `Shift+Enter` adds line, single-line `Enter` or `Ctrl+Enter` submits, `Tab` cycles category) |
| `/` or `Ctrl+f` | Focus live search bar |
| `Esc` | Exit input, close popover/reader, clear search, return from sidebar, or close panel |
