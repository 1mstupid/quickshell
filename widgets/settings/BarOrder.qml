import QtQuick
import "../../services"
import "../../services/BarLayout.js" as BarLayout

// The order of the bar's modules within each side: a lane for the left, the center and the
// right, with a chip for each module that is on. Drag a chip along its lane; the others make
// room, and the order is written when it is let go. A module stays in its lane (its side is
// on its row above), and in the center media comes first and what is running last, so those
// have no handle.
Item {
    id: ed

    readonly property var modules: [
        { name: "workspaces", label: "Spaces" }, { name: "wave", label: "Media" },
        { name: "recording", label: "Rec" }, { name: "pomo", label: "Timer" },
        { name: "tray", label: "Tray" }, { name: "network", label: "Network" },
        { name: "battery", label: "Battery" }, { name: "clock", label: "Clock" }
    ]
    // built by hand: the engine in QML has no Object.fromEntries
    readonly property var sides: {
        const out = {}
        for (const m of modules)
            out[m.name] = BarLayout.sideOf(m.name, UserSettings[m.name + "Side"], UserSettings.barStyle)
        return out
    }
    readonly property var on: ({
        workspaces: UserSettings.workspaces, wave: UserSettings.wave,
        recording: UserSettings.recording, pomo: UserSettings.pomo,
        tray: UserSettings.systemTray, network: UserSettings.network,
        battery: UserSettings.battery, clock: UserSettings.pill || UserSettings.clockModule
    })
    readonly property var order: UserSettings.barOrder === "auto" ? [] : UserSettings.barOrder.split(",")
    readonly property var lanes: BarLayout.lanes(sides, on, UserSettings.barStyle, order)

    // the chip in hand: its lane, where it would land among the movable ones, and where it is
    property string dragName: ""
    property string dragSide: ""
    property int dragTo: 0
    property real dragX: 0
    property real dragY: 0

    function labelOf(name) { return modules.find(m => m.name === name).label }

    readonly property int chipW: 62
    readonly property int chipH: 28
    readonly property int gap: 6
    readonly property int perRow: Math.max(1, Math.floor((width + gap) / (chipW + gap)))

    implicitHeight: col.implicitHeight

    Column {
        id: col
        width: parent.width
        spacing: 10

        Repeater {
            model: ["left", "center", "right"]

            Column {
                id: laneBox
                required property string modelData
                readonly property string side: modelData
                // the lane as it would be with the chip in hand dropped
                readonly property var names: ed.dragSide === side
                    ? BarLayout.reordered(ed.lanes[side], side, ed.dragName, ed.dragTo)
                    : ed.lanes[side]
                width: col.width
                spacing: 6

                Text {
                    text: side === "left" ? "Left" : side === "center" ? "Center" : "Right"
                    color: Qt.alpha(Theme.fg, 0.6)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: 11
                }

                Item {
                    id: lane
                    width: parent.width
                    height: Math.max(1, Math.ceil(laneBox.names.length / ed.perRow)) * (ed.chipH + ed.gap) - ed.gap

                    Text {
                        visible: laneBox.names.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Nothing here"
                        color: Qt.alpha(Theme.fg, 0.35)
                        font.family: Theme.fontFamilySans
                        font.pixelSize: 12
                    }

                    Repeater {
                        // by name, so a chip keeps its identity while the others shuffle
                        model: ed.modules.map(m => m.name)

                        Rectangle {
                            id: chip
                            required property string modelData
                            readonly property int slot: laneBox.names.indexOf(modelData)
                            readonly property bool here: slot >= 0
                            readonly property bool held: ed.dragName === modelData
                            readonly property bool locked: BarLayout.fixed(modelData, laneBox.side)

                            visible: here
                            width: ed.chipW
                            height: ed.chipH
                            radius: height / 2
                            z: held ? 2 : 0
                            x: held ? ed.dragX : (slot % ed.perRow) * (ed.chipW + ed.gap)
                            y: held ? ed.dragY : Math.floor(slot / ed.perRow) * (ed.chipH + ed.gap)
                            Behavior on x { enabled: !chip.held; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                            Behavior on y { enabled: !chip.held; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                            color: held ? Theme.accent : Qt.alpha(Theme.fg, locked ? 0.05 : 0.12)

                            Text {
                                anchors.centerIn: parent
                                text: ed.labelOf(chip.modelData)
                                color: chip.held ? Theme.bg : Qt.alpha(Theme.fg, chip.locked ? 0.5 : 1)
                                font.family: Theme.fontFamilySans
                                font.pixelSize: 12
                            }

                            MouseArea {
                                anchors.fill: parent
                                enabled: !chip.locked
                                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                preventStealing: true
                                // keyboard hint tools find a target by its role
                                Accessible.role: Accessible.Button
                                Accessible.name: ed.labelOf(chip.modelData) + ": drag to reorder"

                                property real grabX: 0
                                property real grabY: 0

                                onPressed: m => {
                                    grabX = m.x
                                    grabY = m.y
                                    // where it is now, in the lane
                                    ed.dragX = chip.x
                                    ed.dragY = chip.y
                                    ed.dragSide = laneBox.side
                                    ed.dragTo = laneBox.names.filter(n => !BarLayout.fixed(n, laneBox.side))
                                        .indexOf(chip.modelData)
                                    ed.dragName = chip.modelData
                                }
                                onPositionChanged: m => {
                                    if (!pressed)
                                        return
                                    const p = mapToItem(lane, m.x, m.y)
                                    ed.dragX = Math.max(0, Math.min(lane.width - ed.chipW, p.x - grabX))
                                    ed.dragY = Math.max(0, Math.min(lane.height - ed.chipH, p.y - grabY))
                                    // the slot nearest the chip's middle, among the movable ones
                                    const column = Math.max(0, Math.min(ed.perRow - 1,
                                        Math.round(ed.dragX / (ed.chipW + ed.gap))))
                                    const row = Math.round(ed.dragY / (ed.chipH + ed.gap))
                                    const lead = laneBox.names.filter(n => BarLayout.fixed(n, laneBox.side)
                                        && n === "wave").length
                                    const movable = laneBox.names.filter(n => !BarLayout.fixed(n, laneBox.side)).length
                                    ed.dragTo = Math.max(0, Math.min(movable - 1, row * ed.perRow + column - lead))
                                }
                                onReleased: {
                                    const side = ed.dragSide
                                    const names = BarLayout.reordered(ed.lanes[side], side, ed.dragName, ed.dragTo)
                                    ed.dragName = ""
                                    ed.dragSide = ""
                                    if (names.join() !== ed.lanes[side].join()) {
                                        Sounds.play("toggle")
                                        UserSettings.set("barOrder", BarLayout.withLane(ed.sides, ed.on,
                                            UserSettings.barStyle, ed.order, side, names))
                                    }
                                }
                                onCanceled: {
                                    ed.dragName = ""
                                    ed.dragSide = ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
