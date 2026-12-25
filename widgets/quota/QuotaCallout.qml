import QtQuick
import QtQuick.Effects
import "../../services"

// Floating speech-bubble callout card anchored beside the active quota ring:
// unified Canvas silhouette (rounded card + curved triangular pointer tail aimed
// directly at the ring's center), provider header, and per-window usage bars.
Item {
    id: callout

    property var group: null
    property bool errorMode: false
    // Which edge the dock hugs ("right" => card sits to its left, tail points right).
    property string edge: "right"
    // Window-local X of the dock's inward edge.
    property real anchorX: 0
    // Window-local Y center of the currently active ring circle.
    property real targetCenterY: 120
    // Safe vertical bounds inside the window so the card never clips at top/bottom.
    property real minY: 16
    property real maxY: 600
    property bool open: false

    signal calloutHovered(bool entered)
    signal refreshClicked()

    readonly property real cardW: 268
    readonly property real tailW: 11
    readonly property real tailHalfH: 11
    readonly property real gapToDock: 6
    readonly property real cornerR: Theme.r(16)
    readonly property real cardH: Math.max(76, contentCol.implicitHeight + 24)
    readonly property color fillColor: Qt.alpha(Theme.notchBg, Theme.barAlpha)

    readonly property real clampedCardY: Math.max(minY, Math.min(Math.max(minY, maxY - cardH), Math.round(targetCenterY - cardH / 2)))
    property real cardY: clampedCardY
    Behavior on cardY {
        enabled: callout.visible && callout.showT > 0.1
        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
    }

    readonly property real cardX: edge === "right"
        ? Math.round(anchorX - gapToDock - tailW - cardW)
        : Math.round(anchorX + gapToDock + tailW)

    // Pointer tip Y relative to card top, clamped cleanly inside the straight side edge.
    readonly property real tipLocalY: Math.max(cornerR + tailHalfH + 2,
        Math.min(Math.max(cornerR + tailHalfH + 2, cardH - cornerR - tailHalfH - 2),
            targetCenterY - cardY))

    // Hit-mask bounds including the small hover bridge back to the dock edge.
    readonly property real maskX: edge === "right" ? cardX : anchorX
    readonly property real maskY: cardY
    readonly property real maskW: cardW + tailW + gapToDock
    readonly property real maskH: cardH

    property real showT: open ? 1 : 0
    Behavior on showT { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

    visible: showT > 0.01
    anchors.fill: parent

    function barColor(usedPct) {
        if (usedPct < 40)
            return Theme.light ? "#16a34a" : "#22c55e"
        if (usedPct < 65)
            return Theme.light ? "#ca8a04" : "#facc15"
        if (usedPct < 85)
            return Theme.light ? "#ea580c" : "#f97316"
        return Theme.alert
    }

    readonly property bool anyHovered: callout.visible && (bubbleHover.hovered || refreshMa.containsMouse)
    onAnyHoveredChanged: callout.calloutHovered(anyHovered)

    // Hover bridge spanning card + pointer + tiny gap to the dock so moving the cursor
    // from a ring into the callout card (or onto the refresh button) never flickers closed.
    Item {
        x: callout.maskX
        y: callout.maskY
        width: callout.maskW
        height: callout.maskH

        HoverHandler {
            id: bubbleHover
        }

        // Swallows stray clicks inside the card during keyboard inspection.
        MouseArea {
            anchors.fill: parent
            z: -1
        }
    }

    Item {
        id: visualRoot
        readonly property real slideX: (1 - callout.showT) * (callout.edge === "right" ? 8 : -8)
        x: callout.cardX + slideX
        y: callout.cardY
        width: callout.cardW
        height: callout.cardH
        opacity: callout.showT
        scale: 0.96 + 0.04 * callout.showT
        transformOrigin: callout.edge === "right" ? Item.Right : Item.Left

        // Unified Canvas silhouette (rounded card + smooth curved pointer tail) with GPU shadow.
        Canvas {
            id: bubbleCanvas

            readonly property string side: callout.edge
            readonly property real cr: callout.cornerR
            readonly property real tw: callout.tailW
            readonly property real th: callout.tailHalfH
            readonly property real tipY: callout.tipLocalY
            readonly property color bg: callout.fillColor
            readonly property color fgCol: Theme.fg
            readonly property color accentCol: Theme.accent
            readonly property bool glowOn: Theme.glow
            readonly property bool outlined: Theme.outlined
            readonly property bool glassEdge: Theme.glass && !outlined
            readonly property bool softEdge: Theme.softSkin && !outlined && !glowOn && !glassEdge
            readonly property color outlineCol: Theme.outlineColor
            readonly property real outlineW: Theme.outlineWidth
            readonly property color hairlineCol: glassEdge
                ? Qt.alpha("#ffffff", Theme.light ? 0.65 : 0.24)
                : softEdge ? Theme.surfaceBorder : Qt.alpha(fgCol, 0.14)
            readonly property bool casts: Theme.shadow
            readonly property int pad: casts ? Theme.shadowRoom : 2

            x: -pad - (side === "left" ? tw : 0)
            y: -pad
            width: visualRoot.width + tw + 2 * pad
            height: visualRoot.height + 2 * pad

            layer.enabled: casts
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: Theme.shadowOpacity
                shadowBlur: Theme.shadowBlur
                blurMax: 32
                shadowHorizontalOffset: 0
                shadowVerticalOffset: Theme.shadowOffset
            }

            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onSideChanged: requestPaint()
            onCrChanged: requestPaint()
            onTwChanged: requestPaint()
            onThChanged: requestPaint()
            onTipYChanged: requestPaint()
            onBgChanged: requestPaint()
            onFgColChanged: requestPaint()
            onAccentColChanged: requestPaint()
            onGlowOnChanged: requestPaint()
            onOutlinedChanged: requestPaint()
            onGlassEdgeChanged: requestPaint()
            onSoftEdgeChanged: requestPaint()
            onOutlineColChanged: requestPaint()
            onOutlineWChanged: requestPaint()
            onHairlineColChanged: requestPaint()
            onPadChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)
                if (width <= 0 || height <= 0)
                    return

                const cw = visualRoot.width
                const ch = visualRoot.height
                if (cw <= 0 || ch <= 0)
                    return

                const ox = pad + (side === "left" ? tw : 0)
                const oy = pad
                const r = Math.min(cr, cw / 2, ch / 2)
                const angular = r <= 0
                const ty = Math.max(r + th, Math.min(ch - r - th, tipY))

                const traceBubble = () => {
                    ctx.beginPath()
                    // Top edge
                    ctx.moveTo(ox + r, oy)
                    ctx.lineTo(ox + cw - r, oy)
                    if (r > 0)
                        ctx.quadraticCurveTo(ox + cw, oy, ox + cw, oy + r)
                    // Right edge (with pointer tail when dock is on the right)
                    if (side === "right") {
                        ctx.lineTo(ox + cw, oy + ty - th)
                        if (angular) {
                            ctx.lineTo(ox + cw + tw, oy + ty)
                            ctx.lineTo(ox + cw, oy + ty + th)
                        } else {
                            ctx.quadraticCurveTo(ox + cw, oy + ty - th * 0.25, ox + cw + tw, oy + ty)
                            ctx.quadraticCurveTo(ox + cw, oy + ty + th * 0.25, ox + cw, oy + ty + th)
                        }
                    }
                    ctx.lineTo(ox + cw, oy + ch - r)
                    if (r > 0)
                        ctx.quadraticCurveTo(ox + cw, oy + ch, ox + cw - r, oy + ch)
                    // Bottom edge
                    ctx.lineTo(ox + r, oy + ch)
                    if (r > 0)
                        ctx.quadraticCurveTo(ox, oy + ch, ox, oy + ch - r)
                    // Left edge (with pointer tail when dock is on the left)
                    if (side === "left") {
                        ctx.lineTo(ox, oy + ty + th)
                        if (angular) {
                            ctx.lineTo(ox - tw, oy + ty)
                            ctx.lineTo(ox, oy + ty - th)
                        } else {
                            ctx.quadraticCurveTo(ox, oy + ty + th * 0.25, ox - tw, oy + ty)
                            ctx.quadraticCurveTo(ox, oy + ty - th * 0.25, ox, oy + ty - th)
                        }
                    }
                    ctx.lineTo(ox, oy + r)
                    if (r > 0)
                        ctx.quadraticCurveTo(ox, oy, ox + r, oy)
                    ctx.closePath()
                }

                traceBubble()
                ctx.fillStyle = String(bg)
                ctx.fill()

                if (glowOn) {
                    ctx.save()
                    traceBubble()
                    ctx.clip()
                    const g = ctx.createLinearGradient(ox, oy, ox, oy + Math.min(20, ch * 0.35))
                    g.addColorStop(0, String(Qt.alpha(accentCol, 0.18)))
                    g.addColorStop(1, "#00000000")
                    ctx.fillStyle = g
                    ctx.fillRect(ox - tw, oy, cw + 2 * tw, ch)
                    ctx.restore()
                }

                if (outlined) {
                    ctx.save()
                    traceBubble()
                    ctx.clip()
                    ctx.lineWidth = 2 * outlineW
                    ctx.strokeStyle = String(outlineCol)
                    traceBubble()
                    ctx.stroke()
                    ctx.restore()
                } else if (glowOn || softEdge || glassEdge) {
                    ctx.save()
                    traceBubble()
                    ctx.clip()
                    ctx.lineWidth = 1.6
                    ctx.strokeStyle = String(hairlineCol)
                    traceBubble()
                    ctx.stroke()
                    ctx.restore()
                }
            }
        }

        // Card interior.
        Column {
            id: contentCol
            x: 14
            y: 12
            width: visualRoot.width - 28
            spacing: 11

            // Header: provider icon + "<Group> Usage" + refresh action.
            Item {
                width: parent.width
                height: 20

                Row {
                    anchors.left: parent.left
                    anchors.right: refreshBtn.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    QuotaIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: 16
                        implicitHeight: 16
                        kind: callout.group ? Quota.iconKind(callout.group) : "spark"
                        tint: callout.errorMode ? Theme.alert : Theme.fg
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, parent.width - 24)
                        text: callout.group ? (callout.group.shortName + " Usage") : "AI Quota"
                        color: Theme.fg
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    id: refreshBtn
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 22
                    height: 22
                    radius: Theme.full(height)
                    color: refreshMa.containsMouse ? Qt.alpha(Theme.fg, 0.12) : "transparent"
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Text {
                        id: refreshGlyph
                        anchors.centerIn: parent
                        text: "󰑐"
                        color: Quota.loading ? Theme.accent : Theme.fgFaint
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.iconSm

                        SequentialAnimation on opacity {
                            running: Quota.loading && callout.visible
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.35; duration: 450; easing.type: Easing.InOutQuad }
                            NumberAnimation { to: 1.0; duration: 450; easing.type: Easing.InOutQuad }
                            onRunningChanged: if (!running) refreshGlyph.opacity = 1
                        }
                    }

                    MouseArea {
                        id: refreshMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: callout.refreshClicked()
                        Accessible.role: Accessible.Button
                        Accessible.name: "Refresh quota"
                    }
                }
            }

            // Loading / error message when no groups have loaded yet.
            Text {
                visible: !callout.group
                width: parent.width
                text: Quota.loading ? "Checking quota…"
                    : Quota.error !== "" ? "Unavailable (" + Quota.error + ")"
                    : "No quota data"
                color: !Quota.loading && Quota.error !== "" ? Theme.alert : Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11.5)
                wrapMode: Text.WordWrap
            }

            // Quota windows (Current session / All models) with reset countdown and usage bar.
            Repeater {
                model: callout.group ? callout.group.buckets : []

                Column {
                    id: bucketCol
                    required property var modelData

                    width: contentCol.width
                    spacing: 5

                    Item {
                        width: parent.width
                        height: Math.max(winLbl.implicitHeight, resetLbl.implicitHeight)

                        Text {
                            id: winLbl
                            anchors.left: parent.left
                            anchors.right: resetLbl.left
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            text: bucketCol.modelData.calloutLabel ?? bucketCol.modelData.label
                            color: Theme.fgMuted
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
                            elide: Text.ElideRight
                        }

                        Text {
                            id: resetLbl
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            text: Quota.fmtResetCallout(bucketCol.modelData)
                            color: Theme.fgFaint
                            font.family: Theme.fontFamilyNum
                            font.pixelSize: Theme.fs(10.5)
                            font.features: ({ "tnum": 1 })
                        }
                    }

                    // Slim usage progress track.
                    Rectangle {
                        width: parent.width
                        height: 5
                        radius: Theme.full(height)
                        color: Qt.alpha(Theme.fg, Theme.light ? 0.12 : 0.14)
                        clip: true

                        Rectangle {
                            readonly property int pct: bucketCol.modelData.usedPct ?? 0
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: pct > 0 ? Math.max(height, parent.width * (pct / 100)) : 0
                            radius: parent.radius
                            color: callout.barColor(pct)

                            Behavior on width { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 160 } }
                        }
                    }

                    Text {
                        text: (bucketCol.modelData.usedPct ?? 0) + "% Used"
                        color: Theme.fgMuted
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(10.5)
                        font.features: ({ "tnum": 1 })
                    }
                }
            }

            // Non-destructive refresh failure notice when displaying cached groups.
            Text {
                visible: callout.group !== null && Quota.error !== ""
                width: parent.width
                text: "Refresh failed: " + Quota.error
                color: Qt.alpha(Theme.alert, 0.85)
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                elide: Text.ElideRight
            }
        }
    }
}
