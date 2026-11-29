pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Open state of the control drawer (widgets/drawer/Drawer.qml). Toggled by a click on the
// corner clock, or `qs ipc call drawer toggle`.
Singleton {
    id: root

    property bool open: false

    function toggle() { open = !open }
    function show() { open = true }
    function hide() { open = false }

    IpcHandler {
        target: "drawer"
        function toggle(): void { root.toggle() }
        function show(): void { root.show() }
        function hide(): void { root.hide() }
    }
}
