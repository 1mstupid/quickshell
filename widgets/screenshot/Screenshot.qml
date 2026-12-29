pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../../services"

// Screenshots: `qs ipc call screenshot capture` freezes every screen with grim,
// then shows a keyboard- and mouse-driven overlay to pick a region, a window,
// or a whole screen. Supports saving/copying/editing via screenshot.sh as well
// as cropping straight into Ophelia's visual Study Lens (`Hint`, `Explain`, `LaTeX`, `Ask`).
Scope {
    id: root

    property bool active: false
    // "region" (drag / keyboard / grid bisect), "window" (hover or Tab-cycle) or "screen"
    property string mode: "region"
    // a window picked by a click or keyboard cycle stops following the pointer
    property bool pinned: false
    // index of the keyboard-cycled window on the active screen
    property int windowIndex: 0
    // true while mouse is actively dragging a box (disables smooth keyboard easing)
    property bool dragging: false

    // Hyprland's view of the screens and windows, read when a capture starts
    property var monitorsFromIpc: []
    property var windowsFromIpc: []
    // the screen the selection is on, by name
    property string activeName: ""
    // the selection, in that screen's logical pixels
    property real selX: 0
    property real selY: 0
    property real selW: 0
    property real selH: 0
    readonly property bool hasSelection: selW >= 5 && selH >= 5

    // names the frozen captures of this shot, so a stale one is never reused
    property string stamp: ""
    readonly property string finishScript: Quickshell.shellDir + "/widgets/screenshot/screenshot.sh"

    function tempPath(name: string): string {
        return Quickshell.cachePath(`screenshot-${root.stamp}-${name}.png`);
    }

    // The scale a screen's pixels are in: a region is cropped from the frozen capture in those
    function scaleFor(name: string): real {
        const screen = Quickshell.screens.find(s => s.name === name);
        return (screen ? Hyprland.monitorFor(screen)?.scale : 0) || 1;
    }

    function resetSelection() {
        setRegion(0, 0, 0, 0);
    }

    // Corners in any order; the overlay keeps them on its screen
    function setRegion(x1: real, y1: real, x2: real, y2: real) {
        root.selX = Math.min(x1, x2);
        root.selY = Math.min(y1, y2);
        root.selW = Math.abs(x2 - x1);
        root.selH = Math.abs(y2 - y1);
    }

    function setMode(m: string) {
        root.mode = m;
        root.pinned = false;
        root.windowIndex = 0;
        if (m === "window") {
            // Immediately highlight the first window so keyboard users don't have to touch the mouse
            if (!selectWindowIndex(root.activeName, 0))
                resetSelection();
        } else if (m !== "screen") {
            resetSelection();
        }
    }

    // Switches active monitor cleanly for multi-screen keyboard workflows.
    function switchScreen(delta: int) {
        const list = Quickshell.screens;
        if (list.length <= 1)
            return;
        const cur = list.findIndex(s => s.name === root.activeName);
        const next = ((cur < 0 ? 0 : cur) + delta + list.length) % list.length;
        root.activeName = list[next].name;
        root.pinned = false;
        root.windowIndex = 0;
        if (root.mode === "window") {
            if (!selectWindowIndex(root.activeName, 0))
                resetSelection();
        } else if (root.mode === "screen") {
            setRegion(0, 0, list[next].width, list[next].height);
        } else {
            resetSelection();
        }
        Sounds.play("slide");
    }

    // Returns visible windows on `screenName`'s active workspace in z/recency order.
    function windowsOn(screenName: string): var {
        const monitor = root.monitorsFromIpc.find(m => m.name === screenName);
        if (!monitor)
            return [];
        return root.windowsFromIpc
            .filter(w => w.at && w.size && !w.hidden && w.mapped !== false && w.workspace?.id === monitor.activeWorkspace?.id)
            .sort((a, b) => (a.floating ? 0 : 1) - (b.floating ? 0 : 1) || (a.focusHistoryID ?? 0) - (b.focusHistoryID ?? 0))
            .map(w => ({
                x: Math.max(0, w.at[0] - monitor.x),
                y: Math.max(0, w.at[1] - monitor.y),
                w: w.size[0],
                h: w.size[1],
                title: w.title || "",
                appId: w.class || ""
            }));
    }

    // Selects the `idx`-th window on `screenName` and pins it against stray pointer hover.
    function selectWindowIndex(screenName: string, idx: int): bool {
        const wins = windowsOn(screenName);
        if (wins.length === 0)
            return false;
        const i = ((idx % wins.length) + wins.length) % wins.length;
        const w = wins[i];
        root.windowIndex = i;
        root.pinned = true;
        setRegion(w.x, w.y, w.x + w.w, w.y + w.h);
        return true;
    }

    // Cycles through open windows on the active screen using the keyboard.
    function cycleWindow(delta: int) {
        if (root.mode !== "window")
            root.mode = "window";
        if (selectWindowIndex(root.activeName, root.windowIndex + delta))
            Sounds.play("slide");
    }

    // The window under (x, y) on a screen, in that screen's pixels, or null.
    function windowAt(screenName: string, x: real, y: real): var {
        const wins = windowsOn(screenName);
        const win = wins.find(w => x >= w.x && x <= w.x + w.w && y >= w.y && y <= w.y + w.h);
        return win ?? null;
    }

    // one hyprctl call; --batch separates the replies with two blank lines
    Process {
        id: hyprctlInfo
        command: ["hyprctl", "-j", "--batch", "monitors; clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.split("\n\n\n").map(part => {
                    try {
                        return JSON.parse(part);
                    } catch (e) {
                        return null;
                    }
                });
                root.monitorsFromIpc = parts[0] ?? [];
                root.windowsFromIpc = parts[1] ?? [];
                if (root.active && root.mode === "window" && !root.hasSelection)
                    root.selectWindowIndex(root.activeName, 0);
            }
        }
    }

    function capture() {
        if (root.active || grim.running)
            return;
        root.stamp = String(Date.now());
        root.mode = "region";
        root.pinned = false;
        root.windowIndex = 0;
        root.dragging = false;
        root.activeName = Hyprland.focusedMonitor?.name || Quickshell.screens[0]?.name || "";
        resetSelection();
        hyprctlInfo.running = true;
        const args = [];
        for (const s of Quickshell.screens)
            args.push(s.name, root.tempPath(s.name));
        if (args.length === 0)
            return;
        // grim runs per screen at once; -l 0 skips compression, which costs far more than the capture.
        // Track each background PID so any grim failure propagates a non-zero exit code.
        grim.command = [
            "sh", "-c",
            'pids=""; while [ $# -gt 0 ]; do grim -l 0 -o "$1" "$2" & pids="$pids $!"; shift 2; done; rc=0; for p in $pids; do wait "$p" || rc=1; done; exit $rc',
            "sh", ...args
        ];
        grim.running = true;
    }

    // Crops the selection and hands it to screenshot.sh: save | copy | edit
    function finish(action: string) {
        if (!root.hasSelection)
            return;
        const scale = root.scaleFor(root.activeName);
        const geometry = Math.round(root.selW * scale) + "x" + Math.round(root.selH * scale) + "+" + Math.round(root.selX * scale) + "+" + Math.round(root.selY * scale);
        const temps = Quickshell.screens.map(s => root.tempPath(s.name));
        root.active = false;
        // empty folder and name: the script's defaults (Pictures/Screenshots, date-based)
        Quickshell.execDetached([root.finishScript, action, root.tempPath(root.activeName), geometry, "", "", ...temps]);
    }

    // Crops the selection into `/tmp/ophelia-shot-<stamp>.png`, releases the frozen overlay
    // immediately, and triggers Ophelia's visual Study Lens once ImageMagick finishes writing.
    function finishOphelia(opheliaMode: string, customPrompt: string) {
        if (!root.hasSelection)
            return;
        const scale = root.scaleFor(root.activeName);
        const geometry = Math.round(root.selW * scale) + "x" + Math.round(root.selH * scale) + "+" + Math.round(root.selX * scale) + "+" + Math.round(root.selY * scale);
        const src = root.tempPath(root.activeName);
        const temps = Quickshell.screens.map(s => root.tempPath(s.name));
        const outPath = "/tmp/ophelia-shot-" + root.stamp + ".png";
        root.active = false;
        Sounds.play("launch");

        lensCrop.outPath = outPath;
        lensCrop.opheliaMode = opheliaMode;
        lensCrop.customPrompt = customPrompt || "";
        lensCrop.command = [
            "sh", "-c",
            'src="$1"; geom="$2"; out="$3"; shift 3; magick "$src" -crop "$geom" +repage "$out"; rc=$?; rm -f "$@"; exit $rc',
            "sh", src, geometry, outPath, ...temps
        ];
        lensCrop.running = true;
    }

    function cancel() {
        if (!root.active)
            return;
        root.active = false;
        Quickshell.execDetached(["rm", "-f", ...Quickshell.screens.map(s => root.tempPath(s.name))]);
    }

    // qs ipc call screenshot capture
    IpcHandler {
        target: "screenshot"
        function capture(): void { root.capture() }
    }

    Connections {
        target: Ophelia
        function onScreenshotRequested() { root.capture() }
    }

    Process {
        id: grim
        onExited: exitCode => {
            if (exitCode === 0) {
                root.active = true;
            } else {
                Quickshell.execDetached(["rm", "-f", ...Quickshell.screens.map(s => root.tempPath(s.name))]);
                Quickshell.execDetached(["notify-send", "-a", "Screenshot", "Capture failed"]);
            }
        }
    }

    Process {
        id: lensCrop
        property string outPath: ""
        property string opheliaMode: "explain"
        property string customPrompt: ""
        onExited: exitCode => {
            if (exitCode === 0 && outPath !== "") {
                Ophelia.askImage(outPath, opheliaMode, customPrompt);
            } else {
                Quickshell.execDetached(["notify-send", "-a", "Ophelia", "Screenshot crop failed"]);
            }
        }
    }

    Loader {
        active: root.active
        sourceComponent: Component {
            Variants {
                model: Quickshell.screens

                delegate: ScreenshotOverlay {
                    screenshot: root
                }
            }
        }
    }
}
