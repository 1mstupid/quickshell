.pragma library

// Every setting in the [settings] table of config.toml: its key, type and default, for a number its range, and a
// label and group for the settings panel. UserSettings reads, checks and writes the table
// through this list, so a new setting is one entry here and one property there.
// A setting is a "bool", a "number", a "text" (a non-empty string) or a "choice" (one of the
// `value`s in its `options`, each shown by its `label`).
// For the panel a number also has a `step` and a `unit`, and a widget a `layout` id: its
// visibility is kept in layout.json once that has one (see WidgetLayout), so the panel
// goes through that. A setting with `styles` only has a row while one of those bar styles is
// on. A bar module's side is kept in its `<name>Side` setting, which is `inline` and so has
// no row: the module order editor sets it by dragging. A setting with `alwaysOn` has no
// switch in those bar styles. No QML types, so the list can be checked with plain node.

// the pages of the panel, in order; a group with no setting has no page
const GROUPS = [
    { id: "bar", title: "Bar & Island", glyph: "󰍜" },
    { id: "workspaces", title: "Workspaces", glyph: "󰍹" },
    { id: "panels", title: "Panels", glyph: "󰀻" },
    { id: "launcher", title: "Launcher", glyph: "󰍉" },
    { id: "strip", title: "Strip", glyph: "󰔟" },
    { id: "appearance", title: "Appearance", glyph: "󰏘" },
    { id: "wm", title: "Window Manager", glyph: "󱂬" },
    { id: "clock", title: "Clock", glyph: "󰅐" },
    { id: "media", title: "Media", glyph: "󰎆" },
    { id: "widgets", title: "Widgets", glyph: "󰕮" },
    { id: "controlCenter", title: "Control Center", glyph: "󰘮" },
    { id: "luma", title: "Luma", glyph: "󱜙" }
]

const SIDES = [{ value: "left", label: "Left" },
               { value: "center", label: "Center" },
               { value: "right", label: "Right" }]

// Where an overlay panel sits on the screen; floats in bar/pill styles and attaches flush in notch.
const PANEL_POSITIONS = [
    { value: "top", label: "Top" },
    { value: "bottom", label: "Bottom" },
    { value: "left", label: "Left" },
    { value: "right", label: "Right" },
    { value: "center", label: "Center" }
]

function panelPosSetting(key, label, def) {
    return { key: key, type: "choice", def: def, group: "panels", label: label, options: PANEL_POSITIONS }
}

// a bar module's side; "auto" is the spot its bar style gives it
function sideSetting(key, label) {
    return { key: key, type: "choice", def: "auto", inline: true, group: "bar", label: label,
             options: [{ value: "auto", label: "Auto" }].concat(SIDES) }
}

