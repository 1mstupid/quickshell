pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "HyprOverrides.js" as HyprGen

// Dynamic Hyprland override bridge: writes ~/.local/xdg/config/hypr-overrides.lua
// and evaluates it live via `hyprctl eval` whenever Window Manager settings (or
// the active shell skin, when `hyprMatchSkin` is enabled) change.
// Debounced so slider drags stay fluid at 100 Hz without flooding `hyprctl`.
Singleton {
    id: root

    readonly property string overridePath: Quickshell.env("HOME") + "/.local/xdg/config/hypr-overrides.lua"

    // True once we have actively applied overrides at least once in this session,
    // so toggling overrides OFF cleanly restores base defaults via `hyprctl eval`.
    property bool _appliedOnce: false
    property string _lastLua: ""
    property bool _ready: false

    readonly property bool enabled: UserSettings.hyprOverrides
    readonly property bool matchSkin: UserSettings.hyprMatchSkin
    readonly property real borderSize: UserSettings.hyprBorderSize
    readonly property real gapsIn: UserSettings.hyprGapsIn
    readonly property real gapsOut: UserSettings.hyprGapsOut
    readonly property real rounding: UserSettings.hyprRounding
    readonly property real activeOpacity: UserSettings.hyprActiveOpacity
    readonly property real inactiveOpacity: UserSettings.hyprInactiveOpacity
    readonly property bool dimInactive: UserSettings.hyprDimInactive
    readonly property real dimStrength: UserSettings.hyprDimStrength
    readonly property bool blur: UserSettings.hyprBlur
    readonly property real blurSize: UserSettings.hyprBlurSize
    readonly property real blurPasses: UserSettings.hyprBlurPasses
    readonly property bool shadow: UserSettings.hyprShadow
    readonly property bool animations: UserSettings.hyprAnimations
    readonly property real animSpeed: UserSettings.hyprAnimSpeed
    readonly property string skin: UserSettings.skin
    readonly property real outlineWidth: Theme.outlineWidth

    onEnabledChanged: scheduleApply()
    onMatchSkinChanged: scheduleApply()
    onBorderSizeChanged: scheduleApply()
    onGapsInChanged: scheduleApply()
    onGapsOutChanged: scheduleApply()
    onRoundingChanged: scheduleApply()
    onActiveOpacityChanged: scheduleApply()
    onInactiveOpacityChanged: scheduleApply()
    onDimInactiveChanged: scheduleApply()
    onDimStrengthChanged: scheduleApply()
    onBlurChanged: scheduleApply()
    onBlurSizeChanged: scheduleApply()
    onBlurPassesChanged: scheduleApply()
    onShadowChanged: scheduleApply()
    onAnimationsChanged: scheduleApply()
    onAnimSpeedChanged: scheduleApply()
    onSkinChanged: if (enabled && matchSkin) scheduleApply()
    onOutlineWidthChanged: if (enabled && matchSkin && skin === "16bit") scheduleApply()

    function scheduleApply() {
        if (!_ready)
            return
        debounce.restart()
    }

    function currentLua() {
        const eff = HyprGen.effectiveConfig({
            matchSkin: matchSkin,
            skin: skin,
            outlineWidth: outlineWidth,
            borderSize: borderSize,
            gapsIn: gapsIn,
            gapsOut: gapsOut,
            rounding: rounding,
            activeOpacity: activeOpacity,
            inactiveOpacity: inactiveOpacity,
            dimInactive: dimInactive,
            dimStrength: dimStrength,
            blur: blur,
            blurSize: blurSize,
            blurPasses: blurPasses,
            shadow: shadow,
            animations: animations,
            animSpeed: animSpeed
        })
        return HyprGen.generateLua(eff)
    }

    function _writeAndEval(fileContent, evalContent) {
        // Write the override file atomically, then run `dofile(...)` via `hyprctl eval`
        // (avoids `hyprctl` misparsing leading `--` Lua comments as CLI flags and eliminates
        // any write-before-read race).
        if (evalContent === fileContent) {
            Quickshell.execDetached([
                "sh", "-c",
                'mkdir -p "$(dirname "$2")" && printf "%s" "$1" > "$2.tmp" && mv -f "$2.tmp" "$2" && hyprctl eval "dofile(\\\"$2\\\")"',
                "sh", fileContent, overridePath
            ])
        } else {
            Quickshell.execDetached([
                "sh", "-c",
                'mkdir -p "$(dirname "$2")" && printf "%s" "$1" > "$2.tmp" && mv -f "$2.tmp" "$2" && printf "%s" "$3" > /tmp/lumin-hypr-reset.lua && hyprctl eval "dofile(\\\"/tmp/lumin-hypr-reset.lua\\\")"; rm -f /tmp/lumin-hypr-reset.lua',
                "sh", fileContent, overridePath, evalContent
            ])
        }
    }

    function applyNow(force) {
        if (enabled) {
            const lua = currentLua()
            if (!force && lua === _lastLua && _appliedOnce)
                return
            _lastLua = lua
            _appliedOnce = true
            _writeAndEval(lua, lua)
        } else if (_appliedOnce || force) {
            _appliedOnce = false
            _lastLua = ""
            // Restore appearance.lua / animations.lua defaults live without triggering
            // `config.reloaded` (which restarts Quickshell via autostart.lua).
            _writeAndEval(HyprGen.generateDisabledStub(), HyprGen.generateLua(HyprGen.BASE_DEFAULTS))
        }
    }

    // Resets all Hyprland override knobs back to ~/Projects/hypr base module defaults.
    function resetDefaults() {
        const d = HyprGen.BASE_DEFAULTS
        UserSettings.set("hyprMatchSkin", false)
        UserSettings.set("hyprBorderSize", d.borderSize)
        UserSettings.set("hyprGapsIn", d.gapsIn)
        UserSettings.set("hyprGapsOut", d.gapsOut)
        UserSettings.set("hyprRounding", d.rounding)
        UserSettings.set("hyprActiveOpacity", d.activeOpacity)
        UserSettings.set("hyprInactiveOpacity", d.inactiveOpacity)
        UserSettings.set("hyprDimInactive", d.dimInactive)
        UserSettings.set("hyprDimStrength", d.dimStrength)
        UserSettings.set("hyprBlur", d.blur)
        UserSettings.set("hyprBlurSize", d.blurSize)
        UserSettings.set("hyprBlurPasses", d.blurPasses)
        UserSettings.set("hyprShadow", d.shadow)
        UserSettings.set("hyprAnimations", d.animations)
        UserSettings.set("hyprAnimSpeed", d.animSpeed)
        Sounds.play("slide")
        applyNow(true)
    }

    function openFile() {
        Quickshell.execDetached([
            "sh", "-c",
            'mkdir -p "$(dirname "$1")"; [ -f "$1" ] || printf "%s" "$2" > "$1"; exec alacritty -e nvim "$1"',
            "sh", overridePath, enabled ? currentLua() : HyprGen.generateDisabledStub()
        ])
    }

    Timer {
        id: debounce
        interval: 80
        onTriggered: root.applyNow(false)
    }

    // Wait briefly for Config.toml to load on shell startup before writing/applying.
    Timer {
        id: bootTimer
        interval: 250
        onTriggered: {
            root._ready = true
            if (root.enabled)
                root.applyNow(true)
        }
    }

    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", Quickshell.env("HOME") + "/.local/xdg/config"])
        bootTimer.start()
    }

    // qs ipc call hypr apply | reset | toggle
    IpcHandler {
        target: "hypr"
        function apply(): void { root.applyNow(true) }
        function reset(): void { root.resetDefaults() }
        function toggle(): void { UserSettings.set("hyprOverrides", !UserSettings.hyprOverrides) }
    }
}
