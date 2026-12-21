import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Notifications
import QtQuick
import QtQuick.Effects
import "../../services"

// The notification cards: the newest toasts as pill cards under the notch, three at most, and a
// count for the rest. A card shows the notification's summary and body, a glyph for its urgency,
// and its first action as a button. Click a card to end its toast; the notification stays on the
// Home list until it is dismissed there. The toasts end together after the toast lifetime, as
// they did with the bell, and a critical one stays until it is clicked.
PanelWindow {
    id: root

    readonly property int maxCards: 3
    readonly property var toasts: Notifications.notifications.values
        .filter(n => Notifications.isToast(n))
        .reverse()
    readonly property var shown: toasts.slice(0, maxCards)
    readonly property int hidden: toasts.length - shown.length
    // Matches the bar and floating panels across all skins and Transparency / Liquid glass.
    readonly property color cardFill: Qt.alpha(Theme.notchBg, Theme.barAlpha)

    screen: PillState.originScreen
    // the focus notch's strip and panel cover these cards, so they step aside while it holds the pill
    visible: toasts.length > 0 && PillState.owner !== "focus"
    anchors {
        top: !UserSettings.atBottom
        bottom: UserSettings.atBottom
        left: true
        right: true
    }
    // Extra height for the furthest toast's GPU shadow so the Wayland surface never clips it.
    readonly property int shadowPad: Theme.shadow ? Theme.shadowRoom : 0
    // the strip reaches from the screen edge past the pill to the far side of the cards
    implicitHeight: PillState.pillTop + PillState.pillHeight + 8 + stack.height + shadowPad
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    // Top, not Overlay: the focus notch draws over the cards instead of the cards over it
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "qs-notify"
    // only the cards take clicks; the rest of the strip passes them through
    mask: Region { item: stack }

    Column {
        id: stack
        // the cards keep the pill's side: under it, or over it with the bar at the bottom
        y: UserSettings.atBottom ? root.shadowPad : PillState.pillTop + PillState.pillHeight + 8
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 8

        CountBadge {
            visible: root.hidden > 0 && UserSettings.atBottom
            count: root.hidden
            fill: root.cardFill
        }

        Repeater {
            // keyed by id: a new toast or a dismissal then changes only its own card. A plain
            // array is replaced whole, which rebuilds every card and replays its opening.
            model: ScriptModel {
                // newest nearest the pill, so last in the column when the bar is at the bottom
                values: UserSettings.atBottom ? root.shown.slice().reverse() : root.shown
                objectProp: "id"
            }

            // the slot is the card's full height from the start: resizing the column or the
            // window every frame of the opening is what made it choppy
            Item {
                id: slot
                required property var modelData

                width: 320
                height: 52

                // Pure backdrop Rectangle + sibling MultiEffect so card content stays clipped
                // without clipping the drop shadow or re-blurring on hover.
                Rectangle {
                    id: cardBg
                    visible: !cardShadow.active
                    x: card.x
                    y: card.y
                    width: card.width
                    height: card.height
                    radius: Theme.full(height)
                    color: root.cardFill
                    border.width: Theme.outlined ? Theme.outlineWidth : (Theme.softSkin || Theme.glass ? Theme.bw(1) : 0)
                    border.color: Theme.outlined ? Theme.outlineColor
                        : Theme.glass ? Qt.alpha("#ffffff", Theme.light ? 0.55 : 0.22)
                        : Theme.surfaceBorder
                }

                MultiEffect {
                    id: cardShadow
                    readonly property bool active: Theme.shadow
                    visible: active
                    source: active ? cardBg : null
                    x: card.x
                    y: card.y
                    width: card.width
                    height: card.height
                    autoPaddingEnabled: true
                    shadowEnabled: true
                    shadowColor: "#000000"
                    shadowOpacity: Theme.shadowOpacity
                    shadowBlur: Theme.shadowBlur
                    blurMax: 32
                    shadowVerticalOffset: UserSettings.atBottom ? -Theme.shadowOffset : Theme.shadowOffset
                }

                Item {
                    id: card
                    readonly property var modelData: slot.modelData
                    readonly property bool critical: modelData.urgency === NotificationUrgency.Critical
                    readonly property var action: modelData.actions.length > 0 ? modelData.actions[0] : null
                    // born at the notch: a bead swells out of its lower edge, falls, then stretches
                    // into the pill while the content fades in
                    property bool open: false

                    // how far the card sits past the slot toward the bar: negative is outside it
                    property real lift: -12

                    anchors.horizontalCenter: parent.horizontalCenter
                    y: UserSettings.atBottom ? slot.height - height - lift : lift
                    width: 14
                    height: 14
                    clip: true

                    Component.onCompleted: opening.start()

                    // a click ends the toast only after the card has gone back into the notch
                    property bool closing: false

                    function dismiss(): void {
                        if (closing) return
                        closing = true
                        opening.stop()
                        closeAnim.start()
                    }

                    SequentialAnimation {
                        id: closeAnim

                        ParallelAnimation {
                            NumberAnimation { target: face; property: "opacity"; to: 0; duration: 120 }
                            NumberAnimation { target: card; property: "width"; to: 14; duration: 240; easing.type: Easing.InCubic }
                            NumberAnimation { target: card; property: "height"; to: 14; duration: 240; easing.type: Easing.InCubic }
                        }
                        NumberAnimation { target: card; property: "lift"; to: -12; duration: 160; easing.type: Easing.InQuad }
                        ScriptAction { script: Notifications.expire(card.modelData) }
                    }

                    SequentialAnimation {
                        id: opening

                        NumberAnimation { target: card; property: "lift"; to: -6; duration: 160; easing.type: Easing.OutQuad }
                        ParallelAnimation {
                            NumberAnimation { target: card; property: "lift"; to: 0; duration: 200; easing.type: Easing.InQuad }
                            NumberAnimation { target: card; property: "width"; to: 20; duration: 200 }
                            NumberAnimation { target: card; property: "height"; to: 20; duration: 200 }
                        }
                        ParallelAnimation {
                            NumberAnimation { target: card; property: "width"; to: 320; duration: 320; easing.type: Easing.OutCubic }
                            NumberAnimation { target: card; property: "height"; to: 52; duration: 320; easing.type: Easing.OutCubic }
                            NumberAnimation { target: face; property: "opacity"; to: 1; duration: 200 }
                        }
                        ScriptAction { script: card.open = true }
                    }

                    // the card's own click ends its toast; the button sits above it and takes its own
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: card.dismiss()
                    }

                    // the content fades in once the card is open, so the droplet stays empty
                    Item {
                        id: face
                        anchors.fill: parent
                        opacity: 0

                        Text {
                            id: glyph
                            anchors.left: parent.left
                            anchors.leftMargin: 18
                            anchors.verticalCenter: parent.verticalCenter
                            // nf-md-bell, as the bar used
                            text: "󰂚"
                            color: card.critical ? Theme.red : Theme.accent
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.iconLg
                        }

                        Column {
                            anchors.left: glyph.right
                            anchors.leftMargin: 12
                            anchors.right: card.action ? actionButton.left : parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter

                            Text {
                                width: parent.width
                                text: card.modelData.summary
                                elide: Text.ElideRight
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Medium
                            }
                            Text {
                                width: parent.width
                                visible: text !== ""
                                text: card.modelData.body
                                elide: Text.ElideRight
                                color: Qt.alpha(Theme.fg, 0.5)
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                            }
                        }

                        // the first action the app offered, as a button; it runs the action and ends the toast
                        Rectangle {
                            id: actionButton
                            visible: card.action !== null
                            anchors.right: parent.right
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: visible ? actionLabel.implicitWidth + 24 : 0
                            height: 30
                            radius: Theme.full(height)
                            color: actionMouse.containsMouse ? Qt.alpha(Theme.accent, 0.9) : Qt.alpha(Theme.accent, 0.75)

                            Text {
                                id: actionLabel
                                anchors.centerIn: parent
                                text: card.action ? card.action.text : ""
                                color: Theme.bg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                id: actionMouse
                                anchors.fill: parent
                                enabled: card.open && !card.closing
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    card.action.invoke()
                                    card.dismiss()
                                }
                            }
                        }
                    }
                }
            }
        }

        // the cards that do not fit, as a count, on the far side from the pill
        CountBadge {
            visible: root.hidden > 0 && !UserSettings.atBottom
            count: root.hidden
            fill: root.cardFill
        }
    }

    // an inline component has no access to the file's ids, so what it shows comes in as properties
    component CountBadge: Item {
        property int count: 0
        property color fill

        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(26, countLabel.implicitWidth + 14)
        height: 26

        Rectangle {
            id: badgeBg
            anchors.fill: parent
            visible: !badgeShadow.active
            radius: Theme.full(height)
            color: fill
            border.width: Theme.outlined ? Theme.outlineWidth : 0
            border.color: Theme.outlineColor
        }

        MultiEffect {
            id: badgeShadow
            readonly property bool active: Theme.shadow
            visible: active
            source: active ? badgeBg : null
            anchors.fill: parent
            autoPaddingEnabled: true
            shadowEnabled: true
            shadowColor: "#000000"
            shadowOpacity: Theme.shadowOpacity
            shadowBlur: Theme.shadowBlur
            blurMax: 32
            shadowVerticalOffset: UserSettings.atBottom ? -Theme.shadowOffset : Theme.shadowOffset
        }

        Text {
            id: countLabel
            anchors.centerIn: parent
            text: "+" + count
            color: Theme.fg
            font.family: Theme.fontFamilyNum
            font.pixelSize: Theme.fs(11)
        }
    }
}
