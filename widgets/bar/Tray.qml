import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import "../../services"

// The system tray: an icon for each app that offers one. A left click activates the app, or
// opens its menu when that is all it has; a right click opens the menu, a middle click is the
// app's second action, and the wheel is passed on to it.
Row {
    id: root

    // whether there is anything to show; `visible` also depends on what holds the tray
    readonly property bool shown: UserSettings.systemTray && icons.count > 0
    visible: shown
    spacing: Math.round(6 * Theme.barScale)

    Repeater {
        id: icons
        // not touched while the module is off, so the shell does not take the tray then
        model: UserSettings.systemTray ? SystemTray.items : null

        MouseArea {
            id: entry
            required property var modelData

            implicitWidth: Theme.iconSize
            implicitHeight: Theme.iconSize
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton

            // keyboard hint tools find a target by its role
            Accessible.role: Accessible.Button
            Accessible.name: modelData.title || modelData.id

            // the platform's menu, just under the icon
            function openMenu() {
                const at = entry.mapToItem(null, 0, entry.height + 8)
                modelData.display(entry.QsWindow.window, Math.round(at.x), Math.round(at.y))
            }

            onClicked: mouse => {
                if (mouse.button === Qt.MiddleButton)
                    modelData.secondaryActivate()
                else if (modelData.hasMenu && (mouse.button === Qt.RightButton || modelData.onlyMenu))
                    openMenu()
                else if (mouse.button === Qt.LeftButton)
                    modelData.activate()
            }
            onWheel: wheel => {
                if (wheel.angleDelta.y !== 0)
                    modelData.scroll(wheel.angleDelta.y, false)
                else if (wheel.angleDelta.x !== 0)
                    modelData.scroll(wheel.angleDelta.x, true)
            }

            IconImage {
                anchors.fill: parent
                source: entry.modelData.icon
            }
        }
    }
}
