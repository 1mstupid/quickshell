import QtQuick
import "../../services"

// Passive bar module showing each model group's remaining 5-hour quota side by side
// (e.g. `󱜙 97% · 100%`). Uses fixed-width slots so the bar never shifts when values change,
// and takes no clicks so the corner still opens the control drawer.
Row {
    id: root

    // True if any group's 5-hour bucket is running low.
    readonly property bool anyLow: Quota.groups.some(g => g.fiveHour && g.fiveHour.pct <= 20)

    spacing: 4

    // Measures the widest figure so numeric slots keep a stable width.
    TextMetrics {
        id: measure
        text: "100%"
        font.family: Theme.fontFamilyNum
        font.pixelSize: Theme.fontSize
        font.bold: true
        font.features: ({ "tnum": 1 })
    }

    // Returns the semantic tint for a remaining percentage.
    function tintOf(bucket) {
        if (!bucket)
            return Qt.alpha(Theme.fg, 0.5)
        if (bucket.pct <= 20)
            return Theme.alert
        if (bucket.pct <= 50)
            return Theme.accent
        return Theme.fg
    }

    // Sparkle/AI glyph matching Stats.qml's icon scale and muted resting tint.
    Text {
        anchors.verticalCenter: parent.verticalCenter
        text: WidgetLayout.glyphs.quota
        color: root.anyLow ? Theme.alert : Qt.alpha(Theme.fg, 0.6)
        font.family: Theme.fontFamily
        font.pixelSize: Theme.iconSm
    }

    // Placeholder shown before the first quota fetch succeeds.
    Text {
        visible: Quota.groups.length === 0
        anchors.verticalCenter: parent.verticalCenter
        text: Quota.error !== "" ? "!" : "–"
        color: Quota.error !== "" ? Theme.alert : Qt.alpha(Theme.fg, 0.5)
        font.family: Theme.fontFamilyNum
        font.pixelSize: Theme.fontSize
        font.bold: true
        font.features: ({ "tnum": 1 })
    }

    // One fixed-width 5-hour percentage slot per model group, separated by a subtle dot.
    Repeater {
        model: Quota.groups

        Row {
            id: slot
            required property var modelData
            required property int index

            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Text {
                visible: slot.index > 0
                anchors.verticalCenter: parent.verticalCenter
                text: "·"
                color: Qt.alpha(Theme.fg, 0.35)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize
                font.bold: true
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: measure.advanceWidth
                horizontalAlignment: Text.AlignRight
                text: slot.modelData.fiveHour ? slot.modelData.fiveHour.pct + "%" : "–"
                color: root.tintOf(slot.modelData.fiveHour)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fontSize
                font.bold: true
                font.features: ({ "tnum": 1 })
            }
        }
    }
}
