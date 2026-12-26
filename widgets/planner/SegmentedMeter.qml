import QtQuick
import "../../services"

// Segmented vertical-bar progress meter inspired by Interfaces Design System:
// crisp equal-width vertical rounded bars filling smoothly left-to-right.
// Shared between the desktop ProgressWidget and ProjectsTab's hero header.
Item {
    id: root

    property real value: 0
    property int segments: 30
    property real gap: 3
    property real barRadius: Theme.r(3)
    property color fillColor: Theme.fg
    property color emptyColor: Qt.alpha(Theme.fg, Theme.light ? 0.14 : 0.18)

    implicitWidth: 300
    implicitHeight: 36

    readonly property real clamped: Math.max(0, Math.min(1, value))
    property real animValue: clamped
    Behavior on animValue {
        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
    }

    readonly property int count: Math.max(4, segments)
    readonly property real barW: count > 0
        ? Math.max(2, (width - Math.max(0, count - 1) * gap) / count)
        : 4

    Row {
        anchors.fill: parent
        spacing: root.gap

        Repeater {
            model: root.count

            Rectangle {
                required property int index
                readonly property real segFill: Math.max(0, Math.min(1, root.animValue * root.count - index))

                width: root.barW
                height: parent.height
                radius: Math.min(root.barRadius, width / 2)
                color: segFill >= 0.99 ? root.fillColor
                    : segFill <= 0.01 ? root.emptyColor
                    : Theme.mix(root.emptyColor, root.fillColor, segFill)
            }
        }
    }
}
