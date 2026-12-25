import QtQuick
import "../../services"

// One of a few options, side by side, with a highlight that slides to the chosen one. It
// shows `value` and says `picked(value)` on a click; the owner changes `value`, so the value
// has one source, as with PillToggle.
Rectangle {
    id: choice

    // [{ value, label }]
    property var options: []
    property string value: ""
    // what is being chosen, for keyboard hint tools
    property string name: ""
    signal picked(string value)

    // Shrinks base width for 4-5 choices while guaranteeing longer labels ("Time and date") never clip.
    FontMetrics {
        id: labelMetrics
        font.family: Theme.fontFamilySans
        font.pixelSize: Theme.fs(choice.options.length >= 5 ? 11 : 12)
    }
    readonly property int baseSegW: options.length >= 5 ? 54 : options.length === 4 ? 62 : 72
    readonly property int longestLabelW: {
        let m = 0
        for (let i = 0; i < options.length; i++)
            m = Math.max(m, Math.ceil(labelMetrics.advanceWidth(options[i].label ?? "")))
        return m
    }
    readonly property int segmentW: Math.max(baseSegW, longestLabelW + 20)
    readonly property int pad: 2
    readonly property int index: options.findIndex(o => o.value === value)

    implicitWidth: options.length * segmentW + 2 * pad
    implicitHeight: 28
    radius: Theme.full(height)
    color: Theme.surfaceRecessed
    border.width: Theme.softSkin ? Theme.bw(1) : 0
    border.color: Theme.surfaceBorder

    Rectangle {
        visible: choice.index >= 0
        x: choice.pad + Math.max(0, choice.index) * choice.segmentW
        y: choice.pad
        width: choice.segmentW
        height: choice.height - 2 * choice.pad
        radius: Theme.full(height)
        color: Theme.softSkin ? Theme.surfaceElevated : Theme.accent
        border.width: Theme.softSkin ? Theme.bw(1) : 0
        border.color: Theme.surfaceBorderStrong
        Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
    }

    Row {
        x: choice.pad

        Repeater {
            model: choice.options

            Item {
                id: option
                required property var modelData
                readonly property bool on: choice.value === modelData.value

                width: choice.segmentW
                height: choice.height

                // keyboard hint tools find a target by its role
                Accessible.role: Accessible.Button
                Accessible.name: choice.name + ": " + modelData.label

                Text {
                    anchors.centerIn: parent
                    text: option.modelData.label
                    color: Theme.softSkin
                        ? (option.on ? Theme.fg : Theme.fgMuted)
                        : (option.on ? Theme.onAccent : Theme.fg)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(choice.options.length >= 5 ? 11 : 12)
                    font.weight: Theme.softSkin && option.on ? Font.DemiBold : Font.Normal
                    Behavior on color { ColorAnimation { duration: 120 } }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (option.on)
                            return
                        Sounds.play("toggle")
                        choice.picked(option.modelData.value)
                    }
                }
            }
        }
    }
}
