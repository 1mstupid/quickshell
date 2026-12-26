import QtQuick
import QtQuick.Layouts
import Quickshell
import "../../services"
import "../../services/data"
import "../../services/LumaParse.js" as LumaParse
import "../common"

// Shared Luma chat, Context Strip/Drawer, attachment tray, and auto-wrapping multiline
// prompt view hosted by both the overlay `LumaPanel` and the detached `FloatingWindow`.
Item {
    id: root

    // True when hosted inside the detached Hyprland `FloatingWindow`, false in the overlay panel.
    property bool detached: false
    // Bound by the host window's visibility so clipboard pastes target only the active view.
    property bool activeHost: false

    signal closeRequested()
    signal toggleDetachRequested()
    signal startDrag()

    property string feedback: ""
    property bool contextOpen: false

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
    readonly property string cmdDirective: LumaParse.parseCommandDirective(draft)
    // Always included when enabled (in-memory & compact, no brittle keyword guessing).
    readonly property bool willStudy: UserSettings.lumaStudyContext && Luma.studyContextTokens > 0

    // Reactive live context-window budget breakdown
    readonly property var ctx: Luma.contextStats(draft, willClip, willFiles, willWindows, willScreen, willStudy)
    readonly property color budgetTint: ctx.ratio >= 0.85 ? Theme.alert : Theme.primary

    function flash(msg) {
        feedback = msg
        feedbackTimer.restart()
    }

    function resetTransientState() {
        feedback = ""
        contextOpen = false
    }

    function focusPrompt() {
        if (promptInput.text !== Luma.draftText)
            promptInput.text = Luma.draftText
        promptInput.cursorPosition = promptInput.text.length
        promptInput.forceActiveFocus()
        feed.positionViewAtEnd()
    }

    function submitDraft() {
        const q = promptInput.text.trim()
        if (q === "" && Luma.attachments.length === 0)
            return
        promptInput.text = ""
        Luma.draftText = ""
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
        if (entry.result?.kind === "command") {
            if (entry.applied) return entry.cmdRanManually ? "Ran ✓" : "Auto-ran ✓"
            if (entry.result.run) {
                if (entry.cmdPolicy === "blocked") return "Blocked"
                if (entry.cmdPolicy === "confirm") return "Confirm"
            }
            return "Command"
        }
        if (entry.applied) return "Applied ✓"
        if (entry.autoCopied) return "Copied ✓"
        const k = entry.result?.kind
        if (k === "planner" || k === "todo") return "Planner"
        if (k === "workspaces") return "Workspaces"
        if (k === "action") return "Toggle"
        if (k === "lens") {
            return entry.mode === "hint" ? "Hint"
                : entry.mode === "latex" ? "LaTeX"
                : entry.mode === "ask" ? "Lens" : "Explain"
        }
        return "Answer"
    }

    Component.onCompleted: {
        if (Luma.draftText !== "") {
            promptInput.text = Luma.draftText
            promptInput.cursorPosition = promptInput.text.length
        }
    }

    Timer {
        id: feedbackTimer
        interval: 2200
        onTriggered: root.feedback = ""
    }

    Connections {
        target: Luma
        function onHistoryChanged() {
            Qt.callLater(() => feed.positionViewAtEnd())
        }
        function onBusyChanged() {
            if (Luma.busy)
                Qt.callLater(() => feed.positionViewAtEnd())
        }
        function onPastePlainText(text) {
            if (root.activeHost)
                promptInput.insert(promptInput.cursorPosition, text)
        }
        function onAttachmentNotice(msg) {
            if (root.activeHost && msg)
                root.flash(msg)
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

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        // ── 1. Header (calm static brand icon — draggable in detached window mode) ──
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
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

            // Empty header drag handle when popped out into a FloatingWindow.
            // Must NOT set Layout.fillHeight: true, or the parent ColumnLayout stretches the header vertically.
            Item {
                Layout.fillWidth: true
                Layout.preferredHeight: 26

                MouseArea {
                    anchors.fill: parent
                    enabled: root.detached
                    cursorShape: enabled ? Qt.SizeAllCursor : Qt.ArrowCursor
                    onPressed: root.startDrag()
                }
            }

            IconBtn {
                visible: Luma.history.length > 0
                glyph: "󰃢"
                onClicked: Luma.clear()
            }

            // Pop out to floating window / dock back into overlay panel (`Ctrl+D`).
            IconBtn {
                glyph: root.detached ? "󰘕" : "󰏌"
                active: root.detached
                onClicked: root.toggleDetachRequested()
            }

            IconBtn {
                glyph: "󰅖"
                onClicked: root.closeRequested()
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
                            text: "· Planner " + LumaParse.fmtTokens(Luma.studyContextTokens)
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
                                        text: "Pin a rule or study topic…"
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

        // ── 3. Scrollable Session Feed ─────────────────────────────────────
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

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
                    text: "Quick answers, ffmpeg/shell helpers, planner projects, goals, habits & tasks, Hyprland layouts, or capture a region to study."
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
                            { tag: "Watch", sample: "@watch 8s check why this animation glitches" },
                            { tag: "Shell", sample: "ffmpeg trim video from 0:15 to 0:45 without re-encoding" },
                            { tag: "Plan", sample: "create a project Physics Final with phases Mechanics and Optics plus 3 study tasks" }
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

                // THE single active thinking/watching animation while Luma is open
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
                                    label: "Cancel"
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
                                        color: (modelData.error || (entryItem.res?.kind === "command" && entryItem.res.run && modelData.cmdPolicy === "blocked")) ? Theme.alert
                                            : (modelData.applied || modelData.autoCopied) ? Theme.primary
                                            : (entryItem.res?.kind === "command" && entryItem.res.run && modelData.cmdPolicy === "confirm") ? Theme.accent
                                            : Qt.alpha(Theme.fg, 0.6)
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
                                        || (entryItem.res.kind === "command" && entryItem.res.answer !== entryItem.res.command)
                                        || (entryItem.res.kind === "planner" && entryItem.res.answer.indexOf("\n") < 0 && !entryItem.res.answer.startsWith("Project: ") && !entryItem.res.answer.startsWith("Goal: ") && !entryItem.res.answer.startsWith("Habit: ")))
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

                            // Policy note shown only when Luma was asked to run a command that was not auto-allowed
                            Text {
                                visible: !modelData.error && entryItem.res?.kind === "command"
                                    && !!entryItem.res.run && !modelData.applied
                                    && !!modelData.cmdReason && modelData.cmdReason !== ""
                                Layout.fillWidth: true
                                text: modelData.cmdPolicy === "blocked"
                                    ? ("Luma blocked (" + modelData.cmdReason + ") · load in > to run yourself")
                                    : ("Not auto-run (" + modelData.cmdReason + ")")
                                textFormat: Text.PlainText
                                wrapMode: Text.WordWrap
                                font.family: Theme.fontFamilyAlt
                                font.pixelSize: Theme.fs(10)
                                color: modelData.cmdPolicy === "blocked" ? Qt.alpha(Theme.alert, 0.85) : Qt.alpha(Theme.fg, 0.52)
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

                            // Structured Planner batch preview (projects, milestones, tasks/subtasks, events)
                            ColumnLayout {
                                visible: entryItem.res?.kind === "planner"
                                Layout.fillWidth: true
                                spacing: 5

                                // Projects (+ optional milestones & target)
                                Repeater {
                                    model: entryItem.res?.kind === "planner" ? (entryItem.res.planner?.projects || []) : []

                                    Rectangle {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        radius: Theme.r(8)
                                        color: root.wellSurface
                                        border.width: root.edgeWidth
                                        border.color: root.edgeColor
                                        implicitHeight: prjCol.implicitHeight + 12 + 2 * border.width

                                        ColumnLayout {
                                            id: prjCol
                                            anchors {
                                                left: parent.left
                                                right: parent.right
                                                top: parent.top
                                                margins: 6 + parent.border.width
                                            }
                                            spacing: 4

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 6

                                                Text {
                                                    text: entryItem.modelData.applied ? "󰄬" : "󰉋"
                                                    font.family: Theme.fontFamily
                                                    font.pixelSize: Theme.iconSm
                                                    color: entryItem.modelData.applied ? Theme.primary : Theme.accent
                                                }
                                                Text {
                                                    Layout.fillWidth: true
                                                    text: modelData.name || ""
                                                    textFormat: Text.PlainText
                                                    elide: Text.ElideRight
                                                    font.family: Theme.fontFamilySans
                                                    font.pixelSize: Theme.fs(12)
                                                    font.weight: Font.DemiBold
                                                    color: Theme.fg
                                                }
                                                Text {
                                                    visible: modelData.mode !== "tasks" && modelData.metricTarget > 0
                                                    text: modelData.mode === "hours"
                                                        ? (modelData.metricTarget + "h")
                                                        : (modelData.metricTarget + (modelData.metricUnit ? (" " + modelData.metricUnit) : ""))
                                                    font.family: Theme.fontFamilyNum
                                                    font.pixelSize: Theme.fs(10)
                                                    color: Theme.accent
                                                }
                                                Text {
                                                    visible: !!modelData.targetDate
                                                    text: modelData.targetDate || ""
                                                    font.family: Theme.fontFamilyNum
                                                    font.pixelSize: Theme.fs(10)
                                                    color: Qt.alpha(Theme.fg, 0.5)
                                                }
                                            }

                                            Flow {
                                                visible: Array.isArray(modelData.milestones) && modelData.milestones.length > 0
                                                Layout.fillWidth: true
                                                spacing: 4

                                                Repeater {
                                                    model: modelData.milestones || []

                                                    Rectangle {
                                                        required property string modelData
                                                        implicitWidth: msLbl.implicitWidth + 10
                                                        implicitHeight: 17
                                                        radius: Theme.r(5)
                                                        color: Qt.alpha(Theme.fg, 0.08)

                                                        Text {
                                                            id: msLbl
                                                            anchors.centerIn: parent
                                                            text: "◆ " + modelData
                                                            textFormat: Text.PlainText
                                                            font.family: Theme.fontFamilySans
                                                            font.pixelSize: Theme.fs(9.5)
                                                            color: Theme.fgMuted
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Goals (numeric targets, countdowns, linked goals)
                                Repeater {
                                    model: entryItem.res?.kind === "planner" ? (entryItem.res.planner?.goals || []) : []

                                    RowLayout {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Text {
                                            text: entryItem.modelData.applied ? "󰄬" : "󰓾"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.iconSm
                                            color: entryItem.modelData.applied ? Theme.primary : Theme.accent
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.name || ""
                                            textFormat: Text.PlainText
                                            elide: Text.ElideRight
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(12)
                                            font.weight: Font.Medium
                                            color: Theme.fg
                                        }
                                        Text {
                                            text: modelData.kind === "numeric" && modelData.target > 0
                                                ? ((modelData.current !== undefined ? (modelData.current + "/") : "")
                                                    + modelData.target + (modelData.unit ? (" " + modelData.unit) : ""))
                                                : modelData.kind === "countdown"
                                                    ? (modelData.yearly ? ("Yearly " + (modelData.targetDate || "")) : (modelData.targetDate || "Countdown"))
                                                    : "Linked"
                                            font.family: Theme.fontFamilyNum
                                            font.pixelSize: Theme.fs(10)
                                            color: Qt.alpha(Theme.fg, 0.55)
                                        }
                                    }
                                }

                                // Habits (daily / weekly + optional doneToday)
                                Repeater {
                                    model: entryItem.res?.kind === "planner" ? (entryItem.res.planner?.habits || []) : []

                                    RowLayout {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Text {
                                            text: entryItem.modelData.applied || modelData.doneToday ? "󰄬" : "󰄳"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.iconSm
                                            color: entryItem.modelData.applied || modelData.doneToday ? Theme.primary : Theme.accent
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.name || ""
                                            textFormat: Text.PlainText
                                            elide: Text.ElideRight
                                            font.family: Theme.fontFamilySans
                                            font.pixelSize: Theme.fs(12)
                                            color: Theme.fg
                                        }
                                        Text {
                                            text: (modelData.targetPerWeek >= 7 ? "Daily" : (modelData.targetPerWeek + "×/wk"))
                                                + (modelData.doneToday ? " · today ✓" : "")
                                            font.family: Theme.fontFamilyNum
                                            font.pixelSize: Theme.fs(10)
                                            color: Qt.alpha(Theme.fg, 0.52)
                                        }
                                    }
                                }

                                // Tasks (+ optional project, due date, subtask count)
                                Repeater {
                                    model: entryItem.res?.kind === "planner" ? (entryItem.res.planner?.tasks || []) : []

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
                                                + (modelData.project ? ("  #" + modelData.project) : "")
                                                + (Array.isArray(modelData.subtasks) && modelData.subtasks.length > 0
                                                    ? ("  (+" + modelData.subtasks.length + " steps)") : "")
                                            textFormat: Text.PlainText
                                            wrapMode: Text.WordWrap
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(12)
                                            color: Theme.fg
                                        }
                                        Text {
                                            text: modelData.due || "Inbox"
                                            font.family: Theme.fontFamilyNum
                                            font.pixelSize: Theme.fs(10)
                                            color: Qt.alpha(Theme.fg, 0.45)
                                        }
                                    }
                                }

                                // Dated schedule events
                                Repeater {
                                    model: entryItem.res?.kind === "planner" ? (entryItem.res.planner?.events || []) : []

                                    RowLayout {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Text {
                                            text: entryItem.modelData.applied ? "󰄬" : "󰸗"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.iconSm
                                            color: entryItem.modelData.applied ? Theme.primary : Theme.accent
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.title || ""
                                            textFormat: Text.PlainText
                                            wrapMode: Text.WordWrap
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(12)
                                            color: Theme.fg
                                        }
                                        Text {
                                            text: (modelData.date || "") + " " + (modelData.start || "") + (modelData.end ? ("–" + modelData.end) : "")
                                            font.family: Theme.fontFamilyNum
                                            font.pixelSize: Theme.fs(10)
                                            color: Qt.alpha(Theme.fg, 0.5)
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
                                    visible: entryItem.res?.kind === "command" && !!entryItem.res.run
                                        && modelData.cmdPolicy === "confirm" && !modelData.applied
                                    label: "Run"
                                    primary: true
                                    onClicked: if (Luma.runEntryCommand(entryItem.res.command, modelData.id)) root.flash("Running…")
                                }
                                Chip {
                                    visible: entryItem.res?.kind === "command"
                                    label: "Load > run"
                                    primary: !modelData.applied && !(!!entryItem.res?.run && modelData.cmdPolicy === "confirm")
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
                                    visible: entryItem.res?.kind === "planner" && !modelData.applied
                                    label: "Add to Planner"
                                    primary: true
                                    onClicked: if (Luma.applyPlanner(entryItem.res, modelData.id)) root.flash("Added to Planner")
                                }
                                Chip {
                                    visible: entryItem.res?.kind === "planner" && modelData.applied
                                    label: "Open in Planner"
                                    onClicked: {
                                        if (root.detached) Luma.closeWindow()
                                        else Luma.closePanel()
                                        Planner.show(
                                            modelData.plannerTab || "today",
                                            modelData.plannerTab === "goals" ? (modelData.plannerGoalId || "") : (modelData.plannerProjectId || "")
                                        )
                                    }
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
                                    label: Luma.undoLabel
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
                    implicitWidth: Math.min(Math.max(120, root.width - 32), attRow.implicitWidth + 12 + 2 * border.width)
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

        // ── 5. Live Context Attachment Badges while typing ─────────────────
        Flow {
            visible: root.willClip || root.willFiles || root.willWindows || root.willScreen || root.cmdDirective !== ""
            Layout.fillWidth: true
            spacing: 5

            Chip { visible: root.cmdDirective === "run"; label: "@run · policy"; active: true; dimmed: true }
            Chip { visible: root.cmdDirective === "suggest"; label: "@cmd · suggest only"; active: true; dimmed: true }
            Chip { visible: root.willScreen; label: "+ screen ~750"; active: true; dimmed: true }
            Chip { visible: root.willClip; label: "+ @clip ~350"; active: true; dimmed: true }
            Chip { visible: root.willFiles; label: "+ files ~1.1k"; active: true; dimmed: true }
            Chip { visible: root.willWindows; label: "+ windows ~220"; active: true; dimmed: true }
        }

        // ── 6. Bottom Prompt Well (auto-wrapping multiline TextEdit) ───────
        Rectangle {
            id: promptBox
            Layout.fillWidth: true
            border.width: root.edgeWidth
            border.color: promptInput.activeFocus ? Qt.alpha(Theme.accent, 0.65) : root.strongEdge
            implicitHeight: Math.max(42, promptRow.implicitHeight + 14 + 2 * border.width)
            radius: Theme.r(12)
            color: root.wellSurface

            RowLayout {
                id: promptRow
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    bottom: parent.bottom
                    leftMargin: 10 + promptBox.border.width
                    rightMargin: 6 + promptBox.border.width
                    topMargin: 7 + promptBox.border.width
                    bottomMargin: 7 + promptBox.border.width
                }
                spacing: 6

                // Wraps text cleanly across lines as it reaches the line width limit,
                // growing up to ~5 lines before scrolling internally.
                Flickable {
                    id: promptFlick
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    readonly property real lineH: Math.max(18, promptMetrics.height)
                    readonly property real maxH: Math.round(lineH * 5.2)
                    Layout.preferredHeight: Math.max(lineH, Math.min(maxH, promptInput.contentHeight))
                    contentWidth: width
                    contentHeight: promptInput.contentHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick

                    TextMetrics {
                        id: promptMetrics
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        text: "Ag"
                    }

                    TextEdit {
                        id: promptInput
                        width: promptFlick.width
                        height: Math.max(promptFlick.height, contentHeight)
                        color: Theme.fg
                        selectionColor: root.accentFill
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        textFormat: TextEdit.PlainText

                        // Keep the active cursor line visible while typing across wrapped lines.
                        onCursorRectangleChanged: {
                            const r = cursorRectangle
                            if (r.y < promptFlick.contentY)
                                promptFlick.contentY = r.y
                            else if (r.y + r.height > promptFlick.contentY + promptFlick.height)
                                promptFlick.contentY = r.y + r.height - promptFlick.height
                        }

                        onTextChanged: {
                            if (Luma.draftText !== text)
                                Luma.draftText = text
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            visible: promptInput.text === ""
                            elide: Text.ElideRight
                            text: Luma.attachments.length > 0
                                ? "Ask about attachments…"
                                : "Ask Luma…"
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: Theme.fgFaint
                        }

                        Keys.onPressed: event => {
                            const k = event.key
                            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                            const shift = (event.modifiers & Qt.ShiftModifier) !== 0

                            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                                if (shift)
                                    promptInput.insert(promptInput.cursorPosition, "\n")
                                else
                                    root.submitDraft()
                            } else if (k === Qt.Key_Escape) {
                                if (root.contextOpen)
                                    root.contextOpen = false
                                else if (!root.detached)
                                    root.closeRequested()
                            } else if (k === Qt.Key_Up && promptInput.text === "") {
                                root.scrollFeed(-64)
                            } else if (k === Qt.Key_Down && promptInput.text === "") {
                                root.scrollFeed(64)
                            } else if (ctrl && k === Qt.Key_V) {
                                // Smart paste: files, images, multiline/long text (or ^⇧V) attach as chips
                                // without cluttering the prompt box.
                                Luma.pasteFromClipboard(shift)
                            } else if (ctrl && k === Qt.Key_D) {
                                root.toggleDetachRequested()
                            } else if (ctrl && k === Qt.Key_K) {
                                root.contextOpen = !root.contextOpen
                                Sounds.play("slide")
                            } else if (ctrl && (k === Qt.Key_Y || (k === Qt.Key_C && promptInput.selectedText === "")) && Luma.result) {
                                if (Luma.copyAnswer()) root.flash("Copied")
                            } else if (ctrl && k === Qt.Key_S && Luma.result) {
                                if (Luma.saveToVault() !== "") root.flash("Saved note")
                            } else if (ctrl && k === Qt.Key_Z && Luma.canUndo && (shift || promptInput.text === "")) {
                                if (Luma.undoLast()) root.flash("Undone")
                            } else if (ctrl && k === Qt.Key_X && Luma.busy) {
                                Luma.cancel()
                            } else if (ctrl && k === Qt.Key_L) {
                                if (Luma.history.length > 0 || Luma.result !== null || Luma.attachments.length > 0) {
                                    if (clearConfirmTimer.running) {
                                        clearConfirmTimer.stop()
                                        Luma.clear()
                                        root.flash("Cleared · ^z undo")
                                    } else {
                                        clearConfirmTimer.restart()
                                        root.flash("Clear again to confirm")
                                    }
                                }
                            } else {
                                return
                            }
                            event.accepted = true
                        }
                    }
                }

                Timer {
                    id: clearConfirmTimer
                    interval: 3000
                }

                IconBtn {
                    Layout.alignment: Qt.AlignBottom
                    glyph: "󰅌"
                    onClicked: Luma.pasteFromClipboard(true)
                }

                IconBtn {
                    Layout.alignment: Qt.AlignBottom
                    glyph: "󰄀"
                    onClicked: Luma.startScreenshot()
                }

                IconBtn {
                    Layout.alignment: Qt.AlignBottom
                    glyph: "󰁔"
                    accent: root.draft !== "" || Luma.attachments.length > 0
                    onClicked: root.submitDraft()
                }
            }
        }
    }

    // Full-view file drag-and-drop catcher (supports dropping multiple files from
    // file managers, AppLauncher, or Focus Notch Tray directly onto Luma).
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

    // Visual drop highlight while dragging files over Luma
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
