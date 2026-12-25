import QtQuick
import Quickshell
import Quickshell.Hyprland
import QtQuick.Effects
import "../../services"

// Bar workspaces module supporting four configurable variants (`UserSettings.workspaceStyle`):
//   - "pill"    : vertical capsules (original look; focused stretches taller/wider)
//   - "circle"  : compact dots where the focused workspace expands horizontally into a bar
//   - "numbers" : tactile numeric pills (`1`..`10`)
//   - "kanji"   : tactile Japanese numeral pills (`一`..`十`)
// Uses a plain `Row` (not `RowLayout`) so `width`/`implicitWidth` always track live
// variant and count changes immediately in Bar.qml and ScreenBorder.qml.
Row {
    id: root

    property string outputName: ""
    property int maxVisible: Math.max(1, Math.min(10, Math.round(UserSettings.workspaceCount)))

    readonly property string style: UserSettings.workspaceStyle
    readonly property bool isText: style === "numbers" || style === "kanji"
    readonly property real uiScale: Theme.barScale / 0.95
    readonly property var kanji: ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]

    spacing: isText ? Math.round(3 * uiScale) : Math.round(5 * uiScale)
    height: Math.round(20 * uiScale)

    function labelFor(id) {
        if (style === "kanji")
            return kanji[id - 1] ?? String(id)
        return String(id)
    }

    Wm {
        id: wm
        outputName: root.outputName
    }

    Repeater {
        // Generate fixed workspace indicators 1..maxVisible (independently of Hyprland's
        // list, which may omit empty workspaces), plus the focused workspace if past maxVisible.
        model: {
            const list = []
            for (let i = 0; i < root.maxVisible; i++) {
                const id = i + 1
                const ws = wm.workspaces.find(w => w.id === id)
                list.push({
                    id: id,
                    index: id,
                    focused: ws ? ws.focused : false,
                    occupied: ws ? ws.occupied : false
                })
            }
            const extra = wm.workspaces.find(w => w.focused && w.id > root.maxVisible)
            if (extra) {
                list.push({
                    id: extra.id,
                    index: extra.id,
                    focused: true,
                    occupied: extra.occupied
                })
            }
            return list
        }

        Rectangle {
            id: workspaceIndicator

            required property var modelData

            readonly property bool focused: modelData.focused
            readonly property bool occupied: modelData.occupied
            readonly property bool hovered: wsMouse.containsMouse

            anchors.verticalCenter: parent.verticalCenter

            width: {
                if (root.isText)
                    return Math.max(Math.round(18 * root.uiScale), Math.ceil(wsLabel.implicitWidth) + Math.round(8 * root.uiScale))
                if (root.style === "circle")
                    return Math.round((focused ? 20 : 7) * root.uiScale)
                // default "pill"
                return Math.round((focused ? 8 : 4) * root.uiScale)
            }
            height: {
                if (root.isText)
                    return Math.max(Math.round(18 * root.uiScale), Math.ceil(wsLabel.implicitHeight) + Math.round(4 * root.uiScale))
                if (root.style === "circle")
                    return Math.round(7 * root.uiScale)
                return Math.round((focused ? 16 : 10) * root.uiScale)
            }
            radius: root.isText
                ? Theme.r(6)
                : Theme.full(Math.min(width, height))

            color: {
                if (root.isText) {
                    if (focused) return Theme.accent
                    if (hovered) return Qt.alpha(Theme.fg, 0.14)
                    return occupied ? Qt.alpha(Theme.accent, 0.18) : "transparent"
                }
                if (focused) return Theme.accent
                if (occupied) return Qt.alpha(Theme.accent, 0.6)
                return Qt.alpha(Theme.fg, hovered ? 0.42 : 0.22)
            }

            layer.enabled: workspaceIndicator.focused && Theme.glow
            layer.smooth: workspaceIndicator.focused && Theme.glow

            layer.effect: MultiEffect {
                shadowEnabled: workspaceIndicator.focused && Theme.glow
                shadowBlur: 1.0
                shadowScale: 1.25
                shadowOpacity: workspaceIndicator.focused ? 0.85 : 0.0
                shadowColor: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.85)
            }

            Behavior on width {
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
            Behavior on height {
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
            Behavior on color {
                ColorAnimation { duration: 150 }
            }

            Text {
                id: wsLabel
                visible: root.isText
                anchors.centerIn: parent
                text: root.labelFor(workspaceIndicator.modelData.id)
                font.family: root.style === "numbers" ? Theme.fontFamilyNum : Theme.fontFamilySans
                font.pixelSize: Theme.fs(Math.round(11 * root.uiScale))
                font.weight: workspaceIndicator.focused ? Font.Bold : (workspaceIndicator.occupied ? Font.Medium : Font.Normal)
                color: workspaceIndicator.focused ? Theme.onAccent
                    : workspaceIndicator.occupied ? Theme.fg
                    : Qt.alpha(Theme.fg, workspaceIndicator.hovered ? 0.72 : 0.36)
                Behavior on color { ColorAnimation { duration: 140 } }
            }

            MouseArea {
                id: wsMouse
                anchors.fill: parent
                anchors.leftMargin: root.isText ? -2 : -5
                anchors.rightMargin: root.isText ? -2 : -5
                anchors.topMargin: -8
                anchors.bottomMargin: -8
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Hyprland.dispatch(
                    'hl.dsp.focus({ workspace = "' + modelData.id + '" })'
                )
                Accessible.role: Accessible.Button
                Accessible.name: "Workspace " + workspaceIndicator.modelData.id
            }
        }
    }
}
