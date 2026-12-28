import QtQuick
import QtQuick.Layouts
import "../../services"

// In-panel article reader and inline annotation editor drawer.
Rectangle {
    id: root

    property var entry: null
    property bool editingNote: false
    readonly property bool textInputActive: noteInput.activeFocus

    signal closeRequested()
    signal reclaimFocus()

    readonly property string savedNote: {
        RssService.revision
        return entry ? RssService.annotationFor(entry.id) : ""
    }

    onEntryChanged: {
        editingNote = false
        noteInput.text = savedNote
        bodyFlick.contentY = 0
    }

    function openNoteEditor() {
        if (!entry)
            return
        editingNote = true
        noteInput.text = savedNote
        Qt.callLater(() => {
            noteInput.forceActiveFocus()
            noteInput.cursorPosition = noteInput.text.length
        })
    }

    function commitNote() {
        if (!entry)
            return
        RssService.setAnnotation(entry.id, noteInput.text)
        editingNote = false
        noteInput.focus = false
        reclaimFocus()
    }

    function cancelNote() {
        editingNote = false
        noteInput.text = savedNote
        noteInput.focus = false
        reclaimFocus()
    }

    function scrollBy(delta) {
        const maxY = Math.max(0, bodyFlick.contentHeight - bodyFlick.height)
        bodyFlick.contentY = Math.max(0, Math.min(maxY, bodyFlick.contentY + delta))
    }

    color: Theme.softSkin ? Theme.surfaceBg : Theme.bg
    radius: Theme.r(12)
    border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
    border.color: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 14
        spacing: 10

        // Top action toolbar (clean icons, no inline keybind hints).
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Rectangle {
                width: backRow.implicitWidth + 14
                height: 28
                radius: Theme.r(8)
                color: backMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                Row {
                    id: backRow
                    anchors.centerIn: parent
                    spacing: 5

                    Text {
                        text: "󰁍"
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fs(12)
                        color: Theme.fg
                    }
                    Text {
                        text: "Back"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.Medium
                        color: Theme.fg
                    }
                }

                MouseArea {
                    id: backMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeRequested()
                }
            }

            Text {
                Layout.fillWidth: true
                text: root.entry ? root.entry.feedTitle : ""
                elide: Text.ElideRight
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Medium
                color: Theme.accent
            }

            // Mark Read / Unread.
            Rectangle {
                width: 28
                height: 28
                radius: Theme.r(8)
                color: readMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: root.entry && root.entry.status === "read" ? "󰄲" : "󰄱"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    color: root.entry && root.entry.status === "read" ? Theme.accent : Theme.fgMuted
                }

                MouseArea {
                    id: readMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.entry) RssService.toggleEntryRead(root.entry.id)
                }
            }

            // Read Later star.
            Rectangle {
                width: 28
                height: 28
                radius: Theme.r(8)
                color: starBtnMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: root.entry && root.entry.starred ? "󰃀" : "󰃃"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    color: root.entry && root.entry.starred ? Theme.accent : Theme.fgMuted
                }

                MouseArea {
                    id: starBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.entry) RssService.toggleStarred(root.entry.id)
                }
            }

            // Annotate.
            Rectangle {
                width: 28
                height: 28
                radius: Theme.r(8)
                color: root.editingNote || root.savedNote !== ""
                    ? Qt.alpha(Theme.accent, 0.18)
                    : (noteBtnMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed)

                Text {
                    anchors.centerIn: parent
                    text: "󰠮"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    color: root.editingNote || root.savedNote !== "" ? Theme.accent : Theme.fgMuted
                }

                MouseArea {
                    id: noteBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openNoteEditor()
                }
            }

            // Play in MPV (YouTube entries only).
            Rectangle {
                visible: root.entry !== null && root.entry.isYouTube
                width: 28
                height: 28
                radius: Theme.r(8)
                color: mpvMa.containsMouse ? Qt.alpha(Theme.alert, 0.22) : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: "󰐊"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    color: Theme.alert
                }

                MouseArea {
                    id: mpvMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.entry) RssService.playInMpv(root.entry.url)
                }
            }

            // Open in browser.
            Rectangle {
                width: 28
                height: 28
                radius: Theme.r(8)
                color: openMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: "󰏌"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    color: Theme.fg
                }

                MouseArea {
                    id: openMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.entry) RssService.openExternal(root.entry.url)
                }
            }
        }

        // Scrollable article content + annotation box.
        Flickable {
            id: bodyFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: width
            contentHeight: contentCol.implicitHeight + 16
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: contentCol
                width: bodyFlick.width
                spacing: 12

                // Article title.
                Text {
                    Layout.fillWidth: true
                    text: root.entry ? root.entry.title : ""
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(17)
                    font.weight: Font.Bold
                    lineHeight: 1.2
                    color: Theme.fg
                }

                // Subtitle meta.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        visible: root.entry && root.entry.author !== ""
                        text: root.entry ? root.entry.author : ""
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        color: Theme.fgMuted
                    }

                    Text {
                        text: {
                            RssService.revision
                            return root.entry ? RssService.relativeTime(root.entry.publishedAt) : ""
                        }
                        font.family: Theme.fontFamilyNum
                        font.features: ({ "tnum": 1 })
                        font.pixelSize: Theme.fs(11)
                        color: Theme.fgFaint
                    }

                    Text {
                        visible: root.entry && root.entry.readingTime > 0
                        text: root.entry ? ("· " + root.entry.readingTime + " min read") : ""
                        font.family: Theme.fontFamilyNum
                        font.features: ({ "tnum": 1 })
                        font.pixelSize: Theme.fs(11)
                        color: Theme.fgFaint
                    }

                    Item { Layout.fillWidth: true }
                }

                // Inline Annotation card (shown when editing or when a note exists).
                Rectangle {
                    visible: root.editingNote || root.savedNote !== ""
                    Layout.fillWidth: true
                    implicitHeight: noteCol.implicitHeight + 18
                    radius: Theme.r(10)
                    color: Qt.alpha(Theme.accent, 0.09)
                    border.width: Theme.bw(1)
                    border.color: Qt.alpha(Theme.accent, 0.35)

                    ColumnLayout {
                        id: noteCol
                        anchors.fill: parent
                        anchors.margins: 9
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Text {
                                text: "󰠮"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(12)
                                color: Theme.accent
                            }
                            Text {
                                text: "Annotation"
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                                font.weight: Font.DemiBold
                                color: Theme.accent
                                Layout.fillWidth: true
                            }

                            Rectangle {
                                visible: root.editingNote
                                width: saveTxt.implicitWidth + 14
                                height: 22
                                radius: Theme.r(6)
                                color: Theme.accent

                                Text {
                                    id: saveTxt
                                    anchors.centerIn: parent
                                    text: "Save"
                                    font.family: Theme.fontFamilySans
                                    font.pixelSize: Theme.fs(10)
                                    font.weight: Font.DemiBold
                                    color: Theme.onAccent
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.commitNote()
                                }
                            }
                        }

                        Text {
                            visible: !root.editingNote
                            Layout.fillWidth: true
                            text: root.savedNote
                            wrapMode: Text.WordWrap
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(12)
                            color: Theme.fg

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.openNoteEditor()
                            }
                        }

                        Rectangle {
                            visible: root.editingNote
                            Layout.fillWidth: true
                            implicitHeight: Math.max(54, noteInput.contentHeight + 12)
                            radius: Theme.r(8)
                            color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.bg, 0.6)
                            border.width: Theme.bw(1)
                            border.color: noteInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                            TextEdit {
                                id: noteInput
                                anchors.fill: parent
                                anchors.margins: 6
                                wrapMode: TextEdit.Wrap
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                                color: Theme.fg
                                selectionColor: Qt.alpha(Theme.accent, 0.35)
                                selectedTextColor: Theme.fg

                                Keys.onEscapePressed: event => {
                                    root.cancelNote()
                                    event.accepted = true
                                }

                                Keys.onPressed: event => {
                                    if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                                            && (event.modifiers & Qt.ControlModifier)) {
                                        root.commitNote()
                                        event.accepted = true
                                    }
                                }
                            }

                            Text {
                                visible: noteInput.text === ""
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.margins: 6
                                text: "Write a note for this article…"
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(12)
                                color: Theme.fgFaint
                            }
                        }
                    }
                }

                // Hero thumbnail if present.
                Rectangle {
                    visible: heroImg.status === Image.Ready
                    Layout.fillWidth: true
                    height: heroImg.status === Image.Ready ? 190 : 0
                    radius: Theme.r(10)
                    clip: true
                    color: Theme.surfaceRecessed

                    Image {
                        id: heroImg
                        anchors.fill: parent
                        source: root.entry ? (root.entry.thumbnailUrl || "") : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                    }
                }

                // Full readable article text.
                Text {
                    Layout.fillWidth: true
                    text: root.entry && root.entry.plainContent !== ""
                        ? root.entry.plainContent
                        : (root.entry ? root.entry.excerpt : "")
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(13)
                    lineHeight: 1.48
                    color: Theme.fg
                }
            }
        }
    }
}
