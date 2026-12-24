import QtQuick
import "../../services"
import "../../services/data"
import "../../services/data/SystemMath.js" as SystemMath

// The Stats module on the bar: up to four small readouts, each a glyph and a figure, in slots
// as wide as their longest figure so the bar does not shift as the numbers change. Which show
// is set in the settings; it takes no click.
Row {
    id: root

    // whether any readout is on, so the module has a width
    readonly property bool shown: UserSettings.statNet || UserSettings.statCpu
        || UserSettings.statDisk || UserSettings.statTemp

    spacing: Math.round(10 * Theme.barScale)

    // a glyph and a figure; `widest` is the longest the figure gets
    component Readout: Row {
        id: readout

        property string glyph
        property string value: "–"
        property string widest
        property color tint: Theme.fg

        spacing: 4

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: readout.glyph
            color: Qt.alpha(Theme.fg, 0.6)
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSm
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: measure.advanceWidth
            horizontalAlignment: Text.AlignRight
            text: readout.value
            color: readout.tint
            font.family: Theme.fontFamilyNum
            font.pixelSize: Theme.fontSize
            font.bold: true
            font.features: ({ "tnum": 1 })
        }
        TextMetrics {
            id: measure
            text: readout.widest
            font.family: Theme.fontFamilyNum
            font.pixelSize: Theme.fontSize
            font.bold: true
            font.features: ({ "tnum": 1 })
        }
    }

    Readout {
        visible: UserSettings.statNet
        glyph: "󰇚"
        value: SysStats.net ? SystemMath.fmtRate(SysStats.net.rx) : "–"
        widest: "99.9M"
    }
    Readout {
        visible: UserSettings.statNet
        glyph: "󰕒"
        value: SysStats.net ? SystemMath.fmtRate(SysStats.net.tx) : "–"
        widest: "99.9M"
    }
    Readout {
        visible: UserSettings.statCpu
        glyph: "󰻠"
        value: SysStats.cpu === null ? "–" : Math.round(SysStats.cpu * 100) + "%"
        widest: "100%"
    }
    Readout {
        visible: UserSettings.statCpu
        glyph: "󰍛"
        value: SysStats.memory ? SystemMath.fmtKiB(SysStats.memory.used) : "–"
        widest: "99.9G"
    }
    Readout {
        visible: UserSettings.statDisk
        glyph: "󰋊"
        value: SysStats.disk ? SystemMath.fmtKiB(SysStats.disk.total - SysStats.disk.used) : "–"
        widest: "99.9T"
    }
    Readout {
        visible: UserSettings.statTemp
        glyph: "󰔏"
        value: SysStats.temperature === null ? "–" : SysStats.temperature + "°"
        widest: "100°"
        tint: SysStats.temperature !== null && SysStats.temperature >= 80 ? Theme.red : Theme.fg
    }
}
