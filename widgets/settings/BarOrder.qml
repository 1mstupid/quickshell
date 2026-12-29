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
        { name: "ophelia", label: "Ophelia" },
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
        ophelia: UserSettings.opheliaModule,
        tray: UserSettings.systemTray, network: UserSettings.network,
        bluetooth: UserSettings.bluetoothModule, stats: UserSettings.statsModule,
        quota: UserSettings.quotaModule,
        battery: UserSettings.battery, clock: UserSettings.clockModule
    })
    readonly property var order: UserSettings.barOrder === "auto" ? [] : UserSettings.barOrder.split(",")
    readonly property var lanes: BarLayout.lanes(sides, on, UserSettings.barStyle, order)

    // Keyboard focus & grab state (driven by SettingsWindow on the Bar & Island page).
    property bool kbActive: false
    property string kbSelected: ""
    property bool kbGrabbed: false

    signal requestLeaveUp()
    signal focusMoved()

    function laneOf(name) {
        for (const s of sideNames)
            if (lanes[s].includes(name))
                return s
        return ""
    }

    function hasChips() {
        return lanes.left.length + lanes.center.length + lanes.right.length > 0
    }

    function ensureSelection() {
        if (kbSelected !== "" && laneOf(kbSelected) !== "")
            return true
        for (const s of sideNames) {
            if (lanes[s].length > 0) {
                kbSelected = lanes[s][0]
                return true
            }
        }
        kbSelected = ""
        kbGrabbed = false
        return false
    }

    function enterFromTop() {
        kbGrabbed = false
        for (const s of sideNames) {
            if (lanes[s].length > 0) {
                kbSelected = lanes[s][0]
                focusMoved()
                return true
            }
        }
        return false
    }

    function focusedBounds() {
        const s = laneOf(kbSelected)
        if (s === "")
            return { top: 0, bottom: implicitHeight }
        return { top: tops[s] - headerH, bottom: tops[s] + boxH(s) }
    }

    function moveWithinLane(name, delta) {
        const side = laneOf(name)
        if (!side || BarLayout.fixed(name, side))
            return false
        const free = lanes[side].filter(n => !BarLayout.fixed(n, side))
        const curK = free.indexOf(name)
        if (curK < 0)
            return false
        const nextK = Math.max(0, Math.min(free.length - 1, curK + delta))
        if (nextK === curK)
            return false
        const order = BarLayout.placed(ed.sides, ed.on, UserSettings.barStyle,
            ed.order, name, side, nextK)
        Sounds.play("slide")
        UserSettings.set("barOrder", order)
        focusMoved()
        return true
    }

    function moveToLane(name, targetSide) {
        const curSide = laneOf(name)
        if (!curSide || curSide === targetSide)
            return false
        const targetFree = lanes[targetSide].filter(n => !BarLayout.fixed(n, targetSide))
        const order = BarLayout.placed(ed.sides, ed.on, UserSettings.barStyle,
            ed.order, name, targetSide, targetFree.length)
        Sounds.play("toggle")
        UserSettings.set(name + "Side", targetSide)
        UserSettings.set("barOrder", order)
        kbSelected = name
        focusMoved()
        return true
    }

    function stepLane(delta) {
        const curSide = laneOf(kbSelected)
        if (!curSide)
            return false
        const curIdx = sideNames.indexOf(curSide)
        const curSlot = Math.max(0, lanes[curSide].indexOf(kbSelected))
        for (let i = curIdx + delta; i >= 0 && i < sideNames.length; i += delta) {
            const s = sideNames[i]
            if (lanes[s].length > 0) {
                kbSelected = lanes[s][Math.min(curSlot, lanes[s].length - 1)]
                Sounds.play("slide")
                focusMoved()
                return true
            }
        }
        if (delta < 0) {
            requestLeaveUp()
            return true
        }
        return false
    }

    function handleKey(event): bool {
        if (!ensureSelection())
            return false
        const k = event.key
        const shift = (event.modifiers & Qt.ShiftModifier) !== 0

        if (k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter) {
            kbGrabbed = !kbGrabbed
            Sounds.play("toggle")
            focusMoved()
            return true
        }

        if (k === Qt.Key_R) {
            if (shift) {
                if (UserSettings.barOrder !== "auto") {
                    Sounds.play("toggle")
                    UserSettings.set("barOrder", "auto")
                    focusMoved()
                }
            } else {
                const key = kbSelected + "Side"
                if (UserSettings[key] !== "auto") {
                    Sounds.play("toggle")
                    UserSettings.set(key, "auto")
                    focusMoved()
                }
            }
            return true
        }

        if (kbGrabbed) {
            if (k === Qt.Key_Left || k === Qt.Key_H) { moveWithinLane(kbSelected, -1); return true }
            if (k === Qt.Key_Right || k === Qt.Key_L) { moveWithinLane(kbSelected, 1); return true }
            if (k === Qt.Key_Up || k === Qt.Key_K) {
                const idx = sideNames.indexOf(laneOf(kbSelected))
                if (idx > 0) moveToLane(kbSelected, sideNames[idx - 1])
                return true
            }
            if (k === Qt.Key_Down || k === Qt.Key_J) {
                const idx = sideNames.indexOf(laneOf(kbSelected))
                if (idx >= 0 && idx < sideNames.length - 1) moveToLane(kbSelected, sideNames[idx + 1])
                return true
            }
            if (k === Qt.Key_1) { moveToLane(kbSelected, "left"); return true }
            if (k === Qt.Key_2) { moveToLane(kbSelected, "center"); return true }
            if (k === Qt.Key_3) { moveToLane(kbSelected, "right"); return true }
            return false
        }

        // Browse mode (Shift + direction performs an instant move without toggling Grab)
        if (k === Qt.Key_Left || k === Qt.Key_H) {
            if (shift) { moveWithinLane(kbSelected, -1); return true }
            const list = lanes[laneOf(kbSelected)]
            const idx = list.indexOf(kbSelected)
            if (idx > 0) {
                kbSelected = list[idx - 1]
                Sounds.play("slide")
                focusMoved()
            }
            return true
        }
        if (k === Qt.Key_Right || k === Qt.Key_L) {
            if (shift) { moveWithinLane(kbSelected, 1); return true }
            const list = lanes[laneOf(kbSelected)]
            const idx = list.indexOf(kbSelected)
            if (idx >= 0 && idx < list.length - 1) {
                kbSelected = list[idx + 1]
                Sounds.play("slide")
                focusMoved()
            }
            return true
        }
        if (k === Qt.Key_Up || k === Qt.Key_K) {
            if (shift) {
                const idx = sideNames.indexOf(laneOf(kbSelected))
                if (idx > 0) moveToLane(kbSelected, sideNames[idx - 1])
                return true
            }
            return stepLane(-1)
        }
        if (k === Qt.Key_Down || k === Qt.Key_J) {
            if (shift) {
                const idx = sideNames.indexOf(laneOf(kbSelected))
                if (idx >= 0 && idx < sideNames.length - 1) moveToLane(kbSelected, sideNames[idx + 1])
                return true
            }
            return stepLane(1)
        }
        if (k === Qt.Key_1) { moveToLane(kbSelected, "left"); return true }
        if (k === Qt.Key_2) { moveToLane(kbSelected, "center"); return true }
        if (k === Qt.Key_3) { moveToLane(kbSelected, "right"); return true }
        return false
    }

    onKbActiveChanged: {
        if (!kbActive)
            kbGrabbed = false
        else
            ensureSelection()
    }
    onLanesChanged: {
        if (kbActive)
            ensureSelection()
    }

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
                border.width: (ed.kbActive && ed.kbGrabbed && ed.laneOf(ed.kbSelected) === laneBox.modelData)
                    ? Theme.bw(1) : 0
                border.color: Qt.alpha(Theme.accent, 0.45)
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
            readonly property bool kbFocused: ed.kbActive && ed.kbSelected === modelData
            readonly property bool kbHeld: kbFocused && ed.kbGrabbed
            readonly property bool activeHeld: held || kbHeld

            visible: home !== ""
            width: ed.chipW
            height: ed.chipH
            radius: Theme.full(height)
            z: activeHeld ? 2 : 1
            x: held ? ed.dragX : ed.lanePad + (slot % ed.perRow) * (ed.chipW + ed.gap)
            y: held ? ed.dragY : (home === "" ? 0 : ed.tops[home]) + ed.lanePad
                + Math.floor(slot / ed.perRow) * (ed.chipH + ed.gap)
            Behavior on x { enabled: !chip.held; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            Behavior on y { enabled: !chip.held; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            color: activeHeld ? Theme.accent
                : kbFocused ? Qt.alpha(Theme.accent, 0.18)
                : Qt.alpha(Theme.fg, 0.12)
            border.width: (kbFocused && !activeHeld) ? Theme.bw(2) : 0
            border.color: Theme.accent
            Behavior on color { ColorAnimation { duration: 120 } }

            Text {
                anchors.centerIn: parent
                text: ed.labelOf(chip.modelData)
                color: chip.activeHeld ? Theme.onAccent : Theme.fg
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
                    ed.kbSelected = chip.modelData
                    ed.kbGrabbed = false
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
