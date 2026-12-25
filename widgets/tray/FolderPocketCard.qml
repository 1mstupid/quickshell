import QtQuick
import QtQuick.Effects
import "../../services"
import "../../services/Format.js" as Format
import "../focus_notch/TrayGlyphs.js" as TrayGlyphs
import "../app_launcher"

// Stylized folder pocket card for a pinned real directory or a virtual Drop shelf.
// Renders a folder-tab silhouette with up to 3 fanned preview sheets peeking behind
// a translucent frosted pocket flap, item count + latest timestamp, and an external
// action button (`↗`). Supports keyboard focus, quick number jump (`1`..`9`), and drops.
Item {
    id: card

    required property string cardId
    required property string title
    required property string kind         // "folder" | "shelf"
    required property string folderPath   // real directory path (empty for virtual shelves)
    required property int itemCount
    required property real latestMtime    // epoch seconds (0 if empty)
    required property bool missing
    required property var previews        // up to 3 file paths
    required property int slotNumber      // 1-based quick jump number (0 = hidden)
    required property bool focused
    required property bool armedRemove

    signal activated()
    signal secondaryAction()
    signal filesDropped(var urls, bool moveMode)

    width: 148
    height: 112

    readonly property bool isShelf: kind === "shelf"
    readonly property bool hovered: cardMa.containsMouse || actionMa.containsMouse
    readonly property bool dropHot: dropArea.containsDrag
    readonly property string heroPath: previews && previews.length > 0 ? previews[0] : ""
    readonly property bool heroIsImage: heroPath !== "" && TrayService.isImagePath(heroPath)
    readonly property bool heroIsThumb: heroPath !== "" && TrayService.isThumbablePath(heroPath)

    // Request cached thumbnails lazily for video, audio, PDF, office/ebook, rich image, and font previews
    function requestMediaThumbs() {
        if (!previews)
            return
        for (let i = 0; i < previews.length && i < 3; i++) {
            const p = previews[i]
            if (p && TrayService.isThumbablePath(p))
                Thumbs.request(p)
        }
    }
    onPreviewsChanged: requestMediaThumbs()
    Component.onCompleted: requestMediaThumbs()

    function thumbSource(path) {
        if (!path)
            return ""
        if (TrayService.isImagePath(path))
            return TrayService.fileUrl(path)
        if (TrayService.isThumbablePath(path))
            return Thumbs.done[path] === true ? Thumbs.urlOf(path) : ""
        return ""
    }

    readonly property string timeText: {
        if (latestMtime <= 0)
            return ""
        const d = new Date(latestMtime * 1000)
        const now = new Date()
        if (d.toDateString() === now.toDateString())
            return Format.fmtDateTime(d, UserSettings.clock24)
        const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return d.getDate() + " " + months[d.getMonth()]
    }

    readonly property string subtitleText: {
        if (armedRemove)
            return isShelf ? "Delete shelf? (x)" : "Unpin folder? (x)"
        if (missing)
            return "Missing"
        if (itemCount <= 0)
            return "Empty"
        const unit = itemCount === 1 ? "file" : "files"
        return timeText !== "" ? (itemCount + " " + unit + " · " + timeText) : (itemCount + " " + unit)
    }

    // Subtle lift when focused or drop-hovered
    scale: dropHot ? 1.03 : 1.0
    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

    Accessible.role: Accessible.Button
    Accessible.name: title + ", " + subtitleText

    Item {
        id: visual
        width: parent.width
        height: parent.height
        y: card.focused ? -2 : 0
        Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        // Folder silhouette mask so ambient hero glow and inner layers clip to the tab shape
        Item {
            id: folderMask
            anchors.fill: parent
            visible: false
            layer.enabled: true

            Canvas {
                id: maskCanvas
                anchors.fill: parent
                readonly property real rad: Theme.r(14)
                onRadChanged: requestPaint()
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    ctx.clearRect(0, 0, width, height)
                    const r = Math.min(rad, 16)
                    const tabW = Math.round(width * 0.44)
                    const tabY = 10
                    ctx.beginPath()
                    ctx.moveTo(r, 0)
                    ctx.lineTo(tabW - 8, 0)
                    ctx.quadraticCurveTo(tabW, 0, tabW + 6, tabY / 2)
                    ctx.quadraticCurveTo(tabW + 12, tabY, tabW + 20, tabY)
                    ctx.lineTo(width - r, tabY)
                    ctx.quadraticCurveTo(width, tabY, width, tabY + r)
                    ctx.lineTo(width, height - r)
                    ctx.quadraticCurveTo(width, height, width - r, height)
                    ctx.lineTo(r, height)
                    ctx.quadraticCurveTo(0, height, 0, height - r)
                    ctx.lineTo(0, r)
                    ctx.quadraticCurveTo(0, 0, r, 0)
                    ctx.closePath()
                    ctx.fillStyle = "#ffffff"
                    ctx.fill()
                }
            }
        }

        // Clipped folder interior: backwall, ambient preview wash, fanned preview cards, frosted front pocket
        Item {
            id: clippedBody
            anchors.fill: parent
            layer.enabled: true
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: folderMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            // Backwall base fill
            Rectangle {
                anchors.fill: parent
                color: Theme.light
                    ? (card.isShelf ? Theme.mix(Theme.surfaceElevated, Theme.accent, 0.08) : Theme.surfaceRecessed)
                    : (card.isShelf ? Theme.mix("#18181D", Theme.accent, 0.14) : Theme.mix("#141418", Theme.altbg, 0.35))
            }

            // Soft atmospheric image wash on upper backwall (gives each folder its signature color glow)
            Image {
                id: heroWash
                anchors.fill: parent
                source: card.thumbSource(card.heroPath)
                sourceSize.width: 160
                sourceSize.height: 120
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: status === Image.Ready
                opacity: Theme.light ? 0.34 : 0.62
            }

            // Subtle accent wash for empty/non-image Drop shelves so they still feel tactile
            Rectangle {
                anchors.fill: parent
                visible: card.isShelf && heroWash.status !== Image.Ready
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.alpha(Theme.accent, Theme.light ? 0.20 : 0.24) }
                    GradientStop { position: 0.55; color: Qt.alpha(Theme.accent, 0.04) }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }

            // Fanned preview cards peeking out from behind the front pocket flap
            Item {
                id: peekStack
                x: 10
                y: 15
                width: parent.width - 20
                height: 46
                visible: card.itemCount > 0 && !card.missing

                Repeater {
                    model: {
                        const list = (card.previews || []).slice(0, 3)
                        if (list.length === 0 && card.itemCount > 0)
                            return [""]
                        return list
                    }

                    delegate: Item {
                        id: sheet
                        required property int index
                        required property string modelData
                        readonly property int count: Math.max(1, Math.min(3, (card.previews || []).length || 1))
                        readonly property int rev: count - 1 - index
                        readonly property string src: card.thumbSource(modelData)

                        width: 56
                        height: 42
                        x: count === 1 ? (peekStack.width - width) / 2 - 8
                            : (peekStack.width - width) * (index / Math.max(1, count - 1)) * 0.72 + 4
                        y: rev * 3 + (index === 1 ? -2 : 1)
                        z: count - index
                        rotation: count === 1 ? -2 : (index === 0 ? -5 : index === 1 ? 0 : 5)

                        Rectangle {
                            id: sheetBg
                            anchors.fill: parent
                            radius: Theme.r(7)
                            color: Theme.light ? "#FFFFFF" : Qt.rgba(0.95, 0.96, 0.98, 0.92)
                            border.width: 1
                            border.color: Qt.alpha("#000000", 0.14)

                            Item {
                                id: sheetMask
                                anchors.fill: parent
                                anchors.margins: 1
                                visible: false
                                layer.enabled: true
                                Rectangle { anchors.fill: parent; radius: Math.max(0, sheetBg.radius - 1); color: "white" }
                            }

                            Image {
                                id: sheetImg
                                anchors.fill: parent
                                anchors.margins: 1
                                source: sheet.src
                                sourceSize.width: 112
                                sourceSize.height: 84
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                visible: status === Image.Ready
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    maskEnabled: true
                                    maskSource: sheetMask
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: -4
                                visible: sheetImg.status !== Image.Ready && sheet.modelData !== ""
                                text: TrayGlyphs.glyphFor(sheet.modelData, false)
                                color: "#3a3f4a"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(15)
                            }
                        }
                    }
                }
            }

            // Frosted front pocket flap with folder notch curve along its top edge
            Canvas {
                id: pocketFlap
                anchors.fill: parent
                readonly property bool isLight: Theme.light
                readonly property bool hasHero: heroWash.status === Image.Ready
                readonly property bool shelf: card.isShelf
                readonly property bool hot: card.hovered || card.focused || card.dropHot
                readonly property color baseCol: Theme.notchBg
                readonly property color elevCol: Theme.surfaceElevated
                readonly property color accentCol: Theme.accent
                readonly property color fgCol: Theme.fg
                readonly property real rad: Theme.r(12)

                onIsLightChanged: requestPaint()
                onHasHeroChanged: requestPaint()
                onShelfChanged: requestPaint()
                onHotChanged: requestPaint()
                onBaseColChanged: requestPaint()
                onElevColChanged: requestPaint()
                onAccentColChanged: requestPaint()
                onFgColChanged: requestPaint()
                onRadChanged: requestPaint()
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    ctx.clearRect(0, 0, width, height)
                    const topLeftY = 44
                    const topRightY = 34
                    const midX = Math.round(width * 0.42)
                    const r = Math.min(rad, 14)

                    ctx.beginPath()
                    ctx.moveTo(0, topLeftY + r)
                    ctx.quadraticCurveTo(0, topLeftY, r, topLeftY)
                    ctx.lineTo(midX - 8, topLeftY)
                    ctx.quadraticCurveTo(midX, topLeftY, midX + 6, (topLeftY + topRightY) / 2)
                    ctx.quadraticCurveTo(midX + 12, topRightY, midX + 20, topRightY)
                    ctx.lineTo(width - r, topRightY)
                    ctx.quadraticCurveTo(width, topRightY, width, topRightY + r)
                    ctx.lineTo(width, height)
                    ctx.lineTo(0, height)
                    ctx.closePath()

                    const g = ctx.createLinearGradient(0, topRightY, 0, height)
                    if (isLight) {
                        g.addColorStop(0.0, String(Qt.alpha("#FFFFFF", hot ? 0.88 : 0.80)))
                        g.addColorStop(0.55, String(Qt.alpha(elevCol, 0.94)))
                        g.addColorStop(1.0, String(Qt.alpha(elevCol, 0.98)))
                    } else {
                        const topAlpha = hasHero ? (hot ? 0.72 : 0.64) : (hot ? 0.82 : 0.76)
                        g.addColorStop(0.0, String(Qt.alpha(Theme.mix(baseCol, fgCol, shelf ? 0.14 : 0.11), topAlpha)))
                        g.addColorStop(0.45, String(Qt.alpha(Theme.mix(baseCol, elevCol, 0.55), 0.92)))
                        g.addColorStop(1.0, String(Qt.alpha(baseCol, 0.97)))
                    }
                    ctx.fillStyle = g
                    ctx.fill()

                    // Delicate top specular edge along the pocket lip
                    ctx.beginPath()
                    ctx.moveTo(0, topLeftY + r)
                    ctx.quadraticCurveTo(0, topLeftY, r, topLeftY)
                    ctx.lineTo(midX - 8, topLeftY)
                    ctx.quadraticCurveTo(midX, topLeftY, midX + 6, (topLeftY + topRightY) / 2)
                    ctx.quadraticCurveTo(midX + 12, topRightY, midX + 20, topRightY)
                    ctx.lineTo(width - r, topRightY)
                    ctx.quadraticCurveTo(width, topRightY, width, topRightY + r)
                    ctx.lineWidth = 1
                    ctx.strokeStyle = String(Qt.alpha(isLight ? "#FFFFFF" : fgCol, isLight ? 0.9 : (hot ? 0.24 : 0.14)))
                    ctx.stroke()
                }
            }

            // Quiet quick-jump number badge in the folder's top-left tab (`1`..`9`)
            Text {
                visible: card.slotNumber > 0 && card.slotNumber <= 9
                x: 9
                y: 2
                text: String(card.slotNumber)
                color: card.focused ? Theme.accent : Qt.alpha(Theme.fg, Theme.light ? 0.55 : 0.45)
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(9)
                font.weight: card.focused ? Font.Bold : Font.Medium
                font.features: ({ "tnum": 1 })
            }

            // Subtle shelf emblem on virtual Drop shelves
            Text {
                visible: card.isShelf
                anchors.right: parent.right
                anchors.rightMargin: 10
                y: 15
                text: "󰆓"
                color: Qt.alpha(Theme.accent, 0.85)
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(11)
            }

            // Title & metadata inside the front pocket
            Column {
                anchors.left: parent.left
                anchors.leftMargin: 11
                anchors.right: parent.right
                anchors.rightMargin: 40
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 11
                spacing: 2

                Text {
                    width: parent.width
                    text: card.title
                    elide: Text.ElideRight
                    color: Theme.fg
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    text: card.subtitleText
                    elide: Text.ElideRight
                    color: card.armedRemove ? Theme.alert : Theme.fgMuted
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(10)
                    font.weight: card.armedRemove ? Font.Medium : Font.Normal
                    font.features: ({ "tnum": 1 })
                }
            }

            // Drop-target feedback overlay
            Rectangle {
                anchors.fill: parent
                visible: card.dropHot
                color: Qt.alpha(Theme.accent, 0.22)

                Rectangle {
                    anchors.centerIn: parent
                    height: 22
                    width: dropHint.implicitWidth + 16
                    radius: Theme.full(height)
                    color: Theme.accent

                    Text {
                        id: dropHint
                        anchors.centerIn: parent
                        text: card.isShelf ? ("Add to " + card.title) : ("Copy to " + card.title)
                        color: Theme.onAccent
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                        font.weight: Font.DemiBold
                    }
                }
            }
        }

        // Crisp folder-shaped outline ring (hairline at rest, accent ring when focused or drop-hot)
        Canvas {
            id: outlineCanvas
            anchors.fill: parent
            readonly property bool isFocused: card.focused
            readonly property bool isHot: card.dropHot
            readonly property bool isHovered: card.hovered
            readonly property bool isArmed: card.armedRemove
            readonly property color strokeCol: isArmed ? Theme.alert
                : (isFocused || isHot) ? Theme.accent
                : isHovered ? Theme.surfaceBorderStrong
                : Theme.surfaceBorder
            readonly property real strokeW: (isFocused || isHot || isArmed) ? Theme.bw(1.8) : Theme.bw(1)
            readonly property real rad: Theme.r(14)

            onStrokeColChanged: requestPaint()
            onStrokeWChanged: requestPaint()
            onRadChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                ctx.clearRect(0, 0, width, height)
                const pad = strokeW / 2
                const w = width - strokeW
                const h = height - strokeW
                const r = Math.min(rad, 16)
                const tabW = Math.round(width * 0.44)
                const tabY = 10
                ctx.save()
                ctx.translate(pad, pad)
                ctx.beginPath()
                ctx.moveTo(r, 0)
                ctx.lineTo(tabW - 8, 0)
                ctx.quadraticCurveTo(tabW, 0, tabW + 6, tabY / 2)
                ctx.quadraticCurveTo(tabW + 12, tabY, tabW + 20, tabY)
                ctx.lineTo(w - r, tabY)
                ctx.quadraticCurveTo(w, tabY, w, tabY + r)
                ctx.lineTo(w, h - r)
                ctx.quadraticCurveTo(w, h, w - r, h)
                ctx.lineTo(r, h)
                ctx.quadraticCurveTo(0, h, 0, h - r)
                ctx.lineTo(0, r)
                ctx.quadraticCurveTo(0, 0, r, 0)
                ctx.closePath()
                ctx.lineWidth = strokeW
                ctx.strokeStyle = String(strokeCol)
                ctx.stroke()
                ctx.restore()
            }
        }

        // Main card click target
        MouseArea {
            id: cardMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: card.activated()
        }

        // Bottom-right circular `↗` action button (open folder externally, or copy all shelf items)
        Rectangle {
            id: extBtn
            anchors.right: parent.right
            anchors.rightMargin: 9
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 9
            width: 24
            height: 24
            radius: Theme.full(width)
            color: actionMa.containsMouse
                ? Theme.accent
                : (Theme.light ? Qt.alpha(Theme.fg, 0.12) : Qt.alpha(Theme.fg, 0.14))
            border.width: Theme.bw(1)
            border.color: actionMa.containsMouse ? Theme.accent : Theme.surfaceBorder
            Behavior on color { ColorAnimation { duration: 120 } }

            Accessible.role: Accessible.Button
            Accessible.name: card.isShelf ? ("Copy all files in " + card.title) : ("Open " + card.title + " in file manager")

            Text {
                anchors.centerIn: parent
                text: card.isShelf ? "󰆏" : "󰁜"
                color: actionMa.containsMouse ? Theme.onAccent : Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(12)
            }

            MouseArea {
                id: actionMa
                anchors.fill: parent
                anchors.margins: -3
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: card.secondaryAction()
            }
        }

        DropArea {
            id: dropArea
            anchors.fill: parent
            keys: ["text/uri-list"]
            onDropped: drop => {
                const moveMode = (drop.proposedAction === Qt.MoveAction)
                card.filesDropped(drop.urls, moveMode)
                drop.accept(moveMode ? Qt.MoveAction : Qt.CopyAction)
            }
        }
    }
}
