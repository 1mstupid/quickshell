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
