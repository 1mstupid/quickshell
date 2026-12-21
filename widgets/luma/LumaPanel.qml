import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../../services/LumaParse.js" as LumaParse
import "../common"

// Dedicated Luma AI side panel positioned by `UserSettings.lumaPos` (default: left).
// Features a live Context Strip & expandable Context Drawer (pinned markdown notes,
// selective multi-turn memory, per-turn pin/mute, and 1-click Compact), Lumin's
// tonal surface ladder, and dynamic sizing that adapts cleanly to 16-bit GohuFont.
PanelWindow {
    id: root

    screen: PillState.originScreen
    visible: false

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "luma"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-luma"

    property real t: 0
    property string feedback: ""
    property bool contextOpen: false

    readonly property bool isSide: UserSettings.lumaPos === "left" || UserSettings.lumaPos === "right"
    readonly property real screenH: screen ? screen.height : 900
    readonly property real panelW: isSide ? 430 : 540
    readonly property real panelH: isSide
        ? Math.min(740, Math.max(480, Math.round(screenH * 0.74)))
        : Math.min(560, Math.max(430, Math.round(screenH * 0.64)))

    // Skin-aware tonal surface tokens from Theme.qml (works in Default Soft & 16-bit)
    readonly property color cardSurface: Theme.surfaceElevated
    readonly property color wellSurface: Theme.surfaceRecessed
    readonly property color hoverSurface: Theme.surfaceHover
    readonly property color edgeColor: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder
    readonly property color strongEdge: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorderStrong
    readonly property real edgeWidth: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
    readonly property color accentFill: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.16)
    readonly property color userFill: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.13)

    readonly property string draft: promptInput.text.trim()
    readonly property bool willClip: LumaParse.needsClipboard(draft)
    readonly property bool willFiles: UserSettings.lumaFileTree && LumaParse.needsFiles(draft)
    readonly property bool willWindows: LumaParse.needsWindows(draft)
    readonly property bool willScreen: UserSettings.lumaScreenVision && LumaParse.needsScreen(draft)
    // Always included when enabled (in-memory & compact, no brittle keyword guessing).
    readonly property bool willStudy: UserSettings.lumaStudyContext && Luma.studyContextTokens > 0

    // Reactive live context-window budget breakdown
    readonly property var ctx: Luma.contextStats(draft, willClip, willFiles, willWindows, willScreen, willStudy)
    readonly property color budgetTint: ctx.ratio >= 0.85 ? Theme.alert : Theme.primary

    function flash(msg) {
        feedback = msg
        feedbackTimer.restart()
    }

    function openPanel() {
        if (!PillState.claim("luma"))
            return
        Sounds.play("open")
        feedback = ""
        Luma.markRead()
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
        Qt.callLater(() => {
            promptInput.forceActiveFocus()
            feed.positionViewAtEnd()
        })
    }

    function closePanel() {
        if (!visible)
            return
        Sounds.play("close")
        contextOpen = false
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    function submitDraft() {
        const q = promptInput.text.trim()
        if (q === "" && Luma.attachments.length === 0)
            return
        promptInput.text = ""
        Luma.ask(q)
        Qt.callLater(() => feed.positionViewAtEnd())
    }

    function scrollFeed(delta) {
        const maxY = Math.max(0, feed.contentHeight - feed.height)
        feed.contentY = Math.max(0, Math.min(maxY, feed.contentY + delta))
    }

    function kindBadgeLabel(entry) {
        if (entry.error) return "Error"
        if (entry.muted) return "Muted"
        if (entry.result?.kind === "command" && entry.applied) return "Auto-ran ✓"
        if (entry.result?.kind === "command" && entry.cmdPolicy === "blocked") return "Blocked"
        if (entry.applied) return "Applied ✓"
        if (entry.autoCopied) return "Copied ✓"
        const k = entry.result?.kind
        if (k === "command") return "Shell"
        if (k === "todo") return "Todo"
        if (k === "workspaces") return "Workspaces"
        if (k === "action") return "Toggle"
        if (k === "lens") {
            return entry.mode === "hint" ? "Hint"
                : entry.mode === "latex" ? "LaTeX"
                : entry.mode === "ask" ? "Lens" : "Explain"
        }
        return "Answer"
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: PillState.morphMs
        easing.type: frame.flush ? PillState.openEase : Easing.OutCubic
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                if (PillState.owner === "luma")
                    PillState.owner = ""
            }
        }
    }

    Timer {
        id: feedbackTimer
        interval: 2200
        onTriggered: root.feedback = ""
    }

    Connections {
        target: Luma
        function onPanelOpenChanged() {
            if (Luma.panelOpen) root.openPanel()
            else root.closePanel()
        }
        function onHistoryChanged() {
            Qt.callLater(() => feed.positionViewAtEnd())
        }
        function onBusyChanged() {
            if (Luma.busy)
                Qt.callLater(() => feed.positionViewAtEnd())
        }
        function onPastePlainText(text) {
            if (root.visible)
                promptInput.insert(promptInput.cursorPosition, text)
        }
        function onAttachmentNotice(msg) {
            if (root.visible && msg)
                root.flash(msg)
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "luma" && root.visible)
                Luma.closePanel()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                Luma.closePanel()
        }
    }

    // Tactile clickable pill chip with dynamic height safe for both Default and 16-bit GohuFont.
    component Chip: Rectangle {
        id: chip
        property string label: ""
        property bool active: false
        property bool primary: false
        property bool dimmed: false
        signal clicked()

        border.width: root.edgeWidth
        border.color: (active || primary) ? Qt.alpha(Theme.primary, 0.5) : root.edgeColor
        implicitWidth: chipText.implicitWidth + 14 + 2 * border.width
        implicitHeight: Math.max(24, chipText.implicitHeight + 8 + 2 * border.width)
        radius: Theme.full(height)
        color: (active || primary) ? root.accentFill
            : (chipHover.hovered && !dimmed ? root.hoverSurface : root.cardSurface)
        opacity: dimmed ? 0.55 : 1
        Behavior on color { ColorAnimation { duration: 90 } }

        Text {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            textFormat: Text.PlainText
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(10)
            font.weight: (chip.active || chip.primary) ? Font.Medium : Font.Normal
            color: (chip.active || chip.primary) ? Theme.primary : Theme.fg
        }

        HoverHandler { id: chipHover }
        TapHandler {
            enabled: !chip.dimmed
            onTapped: chip.clicked()
        }
    }

    // Compact icon button sized dynamically for crisp centering in 16-bit and Default skins.
    component IconBtn: Rectangle {
        id: btn
        property string glyph: ""
        property bool active: false
        property bool accent: false
        signal clicked()

        border.width: Theme.outlined ? root.edgeWidth : 0
        border.color: active || accent ? Theme.primary : root.edgeColor
        implicitWidth: Math.max(26, btnIcon.implicitWidth + 12 + 2 * border.width)
        implicitHeight: Math.max(26, btnIcon.implicitHeight + 8 + 2 * border.width)
        radius: Theme.full(height)
        color: (active || accent) ? root.accentFill
            : (btnHover.hovered ? root.hoverSurface : root.cardSurface)
        Behavior on color { ColorAnimation { duration: 90 } }

        Text {
            id: btnIcon
            anchors.centerIn: parent
            text: btn.glyph
            font.family: Theme.fontFamily
            font.pixelSize: Theme.iconSm
            color: (btn.active || btn.accent) ? Theme.primary : Qt.alpha(Theme.fg, 0.78)
        }

        HoverHandler { id: btnHover }
        TapHandler { onTapped: btn.clicked() }
    }

    // Click outside closes the panel cleanly.
    MouseArea {
        anchors.fill: parent
        onClicked: Luma.closePanel()
    }

    PanelFrame {
        id: frame
        position: UserSettings.lumaPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            // ── 1. Header (calm static brand icon — no duplicate thinking pulse) ──
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "󱜙"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.iconMd
                    color: Luma.error !== "" ? Theme.alert : Theme.accent
                }

                Text {
                    text: "Luma"
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(15)
                    font.weight: Font.Medium
                    color: Theme.fg
                }

                Rectangle {
                    border.width: Theme.outlined ? root.edgeWidth : 0
                    border.color: root.edgeColor
                    implicitWidth: metaText.implicitWidth + 12 + 2 * border.width
                    implicitHeight: Math.max(20, metaText.implicitHeight + 6 + 2 * border.width)
                    radius: Theme.full(height)
                    color: root.feedback !== "" ? root.accentFill : root.wellSurface

                    Text {
                        id: metaText
                        anchors.centerIn: parent
                        text: root.feedback !== "" ? root.feedback
                            : (Luma.activeModel !== "" ? Luma.activeModel : "cli default")
                        textFormat: Text.PlainText
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: Theme.fs(10)
                        color: root.feedback !== "" ? Theme.primary : Qt.alpha(Theme.fg, 0.55)
                    }
                }

                Item { Layout.fillWidth: true }

                IconBtn {
                    visible: Luma.history.length > 0
                    glyph: "󰃢"
                    onClicked: Luma.clear()
                }

                IconBtn {
                    glyph: "󰅖"
                    onClicked: Luma.closePanel()
                }
            }

            // ── 2. Tactile Context Strip + Expandable Context Drawer (`^k`) ──
            Rectangle {
                id: contextBox
                Layout.fillWidth: true
                implicitHeight: ctxCol.implicitHeight + 14 + 2 * border.width
                radius: Theme.r(12)
                color: root.wellSurface
                border.width: root.edgeWidth
                border.color: root.contextOpen ? Qt.alpha(Theme.primary, 0.45) : root.edgeColor

                ColumnLayout {
                    id: ctxCol
                    anchors {
                        top: parent.top
                        left: parent.left
                        right: parent.right
                        margins: 7 + contextBox.border.width
                    }
                    spacing: 8

                    // Compact always-visible context meter row
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 7

                        // Clickable meter + numeric readout toggles the Context Drawer
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 7

                            Text {
                                text: root.contextOpen ? "󰅀" : "󰅂"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Qt.alpha(Theme.fg, 0.55)
                            }

                            // Segmented token bar: Pins (primary) + Turns (accent) + Draft (subtle)
                            Rectangle {
                                id: meterTrack
                                Layout.fillWidth: true
                                Layout.preferredHeight: 6
                                radius: Theme.full(height)
                                color: Qt.alpha(Theme.fg, 0.10)
                                clip: true

                                readonly property real pinFrac: Math.min(1, root.ctx.pinsTok / root.ctx.budgetTok)
                                readonly property real turnFrac: Math.min(1 - pinFrac, root.ctx.turnsTok / root.ctx.budgetTok)
                                readonly property real draftFrac: Math.min(1 - pinFrac - turnFrac,
                                    (root.ctx.systemTok + root.ctx.draftTok) / root.ctx.budgetTok)

                                Rectangle {
                                    id: pinSeg
                                    x: 0; y: 0; height: parent.height
                                    width: Math.round(parent.width * meterTrack.pinFrac)
                                    color: root.ctx.ratio >= 0.85 ? Theme.alert : Theme.primary
                                    Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                }
                                Rectangle {
                                    id: turnSeg
                                    x: pinSeg.width; y: 0; height: parent.height
                                    width: Math.round(parent.width * meterTrack.turnFrac)
                                    color: root.ctx.ratio >= 0.85 ? Qt.alpha(Theme.alert, 0.7) : Qt.alpha(Theme.accent, 0.55)
                                    Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                }
                                Rectangle {
                                    x: pinSeg.width + turnSeg.width; y: 0; height: parent.height
                                    width: Math.round(parent.width * meterTrack.draftFrac)
                                    color: Qt.alpha(Theme.fg, 0.28)
                                    Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                }
                            }

                            Text {
                                text: LumaParse.fmtTokens(root.ctx.totalTok) + "/" + LumaParse.fmtTokens(root.ctx.budgetTok)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                color: root.ctx.ratio >= 0.85 ? Theme.alert : Qt.alpha(Theme.fg, 0.65)
                            }

                            TapHandler {
                                onTapped: {
                                    root.contextOpen = !root.contextOpen
                                    Sounds.play("slide")
                                }
                            }
                        }

                        Chip {
                            label: UserSettings.lumaMemory ? "Mem" : "1-shot"
                            active: UserSettings.lumaMemory
                            onClicked: {
                                UserSettings.set("lumaMemory", !UserSettings.lumaMemory)
                                Sounds.play("toggle")
                            }
                        }

                        Chip {
                            visible: root.ctx.includedTurns > 0 || Luma.compacting
                            label: Luma.compacting ? "Compacting…" : "Compact"
                            primary: root.ctx.ratio >= 0.5 && !Luma.compacting
                            dimmed: Luma.compacting
                            onClicked: if (Luma.compactContext()) root.flash("Compacting…")
                        }
                    }

                    // Expandable Context Inspector Drawer
                    ColumnLayout {
                        visible: root.contextOpen
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: root.edgeColor
                        }

                        // Layer breakdown badges
                        Flow {
                            Layout.fillWidth: true
                            spacing: 6

                            Text {
                                text: "Sys " + LumaParse.fmtTokens(root.ctx.systemTok)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                color: Qt.alpha(Theme.fg, 0.5)
                            }
                            Text {
                                text: "· Pins(" + root.ctx.activePinsCount + ") " + LumaParse.fmtTokens(root.ctx.pinsTok)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                color: Theme.primary
                            }
                            Text {
                                text: "· Turns(" + root.ctx.includedTurns + "/" + root.ctx.totalTurns + ") " + LumaParse.fmtTokens(root.ctx.turnsTok)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                color: Theme.accent
                            }
                            Text {
                                visible: root.willStudy
                                text: "· Todo/Sched " + LumaParse.fmtTokens(Luma.studyContextTokens)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                color: Qt.alpha(Theme.fg, 0.55)
                            }
                            Text {
                                visible: Luma.lastUsage !== null && Luma.lastUsage.total > 0
                                text: "· Last API " + LumaParse.fmtTokens(Luma.lastUsage?.input) + "↑ " + LumaParse.fmtTokens(Luma.lastUsage?.output) + "↓"
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(10)
                                color: Qt.alpha(Theme.fg, 0.5)
                            }
                        }

                        // Pinned context list (`~/.local/xdg/config/luma-context.md`)
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Text {
                                    text: "Pinned memory"
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    font.weight: Font.Medium
                                    color: Qt.alpha(Theme.fg, 0.78)
                                }

                                Item { Layout.fillWidth: true }

                                Chip {
                                    visible: root.ctx.includedTurns > 0
                                    label: "Drop turns"
                                    onClicked: if (Luma.dropTurnsFromContext()) root.flash("Turns muted")
                                }

                                Chip {
                                    label: "Cmd policy"
                                    onClicked: Luma.openCommandPolicyInNvim()
                                }

                                Chip {
                                    label: "nvim"
                                    onClicked: Luma.openPinsInNvim()
                                }
                            }

                            Text {
                                visible: Luma.pins.length === 0
                                Layout.fillWidth: true
                                text: "No pins yet — add persistent rules or compact a session."
                                wrapMode: Text.WordWrap
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Qt.alpha(Theme.fg, 0.42)
                            }

                            Flickable {
                                visible: Luma.pins.length > 0
                                Layout.fillWidth: true
                                Layout.preferredHeight: Math.min(136, pinsListCol.implicitHeight)
                                contentWidth: width
                                contentHeight: pinsListCol.implicitHeight
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds

                                ColumnLayout {
                                    id: pinsListCol
                                    width: parent.width
                                    spacing: 4

                                    Repeater {
                                        model: Luma.pins

                                        Rectangle {
                                            id: pinRow
                                            required property var modelData
                                            required property int index

                                            Layout.fillWidth: true
                                            border.width: root.edgeWidth
                                            border.color: modelData.enabled ? Qt.alpha(Theme.primary, 0.3) : root.edgeColor
                                            implicitHeight: pinRowLayout.implicitHeight + 10 + 2 * border.width
                                            radius: Theme.r(8)
                                            color: root.cardSurface
                                            opacity: modelData.enabled ? 1 : 0.5

                                            RowLayout {
                                                id: pinRowLayout
                                                anchors {
                                                    left: parent.left
                                                    right: parent.right
                                                    verticalCenter: parent.verticalCenter
                                                    leftMargin: 8
                                                    rightMargin: 8
                                                }
                                                spacing: 6

                                                Text {
                                                    text: pinRow.modelData.enabled ? "󰄲" : "󰄱"
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.iconSm
                                                    color: pinRow.modelData.enabled ? Theme.primary : Qt.alpha(Theme.fg, 0.5)
                                                    TapHandler { onTapped: Luma.togglePin(pinRow.index) }
                                                }

                                                Text {
                                                    Layout.fillWidth: true
                                                    text: pinRow.modelData.text
                                                    textFormat: Text.PlainText
                                                    wrapMode: Text.WordWrap
                                                    maximumLineCount: 2
                                                    elide: Text.ElideRight
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fs(11)
                                                    color: Theme.fg
                                                    TapHandler { onTapped: Luma.togglePin(pinRow.index) }
                                                }

                                                Text {
                                                    text: LumaParse.fmtTokens(LumaParse.estimateTokens(pinRow.modelData.text))
                                                    font.family: Theme.fontFamilyNum
                                                    font.pixelSize: Theme.fs(9)
                                                    color: Qt.alpha(Theme.fg, 0.4)
                                                }

                                                Text {
                                                    text: "󰅖"
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.fs(11)
                                                    color: Qt.alpha(Theme.fg, 0.45)
                                                    TapHandler { onTapped: Luma.removePin(pinRow.index) }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Inline "+ Add pin" input
                            Rectangle {
                                Layout.fillWidth: true
                                border.width: root.edgeWidth
                                border.color: pinInput.activeFocus ? Qt.alpha(Theme.primary, 0.55) : root.edgeColor
                                implicitHeight: Math.max(30, pinInput.implicitHeight + 10 + 2 * border.width)
                                radius: Theme.r(8)
                                color: root.cardSurface

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 6
                                    spacing: 6

                                    TextInput {
                                        id: pinInput
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                        color: Theme.fg
                                        selectionColor: root.accentFill
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        clip: true

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: pinInput.text === ""
                                            text: "Pin a rule or study topic… (↵ save)"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(11)
                                            color: Qt.alpha(Theme.fg, 0.36)
                                        }

                                        Keys.onReturnPressed: {
                                            if (Luma.addPin(pinInput.text)) {
                                                pinInput.text = ""
                                                root.flash("Pinned")
                                            }
                                        }
                                        Keys.onEnterPressed: {
                                            if (Luma.addPin(pinInput.text)) {
                                                pinInput.text = ""
                                                root.flash("Pinned")
                                            }
                                        }
                                        Keys.onEscapePressed: {
                                            root.contextOpen = false
                                            promptInput.forceActiveFocus()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ── 3. Scrollable Session Feed ─────────────────────────────────
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                // Empty welcome state with clickable starter prompts
                ColumnLayout {
                    visible: Luma.history.length === 0 && !Luma.busy
                    anchors.centerIn: parent
                    width: parent.width - 12
                    spacing: 12

                    LumaSpark {
                        Layout.alignment: Qt.AlignHCenter
                        size: 18
                    }

                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: "Ask Luma anything"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(14)
                        font.weight: Font.Medium
                        color: Theme.fg
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: "Quick answers, ffmpeg/shell helpers, todo capture, Hyprland layouts, or capture a region to study."
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(11)
                        color: Qt.alpha(Theme.fg, 0.52)
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [
                                { tag: "Ask", sample: "explain @clip simply" },
                                { tag: "Shell", sample: "ffmpeg trim video from 0:15 to 0:45 without re-encoding" },
                                { tag: "Todo", sample: "add review physics list 4 tomorrow 19:00 p1" },
                                { tag: "Hyprland", sample: "tidy my open workspaces for studying" }
                            ]

                            Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                border.width: root.edgeWidth
                                border.color: root.edgeColor
                                implicitHeight: Math.max(32, starterRow.implicitHeight + 12 + 2 * border.width)
                                radius: Theme.r(10)
                                color: sHover.hovered ? root.hoverSurface : root.cardSurface

                                RowLayout {
                                    id: starterRow
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 8

                                    Text {
                                        text: modelData.tag
                                        font.family: Theme.fontFamilyAlt
                                        font.pixelSize: Theme.fs(10)
                                        font.weight: Font.Medium
                                        color: Theme.primary
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.sample
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(11)
                                        color: Qt.alpha(Theme.fg, 0.72)
                                    }
                                }

                                HoverHandler { id: sHover }
                                TapHandler {
                                    onTapped: {
                                        promptInput.text = modelData.sample
                                        promptInput.cursorPosition = promptInput.text.length
                                        promptInput.forceActiveFocus()
                                    }
                                }
                            }
                        }
                    }
                }

                // Conversation & result feed
                ListView {
                    id: feed
                    anchors.fill: parent
                    visible: Luma.history.length > 0 || Luma.busy
                    model: Luma.history
                    spacing: 12
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    // THE single active thinking animation while LumaPanel is open
                    footer: Item {
                        width: feed.width
                        height: Luma.busy ? (thinkingCard.implicitHeight + 12) : 0
                        visible: Luma.busy

                        Rectangle {
                            id: thinkingCard
                            y: 12
                            width: parent.width
                            border.width: root.edgeWidth
                            border.color: Qt.alpha(Theme.accent, 0.4)
                            implicitHeight: thinkCol.implicitHeight + 20 + 2 * border.width
                            radius: Theme.r(12)
                            color: root.cardSurface

                            ColumnLayout {
                                id: thinkCol
                                anchors {
                                    top: parent.top
                                    left: parent.left
                                    right: parent.right
                                    margins: 10 + thinkingCard.border.width
                                }
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    LumaSpark {
                                        size: 14
                                        watching: Luma.watching
                                        thinking: !Luma.watching
                                    }
                                    Text {
                                        text: Luma.watching
                                            ? ("Watching · " + Luma.watchLeftSec + "s left")
                                            : ("Thinking" + (Luma.elapsedSec > 0 ? (" · " + Luma.elapsedSec + "s") : "…"))
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(12)
                                        font.weight: Font.Medium
                                        color: Luma.watching ? Theme.alert : Theme.fg
                                    }
                                    Item { Layout.fillWidth: true }
                                    Chip {
                                        visible: Luma.watching
                                        label: "Send now"
                                        primary: true
                                        onClicked: Luma.stopWatchEarly()
                                    }
                                    Chip {
                                        label: "^x Cancel"
                                        onClicked: Luma.cancel()
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: Luma.prompt !== ""
                                    text: Luma.prompt
                                    textFormat: Text.PlainText
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    color: Qt.alpha(Theme.fg, 0.58)
                                }
                            }
                        }
                    }

                    delegate: ColumnLayout {
                        id: entryItem
                        required property var modelData
                        required property int index

                        width: feed.width
                        height: implicitHeight
                        spacing: 6

                        readonly property var res: modelData.result
                        readonly property bool isLast: index === Luma.history.length - 1
                        readonly property bool isMuted: !!modelData.muted
                        readonly property bool isPinned: !!modelData.pinned

                        // Right-aligned soft user prompt bubble (+ compact attachment tags if sent with files/clips)
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: modelData.time || ""
                                    font.family: Theme.fontFamilyNum
                                    font.pixelSize: Theme.fs(9)
                                    color: Qt.alpha(Theme.fg, 0.32)
                                }

                                TextMetrics {
                                    id: userMeasure
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(11)
                                    text: entryItem.modelData.prompt
                                }

                                Rectangle {
                                    readonly property real maxW: Math.round(feed.width * 0.82)
                                    border.width: Theme.outlined ? root.edgeWidth : 0
                                    border.color: Qt.alpha(Theme.accent, 0.4)
                                    Layout.preferredWidth: Math.min(maxW, Math.ceil(userMeasure.advanceWidth) + 22 + 2 * border.width)
                                    implicitHeight: userPromptText.implicitHeight + 12 + 2 * border.width
                                    radius: Theme.r(12)
                                    color: root.userFill
                                    opacity: entryItem.isMuted ? 0.5 : 1

                                    Text {
                                        id: userPromptText
                                        anchors {
                                            left: parent.left
                                            right: parent.right
                                            verticalCenter: parent.verticalCenter
                                            leftMargin: 10 + parent.border.width
                                            rightMargin: 10 + parent.border.width
                                        }
                                        text: entryItem.modelData.prompt
                                        textFormat: Text.PlainText
                                        wrapMode: Text.WordWrap
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(11)
                                        color: Theme.fg
                                    }
                                }
                            }

                            // Compact attachment tag list for turns sent with multiple files/clips
                            Flow {
                                visible: Array.isArray(entryItem.modelData.attLabels) && entryItem.modelData.attLabels.length > 0
                                Layout.fillWidth: true
                                layoutDirection: Qt.RightToLeft
                                spacing: 4

                                Repeater {
                                    model: Array.isArray(entryItem.modelData.attLabels) ? entryItem.modelData.attLabels : []

                                    Rectangle {
                                        required property string modelData
                                        implicitWidth: attTagText.implicitWidth + 10
                                        implicitHeight: Math.max(18, attTagText.implicitHeight + 4)
                                        radius: Theme.full(height)
                                        color: root.wellSurface

                                        Text {
                                            id: attTagText
                                            anchors.centerIn: parent
                                            text: "󰁦 " + modelData
                                            textFormat: Text.PlainText
                                            font.family: Theme.fontFamilyAlt
                                            font.pixelSize: Theme.fs(9)
                                            color: Qt.alpha(Theme.fg, 0.52)
                                        }
                                    }
                                }
                            }
                        }

                        // Left-anchored elevated Luma reply card
                        Rectangle {
                            id: replyCard
                            Layout.fillWidth: true
                            border.width: root.edgeWidth
                            border.color: modelData.error ? Qt.alpha(Theme.alert, 0.5)
                                : entryItem.isPinned ? Qt.alpha(Theme.primary, 0.45)
                                : root.edgeColor
                            implicitHeight: cardBody.implicitHeight + 22 + 2 * border.width
                            radius: Theme.r(12)
                            color: root.cardSurface
                            opacity: entryItem.isMuted ? 0.48 : 1
                            Behavior on opacity { NumberAnimation { duration: 140 } }

                            // Subtle top inner specular rim on Soft skin
                            Rectangle {
                                visible: Theme.softSkin && !Theme.outlined
                                anchors {
                                    top: parent.top
                                    left: parent.left
                                    right: parent.right
                                    leftMargin: parent.radius / 2
                                    rightMargin: parent.radius / 2
                                    topMargin: 1
                                }
                                height: 1
                                color: Theme.surfaceHighlight
                            }

                            HoverHandler { id: cardHover }

                            ColumnLayout {
                                id: cardBody
                                anchors {
                                    top: parent.top
                                    left: parent.left
                                    right: parent.right
                                    margins: 11 + replyCard.border.width
                                }
                                spacing: 8

                                // Card header: title + hover pin/mute icons + status badge
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.error ? "Couldn't finish"
                                            : (entryItem.res?.summary || "Luma")
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        font.family: Theme.fontFamilySans
                                        font.pixelSize: Theme.fs(13)
                                        font.weight: Font.Medium
                                        color: modelData.error ? Theme.alert : Theme.fg
                                    }

                                    // Per-turn Pin to context button (always shown when pinned, otherwise on hover)
                                    Text {
                                        visible: !modelData.error && (entryItem.isPinned || cardHover.hovered)
                                        text: "󰐃"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.iconSm
                                        color: entryItem.isPinned ? Theme.primary : Qt.alpha(Theme.fg, 0.45)
                                        TapHandler { onTapped: Luma.toggleTurnPin(entryItem.modelData.id) }
                                    }

                                    // Per-turn Mute/Exclude from context button
                                    Text {
                                        visible: !modelData.error && (entryItem.isMuted || cardHover.hovered)
                                        text: entryItem.isMuted ? "󰈉" : "󰈈"
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.iconSm
                                        color: entryItem.isMuted ? Theme.accent : Qt.alpha(Theme.fg, 0.45)
                                        TapHandler { onTapped: Luma.toggleTurnMute(entryItem.modelData.id) }
                                    }

                                    Rectangle {
                                        border.width: Theme.outlined ? root.edgeWidth : 0
                                        border.color: root.edgeColor
                                        implicitWidth: badgeLbl.implicitWidth + 10 + 2 * border.width
                                        implicitHeight: Math.max(19, badgeLbl.implicitHeight + 5 + 2 * border.width)
                                        radius: Theme.full(height)
                                        color: (modelData.applied || modelData.autoCopied) ? root.accentFill : root.wellSurface

                                        Text {
                                            id: badgeLbl
                                            anchors.centerIn: parent
                                            text: root.kindBadgeLabel(modelData)
                                            textFormat: Text.PlainText
                                            font.family: Theme.fontFamilyAlt
                                            font.pixelSize: Theme.fs(10)
                                            color: (modelData.error || modelData.cmdPolicy === "blocked") ? Theme.alert
                                                : (modelData.applied || modelData.autoCopied) ? Theme.primary : Qt.alpha(Theme.fg, 0.6)
                                        }
                                    }
                                }

                                // Screenshot thumbnail + mode switchers when this entry came from a capture
                                RowLayout {
                                    visible: modelData.imagePath !== ""
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Rectangle {
                                        Layout.preferredWidth: 84
                                        Layout.preferredHeight: 54
                                        radius: Theme.r(8)
                                        color: root.wellSurface
                                        border.width: root.edgeWidth
                                        border.color: imgHover.hovered ? Theme.accent : root.edgeColor
                                        clip: true

                                        Image {
                                            anchors.fill: parent
                                            anchors.margins: 2
                                            source: modelData.imagePath !== "" ? ("file://" + modelData.imagePath) : ""
                                            fillMode: Image.PreserveAspectFit
                                            smooth: true
                                            cache: false
                                        }

                                        HoverHandler { id: imgHover }
                                        TapHandler {
                                            onTapped: Quickshell.execDetached(["xdg-open", modelData.imagePath])
                                        }
                                    }

                                    Flow {
                                        Layout.fillWidth: true
                                        spacing: 5

                                        Chip {
                                            label: "Hint"
                                            active: modelData.mode === "hint"
                                            onClicked: Luma.reanalyzeImage(modelData.imagePath, "hint")
                                        }
                                        Chip {
                                            label: "Explain"
                                            active: modelData.mode === "explain"
                                            onClicked: Luma.reanalyzeImage(modelData.imagePath, "explain")
                                        }
                                        Chip {
                                            label: "LaTeX"
                                            active: modelData.mode === "latex"
                                            onClicked: Luma.reanalyzeImage(modelData.imagePath, "latex")
                                        }
                                        Chip {
                                            label: "Attach"
                                            onClicked: if (Luma.attachImage(modelData.imagePath, "Screenshot", false)) root.flash("Attached")
                                        }
                                    }
                                }

                                // Error detail
                                Text {
                                    visible: modelData.error !== ""
                                    Layout.fillWidth: true
                                    text: modelData.error
                                    textFormat: Text.PlainText
                                    wrapMode: Text.WordWrap
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    color: Qt.alpha(Theme.fg, 0.8)
                                }

                                // Formatted Answer / Explanation text (bold, inline code, clean bullets)
                                Text {
                                    visible: !modelData.error && entryItem.res !== null && entryItem.res.answer !== ""
                                        && (entryItem.res.kind === "answer"
                                            || (entryItem.res.kind === "lens" && modelData.mode !== "latex")
                                            || (entryItem.res.kind === "command" && entryItem.res.answer !== entryItem.res.command))
                                    Layout.fillWidth: true
                                    text: entryItem.res ? LumaParse.renderStyledText(entryItem.res.answer, String(Theme.primary)) : ""
                                    textFormat: Text.StyledText
                                    wrapMode: Text.WordWrap
                                    lineHeight: 1.38
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    color: Qt.alpha(Theme.fg, 0.92)
                                }

                                // Recessed monospace block for Shell commands and LaTeX transcriptions
                                Rectangle {
                                    visible: !modelData.error && entryItem.res !== null
                                        && ((entryItem.res.kind === "command" && entryItem.res.command !== "")
                                            || (entryItem.res.kind === "lens" && modelData.mode === "latex" && entryItem.res.answer !== ""))
                                    Layout.fillWidth: true
                                    border.width: root.edgeWidth
                                    border.color: Qt.alpha(Theme.primary, 0.35)
                                    implicitHeight: codeText.implicitHeight + 16 + 2 * border.width
                                    radius: Theme.r(8)
                                    color: root.wellSurface

                                    Text {
                                        id: codeText
                                        anchors {
                                            left: parent.left
                                            right: parent.right
                                            verticalCenter: parent.verticalCenter
                                            margins: 10 + parent.border.width
                                        }
                                        text: entryItem.res
                                            ? (entryItem.res.kind === "command" ? ("$ " + entryItem.res.command) : entryItem.res.answer)
                                            : ""
                                        textFormat: Text.PlainText
                                        wrapMode: Text.WrapAnywhere
                                        lineHeight: 1.3
                                        font.family: Theme.fontFamily
                                        font.pixelSize: Theme.fs(12)
                                        color: Theme.fg
                                    }

                                    TapHandler {
                                        onTapped: {
                                            if (entryItem.res?.kind === "command")
                                                Luma.loadCommandToLauncher(entryItem.res.command)
                                            else if (Luma.copyResult(entryItem.res))
                                                root.flash("Copied")
                                        }
                                    }
                                }

                                // Captured stdout when a whitelisted command auto-ran
                                Rectangle {
                                    visible: !!entryItem.modelData.cmdOutput && entryItem.modelData.cmdOutput !== ""
                                    Layout.fillWidth: true
                                    border.width: root.edgeWidth
                                    border.color: root.edgeColor
                                    implicitHeight: Math.min(140, cmdOutText.implicitHeight + 14 + 2 * border.width)
                                    radius: Theme.r(8)
                                    color: root.wellSurface
                                    clip: true

                                    Flickable {
                                        anchors.fill: parent
                                        anchors.margins: 7 + parent.border.width
                                        contentWidth: width
                                        contentHeight: cmdOutText.implicitHeight
                                        boundsBehavior: Flickable.StopAtBounds

                                        Text {
                                            id: cmdOutText
                                            width: parent.width
                                            text: entryItem.modelData.cmdOutput || ""
                                            textFormat: Text.PlainText
                                            wrapMode: Text.WrapAnywhere
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(10)
                                            color: Qt.alpha(Theme.fg, 0.78)
                                        }
                                    }
                                }

                                // Todo items list
                                ColumnLayout {
                                    visible: entryItem.res?.kind === "todo"
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Repeater {
                                        model: entryItem.res?.kind === "todo" ? entryItem.res.todos : []

                                        RowLayout {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                text: entryItem.modelData.applied ? "󰄲" : "󰄱"
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.iconSm
                                                color: entryItem.modelData.applied ? Theme.primary : Qt.alpha(Theme.fg, 0.55)
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.text
                                                textFormat: Text.PlainText
                                                wrapMode: Text.WordWrap
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(12)
                                                color: Theme.fg
                                            }
                                            Text {
                                                text: modelData.due || ""
                                                font.family: Theme.fontFamilyNum
                                                font.pixelSize: Theme.fs(10)
                                                color: Qt.alpha(Theme.fg, 0.45)
                                            }
                                        }
                                    }
                                }

                                // Workspace moves list
                                ColumnLayout {
                                    visible: entryItem.res?.kind === "workspaces"
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Repeater {
                                        model: entryItem.res?.kind === "workspaces" ? entryItem.res.moves : []

                                        RowLayout {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                text: entryItem.modelData.applied ? "󰄬" : "󰖯"
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.iconSm
                                                color: entryItem.modelData.applied ? Theme.primary : Theme.accent
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.label
                                                textFormat: Text.PlainText
                                                elide: Text.ElideRight
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(12)
                                                color: Theme.fg
                                            }
                                        }
                                    }
                                }

                                // Lumin shell toggle actions list
                                ColumnLayout {
                                    visible: entryItem.res?.kind === "action"
                                    Layout.fillWidth: true
                                    spacing: 4

                                    Repeater {
                                        model: entryItem.res?.kind === "action" ? entryItem.res.actions : []

                                        RowLayout {
                                            required property var modelData
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Text {
                                                text: entryItem.modelData.applied ? "󰄬" : "󰔡"
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.iconSm
                                                color: entryItem.modelData.applied ? Theme.primary : Theme.accent
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.label
                                                textFormat: Text.PlainText
                                                elide: Text.ElideRight
                                                font.family: Theme.fontFamily
                                                font.pixelSize: Theme.fs(12)
                                                color: Theme.fg
                                            }
                                        }
                                    }
                                }

                                // Compact per-card action chips
                                Flow {
                                    visible: entryItem.res !== null
                                    Layout.fillWidth: true
                                    spacing: 5

                                    Chip {
                                        visible: entryItem.res?.kind === "command"
                                        label: "Load > run"
                                        primary: true
                                        onClicked: Luma.loadCommandToLauncher(entryItem.res.command)
                                    }
                                    Chip {
                                        visible: entryItem.res?.kind === "answer" || entryItem.res?.kind === "lens" || entryItem.res?.kind === "command"
                                        label: "Copy"
                                        onClicked: if (Luma.copyResult(entryItem.res)) root.flash("Copied")
                                    }
                                    Chip {
                                        visible: entryItem.res?.kind === "answer" || entryItem.res?.kind === "lens" || entryItem.res?.kind === "command"
                                        label: "Save note"
                                        onClicked: if (Luma.saveEntryToVault(modelData.prompt, entryItem.res) !== "") root.flash("Saved note")
                                    }
                                    Chip {
                                        visible: entryItem.res?.kind === "todo" && !modelData.applied
                                        label: "Add to todo.md"
                                        primary: true
                                        onClicked: if (Luma.applyTodos(entryItem.res, modelData.id)) root.flash("Added")
                                    }
                                    Chip {
                                        visible: entryItem.res?.kind === "workspaces" && !modelData.applied
                                        label: "Apply moves"
                                        primary: true
                                        onClicked: if (Luma.applyWorkspaces(entryItem.res, modelData.id)) root.flash("Applied")
                                    }
                                    Chip {
                                        visible: entryItem.res?.kind === "action" && !modelData.applied
                                        label: "Run toggle"
                                        primary: true
                                        onClicked: if (Luma.applyActions(entryItem.res, modelData.id)) root.flash("Applied")
                                    }
                                    Chip {
                                        visible: entryItem.isLast && Luma.canUndo
                                        label: "^z " + Luma.undoLabel
                                        onClicked: if (Luma.undoLast()) root.flash("Undone")
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // ── 4. Multi-Item Attachments Tray (files, images, pasted clips) ──
            Flow {
                visible: Luma.attachments.length > 0
                Layout.fillWidth: true
                spacing: 5

                Repeater {
                    model: Luma.attachments

                    Rectangle {
                        id: attChip
                        required property var modelData

                        border.width: root.edgeWidth
                        border.color: Qt.alpha(Theme.primary, 0.45)
                        implicitWidth: Math.min(root.panelW - 32, attRow.implicitWidth + 12 + 2 * border.width)
                        implicitHeight: Math.max(26, attRow.implicitHeight + 8 + 2 * border.width)
                        radius: Theme.r(8)
                        color: root.accentFill

                        Row {
                            id: attRow
                            anchors.centerIn: parent
                            spacing: 6

                            // Tiny thumbnail for attached images
                            Rectangle {
                                visible: attChip.modelData.kind === "image" && attChip.modelData.path !== ""
                                anchors.verticalCenter: parent.verticalCenter
                                width: 18
                                height: 18
                                radius: Theme.r(4)
                                color: root.wellSurface
                                clip: true

                                Image {
                                    anchors.fill: parent
                                    source: attChip.modelData.kind === "image" && attChip.modelData.path !== ""
                                        ? ("file://" + attChip.modelData.path) : ""
                                    fillMode: Image.PreserveAspectCrop
                                    cache: false
                                }
                            }

                            // File / clipboard glyph for non-image attachments
                            Text {
                                visible: attChip.modelData.kind !== "image"
                                anchors.verticalCenter: parent.verticalCenter
                                text: attChip.modelData.kind === "clip" ? "󰅌" : "󰈔"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Theme.primary
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, 160)
                                text: attChip.modelData.label
                                textFormat: Text.PlainText
                                elide: Text.ElideMiddle
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.Medium
                                color: Theme.fg
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "~" + LumaParse.fmtTokens(attChip.modelData.tokens)
                                font.family: Theme.fontFamilyNum
                                font.pixelSize: Theme.fs(9)
                                color: Qt.alpha(Theme.primary, 0.85)
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "󰅖"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(10)
                                color: Qt.alpha(Theme.fg, 0.65)
                                TapHandler { onTapped: Luma.removeAttachment(attChip.modelData.id) }
                            }
                        }
                    }
                }

                Chip {
                    visible: Luma.attachments.length >= 2
                    label: "Clear all"
                    onClicked: Luma.clearAttachments()
                }
            }

            // ── 5. Live Context Attachment Badges while typing ─────────────
            Flow {
                visible: root.willClip || root.willFiles || root.willWindows || root.willScreen
                Layout.fillWidth: true
                spacing: 5

                Chip { visible: root.willScreen; label: "+ screen ~750"; active: true; dimmed: true }
                Chip { visible: root.willClip; label: "+ @clip ~350"; active: true; dimmed: true }
                Chip { visible: root.willFiles; label: "+ files ~1.1k"; active: true; dimmed: true }
                Chip { visible: root.willWindows; label: "+ windows ~220"; active: true; dimmed: true }
            }

            // ── 6. Bottom Prompt Well ──────────────────────────────────────
            Rectangle {
                Layout.fillWidth: true
                border.width: root.edgeWidth
                border.color: promptInput.activeFocus ? Qt.alpha(Theme.accent, 0.65) : root.strongEdge
                implicitHeight: Math.max(42, promptRow.implicitHeight + 12 + 2 * border.width)
                radius: Theme.r(12)
                color: root.wellSurface

                RowLayout {
                    id: promptRow
                    anchors.fill: parent
                    anchors.leftMargin: 10 + parent.border.width
                    anchors.rightMargin: 6 + parent.border.width
                    spacing: 6

                    TextInput {
                        id: promptInput
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        color: Theme.fg
                        selectionColor: root.accentFill
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        clip: true

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: promptInput.text === ""
                            text: Luma.attachments.length > 0
                                ? "Ask about attachments… (↵ send)"
                                : "Ask Luma… (^v / drop files)"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: Qt.alpha(Theme.fg, 0.38)
                        }

                        Keys.onPressed: event => {
                            const k = event.key
                            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                            const shift = (event.modifiers & Qt.ShiftModifier) !== 0

                            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                                root.submitDraft()
                            } else if (k === Qt.Key_Escape) {
                                if (root.contextOpen) root.contextOpen = false
                                else Luma.closePanel()
                            } else if (k === Qt.Key_Up && promptInput.text === "") {
                                root.scrollFeed(-64)
                            } else if (k === Qt.Key_Down && promptInput.text === "") {
                                root.scrollFeed(64)
                            } else if (ctrl && k === Qt.Key_V) {
                                // Smart paste: files, images, multiline/long text (or ^⇧V) attach as chips
                                // without cluttering the small prompt input box.
                                Luma.pasteFromClipboard(shift)
                            } else if (ctrl && k === Qt.Key_K) {
                                root.contextOpen = !root.contextOpen
                                Sounds.play("slide")
                            } else if (ctrl && k === Qt.Key_C && promptInput.selectedText === "" && Luma.result) {
                                if (Luma.copyAnswer()) root.flash("Copied")
                            } else if (ctrl && k === Qt.Key_S && Luma.result) {
                                if (Luma.saveToVault() !== "") root.flash("Saved note")
                            } else if (ctrl && k === Qt.Key_Z && Luma.canUndo) {
                                if (Luma.undoLast()) root.flash("Undone")
                            } else if (ctrl && k === Qt.Key_X && Luma.busy) {
                                Luma.cancel()
                            } else if (ctrl && k === Qt.Key_L) {
                                Luma.clear()
                            } else {
                                return
                            }
                            event.accepted = true
                        }
                    }

                    IconBtn {
                        glyph: "󰅌"
                        onClicked: Luma.pasteFromClipboard(true)
                    }

                    IconBtn {
                        glyph: "󰄀"
                        onClicked: Luma.startScreenshot()
                    }

                    IconBtn {
                        glyph: "󰁔"
                        accent: root.draft !== "" || Luma.attachments.length > 0
                        onClicked: root.submitDraft()
                    }
                }
            }

            // Wrapping keybind footer — adapts cleanly to 16-bit GohuFont (11px monospace) without clipping.
            Flow {
                Layout.fillWidth: true
                spacing: 10

                Repeater {
                    model: ["↵ ask", "^v/^⇧v attach", "^k context", "^c copy", "^z undo", "esc hide"]

                    Text {
                        required property string modelData
                        text: modelData
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: Theme.fs(10)
                        color: Qt.alpha(Theme.fg, 0.36)
                    }
                }
            }
        }

        // Full-panel file drag-and-drop catcher (supports dropping multiple files from
        // file managers, AppLauncher, or Focus Notch Tray directly onto LumaPanel).
        DropArea {
            id: dropCatcher
            anchors.fill: parent
            keys: ["text/uri-list"]
            onDropped: drop => {
                const n = Luma.attachFiles(drop.urls)
                if (n > 0)
                    root.flash("Attached " + n + (n === 1 ? " file" : " files"))
                drop.accept(Qt.CopyAction)
            }
        }

        // Visual drop highlight while dragging files over LumaPanel
        Rectangle {
            visible: dropCatcher.containsDrag
            anchors.fill: parent
            anchors.margins: 8
            radius: Theme.r(14)
            color: Qt.alpha(Theme.notchBg, 0.84)
            border.width: Theme.bw(2)
            border.color: Theme.primary

            Column {
                anchors.centerIn: parent
                spacing: 6

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "󰁦"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(24)
                    color: Theme.primary
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Drop files to attach to Luma"
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.Medium
                    color: Theme.fg
                }
            }
        }
    }
}