const SETTINGS = [
    // the bar and its panels
    { key: "barStyle", type: "choice", def: "notch", group: "bar", label: "Bar style",
      options: [{ value: "notch", label: "Notch" },
                { value: "pill", label: "Pill" },
                { value: "bar", label: "Bar" }] },
    // the edge the bar sits on; its panels follow it
    { key: "barPosition", type: "choice", def: "top", group: "bar", label: "Bar position",
      options: [{ value: "top", label: "Top" },
                { value: "bottom", label: "Bottom" }] },
    // the pill split into three: workspaces, clock and the other modules
    { key: "islands", type: "bool", def: true, styles: ["pill", "notch"], group: "bar", label: "Floating islands" },
    // in notch/pill styles with islands on: side groups can stay grouped ("nudge") or float as individual module pills ("island")
    { key: "sideStyle", type: "choice", def: "nudge", styles: ["pill", "notch"], requires: "islands", group: "bar", label: "Side style",
      options: [{ value: "nudge", label: "Nudge" },
                { value: "island", label: "Island" }] },
    // the space between the islands (pill and notch), so it only shows with them on
    // the filled bar floated off the screen: from its two sides, and from the edge it sits on
    { key: "barOffsetX", type: "number", def: 0, min: 0, max: 800, step: 1, unit: "px", styles: ["bar"], group: "bar", label: "Bar offset X" },
    { key: "barOffsetY", type: "number", def: 0, min: 0, max: 40, step: 1, unit: "px", styles: ["bar"], group: "bar", label: "Bar offset Y" },
    { key: "islandGap", type: "number", def: 6, min: 0, max: 100, step: 1, unit: "px", styles: ["pill", "notch"], requires: "islands", group: "bar", label: "Island spacing" },
    { key: "wave", type: "bool", def: false, group: "bar", label: "Media Module" },
    { key: "workspaces", type: "bool", def: false, group: "bar", label: "Workspaces Module" },
    { key: "recording", type: "bool", def: false, group: "bar", label: "Recording Module" },
    { key: "pomo", type: "bool", def: false, group: "bar", label: "Pomodoro Module" },
    { key: "lumaModule", type: "bool", def: true, group: "bar", label: "Luma Module" },
    { key: "network", type: "bool", def: false, group: "bar", label: "Network Module" },
    // not "bluetooth", which is the control panel's tile
    { key: "bluetoothModule", type: "bool", def: false, group: "bar", label: "Bluetooth Module" },
    { key: "battery", type: "bool", def: false, group: "bar", label: "Battery Module" },
    // one module with up to four small readouts, each with its own switch
    { key: "statsModule", type: "bool", def: false, group: "bar", label: "Stats Module" },
    { key: "statNet", type: "bool", def: true, requires: "statsModule", group: "bar", label: "Stats: network speed" },
    { key: "statCpu", type: "bool", def: true, requires: "statsModule", group: "bar", label: "Stats: processor and memory" },
    { key: "statDisk", type: "bool", def: false, requires: "statsModule", group: "bar", label: "Stats: disk space free" },
    { key: "statTemp", type: "bool", def: false, requires: "statsModule", group: "bar", label: "Stats: temperature" },
    { key: "quotaModule", type: "bool", def: true, group: "bar", label: "Quota Module" },
    // apps' tray icons; the strip's "Tray Module" is its page of files
    { key: "systemTray", type: "bool", def: false, group: "bar", label: "System Tray Module" },
    { key: "clockModule", type: "bool", def: true, group: "bar", label: "Clock Module" },

    sideSetting("waveSide", "Media side"),
    sideSetting("workspacesSide", "Workspaces side"),
    sideSetting("recordingSide", "Recording side"),
    sideSetting("pomoSide", "Pomodoro side"),
    sideSetting("lumaSide", "Luma side"),
    sideSetting("networkSide", "Network side"),
    sideSetting("bluetoothSide", "Bluetooth side"),
    sideSetting("batterySide", "Battery side"),
    sideSetting("statsSide", "Stats side"),
    sideSetting("quotaSide", "Quota side"),
    sideSetting("traySide", "System tray side"),
    sideSetting("clockSide", "Clock side"),
    // the modules' order within a side, as names with commas between; "auto" is the default one
    { key: "barOrder", type: "text", def: "auto", inline: true, group: "bar", label: "Module order" },


    // the size of the bar's text, icons and modules; 0.95 is the default look
    { key: "barScale", type: "number", def: 0.95, min: 0.6, max: 1.4, step: 0.05, group: "bar", label: "Bar scale" },
    { key: "cornerRadius", type: "number", def: 26, min: 0, max: 40, step: 1, unit: "px", group: "bar", label: "Corner radius" },

    // Overlay panel positions: Top, Bottom, Left, Right or Center.
    panelPosSetting("drawerPos", "Control center", "right"),
    panelPosSetting("powerMenuPos", "Power menu", "left"),
    panelPosSetting("wallpaperPos", "Wallpaper picker", "center"),
    panelPosSetting("colorschemePos", "Colorscheme picker", "center"),
    panelPosSetting("launcherPos", "App launcher", "center"),
    panelPosSetting("clipboardPos", "Clipboard", "center"),
    panelPosSetting("layoutPos", "Layout editor", "bottom"),
    panelPosSetting("lumaPos", "Luma panel", "left"),
    panelPosSetting("trayPos", "Tray panel", "right"),
    panelPosSetting("musicPos", "Music crate", "right"),

    // Launcher: providers, ranking, file search tuning, layout, and web bangs (every source toggleable)
    { key: "launcherApps", type: "bool", def: true, group: "launcher", label: "Applications" },
    { key: "launcherWindows", type: "bool", def: true, group: "launcher", label: "Open windows" },
    { key: "launcherFiles", type: "bool", def: true, group: "launcher", label: "File search" },
    { key: "launcherCalc", type: "bool", def: true, group: "launcher", label: "Calculator (qalc)" },
    { key: "launcherMusic", type: "bool", def: true, group: "launcher", label: "MPD music (#)" },
    { key: "launcherClipboard", type: "bool", def: true, group: "launcher", label: "Clipboard history (%)" },
    { key: "launcherTray", type: "bool", def: true, group: "launcher", label: "Tray folders & Drops" },
    { key: "launcherActions", type: "bool", def: true, group: "launcher", label: "Shell actions (!)" },
    { key: "launcherWeb", type: "bool", def: true, group: "launcher", label: "Web bangs & URLs" },
    { key: "launcherEmoji", type: "bool", def: true, group: "launcher", label: "Emoji picker (:)" },
    { key: "launcherShell", type: "bool", def: true, group: "launcher", label: "Shell runner (>)" },
    { key: "launcherLuma", type: "bool", def: true, group: "launcher", label: "Luma AI handoff (?)" },

    { key: "launcherFuzzy", type: "bool", def: true, group: "launcher", label: "Fuzzy matching" },
    { key: "launcherFrecency", type: "bool", def: true, group: "launcher", label: "Frecency ranking" },
    { key: "launcherEmptyView", type: "choice", def: "compact", group: "launcher", label: "Empty query shows",
      options: [{ value: "compact", label: "Compact" },
                { value: "recents", label: "Recents" },
                { value: "actions", label: "Home" }] },
    { key: "launcherHideRunning", type: "bool", def: true, requires: "launcherApps", group: "launcher", label: "Hide running apps" },
    { key: "launcherWebFallback", type: "bool", def: true, requires: "launcherWeb", group: "launcher", label: "Fallback web search" },
    { key: "launcherWebEngine", type: "choice", def: "google", requires: "launcherWeb", group: "launcher", label: "Default search engine",
      options: [{ value: "google", label: "Google" },
                { value: "ddg", label: "DDG" },
                { value: "kagi", label: "Kagi" },
                { value: "brave", label: "Brave" }] },
    // Shell-wide default terminal emulator used by Launcher, Luma, Journal, and Hyprland file actions.
    { key: "terminal", type: "text", def: "ghostty", group: "launcher", label: "Default terminal" },

    { key: "launcherFileRoots", type: "text", def: "~", requires: "launcherFiles", group: "launcher", label: "File search roots" },
    { key: "launcherFileHidden", type: "bool", def: false, requires: "launcherFiles", group: "launcher", label: "Include hidden files" },
    { key: "launcherFileMinChars", type: "number", def: 2, min: 1, max: 5, step: 1, unit: "ch", requires: "launcherFiles", group: "launcher", label: "Min file query length" },
    { key: "launcherFileMaxResults", type: "number", def: 40, min: 10, max: 100, step: 5, unit: "", requires: "launcherFiles", group: "launcher", label: "Max file results" },
    { key: "launcherFileMaxDepth", type: "number", def: 6, min: 1, max: 12, step: 1, unit: "", requires: "launcherFiles", group: "launcher", label: "Max file depth" },
    { key: "launcherFileThumbs", type: "bool", def: true, requires: "launcherFiles", group: "launcher", label: "File thumbnails" },

    { key: "launcherWidth", type: "number", def: 460, min: 360, max: 720, step: 20, unit: "px", group: "launcher", label: "Panel width" },
    { key: "launcherMaxRows", type: "number", def: 7, min: 4, max: 12, step: 1, unit: "", group: "launcher", label: "Max visible rows" },
    { key: "launcherDensity", type: "choice", def: "normal", group: "launcher", label: "Row density",
      options: [{ value: "compact", label: "Compact" },
                { value: "normal", label: "Normal" },
                { value: "comfortable", label: "Comfy" }] },
    { key: "launcherPreview", type: "bool", def: true, group: "launcher", label: "Split preview pane" },
    { key: "launcherHeaders", type: "bool", def: true, group: "launcher", label: "Section headers" },
    { key: "launcherHighlights", type: "bool", def: true, group: "launcher", label: "Match highlights" },

    // the shape and type of the shell, apart from its colours (Skins.js lists them)
    { key: "skin", type: "choice", def: "default", group: "appearance", label: "Skin",
      options: [{ value: "default", label: "Default" },
                { value: "16bit", label: "16-bit" }] },

    // fonts: the body font is all the text and the icons, so it should be a Nerd Font; the display
    // font is the big figures
    { key: "bodyFont", type: "text", def: "SFRounded Nerd Font", group: "appearance", label: "Body font" },
    { key: "displayFont", type: "text", def: "SFRounded Nerd Font", group: "appearance", label: "Display font" },

    // how long a panel takes to open and close, and how much it bounces: the period of the
    // elastic curve, where a shorter one bounces more (0.4 is about 27% past the target)
    { key: "morphMs", type: "number", def: 180, min: 60, max: 600, step: 10, unit: "ms", group: "appearance", label: "Panel speed" },
    { key: "morphPeriod", type: "number", def: 0.4, min: 0.3, max: 2.0, step: 0.05, group: "appearance", label: "Panel bounce" },
    // Translucent surfaces across cards, panels, and the bar so compositor blur shows through.
    { key: "transparency", type: "bool", def: false, group: "appearance", label: "Transparency" },
    // Refractive glossy glass rim & deeper translucency; only available while Transparency is on.
    { key: "liquidGlass", type: "bool", def: false, requires: "transparency", group: "appearance", label: "Liquid glass" },
    // Optional accent edge glow on surfaces (off by default for the clean Soft hairline look).
    { key: "islandGlow", type: "bool", def: false, group: "appearance", label: "Glow" },
    // GPU-rendered drop shadows on elevated panels and notification toasts.
    { key: "panelShadow", type: "bool", def: true, group: "appearance", label: "Shadows" },
    { key: "shadowStrength", type: "number", def: 100, min: 20, max: 160, step: 10, unit: "%", requires: "panelShadow", group: "appearance", label: "Shadow strength" },
    // solid border around surfaces (panels, islands, cards and windows), and its thickness in px
    { key: "border", type: "bool", def: false, group: "appearance", label: "Border" },
    { key: "borderWidth", type: "number", def: 1, min: 0.5, max: 4, step: 0.5, unit: "px", requires: "border", group: "appearance", label: "Border thickness" },

    // Dynamic Hyprland overrides (~/.local/xdg/config/hypr-overrides.lua, applied live via hyprctl eval)
    { key: "hyprOverrides", type: "bool", def: false, group: "wm", label: "Enable overrides" },
    { key: "hyprMatchSkin", type: "bool", def: false, requires: "hyprOverrides", group: "wm", label: "Match shell skin" },
    { key: "hyprBorderSize", type: "number", def: 0, min: 0, max: 6, step: 1, unit: "px", requires: "hyprOverrides", group: "wm", label: "Border size" },
    { key: "hyprGapsIn", type: "number", def: 8, min: 0, max: 24, step: 1, unit: "px", requires: "hyprOverrides", group: "wm", label: "Inner gaps" },
    { key: "hyprGapsOut", type: "number", def: 8, min: 0, max: 32, step: 1, unit: "px", requires: "hyprOverrides", group: "wm", label: "Outer gaps" },
    { key: "hyprRounding", type: "number", def: 16, min: 0, max: 30, step: 1, unit: "px", requires: "hyprOverrides", group: "wm", label: "Window rounding" },
    { key: "hyprActiveOpacity", type: "number", def: 1.0, min: 0.7, max: 1.0, step: 0.02, unit: "", requires: "hyprOverrides", group: "wm", label: "Active opacity" },
    { key: "hyprInactiveOpacity", type: "number", def: 1.0, min: 0.7, max: 1.0, step: 0.02, unit: "", requires: "hyprOverrides", group: "wm", label: "Inactive opacity" },
    { key: "hyprDimInactive", type: "bool", def: true, requires: "hyprOverrides", group: "wm", label: "Dim inactive windows" },
    { key: "hyprDimStrength", type: "number", def: 0.12, min: 0.0, max: 0.4, step: 0.02, unit: "", requires: ["hyprOverrides", "hyprDimInactive"], group: "wm", label: "Dim strength" },
    { key: "hyprBlur", type: "bool", def: true, requires: "hyprOverrides", group: "wm", label: "Blur" },
    { key: "hyprBlurSize", type: "number", def: 14, min: 1, max: 24, step: 1, unit: "px", requires: ["hyprOverrides", "hyprBlur"], group: "wm", label: "Blur size" },
    { key: "hyprBlurPasses", type: "number", def: 2, min: 1, max: 4, step: 1, unit: "", requires: ["hyprOverrides", "hyprBlur"], group: "wm", label: "Blur passes" },
    { key: "hyprShadow", type: "bool", def: true, requires: "hyprOverrides", group: "wm", label: "Window shadows" },
    { key: "hyprAnimations", type: "bool", def: true, requires: "hyprOverrides", group: "wm", label: "Animations" },
    { key: "hyprAnimSpeed", type: "number", def: 1.0, min: 0.5, max: 2.0, step: 0.1, unit: "x", requires: ["hyprOverrides", "hyprAnimations"], group: "wm", label: "Animation speed" },

    // the bar's media module: Auto (wave in center, compact pill on side islands), always Wave, or always Pill
    { key: "mediaBarStyle", type: "choice", def: "auto", group: "media", label: "Bar media style",
      options: [{ value: "auto", label: "Auto" },
                { value: "wave", label: "Wave" },
                { value: "pill", label: "Pill" }] },
    { key: "mediaArt", type: "bool", def: false, group: "media", label: "Album art" },

    // workspaces indicator style and count
    { key: "workspaceStyle", type: "choice", def: "pill", group: "workspaces", label: "Variant",
      options: [{ value: "pill", label: "Pill" },
                { value: "circle", label: "Circle" },
                { value: "numbers", label: "Numbers" },
                { value: "kanji", label: "Kanji" }] },
    { key: "workspaceCount", type: "number", def: 5, min: 1, max: 10, step: 1, group: "workspaces", label: "Workspaces shown" },

    // 12 or 24 hours on the clocks (the bar and the lock screen)
    { key: "clock24", type: "bool", def: false, group: "clock", label: "24-hour clock" },
    // what the bar's clock shows: time only (right-click flips to date), inline time & date, or 2-line stacked
    { key: "clockShows", type: "choice", def: "time", group: "clock", label: "Bar clock shows",
      options: [{ value: "time", label: "Time" },
                { value: "both", label: "Inline" },
                { value: "stacked", label: "Stacked" }] },
    { key: "clockAccent", type: "bool", def: true, group: "clock", label: "Accent time" },
    { key: "dateFormat", type: "choice", def: "ddd d MMM", group: "clock", label: "Date format",
      options: [{ value: "ddd d MMM", label: "Fri 11 Dec" },
                { value: "d MMM", label: "11 Dec" },
                { value: "dd/MM", label: "11/12" },
                { value: "MM/dd", label: "12/11" }] },

    // the corner widgets and the media player
    { key: "usageRing", type: "bool", def: true, layout: "usage", group: "widgets", label: "Screen time" },
    { key: "focusWidget", type: "bool", def: true, layout: "focus", group: "widgets", label: "Focus" },
    { key: "studyWidget", type: "bool", def: true, layout: "study", group: "widgets", label: "Study tracker" },
    { key: "clockWidget", type: "bool", def: true, layout: "clock", group: "widgets", label: "Clock" },
    // the strip and its modules, one page per module like the bar's modules above
    { key: "focusNotch", type: "bool", def: true, group: "strip", label: "Strip" },
    { key: "focusHome", type: "bool", def: true, requires: "focusNotch", group: "strip", label: "Home Module" },
    { key: "focusWork", type: "bool", def: true, requires: "focusNotch", group: "strip", label: "Work Module" },
    { key: "focusPorts", type: "bool", def: true, requires: "focusNotch", group: "strip", label: "Ports Module" },
    { key: "focusUsage", type: "bool", def: true, requires: "focusNotch", group: "strip", label: "Usage Module" },
    { key: "focusShare", type: "bool", def: true, requires: "focusNotch", group: "strip", label: "Share Module" },
    { key: "focusBuds", type: "bool", def: true, requires: "focusNotch", group: "strip", label: "Buds Module" },
    { key: "focusRecord", type: "bool", def: true, requires: "focusNotch", group: "strip", label: "Record Module" },
    { key: "todoWidget", type: "bool", def: true, layout: "todo", group: "widgets", label: "Todo" },
    { key: "habitsWidget", type: "bool", def: true, layout: "habits", group: "widgets", label: "Habits" },
    { key: "journalWidget", type: "bool", def: true, layout: "journal", group: "widgets", label: "Journal" },
    { key: "progressWidget", type: "bool", def: false, layout: "progress", group: "widgets", label: "Progress" },
    { key: "metricsWidget", type: "bool", def: false, layout: "metrics", group: "widgets", label: "Metrics" },
    { key: "mediaWidget", type: "bool", def: true, layout: "media", group: "widgets", label: "Media player" },
    { key: "lyricsWidget", type: "bool", def: false, layout: "lyrics", group: "widgets", label: "Lyrics" },
    { key: "quotaWidget", type: "bool", def: true, layout: "quota", group: "widgets", label: "AI Quota" },
    { key: "edgeWidgetLayer", type: "choice", def: "desktop", group: "widgets", label: "Edge widgets layer",
      options: [{ value: "desktop", label: "Desktop" },
                { value: "top", label: "On top" },
                { value: "reserved", label: "Reserved" }] },

    // what the control panel offers
    { key: "wifi", type: "bool", def: true, group: "controlCenter", label: "Wi-Fi" },
    { key: "bluetooth", type: "bool", def: true, group: "controlCenter", label: "Bluetooth" },
    { key: "vpn", type: "bool", def: true, group: "controlCenter", label: "VPN" },
    { key: "brightness", type: "bool", def: true, group: "controlCenter", label: "Display" },
    { key: "powerProfile", type: "bool", def: true, group: "controlCenter", label: "Power profile" },
    { key: "nightLight", type: "bool", def: true, group: "controlCenter", label: "Night light" },
    { key: "keepAwake", type: "bool", def: true, group: "controlCenter", label: "Keep awake" },
    { key: "screenshot", type: "bool", def: true, group: "controlCenter", label: "Screenshot" },
    { key: "sounds", type: "bool", def: false, group: "controlCenter", label: "Sound effects" },
    { key: "dnsLockMinutes", type: "number", def: 60, min: 10, max: 480, step: 10, unit: "m", group: "controlCenter", label: "DNS lock duration" },
    { key: "dnsBreakMinutes", type: "number", def: 10, min: 5, max: 60, step: 5, unit: "m", group: "controlCenter", label: "DNS break duration" },

    // Luma assistant page: model, tone, context window, timeout, notifications, and per-skill autonomy
    { key: "lumaModel", type: "text", def: "auto", group: "luma", label: "Model" },
    { key: "lumaStyle", type: "choice", def: "concise", group: "luma", label: "Reply style",
      options: [{ value: "concise", label: "Concise" },
                { value: "detailed", label: "Detailed" },
                { value: "socratic", label: "Study hints" }] },
    { key: "lumaMemory", type: "bool", def: true, group: "luma", label: "Multi-turn memory" },
    { key: "lumaContextBudget", type: "number", def: 12, min: 4, max: 64, step: 2, unit: "k", group: "luma", label: "Context budget" },
    { key: "lumaNotify", type: "bool", def: true, group: "luma", label: "Background notifications" },
    { key: "lumaAutoWorkspaces", type: "bool", def: true, group: "luma", label: "Auto-apply workspace moves" },
    { key: "lumaAutoTodo", type: "bool", def: true, group: "luma", label: "Auto-add tasks" },
    { key: "lumaAutoActions", type: "bool", def: true, group: "luma", label: "Auto-run shell toggles" },
    { key: "lumaAutoCommands", type: "bool", def: true, group: "luma", label: "Auto-run allowed commands" },
    { key: "lumaFileTree", type: "bool", def: true, group: "luma", label: "File tree awareness" },
    { key: "lumaFileDepth", type: "number", def: 3, min: 1, max: 5, step: 1, requires: "lumaFileTree", group: "luma", label: "File tree depth" },
    { key: "lumaFileRoots", type: "text", def: "Documents,Downloads,Videos,Pictures,Desktop,Projects", requires: "lumaFileTree", group: "luma", label: "File tree folders" },
    { key: "lumaStudyContext", type: "bool", def: true, group: "luma", label: "Todo & schedule context" },
    { key: "lumaScreenVision", type: "bool", def: true, group: "luma", label: "Screen vision (@screen)" },
    { key: "lumaTimeout", type: "number", def: 45, min: 10, max: 120, step: 5, unit: "s", group: "luma", label: "Request timeout" }
]

function find(key) {
    return SETTINGS.find(s => s.key === key)
}

// whether the panel shows the setting's row while the bar has this style
function appliesTo(s, barStyle) {
    return !s.styles || s.styles.includes(barStyle)
}

// whether a setting's `requires` (single key or array of keys) are all enabled
function requirementsMet(s, values) {
    if (!s.requires)
        return true
    if (Array.isArray(s.requires))
        return s.requires.every(k => values[k] === true)
    return values[s.requires] === true
}

function defaultOf(key) {
    const s = find(key)
    return s ? s.def : undefined
}

// `v` as the setting takes it, or undefined for the wrong type. A number is held to its range.
function normalize(s, v) {
    if (s.type === "bool")
        return typeof v === "boolean" ? v : undefined
    if (s.type === "number") {
        if (typeof v !== "number" || !isFinite(v))
            return undefined
        return Math.min(s.max, Math.max(s.min, v))
    }
    if (s.type === "text") {
        if (typeof v !== "string")
            return undefined
        const t = v.trim()
        return t !== "" && t.length <= 100 ? t : undefined
    }
    if (s.type === "choice")
        return s.options.some(o => o.value === v) ? v : undefined
    return undefined
}
