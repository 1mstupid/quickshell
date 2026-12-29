import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import "../../services"
import "../common"
import "FileSearch.js" as FileSearch

// Adaptive right-hand split preview pane for AppLauncher, harmonized with TrayPanel
// and MusicPanel's tonal surface language. Displays tailored rich previews (images,
// text/code snippets, folder listings, MPD album covers, clipboard items, calculator
// display readouts, and app/action metadata) plus clean click-friendly action chips.
Rectangle {
    id: pane

    property var item: null
    property int useCount: 0
    signal actionTriggered(string act)

    readonly property string kind: item ? (item.kind || "") : ""
    readonly property bool isFile: kind === "file"
    readonly property bool isDir: isFile && item.dir === true
    readonly property bool isMediaFile: isFile && !isDir && item.media === true
    readonly property bool isMusic: kind === "music"
    readonly property bool isClip: kind === "clipboard"
    readonly property bool isTray: kind === "tray"
    readonly property bool isCalc: kind === "calc"

    // High-res image source for file / music / clipboard image previews
    readonly property string fileImgSrc: {
        if (!isMediaFile || !item)
            return ""
        if (!item.clip)
            return ShareService.fileUrl(item.value)
        return Thumbs.done[item.value] === true ? Thumbs.urlOf(item.value) : ""
    }
    readonly property string musicArtSrc: isMusic && item?.file ? MusicService.artFor(item.file) : ""
    readonly property string clipImgSrc: (isClip && item?.entry?.kind === "image" && item.entry.imagePath)
        ? ("file://" + item.entry.imagePath) : ""
    readonly property string heroImgSrc: isMediaFile ? fileImgSrc
        : isMusic ? musicArtSrc
        : clipImgSrc

    // Deterministic album fallback hue matching MusicTile
    readonly property color musicTint: {
        const s = (item?.title || "") + "|" + (item?.subtitle || "")
        let h = 0
        for (let i = 0; i < s.length; i++)
            h = (h * 31 + s.charCodeAt(i)) % 360
        return Qt.hsla(h / 360, Theme.light ? 0.30 : 0.36, Theme.light ? 0.86 : 0.20, 1.0)
    }

    readonly property var fileMeta: isFile && item ? Files.meta[item.value] : null
    readonly property bool showTextSnippet: isFile && !isDir && !isMediaFile
        && Files.previewPath === item?.value && !Files.previewBinary && Files.previewText !== ""
    readonly property bool showDirPreview: isDir && Files.previewPath === item?.value

    onItemChanged: {
        if (!item) {
            Files.clearPreview()
            return
        }
        if (item.kind === "file") {
            if (item.clip && UserSettings.launcherFileThumbs)
                Thumbs.request(item.value)
            if (item.dir || !item.media)
                Files.requestPreview(item.value, item.dir === true)
            else
                Files.clearPreview()
        } else {
            Files.clearPreview()
        }
        if (item.kind === "music" && item.file && MusicService.artMap[item.file] === undefined)
            MusicService.requestArt([item.file])
    }

    radius: Theme.r(14)
    color: Theme.softSkin ? Theme.surfaceElevated : Qt.alpha(Theme.fg, 0.04)
    border.width: Theme.bw(1)
    border.color: Theme.surfaceBorder
    clip: true

    // Compact tactile action pill (no keybind cues — matches Lumin's clean aesthetic).
    component ActionPill: Rectangle {
        id: ap
        property string label: ""
        property string glyph: ""
        property bool accent: false
        signal clicked()

        readonly property real naturalW: apRow.implicitWidth + 10
        implicitWidth: naturalW
        Layout.fillWidth: true
        Layout.preferredWidth: naturalW
        Layout.minimumWidth: 0
        Layout.preferredHeight: 26
        height: 26
        radius: Theme.full(height)
        color: ap.accent
            ? (apMa.containsMouse ? Qt.lighter(Theme.accent, 1.08) : Theme.accent)
            : (apMa.containsMouse ? Qt.alpha(Theme.fg, 0.14) : Qt.alpha(Theme.fg, 0.07))
        border.width: ap.accent ? 0 : Theme.bw(1)
        border.color: Theme.surfaceBorder
        clip: true
        Behavior on color { ColorAnimation { duration: 100 } }

        Accessible.role: Accessible.Button
        Accessible.name: ap.label

        Row {
            id: apRow
            anchors.centerIn: parent
            spacing: 3
            Text {
                visible: ap.glyph !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: ap.glyph
                color: ap.accent ? Theme.onAccent : Theme.fgMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fs(10)
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: ap.label
                color: ap.accent ? Theme.onAccent : Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                font.weight: ap.accent ? Font.DemiBold : Font.Medium
            }
        }

        MouseArea {
            id: apMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: ap.clicked()
        }
    }

    Item {
        anchors.fill: parent
        anchors.margins: 10

        // ── 1. Hero Visual Slot (fills all available space above metadata & actions) ──
        Item {
            id: heroSlot
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: metaCol.top
            anchors.bottomMargin: 8

            // A. Image / Media Thumbnail / Album Art / Clipboard Image hero
            Rectangle {
                id: heroImgFrame
                visible: pane.isMediaFile || pane.isMusic || pane.clipImgSrc !== ""
                anchors.centerIn: parent
                readonly property real artSq: Math.max(84, Math.min(parent.width, parent.height, 188))
                width: pane.isMusic ? artSq : parent.width
                height: pane.isMusic ? artSq : parent.height
                radius: Theme.r(12)
                color: pane.isMusic ? pane.musicTint : Theme.surfaceRecessed
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder

                Item {
                    id: heroMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    Rectangle { anchors.fill: parent; radius: heroImgFrame.radius; color: "white" }
                }

                Image {
                    id: heroImg
                    anchors.fill: parent
                    source: pane.heroImgSrc
                    sourceSize.width: 440
                    sourceSize.height: 320
                    fillMode: pane.isMusic ? Image.PreserveAspectCrop : Image.PreserveAspectFit
                    autoTransform: true
                    asynchronous: true
                    visible: status === Image.Ready
                    layer.enabled: visible
                    layer.effect: MultiEffect {
                        maskEnabled: true
                        maskSource: heroMask
                        maskThresholdMin: 0.5
                        maskSpreadAtMin: 1.0
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: heroImg.status !== Image.Ready
                    text: pane.item?.glyph || "󰈔"
                    color: pane.isMusic ? Qt.alpha(Theme.fg, 0.72) : Theme.fgFaint
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(30)
                }
            }

            // B. Text / Code snippet preview (non-binary text files & clipboard text/files)
            Rectangle {
                visible: pane.showTextSnippet
                    || (pane.isClip && pane.item?.entry?.kind !== "image" && pane.item?.entry?.kind !== "color")
                anchors.fill: parent
                radius: Theme.r(10)
                color: Theme.surfaceRecessed
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder
                clip: true

                Text {
                    anchors.fill: parent
                    anchors.margins: 9
                    text: pane.isClip
                        ? (pane.item?.entry?.snippet || pane.item?.entry?.preview || "")
                        : Files.previewText
                    textFormat: Text.PlainText
                    wrapMode: Text.WrapAnywhere
                    elide: Text.ElideRight
                    color: Theme.fgMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(9.5)
                    lineHeight: 1.25
                }
            }

            // C. Directory children listing preview
            Rectangle {
                visible: pane.showDirPreview
                anchors.fill: parent
                radius: Theme.r(10)
                color: Theme.surfaceRecessed
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder
                clip: true

                Column {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 3
                    visible: Files.previewChildren.length > 0

                    Repeater {
                        model: Files.previewChildren.slice(0, Math.max(5, Math.floor((heroSlot.height - 16) / 17)))

                        Row {
                            required property var modelData
                            width: parent.width
                            spacing: 6

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.dir ? "󰉋" : "󰈔"
                                color: modelData.dir ? Theme.accent : Theme.fgFaint
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - 18
                                text: modelData.name
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: modelData.dir ? Theme.fg : Theme.fgMuted
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: Files.previewChildren.length === 0
                    text: Files.previewBusy ? "Reading…" : "Empty folder"
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(10.5)
                }
            }

            // D. Tray folder/shelf multi-thumbnail fan preview
            Row {
                visible: pane.isTray && pane.item?.previews && pane.item.previews.length > 0
                anchors.centerIn: parent
                spacing: 6

                Repeater {
                    model: pane.isTray && pane.item?.previews ? pane.item.previews.slice(0, 3) : []

                    Rectangle {
                        required property string modelData
                        width: 64
                        height: 64
                        radius: Theme.r(10)
                        color: Theme.surfaceRecessed
                        border.width: Theme.bw(1)
                        border.color: Theme.surfaceBorder

                        Item {
                            id: trayPrevMask
                            anchors.fill: parent
                            visible: false
                            layer.enabled: true
                            Rectangle { anchors.fill: parent; radius: Theme.r(10); color: "white" }
                        }

                        Image {
                            anchors.fill: parent
                            source: ShareService.fileUrl(modelData)
                            sourceSize.width: 128
                            sourceSize.height: 128
                            fillMode: Image.PreserveAspectCrop
                            autoTransform: true
                            asynchronous: true
                            layer.enabled: true
                            layer.effect: MultiEffect {
                                maskEnabled: true
                                maskSource: trayPrevMask
                                maskThresholdMin: 0.5
                                maskSpreadAtMin: 1.0
                            }
                        }
                    }
                }
            }

            // E. Clipboard Color Swatch hero
            Column {
                visible: pane.isClip && pane.item?.entry?.kind === "color"
                anchors.centerIn: parent
                spacing: 6

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 48
                    height: 48
                    radius: Theme.full(width)
                    color: pane.isClip && pane.item?.entry?.color ? pane.item.entry.color : "transparent"
                    border.width: Theme.bw(2)
                    border.color: Theme.surfaceBorderStrong
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: (pane.item?.entry?.color || "").toUpperCase()
                    color: Theme.fg
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(11)
                    font.weight: Font.DemiBold
                }
            }

            // F. Calculator big display answer
            Column {
                visible: pane.isCalc
                anchors.centerIn: parent
                width: parent.width
                spacing: 4

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: pane.item?.title || ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.accent
                    font.family: Theme.fontFamilyDisplay
                    font.pixelSize: Theme.fs(24)
                    font.weight: Font.Bold
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: pane.item?.subtitle || ""
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: Theme.fgFaint
                    font.family: Theme.fontFamilyNum
                    font.pixelSize: Theme.fs(10.5)
                }
            }

            // G. Generic emblem (Apps, Windows, Actions, Web, Shell, Ophelia, Emoji, Binary/loading files)
            Rectangle {
                visible: !pane.isCalc
                    && !pane.isMediaFile
                    && !pane.isMusic
                    && pane.clipImgSrc === ""
                    && !pane.showTextSnippet
                    && !pane.showDirPreview
                    && !(pane.isClip && pane.item?.entry?.kind === "color")
                    && !(pane.isClip && pane.item?.entry?.kind !== "image" && pane.item?.entry?.kind !== "color")
                    && !(pane.isTray && pane.item?.previews && pane.item.previews.length > 0)
                anchors.centerIn: parent
                width: 60
                height: 60
                radius: Theme.r(16)
                color: pane.kind === "action" || pane.kind === "web" || pane.kind === "ophelia"
                    ? Qt.alpha(Theme.primary, 0.14)
                    : Theme.surfaceRecessed
                border.width: Theme.bw(1)
                border.color: Theme.surfaceBorder

                Image {
                    id: appHeroIcon
                    anchors.centerIn: parent
                    width: 40
                    height: 40
                    source: pane.item?.icon ? ("image://icon/" + pane.item.icon) : ""
                    smooth: true
                    mipmap: true
                    visible: status === Image.Ready
                }

                OpheliaSpark {
                    anchors.centerIn: parent
                    visible: pane.kind === "ophelia"
                    size: 20
                    thinking: Ophelia.busy
                    ready: !Ophelia.busy && Ophelia.result !== null && Ophelia.error === ""
                    errored: !Ophelia.busy && Ophelia.error !== ""
                }

                Text {
                    anchors.centerIn: parent
                    visible: appHeroIcon.status !== Image.Ready && pane.kind !== "ophelia"
                    text: pane.item?.glyph && pane.item.glyph !== ""
                        ? pane.item.glyph
                        : (pane.item?.title ? pane.item.title.charAt(0).toUpperCase() : "")
                    color: (pane.kind === "action" || pane.kind === "web") ? Theme.primary : Theme.fg
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(pane.kind === "emoji" ? 28 : 24)
                }
            }
        }

        // ── 2. Metadata & Path Details (pinned directly above action row) ──
        Column {
            id: metaCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: actionsRow.top
            anchors.bottomMargin: 8
            spacing: 3
            clip: true

            Text {
                width: parent.width
                text: pane.item?.title || ""
                textFormat: Text.PlainText
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.fg
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(12.5)
                font.weight: Font.DemiBold
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: {
                    if (!pane.item) return ""
                    if (pane.isFile)
                        return FileSearch.tilde(FileSearch.parentOf(pane.item.value), Files.home)
                    if (pane.isMusic)
                        return pane.item.album ? (pane.item.artist + "  ·  " + pane.item.album) : pane.item.subtitle
                    return pane.item.subtitle || ""
                }
                textFormat: Text.PlainText
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.fgMuted
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10.5)
            }

            // Tabular stat/context badge line
            Text {
                width: parent.width
                visible: text !== ""
                text: {
                    if (!pane.item) return ""
                    const bits = []
                    if (pane.isFile && pane.fileMeta) {
                        if (!pane.isDir)
                            bits.push(FileSearch.fmtSize(pane.fileMeta.size))
                        bits.push(FileSearch.fmtDate(pane.fileMeta.mtime, Date.now(), UserSettings.clock24))
                    } else if (pane.isMusic && pane.item.duration) {
                        bits.push(pane.item.duration)
                    } else if (pane.isClip && pane.item.entry) {
                        if (pane.item.entry.pinned) bits.push("Pinned")
                        if (pane.item.entry.lines > 1) bits.push(pane.item.entry.lines + " lines")
                        if (pane.item.entry.chars > 0) bits.push(pane.item.entry.chars + " chars")
                    } else if (pane.kind === "web" && pane.item.bangName) {
                        bits.push(pane.item.bangName)
                    } else if (pane.kind === "window") {
                        bits.push("Open window")
                    }
                    if (pane.useCount > 0)
                        bits.push(pane.useCount + (pane.useCount === 1 ? " launch" : " launches"))
                    return bits.join("  ·  ")
                }
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: Theme.fgFaint
                font.family: Theme.fontFamilyNum
                font.pixelSize: Theme.fs(9.5)
                font.features: ({ "tnum": 1 })
            }
        }

        // ── 3. Clean Single-Row Action Bar (all file/dir buttons on one row, zero wrap) ──
        RowLayout {
            id: actionsRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 26
            spacing: 4

            ActionPill {
                visible: pane.item !== null
                accent: true
                label: pane.kind === "app" ? "Launch"
                    : pane.kind === "window" ? "Focus"
                    : pane.isDir ? "Browse"
                    : pane.isFile ? "Open"
                    : pane.isMusic ? "Play"
                    : pane.isClip ? "Copy"
                    : pane.isCalc || pane.kind === "emoji" ? "Copy"
                    : pane.kind === "web" ? "Open"
                    : pane.kind === "run" || pane.kind === "action" || pane.kind === "alias" ? "Run"
                    : pane.kind === "ophelia" ? "Ask"
                    : pane.kind === "plannerAdd" ? (pane.item?.rawText ? "Add task" : "Open")
                    : "Open"
                onClicked: pane.actionTriggered("primary")
            }

            ActionPill {
                visible: pane.isFile
                glyph: "󰆏"
                label: "Copy"
                onClicked: pane.actionTriggered("copy")
            }

            ActionPill {
                visible: pane.isFile || (pane.isClip && (pane.item?.entry?.kind === "image" || pane.item?.entry?.kind === "files"))
                glyph: "󰆓"
                label: "Drops"
                onClicked: pane.actionTriggered("drops")
            }

            ActionPill {
                visible: pane.isFile && !pane.isDir
                glyph: "󰏫"
                label: "Edit"
                onClicked: pane.actionTriggered("edit")
            }

            ActionPill {
                visible: pane.isFile
                glyph: "󰆍"
                label: "Term"
                onClicked: pane.actionTriggered("term")
            }

            ActionPill {
                visible: pane.isMusic
                glyph: "󰐊"
                label: "Next"
                onClicked: pane.actionTriggered("queueNext")
            }

            ActionPill {
                visible: pane.isMusic
                glyph: "󰲸"
                label: "Queue"
                onClicked: pane.actionTriggered("queueAdd")
            }

            ActionPill {
                visible: pane.isTray
                glyph: "󰆏"
                label: "Copy"
                onClicked: pane.actionTriggered("copy")
            }

            ActionPill {
                visible: pane.kind === "web"
                glyph: "󰆏"
                label: "Copy URL"
                onClicked: pane.actionTriggered("copy")
            }
        }
    }
}
