import QtQuick
import "../../services"
import "../notch"

// The control drawer: the control panel (ControlPage) in a card that grows out of the clock,
// wherever the bar has it: a corner, a side island of the pill style or the center. An item
// of the origin bar's window (Bar.qml). A click on a corner clock or
// `qs ipc call drawer toggle` opens it (see DrawerState); Escape or a click outside closes it,
// and Escape from one of its lists goes back to the switches first.
Item {
    id: root

    visible: false
    anchors.fill: parent

    // ── Geometry ───────────────────────────────────────────────────────────
    // "left", "center" or "right": the clock's place on the bar
    readonly property string place: PillState.placeOf("drawer")
    readonly property int topPad: 14
    readonly property int panelW: page.cardWidth
    // as tall as the page's rows; a change on an open drawer is eased
    property real panelH: topPad + page.implicitHeight
    Behavior on panelH {
        enabled: root.t > 0.99
        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
    }

    // where the card grows from: the clock, or the card of the panel that gave way to this one
    property real startW: 0
    property real startH: 0
    // 0 = the clock's notch, 1 = the full drawer
    property real t: 0
    // a card closed back to the clock is hidden there: the elastic close reaches it early, and
    // a card left over it would hide the bar's content until the morph finished
    onTChanged: if (morph.running && morph.to === 0 && t <= 0) visible = false

    // the whole screen takes input while it is open, to catch a click outside
    readonly property Item maskItem: catcher

    // ── Open / close ───────────────────────────────────────────────────────
    function openPanel() {
        if (!PillState.claim("drawer"))
            return
        Sounds.play("open")
        const from = PillState.takeOver("drawer")
        startW = from.w
        startH = from.h
        visible = true
        keyHost.forceActiveFocus()
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    // another panel at the same place takes over: hand this card to it and step aside at once
    function giveWay() {
        PillState.takeoverW = card.width
        PillState.takeoverH = card.height
        morph.stop()
        visible = false
        t = 0
    }

    function close() {
        if (!visible)
            return
        Sounds.play("close")
        if (PillState.owner === "drawer")
            PillState.returning = true
        startW = PillState.originW("drawer")
        startH = PillState.pillHeight
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: PillState.morphMs
        easing.type: PillState.openEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                if (PillState.owner === "drawer")
                    PillState.owner = ""
            }
        }
    }

    Connections {
        target: DrawerState
        function onOpenChanged() {
            if (DrawerState.open)
                root.openPanel()
            else
                root.close()
        }
    }

    // another panel took over, so this one gives way
    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "drawer" && root.visible) {
                if (PillState.handsOver("drawer"))
                    root.giveWay()
                DrawerState.hide()
            }
        }
    }

    // a click outside the card closes the drawer
    MouseArea {
        id: catcher
        anchors.fill: parent
        onClicked: DrawerState.hide()
    }

    Notch {
        glow: !Theme.outline
        highlight: true
        shadow: !Theme.outline
        bodyWidth: card.width
        bodyHeight: card.height
        x: card.x - bodyX
        y: card.y

        leftShoulder: Theme.outline || root.place !== "left"
        rightShoulder: Theme.outline || root.place !== "right"
        bottomLeftSquare: Theme.skin.outline || root.place === "left"
        bottomRightSquare: Theme.skin.outline || root.place === "right"
    }

    // the side islands give way to the card's width
    Binding {
        target: PillState
        property: "cardWidth"
        value: card.width
        when: PillState.owner === "drawer"
    }

    Rectangle {
        id: card

        width: root.startW + (root.panelW - root.startW) * Math.max(0, root.t)
        height: root.startH + (root.panelH - root.startH) * Math.max(0, root.t)
        x: PillState.cardX("drawer", width, root.width)
        y: PillState.cardY(height, root.height)
        color: "transparent"
        // open at full size the card holds its content, so the shadow below it can show
        clip: root.t < 1

        // clicks on the card stay on it, not on the catcher behind
        MouseArea { anchors.fill: parent }

        Item {
            id: keyHost
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: {
                if (!page.leaveView())
                    DrawerState.hide()
            }

            // content fades in during the second half of the morph
            ControlPage {
                id: page
                x: root.place === "left" ? 0 : root.place === "right" ? parent.width - width
                    : (parent.width - width) / 2
                y: root.topPad
                opacity: Math.max(0, (root.t - 0.5) * 2)
            }
        }
    }
}
