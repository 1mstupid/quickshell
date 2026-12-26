pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "Settings.js" as Schema

// The settings, from the [settings] table of ~/.config/lumin/config.toml (see Config). What can
// be set, with its type and default, is listed in Settings.js. Widget visibility, what the
// control drawer offers (brightness and powerProfile also need the hardware), the shape of
// the bar (barStyle = "notch", "pill" for a floating pill, or "bar" for a filled strip across
// the top with the notch in it; "notch" when missing; `islands` splits the pill in three), the
// rounding in pixels (cornerRadius = 26, which never goes past half the shorter side of what it
// rounds), the side of each bar module (workspacesSide = "left" and so on), the fonts
// (bodyFont, displayFont) and clock24 are all keys of that table, for example:
//   [settings]
//   barStyle = "pill"
//   cornerRadius = 26
//   usageRing = true
// (bluetooth and vpn also need an adapter and a VPN profile to show)
// A missing table, a missing key, or a value of the wrong type keeps the default; a number
// outside its range is held to it. `set(key, value)` changes one setting in the file, which is
// read back afterwards. The IPC toggles change the running value only, so the file stays the
// source of truth. The four corner widgets are the exception: once layout.json has a `visible`
// for one, that wins, and their toggles write it (see WidgetLayout).
Singleton {
    id: root

    // the defaults are the list's, so that there is one place for them
    property bool usageRing: Schema.defaultOf("usageRing")
    property bool focusWidget: Schema.defaultOf("focusWidget")
    property bool studyWidget: Schema.defaultOf("studyWidget")
    property bool clockWidget: Schema.defaultOf("clockWidget")
    property bool focusNotch: Schema.defaultOf("focusNotch")
    property bool focusHome: Schema.defaultOf("focusHome")
    property bool focusWork: Schema.defaultOf("focusWork")
    property bool focusPorts: Schema.defaultOf("focusPorts")
    property bool focusUsage: Schema.defaultOf("focusUsage")
    property bool focusShare: Schema.defaultOf("focusShare")
    property bool focusBuds: Schema.defaultOf("focusBuds")
    property bool focusRecord: Schema.defaultOf("focusRecord")
    property bool todoWidget: Schema.defaultOf("todoWidget")
    property bool habitsWidget: Schema.defaultOf("habitsWidget")
    property bool journalWidget: Schema.defaultOf("journalWidget")
    property bool progressWidget: Schema.defaultOf("progressWidget")
    property bool metricsWidget: Schema.defaultOf("metricsWidget")
    property bool mediaWidget: Schema.defaultOf("mediaWidget")
    property bool lyricsWidget: Schema.defaultOf("lyricsWidget")
    property bool quotaWidget: Schema.defaultOf("quotaWidget")
    property string edgeWidgetLayer: Schema.defaultOf("edgeWidgetLayer")
    property bool wifi: Schema.defaultOf("wifi")
    property bool bluetooth: Schema.defaultOf("bluetooth")
    property bool vpn: Schema.defaultOf("vpn")
    property bool brightness: Schema.defaultOf("brightness")
    property bool powerProfile: Schema.defaultOf("powerProfile")
    property bool nightLight: Schema.defaultOf("nightLight")
    property bool keepAwake: Schema.defaultOf("keepAwake")
    property bool screenshot: Schema.defaultOf("screenshot")
    property real dnsLockMinutes: Schema.defaultOf("dnsLockMinutes")
    property real dnsBreakMinutes: Schema.defaultOf("dnsBreakMinutes")
    property bool workspaces: Schema.defaultOf("workspaces")

    property bool battery: Schema.defaultOf("battery")
    property bool clockModule: Schema.defaultOf("clockModule")
    property bool network: Schema.defaultOf("network")
    property bool statsModule: Schema.defaultOf("statsModule")
    property bool statNet: Schema.defaultOf("statNet")
    property bool statCpu: Schema.defaultOf("statCpu")
    property bool statDisk: Schema.defaultOf("statDisk")
    property bool statTemp: Schema.defaultOf("statTemp")
    property bool quotaModule: Schema.defaultOf("quotaModule")
    property bool bluetoothModule: Schema.defaultOf("bluetoothModule")
    property bool systemTray: Schema.defaultOf("systemTray")
    property bool wave: Schema.defaultOf("wave")
    property bool recording: Schema.defaultOf("recording")
    property bool pomo: Schema.defaultOf("pomo")
    property bool lumaModule: Schema.defaultOf("lumaModule")
    // each module's side: "left", "center", "right", or "auto" for its style's (see BarLayout.js)
    property string waveSide: Schema.defaultOf("waveSide")
    property string workspacesSide: Schema.defaultOf("workspacesSide")
    property string recordingSide: Schema.defaultOf("recordingSide")
    property string pomoSide: Schema.defaultOf("pomoSide")
    property string lumaSide: Schema.defaultOf("lumaSide")
    property string networkSide: Schema.defaultOf("networkSide")
    property string statsSide: Schema.defaultOf("statsSide")
    property string quotaSide: Schema.defaultOf("quotaSide")
    property string bluetoothSide: Schema.defaultOf("bluetoothSide")
    property string batterySide: Schema.defaultOf("batterySide")
    property string traySide: Schema.defaultOf("traySide")
    property string clockSide: Schema.defaultOf("clockSide")
    // their order within a side, as names with commas between, or "auto" (see BarLayout.js)
    property string barOrder: Schema.defaultOf("barOrder")
    property bool sounds: Schema.defaultOf("sounds")
    // the faces of the text: the body font and the one for the big figures
    property string skin: Schema.defaultOf("skin")
    property string bodyFont: Schema.defaultOf("bodyFont")
    property string displayFont: Schema.defaultOf("displayFont")
    // 24 hours on the clocks, or 12 with AM and PM
    property bool clock24: Schema.defaultOf("clock24")
    readonly property string clockFormat: clock24 ? "HH:mm" : "h:mm AP"
    property string clockShows: Schema.defaultOf("clockShows")
    property bool clockAccent: Schema.defaultOf("clockAccent")
    property string mediaBarStyle: Schema.defaultOf("mediaBarStyle")
    property bool mediaArt: Schema.defaultOf("mediaArt")
    // workspace indicator variant ("pill", "circle", "numbers", "kanji") and fixed count (1..10)
    property string workspaceStyle: Schema.defaultOf("workspaceStyle")
    property real workspaceCount: Schema.defaultOf("workspaceCount")
    property string dateFormat: Schema.defaultOf("dateFormat")
    // the shape of the bar and its panels: "notch", "pill" or "bar"
    property string barStyle: Schema.defaultOf("barStyle")
    readonly property bool pill: barStyle === "pill"
    readonly property bool filledBar: barStyle === "bar"
    // how far the filled bar floats from the screen; barInset and barGap are 0 in the other styles
    property real barOffsetX: Schema.defaultOf("barOffsetX")
    property real barOffsetY: Schema.defaultOf("barOffsetY")
    // the bar's inset is held to what leaves it as wide as the wallpaper picker's panel, the widest
    // panel (WallpaperPicker.bandWidth: 1050, or the screen less 48)
    readonly property real screenWidth: Quickshell.screens.length > 0 ? Quickshell.screens[0].width : 1920
    readonly property real maxBarInset: Math.max(0, (screenWidth - Math.min(1050, screenWidth - 48)) / 2)
    readonly property real barInset: filledBar ? Math.min(barOffsetX, maxBarInset) : 0
    readonly property real barGap: filledBar ? barOffsetY : 0
    // the screen edge the bar sits on: "top" or "bottom"
    property string barPosition: Schema.defaultOf("barPosition")
    readonly property bool atBottom: barPosition === "bottom"
    // the pill and notch styles as separate islands, rather than one pill or a notch
    property bool islands: Schema.defaultOf("islands")
    // in notch style with islands on: "nudge" (flush side notches) or "island" (individual floating module pills)
    property string sideStyle: Schema.defaultOf("sideStyle")
    // the space between them, in px at scale 1
    property real islandGap: Schema.defaultOf("islandGap")
    // notch and bar: the workspaces and the clock sit in the screen's top corners
    readonly property bool cornerModules: !pill
    // 26 is the control panel's, the one the others follow
    property real cornerRadius: Schema.defaultOf("cornerRadius")
    property real barScale: Schema.defaultOf("barScale")
    // Overlay panel placements: "top", "bottom", "left", "right" or "center"
    property string drawerPos: Schema.defaultOf("drawerPos")
    property string powerMenuPos: Schema.defaultOf("powerMenuPos")
    property string wallpaperPos: Schema.defaultOf("wallpaperPos")
    property string colorschemePos: Schema.defaultOf("colorschemePos")
    property string launcherPos: Schema.defaultOf("launcherPos")
    property string clipboardPos: Schema.defaultOf("clipboardPos")
    property string layoutPos: Schema.defaultOf("layoutPos")
    property string lumaPos: Schema.defaultOf("lumaPos")
    property string trayPos: Schema.defaultOf("trayPos")
    property string musicPos: Schema.defaultOf("musicPos")
    // Launcher preferences (see the Launcher settings page)
    property bool launcherApps: Schema.defaultOf("launcherApps")
    property bool launcherWindows: Schema.defaultOf("launcherWindows")
    property bool launcherFiles: Schema.defaultOf("launcherFiles")
    property bool launcherCalc: Schema.defaultOf("launcherCalc")
    property bool launcherMusic: Schema.defaultOf("launcherMusic")
    property bool launcherClipboard: Schema.defaultOf("launcherClipboard")
    property bool launcherTray: Schema.defaultOf("launcherTray")
    property bool launcherActions: Schema.defaultOf("launcherActions")
    property bool launcherWeb: Schema.defaultOf("launcherWeb")
    property bool launcherEmoji: Schema.defaultOf("launcherEmoji")
    property bool launcherShell: Schema.defaultOf("launcherShell")
    property bool launcherLuma: Schema.defaultOf("launcherLuma")
    property bool launcherFuzzy: Schema.defaultOf("launcherFuzzy")
    property bool launcherFrecency: Schema.defaultOf("launcherFrecency")
    property string launcherEmptyView: Schema.defaultOf("launcherEmptyView")
    property bool launcherHideRunning: Schema.defaultOf("launcherHideRunning")
    property bool launcherWebFallback: Schema.defaultOf("launcherWebFallback")
    property string launcherWebEngine: Schema.defaultOf("launcherWebEngine")
    property string terminal: Schema.defaultOf("terminal")
    property string launcherFileRoots: Schema.defaultOf("launcherFileRoots")
    property bool launcherFileHidden: Schema.defaultOf("launcherFileHidden")
    property real launcherFileMinChars: Schema.defaultOf("launcherFileMinChars")
    property real launcherFileMaxResults: Schema.defaultOf("launcherFileMaxResults")
    property real launcherFileMaxDepth: Schema.defaultOf("launcherFileMaxDepth")
    property bool launcherFileThumbs: Schema.defaultOf("launcherFileThumbs")
    property real launcherWidth: Schema.defaultOf("launcherWidth")
    property real launcherMaxRows: Schema.defaultOf("launcherMaxRows")
    property string launcherDensity: Schema.defaultOf("launcherDensity")
    property bool launcherPreview: Schema.defaultOf("launcherPreview")
    property bool launcherHeaders: Schema.defaultOf("launcherHeaders")
    property bool launcherHighlights: Schema.defaultOf("launcherHighlights")
    // Luma assistant preferences (see the Luma settings page)
    property string lumaModel: Schema.defaultOf("lumaModel")
    property string lumaStyle: Schema.defaultOf("lumaStyle")
    property bool lumaMemory: Schema.defaultOf("lumaMemory")
    property real lumaContextBudget: Schema.defaultOf("lumaContextBudget")
    property bool lumaNotify: Schema.defaultOf("lumaNotify")
    property bool lumaAutoWorkspaces: Schema.defaultOf("lumaAutoWorkspaces")
    property bool lumaAutoTodo: Schema.defaultOf("lumaAutoTodo")
    property bool lumaAutoActions: Schema.defaultOf("lumaAutoActions")
    property bool lumaAutoCommands: Schema.defaultOf("lumaAutoCommands")
    property bool lumaFileTree: Schema.defaultOf("lumaFileTree")
    property real lumaFileDepth: Schema.defaultOf("lumaFileDepth")
    property string lumaFileRoots: Schema.defaultOf("lumaFileRoots")
    property bool lumaStudyContext: Schema.defaultOf("lumaStudyContext")
    property bool lumaScreenVision: Schema.defaultOf("lumaScreenVision")
    property real lumaTimeout: Schema.defaultOf("lumaTimeout")
    // the panel morph: its time in ms, and the period of the elastic curve (see PillState)
    property real morphMs: Schema.defaultOf("morphMs")
    property real morphPeriod: Schema.defaultOf("morphPeriod")
    // Translucent surfaces, and refractive liquid glass when transparency is enabled.
    property bool transparency: Schema.defaultOf("transparency")
    property bool liquidGlass: Schema.defaultOf("liquidGlass")
    property bool islandGlow: Schema.defaultOf("islandGlow")
    property bool panelShadow: Schema.defaultOf("panelShadow")
    property real shadowStrength: Schema.defaultOf("shadowStrength")
    property bool border: Schema.defaultOf("border")
    property real borderWidth: Schema.defaultOf("borderWidth")
    // Dynamic Hyprland overrides (~/.local/xdg/config/hypr-overrides.lua)
    property bool hyprOverrides: Schema.defaultOf("hyprOverrides")
    property bool hyprMatchSkin: Schema.defaultOf("hyprMatchSkin")
    property real hyprBorderSize: Schema.defaultOf("hyprBorderSize")
    property real hyprGapsIn: Schema.defaultOf("hyprGapsIn")
    property real hyprGapsOut: Schema.defaultOf("hyprGapsOut")
    property real hyprRounding: Schema.defaultOf("hyprRounding")
    property real hyprActiveOpacity: Schema.defaultOf("hyprActiveOpacity")
    property real hyprInactiveOpacity: Schema.defaultOf("hyprInactiveOpacity")
    property bool hyprDimInactive: Schema.defaultOf("hyprDimInactive")
    property real hyprDimStrength: Schema.defaultOf("hyprDimStrength")
    property bool hyprBlur: Schema.defaultOf("hyprBlur")
    property real hyprBlurSize: Schema.defaultOf("hyprBlurSize")
    property real hyprBlurPasses: Schema.defaultOf("hyprBlurPasses")
    property bool hyprShadow: Schema.defaultOf("hyprShadow")
    property bool hyprAnimations: Schema.defaultOf("hyprAnimations")
    property real hyprAnimSpeed: Schema.defaultOf("hyprAnimSpeed")

    // Builds argv to launch the configured default terminal (`terminal`, default "ghostty"),
    // optionally in `dir` and/or running `cmdArgs` (array of strings, e.g. ["nvim", path]).
    function terminalCommand(dir, cmdArgs) {
        const raw = String(root.terminal || "ghostty").trim() || "ghostty"
        const parts = raw.split(/\s+/).filter(Boolean)
        const bin = parts[0] || "ghostty"
        const base = bin.split("/").pop().toLowerCase()
        const argv = parts.slice()
        const hasDir = typeof dir === "string" && dir !== ""
        const hasCmd = Array.isArray(cmdArgs) && cmdArgs.length > 0

        if (base === "ghostty") {
            // Use `+new-window` so Nix-wrapped Ghostty skips prepending `--config-file=...`
            // (which Ghostty's loadRecursiveFiles() processes AFTER CLI args, clobbering -e
            // and --gtk-single-instance) and spawns an instant window via the running D-Bus
            // daemon with explicit --working-directory before -e.
            if (!argv.some(a => a.startsWith("+")))
                argv.push("+new-window")
            if (hasDir || hasCmd)
                argv.push("--working-directory=" + (hasDir ? dir : (Quickshell.env("HOME") || "/")))
            if (hasCmd) {
                argv.push("-e")
                for (let i = 0; i < cmdArgs.length; i++) argv.push(cmdArgs[i])
            }
        } else if (base === "alacritty") {
            if (hasDir) { argv.push("--working-directory"); argv.push(dir) }
            if (hasCmd) {
                argv.push("-e")
                for (let i = 0; i < cmdArgs.length; i++) argv.push(cmdArgs[i])
            }
        } else if (base === "kitty") {
            if (hasDir) { argv.push("--directory"); argv.push(dir) }
            if (hasCmd) {
                for (let i = 0; i < cmdArgs.length; i++) argv.push(cmdArgs[i])
            }
        } else if (base === "foot" || base === "footclient") {
            if (hasDir) { argv.push("-D"); argv.push(dir) }
            if (hasCmd) {
                argv.push("-e")
                for (let i = 0; i < cmdArgs.length; i++) argv.push(cmdArgs[i])
            }
        } else if (base === "wezterm") {
            if (argv.length === 1) argv.push("start")
            if (hasDir) { argv.push("--cwd"); argv.push(dir) }
            if (hasCmd) {
                argv.push("--")
                for (let i = 0; i < cmdArgs.length; i++) argv.push(cmdArgs[i])
            }
        } else {
            // Generic fallback (e.g. rex, rio, xterm): workingDirectory sets CWD cleanly.
            if (hasCmd) {
                argv.push("-e")
                for (let i = 0; i < cmdArgs.length; i++) argv.push(cmdArgs[i])
            }
        }
        return argv
    }

    // Launches the configured default terminal, optionally in `dir` and/or running `cmdArgs`.
    function openTerminal(dir, cmdArgs) {
        const argv = terminalCommand(dir, cmdArgs)
        const hasDir = typeof dir === "string" && dir !== ""
        if (hasDir)
            Quickshell.execDetached({ command: argv, workingDirectory: dir })
        else
            Quickshell.execDetached(argv)
    }

    // Opens `filePath` in nvim inside the configured default terminal. Resolves `nvim`
    // and passes the full session PATH through `env` using absolute paths so daemonized
    // terminals (such as Ghostty's systemd D-Bus service with a minimal PATH) can locate
    // `nvim` and all NixOS/user tools. When `seedText` is provided, ensures parent
    // directories exist and seeds the file with noclobber before launching.
    function openInEditor(filePath, seedText) {
        if (!filePath || filePath === "")
            return
        const clean = String(filePath).replace(/\/+$/, "")
        const slash = clean.lastIndexOf("/")
        const parentDir = slash > 0 ? clean.slice(0, slash) : (Quickshell.env("HOME") || "/")
        const hasSeed = seedText !== undefined && seedText !== null
        const termPrefix = terminalCommand(parentDir, ["__LUMIN_CMD__"])
        const markerIdx = termPrefix.indexOf("__LUMIN_CMD__")
        const before = markerIdx >= 0 ? termPrefix.slice(0, markerIdx) : termPrefix
        const script =
            'p="$1"; do_seed="$2"; seed="$3"; shift 3; ' +
            'if [ "$do_seed" = "1" ]; then ' +
                'mkdir -p "$(dirname -- "$p")"; ' +
                '(set -C; printf "%s" "$seed" > "$p") 2>/dev/null; ' +
            'fi; ' +
            'cd "$(dirname -- "$p")" 2>/dev/null || true; ' +
            'u="${USER:-$(id -un 2>/dev/null)}"; ' +
            'full_path="$PATH"; ' +
            'for d in "/etc/profiles/per-user/$u/bin" "$HOME/.nix-profile/bin" "/run/current-system/sw/bin" "$HOME/.local/bin"; do ' +
                'case ":$full_path:" in *":$d:"*) ;; *) [ -d "$d" ] && full_path="${full_path:+$full_path:}$d" ;; esac; ' +
            'done; ' +
            'export PATH="$full_path"; ' +
            'ed="$(command -v nvim 2>/dev/null || echo nvim)"; ' +
            'env_bin="$(command -v env 2>/dev/null || echo /usr/bin/env)"; ' +
            'exec "$@" "$env_bin" "PATH=$full_path" "$ed" "$p"'
        Quickshell.execDetached(
            ["sh", "-c", script, "sh", filePath, hasSeed ? "1" : "0", hasSeed ? String(seedText) : ""]
                .concat(before)
        )
    }

    // takes the [settings] table; a key that is missing or of the wrong type keeps its default
    function parse(table) {
        for (const s of Schema.SETTINGS) {
            const v = Schema.normalize(s, table?.[s.key])
            root[s.key] = v === undefined ? s.def : v
        }
    }

    // Changes one setting in config.toml. Only that key is written, so an IPC toggle is not made
    // permanent by changing something else.
    function set(key, value) {
        const s = Schema.find(key)
        if (!s)
            return
        const v = Schema.normalize(s, value)
        if (v === undefined)
            return
        root[key] = v
        Config.set("settings", key, v)
    }

    Connections {
        target: Config
        function onDataChanged() { root.parse(Config.data.settings) }
    }

    // qs ipc call pill toggle
    IpcHandler {
        target: "pill"
        function toggle(): void { root.barStyle = root.pill ? "notch" : "pill" }
    }
}
