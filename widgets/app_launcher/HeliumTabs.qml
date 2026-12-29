pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../../services"
import "Query.js" as Query

// Live Helium browser tab bridge over local Chromium DevTools Protocol (CDP).
// Connects to `127.0.0.1:<port>` (auto-reading `DevToolsActivePort` or falling back to 9222)
// strictly on demand when the Launcher opens — zero idle background polling.
Singleton {
    id: root

    property var tabs: []
    property bool available: false
    readonly property bool busy: listProc.running
    property int port: 9222

    readonly property string dataDir: Quickshell.env("HOME") + "/.config/net.imput.helium"
    property int _activePortFile: 0

    FileView {
        path: root.dataDir + "/DevToolsActivePort"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const first = (text().split("\n")[0] || "").trim()
            const n = parseInt(first, 10)
            root._activePortFile = (n > 0 && n < 65536) ? n : 0
        }
        onLoadFailed: root._activePortFile = 0
    }

    function effectivePort() {
        return _activePortFile > 0 ? _activePortFile : 9222
    }

    function refresh() {
        if (listProc.running)
            return
        const p = effectivePort()
        const script = [
            'p="$1"',
            'out="$(curl -sf --max-time 0.45 "http://127.0.0.1:${p}/json/list" 2>/dev/null)"',
            'if [ -n "$out" ]; then printf "%s\\n%s" "$p" "$out"; exit 0; fi',
            'if [ "$p" != "9222" ]; then',
            '  out="$(curl -sf --max-time 0.45 "http://127.0.0.1:9222/json/list" 2>/dev/null)"',
            '  if [ -n "$out" ]; then printf "9222\\n%s" "$out"; exit 0; fi',
            'fi',
            'exit 1'
        ].join("\n")
        listProc.command = ["sh", "-c", script, "sh", String(p)]
        listProc.running = true
    }

    function activateTab(tabId) {
        const clean = String(tabId ?? "").replace(/[^A-Za-z0-9_.-]/g, "")
        if (clean === "")
            return
        Quickshell.execDetached([
            "curl", "-sf", "--max-time", "1",
            "http://127.0.0.1:" + String(port) + "/json/activate/" + clean
        ])
    }

    function closeTab(tabId) {
        const clean = String(tabId ?? "").replace(/[^A-Za-z0-9_.-]/g, "")
        if (clean === "")
            return
        // Optimistically remove so rapid tab pruning feels instant in Launcher.
        tabs = tabs.filter(t => t.id !== clean)
        Quickshell.execDetached([
            "curl", "-sf", "--max-time", "1",
            "http://127.0.0.1:" + String(port) + "/json/close/" + clean
        ])
        refreshAfterClose.restart()
    }

    Timer {
        id: refreshAfterClose
        interval: 180
        onTriggered: root.refresh()
    }

    Process {
        id: listProc
        stdout: StdioCollector {
            onStreamFinished: {
                const nl = text.indexOf("\n")
                if (nl < 0) {
                    root.available = false
                    root.tabs = []
                    return
                }
                const p = parseInt(text.slice(0, nl).trim(), 10)
                if (p > 0 && p < 65536)
                    root.port = p
                root.tabs = Query.parseHeliumTabs(text.slice(nl + 1))
                root.available = true
            }
        }
        onExited: (code, status) => {
            if (code !== 0) {
                root.available = false
                root.tabs = []
            }
        }
    }
}
