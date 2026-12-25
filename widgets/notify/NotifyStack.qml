import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Notifications
import QtQuick
import QtQuick.Effects
import "../../services"

// The notification cards: the newest toasts as pill cards under the notch, three at most, and a
// count for the rest. A card shows the notification's image (or app icon, falling back to a bell),
// summary and body as plain single-line text, and buttons for any non-default actions. Clicking the
// card runs the `default` action (when present) and ends the toast; the notification stays on the
// Home list until it is dismissed there. Critical toasts stay until clicked.
PanelWindow {
    id: root

    function oneLine(s) {
        return String(s ?? "").replace(/\s*\n+\s*/g, " ").trim()
    }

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
                readonly property bool hasExtraActions: {
                    const acts = modelData.actions
                    if (!acts) return false
                    for (let i = 0; i < acts.length; i++)
                        if (acts[i].identifier !== "default" && acts[i].text !== "")
                            return true
                    return false
                }
                readonly property int targetH: hasExtraActions ? 88 : 52

                width: 320
                height: targetH

                // Pure backdrop Rectangle + sibling MultiEffect so card content stays clipped
                // without clipping the drop shadow or re-blurring on hover.
                Rectangle {
                    id: cardBg
                    visible: !cardShadow.active
                    x: card.x
                    y: card.y
                    width: card.width
                    height: card.height
                    radius: slot.hasExtraActions ? Theme.r(20) : Theme.full(height)
                    color: root.cardFill
                    border.width: card.critical ? Theme.bw(1.5)
                        : Theme.outlined ? Theme.outlineWidth
                        : (Theme.softSkin || Theme.glass ? Theme.bw(1) : 0)
                    border.color: card.critical ? Theme.alert
                        : Theme.outlined ? Theme.outlineColor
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
                    readonly property var defaultAction: {
                        const acts = modelData.actions
                        if (!acts) return null
                        for (let i = 0; i < acts.length; i++)
                            if (acts[i].identifier === "default")
                                return acts[i]
                        return null
                    }
                    readonly property var extraActions: {
                        const acts = modelData.actions
                        const out = []
                        if (!acts) return out
                        for (let i = 0; i < acts.length; i++)
                            if (acts[i].identifier !== "default" && acts[i].text !== "")
                                out.push(acts[i])
                        return out
                    }
                    readonly property string imageSource: {
                        const img = modelData.image ?? ""
                        if (img !== "")
                            return img.startsWith("/") ? ("file://" + img) : img
                        const icon = modelData.appIcon ?? ""
                        if (icon !== "") {
                            if (icon.startsWith("/") || icon.startsWith("file://") || icon.startsWith("image://"))
                                return icon.startsWith("/") ? ("file://" + icon) : icon
                            // Resolve theme icons first so missing names fall back to the bell glyph
                            // instead of rendering Qt's magenta-black missing-icon checkerboard.
                            const resolved = Quickshell.iconPath(icon, true)
                            if (resolved !== "")
                                return resolved.startsWith("/") ? ("file://" + resolved) : resolved
                        }
                        return ""
                    }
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
                    Component.onDestruction: Notifications.resumeToast(card.modelData.id)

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
                            NumberAnimation { target: card; property: "height"; to: slot.targetH; duration: 320; easing.type: Easing.OutCubic }
                            NumberAnimation { target: face; property: "opacity"; to: 1; duration: 200 }
                        }
                        ScriptAction { script: card.open = true }
                    }

                    // Pause auto-dismiss while pointer hovers the toast so users can read or click actions.
                    HoverHandler {
                        id: cardHover
                        onHoveredChanged: {
                            if (hovered)
                                Notifications.pauseToast(card.modelData.id)
                            else
                                Notifications.resumeToast(card.modelData.id)
                        }
                    }

                    // Clicking the card invokes the `default` action (if any) and ends the toast;
                    // extra action buttons sit above this MouseArea and handle their own clicks.
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (card.defaultAction)
                                card.defaultAction.invoke()
                            card.dismiss()
                        }
                        Accessible.role: Accessible.Button
                        Accessible.name: root.oneLine(card.modelData.summary) || "Dismiss notification"
                    }

                    // the content fades in once the card is open, so the droplet stays empty
                    Item {
                        id: face
                        anchors.fill: parent
                        opacity: 0

                        Item {
                            id: leadSlot
                            anchors.left: parent.left
                            anchors.leftMargin: 12
                            y: slot.hasExtraActions ? 11 : (parent.height - height) / 2
                            width: 30
                            height: 30

                            Image {
                                id: toastImg
                                anchors.fill: parent
                                visible: status === Image.Ready
                                source: card.imageSource
                                fillMode: Image.PreserveAspectCrop
                                smooth: true
                                mipmap: true
                                sourceSize.width: 60
                                sourceSize.height: 60
                                layer.enabled: visible
                                layer.effect: MultiEffect {
                                    maskEnabled: true
                                    maskSource: toastImgMask
                                }
                            }

                            Item {
                                id: toastImgMask
                                anchors.fill: parent
                                visible: false
                                layer.enabled: true
                                Rectangle {
                                    anchors.fill: parent
                                    radius: Theme.r(8)
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: toastImg.status !== Image.Ready
                                // nf-md-bell, as the bar used
                                text: "󰂚"
                                color: card.critical ? Theme.red : Theme.accent
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.iconLg
                            }
                        }

                        Column {
                            id: textCol
                            anchors.left: leadSlot.right
                            anchors.leftMargin: 10
                            anchors.right: parent.right
                            anchors.rightMargin: 14
                            anchors.verticalCenter: leadSlot.verticalCenter

                            Text {
                                width: parent.width
                                text: root.oneLine(card.modelData.summary)
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.fg
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(13)
                                font.weight: Font.Medium
                            }
                            Text {
                                width: parent.width
                                visible: text !== ""
                                text: root.oneLine(card.modelData.body)
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: Theme.fgMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                            }
                        }

                        // Action buttons sit on a dedicated second row so title & body keep full width.
                        Row {
                            id: actionRow
                            visible: card.extraActions.length > 0
                            anchors.left: leadSlot.right
                            anchors.leftMargin: 10
                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 10
                            spacing: 6

                            Repeater {
                                model: card.extraActions

                                Rectangle {
                                    id: actionButton
                                    required property var modelData
                                    width: Math.min(126, actionLabel.implicitWidth + 20)
                                    height: 26
                                    radius: Theme.full(height)
                                    color: actionMouse.containsMouse ? Qt.lighter(Theme.accent, 1.08) : Theme.accent
                                    Accessible.role: Accessible.Button
                                    Accessible.name: actionButton.modelData.text

                                    Text {
                                        id: actionLabel
                                        anchors.centerIn: parent
                                        width: Math.min(implicitWidth, parent.width - 14)
                                        elide: Text.ElideRight
                                        text: actionButton.modelData.text
                                        textFormat: Text.PlainText
                                        color: Theme.onAccent
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        font.weight: Font.Medium
                                    }
                                    MouseArea {
                                        id: actionMouse
                                        anchors.fill: parent
                                        enabled: card.open && !card.closing
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            actionButton.modelData.invoke()
                                            card.dismiss()
                                        }
                                    }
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
            font.features: ({ "tnum": 1 })
        }
    }
}
