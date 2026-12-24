import QtQuick
import Quickshell
import Quickshell.Wayland
import "../../services"
import "../common"

// Floating Study Lens panel for Luma's screenshot vision results (`Hint`,
// `Explain`, `LaTeX`, `Ask`). Shows a crisp thumbnail of the cropped capture,
// tactile mode-switcher chips to re-analyze the same image without re-capturing,
// an inline follow-up prompt (`a`), and keyboard shortcuts (`1-3`, `↵`, `^s`, `Esc`).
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
    WlrLayershell.keyboardFocus: root.visible && PillState.owner === "lumalens"
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "quickshell-lumalens"

    property real t: 0
    property bool followUpOpen: false
    property string feedback: ""

    readonly property real panelW: 520
    property real panelH: Math.max(210, Math.min(540, contentCol.implicitHeight + 28))
    Behavior on panelH {
        enabled: root.visible
        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
    }

    readonly property color softSurface: Qt.alpha(Theme.fg, 0.06)
    readonly property color softBorder: Qt.alpha(Theme.fg, 0.12)
    readonly property color accentFill: Qt.rgba(Theme.primary.r, Theme.primary.g, Theme.primary.b, 0.18)

    function flash(msg) {
        feedback = msg
        feedbackTimer.restart()
    }

    function openPanel() {
        if (!PillState.claim("lumalens"))
            return
        Sounds.play("open")
        followUpOpen = false
        feedback = ""
        Luma.markRead()
        visible = true
        morph.stop()
        morph.from = root.t
        morph.to = 1
        morph.start()
    }

    function closePanel() {
        if (!visible)
            return
        Sounds.play("close")
        followUpOpen = false
        morph.stop()
        morph.from = root.t
        morph.to = 0
        morph.start()
    }

    NumberAnimation {
        id: morph
        target: root
        property: "t"
        duration: to > 0.5 ? PillState.morphMs : PillState.closeMs
        easing.type: to > 0.5 ? (frame.flush ? PillState.openEase : Easing.OutCubic) : PillState.closeEase
        easing.period: PillState.easePeriod
        onFinished: {
            if (root.t < 0.5) {
                root.visible = false
                if (PillState.owner === "lumalens")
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
        function onLensOpenChanged() {
            if (Luma.lensOpen) root.openPanel()
            else root.closePanel()
        }
        function onResultChanged() {
            bodyFlick.contentY = 0
        }
    }

    Connections {
        target: PillState
        function onOwnerChanged() {
            if (PillState.owner !== "lumalens" && root.visible)
                Luma.closeLens()
        }
        function onLockingChanged() {
            if (PillState.locking && root.visible)
                Luma.closeLens()
        }
    }

    onVisibleChanged: {
        if (visible)
            keyScope.forceActiveFocus()
    }

    function scrollBody(delta) {
        const maxY = Math.max(0, bodyFlick.contentHeight - bodyFlick.height)
        bodyFlick.contentY = Math.max(0, Math.min(maxY, bodyFlick.contentY + delta))
    }

    function openFollowUp() {
        if (Luma.lensImagePath === "")
            return
        followUpOpen = true
        followInput.text = ""
        followInput.forceActiveFocus()
    }

    function closeFollowUp() {
        followUpOpen = false
        keyScope.forceActiveFocus()
    }

    // Tactile pill chip for modes and footer actions
    component LensChip: Rectangle {
        id: chip
        property string keyLabel: ""
        property string label: ""
        property bool active: false
        property bool primary: false
        signal clicked()

        implicitWidth: chipRow.implicitWidth + 16
        implicitHeight: 26
        radius: Theme.full(height)
        color: (active || primary) ? root.accentFill
            : (chipHover.hovered ? Qt.alpha(Theme.fg, 0.13) : root.softSurface)
        border.width: Theme.bw(1)
        border.color: (active || primary) ? Qt.alpha(Theme.primary, 0.45) : root.softBorder
        Behavior on color { ColorAnimation { duration: 100 } }

        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 5

            Text {
                visible: chip.keyLabel !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: chip.keyLabel
                font.family: Theme.fontFamilyAlt
                font.pixelSize: Theme.fs(10)
                font.bold: true
                color: (chip.active || chip.primary) ? Theme.primary : Qt.alpha(Theme.fg, 0.5)
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.label
                textFormat: Text.PlainText
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: (chip.active || chip.primary) ? Font.Medium : Font.Normal
                color: (chip.active || chip.primary) ? Theme.primary : Theme.fg
            }
        }

        HoverHandler { id: chipHover }
        TapHandler { onTapped: chip.clicked() }
    }

    // Click outside closes the Study Lens card
    MouseArea {
        anchors.fill: parent
        onClicked: Luma.closeLens()
    }

    PanelFrame {
        id: frame
        position: UserSettings.launcherPos
        contentW: root.panelW
        contentH: root.panelH
        progress: root.t

        Item {
            id: keyScope
            anchors.fill: parent
            focus: root.visible && !root.followUpOpen

            Keys.onPressed: event => {
                if (root.followUpOpen)
                    return
                const k = event.key
                const ctrl = (event.modifiers & Qt.ControlModifier) !== 0

                if (k === Qt.Key_Escape) {
                    Luma.closeLens()
                } else if (k === Qt.Key_1) {
                    Luma.reanalyzeLens("hint")
                } else if (k === Qt.Key_2) {
                    Luma.reanalyzeLens("explain")
                } else if (k === Qt.Key_3) {
                    Luma.reanalyzeLens("latex")
                } else if (k === Qt.Key_A || k === Qt.Key_Slash || k === Qt.Key_Question) {
                    root.openFollowUp()
                } else if (k === Qt.Key_Up || k === Qt.Key_K) {
                    root.scrollBody(-48)
                } else if (k === Qt.Key_Down || k === Qt.Key_J) {
                    root.scrollBody(48)
                } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                    if (Luma.error !== "" && Luma.lensImagePath !== "")
                        Luma.askImage(Luma.lensImagePath, Luma.lensMode || "explain", Luma.lensCustomPrompt)
                    else if (Luma.copyAnswer())
                        root.flash("Copied")
                } else if (ctrl && k === Qt.Key_C && Luma.result) {
                    if (Luma.copyAnswer())
                        root.flash("Copied")
                } else if (ctrl && k === Qt.Key_S && Luma.result) {
                    if (Luma.saveToVault() !== "")
                        root.flash("Saved to vault")
                } else if (ctrl && k === Qt.Key_X && Luma.busy) {
                    Luma.cancel()
                } else {
                    return
                }
                event.accepted = true
            }

            // Absorb clicks inside the card so stray taps don't dismiss the panel.
            MouseArea {
                anchors.fill: parent
                onPressed: if (root.followUpOpen) root.closeFollowUp()
            }

            Column {
                id: contentCol
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                    margins: 14
                }
                spacing: 12

                // ── Top strip: cropped thumbnail + title + close ───────────
                Row {
                    width: parent.width
                    spacing: 12

                    // Cropped screenshot preview (click opens full image)
                    Rectangle {
                        id: thumbBox
                        visible: Luma.lensImagePath !== ""
                        width: 96
                        height: 62
                        radius: Theme.r(10)
                        color: Qt.alpha(Theme.bg, 0.6)
                        border.width: Theme.bw(1)
                        border.color: thumbHover.hovered ? Theme.accent : root.softBorder
                        clip: true

                        Image {
                            anchors.fill: parent
                            anchors.margins: 2
                            source: Luma.lensImagePath !== "" ? ("file://" + Luma.lensImagePath) : ""
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            cache: false
                        }

                        HoverHandler { id: thumbHover }
                        TapHandler {
                            onTapped: if (Luma.lensImagePath !== "") Quickshell.execDetached(["xdg-open", Luma.lensImagePath])
                        }
                    }

                    Column {
                        width: parent.width - (thumbBox.visible ? thumbBox.width + 12 : 0)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Row {
                            width: parent.width
                            spacing: 8

                            LumaSpark {
                                anchors.verticalCenter: parent.verticalCenter
                                size: 14
                                thinking: Luma.busy
                                ready: !Luma.busy && Luma.result !== null && Luma.error === ""
                                errored: !Luma.busy && Luma.error !== ""
                            }

                            Text {
                                width: parent.width - 14 - badgePill.width - 16
                                anchors.verticalCenter: parent.verticalCenter
                                text: Luma.busy ? "Analyzing capture…"
                                    : Luma.error !== "" ? "Luma Lens error"
                                    : (Luma.result?.summary || "Luma Study Lens")
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(14)
                                font.weight: Font.Medium
                                color: Luma.error !== "" ? Theme.alert : Theme.fg
                            }

                            Rectangle {
                                id: badgePill
                                anchors.verticalCenter: parent.verticalCenter
                                implicitWidth: badgeText.implicitWidth + 12
                                implicitHeight: 20
                                radius: Theme.full(height)
                                color: (root.feedback !== "" || Luma.lensAutoCopied) ? root.accentFill : root.softSurface

                                Text {
                                    id: badgeText
                                    anchors.centerIn: parent
                                    text: root.feedback !== "" ? root.feedback
                                        : Luma.lensAutoCopied ? "Copied ✓"
                                        : Luma.lensMode === "hint" ? "Hint"
                                        : Luma.lensMode === "latex" ? "LaTeX"
                                        : Luma.lensMode === "ask" ? "Ask"
                                        : "Explain"
                                    textFormat: Text.PlainText
                                    font.family: Theme.fontFamilyAlt
                                    font.pixelSize: Theme.fs(10)
                                    color: (root.feedback !== "" || Luma.lensAutoCopied) ? Theme.primary : Qt.alpha(Theme.fg, 0.65)
                                }
                            }
                        }

                        Text {
                            width: parent.width
                            text: {
                                const m = Luma.activeModel !== "" ? Luma.activeModel : "cli default"
                                if (Luma.lensMode === "ask" && Luma.lensCustomPrompt !== "")
                                    return Luma.lensCustomPrompt + "  ·  " + m
                                return "Click preview to open  ·  " + m
                            }
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font.family: Theme.fontFamilyAlt
                            font.pixelSize: Theme.fs(10)
                            color: Qt.alpha(Theme.fg, 0.45)
                        }
                    }
                }

                // ── Mode switcher chips (re-run same screenshot instantly) ─
                Flow {
                    visible: Luma.lensImagePath !== ""
                    width: parent.width
                    spacing: 6

                    LensChip {
                        keyLabel: "1"
                        label: "Hint"
                        active: Luma.lensMode === "hint"
                        onClicked: Luma.reanalyzeLens("hint")
                    }
                    LensChip {
                        keyLabel: "2"
                        label: "Explain"
                        active: Luma.lensMode === "explain"
                        onClicked: Luma.reanalyzeLens("explain")
                    }
                    LensChip {
                        keyLabel: "3"
                        label: "LaTeX / Text"
                        active: Luma.lensMode === "latex"
                        onClicked: Luma.reanalyzeLens("latex")
                    }
                    LensChip {
                        keyLabel: "A"
                        label: "Follow-up"
                        active: root.followUpOpen || Luma.lensMode === "ask"
                        onClicked: root.openFollowUp()
                    }
                }

                // ── Inline follow-up question bar (`a`) ────────────────────
                Rectangle {
                    visible: root.followUpOpen
                    width: parent.width
                    height: 36
                    radius: Theme.r(10)
                    color: root.softSurface
                    border.width: Theme.bw(1)
                    border.color: Qt.alpha(Theme.accent, 0.55)

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        TextInput {
                            id: followInput
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 76
                            color: Theme.fg
                            selectionColor: root.accentFill
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            clip: true

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: followInput.text === ""
                                text: "Ask a follow-up about this screenshot…"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                                color: Qt.alpha(Theme.fg, 0.4)
                            }

                            Keys.onReturnPressed: {
                                const q = followInput.text.trim()
                                root.closeFollowUp()
                                if (q !== "" && Luma.lensImagePath !== "")
                                    Luma.askImage(Luma.lensImagePath, "ask", q)
                            }
                            Keys.onEnterPressed: {
                                const q = followInput.text.trim()
                                root.closeFollowUp()
                                if (q !== "" && Luma.lensImagePath !== "")
                                    Luma.askImage(Luma.lensImagePath, "ask", q)
                            }
                            Keys.onEscapePressed: root.closeFollowUp()
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "↵ ask · esc"
                            font.family: Theme.fontFamilyAlt
                            font.pixelSize: Theme.fs(10)
                            color: Qt.alpha(Theme.fg, 0.45)
                        }
                    }
                }

                // ── Main content surface: thinking / error / answer ────────
                Rectangle {
                    width: parent.width
                    implicitHeight: Luma.busy ? 76
                        : Luma.error !== "" ? Math.max(64, errCol.implicitHeight + 22)
                        : Math.max(72, Math.min(270, bodyText.implicitHeight + 24))
                    radius: Theme.r(12)
                    color: Luma.lensMode === "latex" && !Luma.busy && Luma.error === ""
                        ? Qt.alpha(Theme.bg, 0.55) : root.softSurface
                    border.width: Theme.bw(1)
                    border.color: Luma.error !== "" ? Qt.alpha(Theme.alert, 0.4)
                        : (Luma.lensMode === "latex" && !Luma.busy ? Qt.alpha(Theme.primary, 0.3) : root.softBorder)

                    // Thinking state
                    Row {
                        visible: Luma.busy
                        anchors.centerIn: parent
                        spacing: 10

                        LumaSpark {
                            anchors.verticalCenter: parent.verticalCenter
                            size: 16
                            thinking: true
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Reading capture" + (Luma.elapsedSec > 0 ? (" · " + Luma.elapsedSec + "s") : "…")
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(13)
                            color: Theme.fg
                        }
                        LensChip {
                            anchors.verticalCenter: parent.verticalCenter
                            keyLabel: "^x"
                            label: "Cancel"
                            onClicked: Luma.cancel()
                        }
                    }

                    // Error state
                    Column {
                        id: errCol
                        visible: !Luma.busy && Luma.error !== ""
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: 12
                        }
                        spacing: 6

                        Text {
                            width: parent.width
                            text: Luma.error
                            textFormat: Text.PlainText
                            wrapMode: Text.WordWrap
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: Theme.alert
                        }
                    }

                    // Scrollable answer / LaTeX transcription body
                    Flickable {
                        id: bodyFlick
                        visible: !Luma.busy && Luma.error === "" && Luma.result !== null
                        anchors.fill: parent
                        anchors.margins: 12
                        contentWidth: width
                        contentHeight: bodyText.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Text {
                            id: bodyText
                            width: bodyFlick.width
                            text: Luma.result ? Luma.result.answer : ""
                            textFormat: Text.PlainText
                            wrapMode: Luma.lensMode === "latex" ? Text.WrapAnywhere : Text.WordWrap
                            lineHeight: 1.38
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fs(12)
                            color: Qt.alpha(Theme.fg, 0.9)
                        }
                    }
                }

                // ── Footer actions ─────────────────────────────────────────
                Row {
                    width: parent.width
                    spacing: 6

                    LensChip {
                        visible: !Luma.busy && Luma.result !== null
                        keyLabel: "↵"
                        label: "Copy"
                        primary: true
                        onClicked: if (Luma.copyAnswer()) root.flash("Copied")
                    }
                    LensChip {
                        visible: !Luma.busy && Luma.result !== null
                        keyLabel: "^s"
                        label: "Save to vault"
                        onClicked: if (Luma.saveToVault() !== "") root.flash("Saved to vault")
                    }
                    LensChip {
                        visible: !Luma.busy && Luma.error !== "" && Luma.lensImagePath !== ""
                        keyLabel: "↵"
                        label: "Retry"
                        primary: true
                        onClicked: Luma.askImage(Luma.lensImagePath, Luma.lensMode || "explain", Luma.lensCustomPrompt)
                    }
                    LensChip {
                        keyLabel: "esc"
                        label: "Close"
                        onClicked: Luma.closeLens()
                    }
                }
            }
        }
    }
}
