import QtQuick
import "../../services"
import "../../services/OpheliaParse.js" as OpheliaParse
import "../common"

// Inline card rendered inside AppLauncher whenever the query starts with `?`.
// Handles four visual states cleanly: prompt guide, live thinking mosaic, error,
// and structured action cards (`answer`, `command`, `todo`, `workspaces`).
Item {
    id: root

    // Raw text typed after `?` (trimmed).
    property string promptInput: ""
    // Transient confirmation badge (e.g. "Saved to vault", "Copied", "Layout restored").
    property string feedback: ""

    signal copyRequested()
    signal loadCommandRequested(string cmd)
    signal applyTodosRequested()
    signal applyWorkspacesRequested()
    signal applyActionsRequested()
    signal undoRequested()
    signal saveRequested()
    signal cancelRequested()
    signal retryRequested()
    signal starterPicked(string text)

    readonly property var res: Ophelia.result
    readonly property bool hasResult: !Ophelia.busy && res !== null
    readonly property bool hasError: !Ophelia.busy && Ophelia.error !== ""
    readonly property bool willAttachClip: OpheliaParse.needsClipboard(promptInput)
    readonly property bool willAttachWindows: OpheliaParse.needsWindows(promptInput)
    readonly property bool willAttachFiles: UserSettings.opheliaFileTree && OpheliaParse.needsFiles(promptInput)
    readonly property bool typingNewPrompt: promptInput !== "" && (Ophelia.busy || !hasResult || promptInput !== Ophelia.prompt)

    readonly property color softSurface: Qt.alpha(Theme.fg, 0.06)
    readonly property color softBorder: Qt.alpha(Theme.fg, 0.12)
    readonly property color accentFill: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.18)

    implicitHeight: Math.max(88, Math.min(340, cardCol.implicitHeight + 24))

    // Scrolls the answer body from launcher Up/Down keys.
    function scrollBy(delta) {
        if (!bodyFlick.visible)
            return
        const maxY = Math.max(0, bodyFlick.contentHeight - bodyFlick.height)
        bodyFlick.contentY = Math.max(0, Math.min(maxY, bodyFlick.contentY + delta))
    }

    // Reset scroll position whenever a new answer arrives.
    Connections {
        target: Ophelia
        function onResultChanged() { bodyFlick.contentY = 0 }
    }

    function kindLabel(k) {
        if (k === "command") return "Shell"
        if (k === "todo") return "Todo"
        if (k === "workspaces") return "Workspaces"
        if (k === "action") return "Toggle"
        return "Answer"
    }

    // Tactile clickable chip used for action buttons and starter prompts.
    component ActionChip: Rectangle {
        id: chip
        property string label: ""
        property bool primary: false
        property bool dimmed: false
        signal clicked()

        implicitWidth: chipText.implicitWidth + 18
        implicitHeight: 26
        radius: Theme.full(height)
        color: primary ? root.accentFill
            : (chipHover.hovered && !dimmed ? Qt.alpha(Theme.fg, 0.12) : root.softSurface)
        border.width: Theme.bw(1)
        border.color: primary ? Qt.alpha(Theme.primary, 0.45) : root.softBorder
        opacity: dimmed ? 0.55 : 1
        Behavior on color { ColorAnimation { duration: 100 } }

        Text {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            textFormat: Text.PlainText
            font.family: Theme.fontFamilyAlt
            font.pixelSize: Theme.fs(11)
            font.weight: chip.primary ? Font.Medium : Font.Normal
            color: chip.primary ? Theme.primary : Theme.fg
        }

        HoverHandler { id: chipHover }
        TapHandler {
            enabled: !chip.dimmed
            onTapped: chip.clicked()
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.r(12)
        color: root.softSurface
        border.width: Theme.bw(1)
        border.color: root.hasError ? Qt.alpha(Theme.alert, 0.4) : root.softBorder

        Column {
            id: cardCol
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                margins: 12
            }
            spacing: 10

            // ── 1. Thinking state ──────────────────────────────────────────
            Column {
                visible: Ophelia.busy
                width: parent.width
                spacing: 8

                Row {
                    width: parent.width
                    spacing: 10

                    OpheliaSpark {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 18
                        runningStep: Ophelia.runningStep
                        thinking: !Ophelia.runningStep
                    }

                    ShimmerText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Ophelia.runningStep ? "Working" : "Thinking"
                        fontFamily: Theme.fontFamilySans
                        pixelSize: Theme.fs(13)
                        fontWeight: Font.Medium
                        shimmering: true
                        color: Theme.fg
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Ophelia.elapsedSec > 0 ? (Ophelia.elapsedSec + "s") : ""
                        font.family: Theme.fontFamilyNum
                        font.pixelSize: Theme.fs(11)
                        color: Qt.alpha(Theme.fg, 0.45)
                    }

                    Text {
                        visible: Ophelia.activeModel !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        text: "· " + Ophelia.activeModel
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: Theme.fs(10)
                        color: Qt.alpha(Theme.fg, 0.35)
                    }
                }

                Text {
                    width: parent.width
                    visible: Ophelia.prompt !== ""
                    text: Ophelia.prompt
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    color: Qt.alpha(Theme.fg, 0.65)
                }

                Row {
                    spacing: 8
                    ActionChip {
                        label: "^x Cancel"
                        onClicked: root.cancelRequested()
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Esc hides — Ophelia finishes in background"
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: Theme.fs(10)
                        color: Qt.alpha(Theme.fg, 0.4)
                    }
                }
            }

            // ── 2. Error state ─────────────────────────────────────────────
            Column {
                visible: root.hasError
                width: parent.width
                spacing: 8

                Row {
                    spacing: 8
                    OpheliaSpark {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 14
                        errored: true
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Ophelia couldn't finish"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Medium
                        color: Theme.alert
                    }
                }

                Text {
                    width: parent.width
                    text: Ophelia.error
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    color: Qt.alpha(Theme.fg, 0.78)
                }

                ActionChip {
                    visible: Ophelia.prompt !== ""
                    label: "↵ Retry"
                    primary: true
                    onClicked: root.retryRequested()
                }
            }

            // ── 3. Structured result state ─────────────────────────────────
            Column {
                visible: root.hasResult
                width: parent.width
                spacing: 10

                // Header: spark + summary + kind badge
                Row {
                    width: parent.width
                    spacing: 8

                    OpheliaSpark {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 13
                        ready: true
                    }

                    Text {
                        width: parent.width - 13 - kindBadge.width - 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.res ? root.res.summary : ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Medium
                        color: Theme.fg
                    }

                    Rectangle {
                        id: kindBadge
                        anchors.verticalCenter: parent.verticalCenter
                        implicitWidth: kindBadgeText.implicitWidth + 12
                        implicitHeight: 20
                        radius: Theme.full(height)
                        color: Ophelia.applied ? root.accentFill : Qt.alpha(Theme.fg, 0.08)

                        Text {
                            id: kindBadgeText
                            anchors.centerIn: parent
                            text: root.feedback !== "" ? root.feedback
                                : (Ophelia.applied ? "Applied ✓" : root.kindLabel(root.res?.kind))
                            textFormat: Text.PlainText
                            font.family: Theme.fontFamilyAlt
                            font.pixelSize: Theme.fs(10)
                            color: (Ophelia.applied || root.feedback !== "") ? Theme.primary : Qt.alpha(Theme.fg, 0.65)
                        }
                    }
                }

                // Scrollable body area capped so long responses stay compact
                Flickable {
                    id: bodyFlick
                    width: parent.width
                    height: Math.min(200, bodyContent.implicitHeight)
                    contentWidth: width
                    contentHeight: bodyContent.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: bodyContent
                        width: bodyFlick.width
                        spacing: 8

                        // Plain / explanation text (shown for answer, command explanation, or notes)
                        Text {
                            visible: root.hasResult && root.res.answer !== ""
                                && (root.res.kind === "answer"
                                    || (root.res.kind === "command" && root.res.answer !== root.res.command))
                            width: parent.width
                            text: root.res ? root.res.answer : ""
                            textFormat: Text.PlainText
                            wrapMode: Text.WordWrap
                            lineHeight: 1.32
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: Qt.alpha(Theme.fg, 0.88)
                        }

                        // Shell command pill (`kind === "command"`)
                        Rectangle {
                            visible: root.res?.kind === "command" && root.res.command !== ""
                            width: parent.width
                            implicitHeight: cmdRow.implicitHeight + 16
                            radius: Theme.r(8)
                            color: Qt.alpha(Theme.bg, 0.55)
                            border.width: Theme.bw(1)
                            border.color: Qt.alpha(Theme.primary, 0.3)

                            Row {
                                id: cmdRow
                                anchors {
                                    left: parent.left
                                    right: parent.right
                                    verticalCenter: parent.verticalCenter
                                    margins: 10
                                }
                                spacing: 6

                                Text {
                                    text: "$"
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    font.weight: Font.Bold
                                    color: Theme.primary
                                }

                                Text {
                                    width: parent.width - 16
                                    text: root.res ? root.res.command : ""
                                    textFormat: Text.PlainText
                                    wrapMode: Text.WrapAnywhere
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(12)
                                    color: Theme.fg
                                }
                            }

                            TapHandler {
                                onTapped: if (root.res?.command) root.loadCommandRequested(root.res.command)
                            }
                        }

                        // Todo preview list (`kind === "todo"`)
                        Column {
                            visible: root.res?.kind === "todo"
                            width: parent.width
                            spacing: 6

                            Repeater {
                                model: root.res?.kind === "todo" ? root.res.todos : []

                                Rectangle {
                                    required property var modelData
                                    width: parent.width
                                    implicitHeight: todoRow.implicitHeight + 12
                                    radius: Theme.r(8)
                                    color: Qt.alpha(Theme.fg, 0.05)

                                    Row {
                                        id: todoRow
                                        anchors {
                                            left: parent.left
                                            right: parent.right
                                            verticalCenter: parent.verticalCenter
                                            leftMargin: 10
                                            rightMargin: 10
                                        }
                                        spacing: 8

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Ophelia.applied ? "󰄲" : "󰄱"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.iconSm
                                            color: Ophelia.applied ? Theme.primary : Qt.alpha(Theme.fg, 0.55)
                                        }

                                        Text {
                                            width: parent.width - 16 - dueText.implicitWidth - 16
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: modelData.text
                                            textFormat: Text.PlainText
                                            wrapMode: Text.WordWrap
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.fs(12)
                                            color: Theme.fg
                                        }

                                        Text {
                                            id: dueText
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: modelData.due || ""
                                            font.family: Theme.fontFamilyNum
                                            font.pixelSize: Theme.fs(10)
                                            color: Qt.alpha(Theme.fg, 0.45)
                                        }
                                    }
                                }
                            }
                        }

                        // Workspace moves preview list (`kind === "workspaces"`)
                        Column {
                            visible: root.res?.kind === "workspaces"
                            width: parent.width
                            spacing: 6

                            Repeater {
                                model: root.res?.kind === "workspaces" ? root.res.moves : []

                                Rectangle {
                                    required property var modelData
                                    width: parent.width
                                    implicitHeight: moveRow.implicitHeight + 12
                                    radius: Theme.r(8)
                                    color: Qt.alpha(Theme.fg, 0.05)

                                    Row {
                                        id: moveRow
                                        anchors {
                                            left: parent.left
                                            right: parent.right
                                            verticalCenter: parent.verticalCenter
                                            leftMargin: 10
                                            rightMargin: 10
                                        }
                                        spacing: 8

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Ophelia.applied ? "󰄬" : "󰖯"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.iconSm
                                            color: Ophelia.applied ? Theme.primary : Theme.accent
                                        }

                                        Text {
                                            width: parent.width - 24
                                            anchors.verticalCenter: parent.verticalCenter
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
                        }

                        // Lumin shell toggle preview list (`kind === "action"`)
                        Column {
                            visible: root.res?.kind === "action"
                            width: parent.width
                            spacing: 6

                            Repeater {
                                model: root.res?.kind === "action" ? root.res.actions : []

                                Rectangle {
                                    required property var modelData
                                    width: parent.width
                                    implicitHeight: actRow.implicitHeight + 12
                                    radius: Theme.r(8)
                                    color: Qt.alpha(Theme.fg, 0.05)

                                    Row {
                                        id: actRow
                                        anchors {
                                            left: parent.left
                                            right: parent.right
                                            verticalCenter: parent.verticalCenter
                                            leftMargin: 10
                                            rightMargin: 10
                                        }
                                        spacing: 8

                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Ophelia.applied ? "󰄬" : "󰔡"
                                            font.family: Theme.fontFamily
                                            font.pixelSize: Theme.iconSm
                                            color: Ophelia.applied ? Theme.primary : Theme.accent
                                        }

                                        Text {
                                            width: parent.width - 24
                                            anchors.verticalCenter: parent.verticalCenter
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
                        }
                    }
                }

                // Action buttons row
                Flow {
                    width: parent.width
                    spacing: 6

                    ActionChip {
                        visible: root.res?.kind === "answer"
                        label: "↵ Copy"
                        primary: !root.typingNewPrompt
                        onClicked: root.copyRequested()
                    }
                    ActionChip {
                        visible: root.res?.kind === "command"
                        label: "↵ Load into > run"
                        primary: !root.typingNewPrompt
                        onClicked: if (root.res?.command) root.loadCommandRequested(root.res.command)
                    }
                    ActionChip {
                        visible: root.res?.kind === "command"
                        label: "^c Copy"
                        onClicked: root.copyRequested()
                    }
                    ActionChip {
                        visible: root.res?.kind === "todo"
                        label: Ophelia.applied ? "✓ Added" : "↵ Add to todo.md"
                        primary: !root.typingNewPrompt && !Ophelia.applied
                        dimmed: Ophelia.applied
                        onClicked: root.applyTodosRequested()
                    }
                    ActionChip {
                        visible: root.res?.kind === "workspaces"
                        label: Ophelia.applied ? "✓ Applied" : "↵ Apply moves"
                        primary: !root.typingNewPrompt && !Ophelia.applied
                        dimmed: Ophelia.applied
                        onClicked: root.applyWorkspacesRequested()
                    }
                    ActionChip {
                        visible: root.res?.kind === "action"
                        label: Ophelia.applied ? "✓ Applied" : "↵ Run toggle"
                        primary: !root.typingNewPrompt && !Ophelia.applied
                        dimmed: Ophelia.applied
                        onClicked: root.applyActionsRequested()
                    }
                    ActionChip {
                        visible: Ophelia.canUndo
                        label: "^z " + Ophelia.undoLabel
                        onClicked: root.undoRequested()
                    }
                    ActionChip {
                        visible: root.res?.kind === "answer" || root.res?.kind === "command"
                        label: "^s Save to vault"
                        onClicked: root.saveRequested()
                    }
                }
            }

            // ── 4. Idle / prompt guide state ───────────────────────────────
            Column {
                visible: !Ophelia.busy && !root.hasResult && !root.hasError
                width: parent.width
                spacing: 8

                Row {
                    spacing: 8
                    OpheliaSpark {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 13
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.promptInput !== "" ? "Press ↵ to ask Ophelia" : "Ask Ophelia anything"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(13)
                        font.weight: Font.Medium
                        color: Theme.fg
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Ophelia.activeModel !== "" ? ("· " + Ophelia.activeModel) : "· cli default"
                        font.family: Theme.fontFamilyAlt
                        font.pixelSize: Theme.fs(10)
                        color: Qt.alpha(Theme.fg, 0.38)
                    }
                }

                // Live context attachment badges when the prompt triggers @clip, file tree, or workspace snapshot
                Flow {
                    visible: root.willAttachClip || root.willAttachWindows || root.willAttachFiles || Ophelia.canUndo
                    width: parent.width
                    spacing: 6

                    ActionChip {
                        visible: root.willAttachClip
                        label: "+ clipboard (@clip)"
                        primary: true
                        dimmed: true
                    }
                    ActionChip {
                        visible: root.willAttachFiles
                        label: "+ file tree"
                        primary: true
                        dimmed: true
                    }
                    ActionChip {
                        visible: root.willAttachWindows
                        label: "+ open windows"
                        primary: true
                        dimmed: true
                    }
                    ActionChip {
                        visible: Ophelia.canUndo
                        label: "^z " + Ophelia.undoLabel
                        onClicked: root.undoRequested()
                    }
                }

                // Starter suggestions shown before typing
                Column {
                    visible: root.promptInput === ""
                    width: parent.width
                    spacing: 4

                    Repeater {
                        model: [
                            { tag: "Ask", sample: "explain @clip simply" },
                            { tag: "Shell", sample: "ffmpeg trim video from 0:15 to 0:45 without re-encoding" },
                            { tag: "Todo", sample: "add review physics list 4 tomorrow 19:00 p1" },
                            { tag: "Hyprland", sample: "tidy my open workspaces for studying" }
                        ]

                        Rectangle {
                            required property var modelData
                            width: parent.width
                            implicitHeight: 28
                            radius: Theme.r(8)
                            color: rowHover.hovered ? Qt.alpha(Theme.fg, 0.08) : "transparent"

                            Row {
                                anchors {
                                    left: parent.left
                                    right: parent.right
                                    verticalCenter: parent.verticalCenter
                                    leftMargin: 8
                                    rightMargin: 8
                                }
                                spacing: 8

                                Text {
                                    width: 56
                                    text: modelData.tag
                                    font.family: Theme.fontFamilyAlt
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.Medium
                                    color: Theme.primary
                                }

                                Text {
                                    width: parent.width - 64
                                    text: "? " + modelData.sample
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    font.family: Theme.fontFamily
                                    font.pixelSize: Theme.fs(11)
                                    color: Qt.alpha(Theme.fg, 0.6)
                                }
                            }

                            HoverHandler { id: rowHover }
                            TapHandler { onTapped: root.starterPicked("? " + modelData.sample) }
                        }
                    }
                }
            }
        }
    }
}
