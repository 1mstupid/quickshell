import QtQuick
import "../../services"
import "../../services/BarLayout.js" as BarLayout

// Where the bar's modules go: a lane for the left, the center and the right, with a chip for
// each module that is on. Drag a chip along its lane to set the order, or into another lane
// to move it to that side; the others make room, and it is written when the chip is let go.
// In the center media comes first and what is running last, so those chips take no position
// there. A module that is off has no chip: it is placed once it is turned on.
Item {
    id: ed

    readonly property var modules: [
        { name: "workspaces", label: "Spaces" }, { name: "wave", label: "Media" },
        { name: "recording", label: "Rec" }, { name: "pomo", label: "Timer" },
        { name: "luma", label: "Luma" },
        { name: "tray", label: "Tray" }, { name: "network", label: "Network" },
        { name: "bluetooth", label: "Bluetooth" }, { name: "stats", label: "Stats" },
        { name: "quota", label: "Quota" },
        { name: "battery", label: "Battery" }, { name: "clock", label: "Clock" }
    ]
    readonly property var sideNames: ["left", "center", "right"]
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
        luma: UserSettings.lumaModule,
        tray: UserSettings.systemTray, network: UserSettings.network,
        bluetooth: UserSettings.bluetoothModule, stats: UserSettings.statsModule,
        quota: UserSettings.quotaModule,
        battery: UserSettings.battery, clock: UserSettings.pill || UserSettings.clockModule
    })
    readonly property var order: UserSettings.barOrder === "auto" ? [] : UserSettings.barOrder.split(",")
    readonly property var lanes: BarLayout.lanes(sides, on, UserSettings.barStyle, order)

    // the chip in hand: where it came from, the lane it is over, where it would land among
    // the movable chips there, and where it is
    property string dragName: ""
    property string dragFrom: ""
    property string dragSide: ""
    property int dragTo: 0
    property real dragX: 0
    property real dragY: 0

    // the lanes as they would be with the chip in hand dropped
    readonly property var views: {
        if (dragName === "")
            return lanes
        const out = {}
        for (const s of sideNames) {
            const rest = lanes[s].filter(n => n !== dragName)
            out[s] = s === dragSide ? BarLayout.reordered(rest, s, dragName, dragTo) : rest
        }
        return out
    }

    function labelOf(name) { return modules.find(m => m.name === name).label }

    readonly property int chipW: 62
    readonly property int chipH: 28
    readonly property int gap: 6
    readonly property int lanePad: 8
    readonly property int headerH: 18
    readonly property int laneGap: 10
    readonly property int perRow: Math.max(1, Math.floor((width - 2 * lanePad + gap) / (chipW + gap)))

    function rows(n) { return Math.max(1, Math.ceil(n / perRow)) }
    // A lane never shrinks while a chip is in hand, so the lanes below do not slide away
    // from under the pointer as it leaves one.
    function boxH(s) {
        return rows(Math.max(lanes[s].length, views[s].length)) * (chipH + gap) - gap + 2 * lanePad
    }
    // the top of each lane's box
    readonly property var tops: {
        const out = {}
        let y = 0
        for (const s of sideNames) {
            y += headerH
            out[s] = y
            y += boxH(s) + laneGap
        }
        return out
    }

    implicitHeight: tops.right + boxH("right")

    // The lane and place the chip in hand is over, from where its middle is
    function track() {
        const cy = dragY + chipH / 2
        let near = "center"
        let best = Infinity
        for (const s of sideNames) {
            const d = cy < tops[s] ? tops[s] - cy : Math.max(0, cy - (tops[s] + boxH(s)))
            if (d < best) {
                best = d
                near = s
            }
        }
        const rest = lanes[near].filter(n => n !== dragName)
        const column = Math.max(0, Math.min(perRow - 1, Math.round((dragX - lanePad) / (chipW + gap))))
        const row = Math.max(0, Math.min(rows(rest.length + 1) - 1,
            Math.round((dragY - tops[near] - lanePad) / (chipH + gap))))
        // media leads the center, so it takes the first place there
        const lead = near === "center" && rest.includes("wave") ? 1 : 0
        const free = rest.filter(n => !BarLayout.fixed(n, near)).length
        dragSide = near
        dragTo = Math.max(0, Math.min(free, row * perRow + column - lead))
    }

    Repeater {
        model: ed.sideNames

        Item {
            id: laneBox
            required property string modelData
            readonly property bool target: ed.dragName !== "" && ed.dragSide === modelData
                && ed.dragFrom !== modelData

            width: ed.width
            y: ed.tops[modelData] - ed.headerH
            Behavior on y { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

            Text {
                text: modelData === "left" ? "Left" : modelData === "center" ? "Center" : "Right"
                color: Qt.alpha(Theme.fg, 0.6)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
            }

            Rectangle {
                y: ed.headerH
                width: parent.width
                height: ed.boxH(laneBox.modelData)
                Behavior on height { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                radius: Theme.r(10)
                color: Qt.alpha(Theme.fg, laneBox.target ? 0.1 : 0.05)
                Behavior on color { ColorAnimation { duration: 120 } }

                Text {
                    visible: ed.views[laneBox.modelData].length === 0
                    x: ed.lanePad
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Nothing here"
                    color: Qt.alpha(Theme.fg, 0.35)
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                }
            }
        }
    }

    Repeater {
        // by name, so a chip keeps its identity while it changes lane
        model: ed.modules.map(m => m.name)

        Rectangle {
            id: chip
            required property string modelData
            readonly property string home: ed.views.left.indexOf(modelData) >= 0 ? "left"
                : ed.views.center.indexOf(modelData) >= 0 ? "center"
                : ed.views.right.indexOf(modelData) >= 0 ? "right" : ""
            readonly property int slot: home === "" ? -1 : ed.views[home].indexOf(modelData)
            readonly property bool held: ed.dragName === modelData

            visible: home !== ""
            width: ed.chipW
            height: ed.chipH
            radius: Theme.full(height)
            z: held ? 2 : 1
            x: held ? ed.dragX : ed.lanePad + (slot % ed.perRow) * (ed.chipW + ed.gap)
            y: held ? ed.dragY : (home === "" ? 0 : ed.tops[home]) + ed.lanePad
                + Math.floor(slot / ed.perRow) * (ed.chipH + ed.gap)
            Behavior on x { enabled: !chip.held; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            Behavior on y { enabled: !chip.held; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            color: held ? Theme.accent : Qt.alpha(Theme.fg, 0.12)

            Text {
                anchors.centerIn: parent
                text: ed.labelOf(chip.modelData)
                color: chip.held ? Theme.bg : Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12)
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                preventStealing: true
                // keyboard hint tools find a target by its role
                Accessible.role: Accessible.Button
                Accessible.name: ed.labelOf(chip.modelData) + ": drag to reorder or move"

                property real grabX: 0
                property real grabY: 0

                onPressed: m => {
                    grabX = m.x
                    grabY = m.y
                    ed.dragX = chip.x
                    ed.dragY = chip.y
                    ed.dragFrom = chip.home
                    ed.dragName = chip.modelData
                    ed.track()
                }
                onPositionChanged: m => {
                    if (!pressed)
                        return
                    const p = mapToItem(ed, m.x, m.y)
                    ed.dragX = Math.max(0, Math.min(ed.width - ed.chipW, p.x - grabX))
                    ed.dragY = Math.max(0, Math.min(ed.height - ed.chipH, p.y - grabY))
                    ed.track()
                }
                onReleased: {
                    const name = ed.dragName
                    const side = ed.dragSide
                    const moved = side !== ed.dragFrom
                    if (moved || ed.views[side].join() !== ed.lanes[side].join()) {
                        // worked out before the side changes, which changes what it is worked out from
                        const order = BarLayout.placed(ed.sides, ed.on, UserSettings.barStyle,
                            ed.order, name, side, ed.dragTo)
                        Sounds.play("toggle")
                        if (moved)
                            UserSettings.set(name + "Side", side)
                        UserSettings.set("barOrder", order)
                    }
                    ed.dragName = ""
                    ed.dragSide = ""
                    ed.dragFrom = ""
                }
                onCanceled: {
                    ed.dragName = ""
                    ed.dragSide = ""
                    ed.dragFrom = ""
                }
            }
        }
    }
}
