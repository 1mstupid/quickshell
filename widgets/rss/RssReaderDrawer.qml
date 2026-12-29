import QtQuick
import QtQuick.Layouts
import "../../services"

// Compact in-panel article reader and inline annotation editor drawer.
Rectangle {
    id: root

    property var entry: null
    property bool editingNote: false
    property int _lastEntryId: 0
    readonly property bool textInputActive: noteInput.activeFocus

    signal closeRequested()
    signal panelCloseRequested()
    signal reclaimFocus()

    readonly property string savedNote: {
        RssService.revision
        return entry ? RssService.annotationFor(entry.id) : ""
    }

    onEntryChanged: {
        const nextId = entry ? Number(entry.id) : 0
        if (nextId !== _lastEntryId) {
            _lastEntryId = nextId
            editingNote = false
            noteInput.text = savedNote
            bodyFlick.contentY = 0
        }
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
    radius: Theme.r(10)
    border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
    border.color: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorder

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        // Minimal top toolbar: back chevron + source + essential actions (star, mpv, browser).
        RowLayout {
            Layout.fillWidth: true
            spacing: 5

            Rectangle {
                width: 24
                height: 24
                radius: Theme.r(6)
                color: backMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: "󰁍"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(12)
                    color: Theme.fg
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
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                font.weight: Font.Medium
                color: Theme.accent
            }

            // Read Later star.
            Rectangle {
                width: 24
                height: 24
                radius: Theme.r(6)
                color: starBtnMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: root.entry && root.entry.starred ? "󰃀" : "󰃃"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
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

            // Play in MPV (YouTube entries only).
            Rectangle {
                visible: root.entry !== null && root.entry.isYouTube
                width: 24
                height: 24
                radius: Theme.r(6)
                color: mpvMa.containsMouse ? Qt.alpha(Theme.alert, 0.22) : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: "󰐊"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                    color: Theme.alert
                }

                MouseArea {
                    id: mpvMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.entry && root.entry.url) {
                            RssService.playInMpv(root.entry.url)
                            Sounds.play("launch")
                            root.panelCloseRequested()
                        }
                    }
                }
            }

            // Open in browser.
            Rectangle {
                width: 24
                height: 24
                radius: Theme.r(6)
                color: openMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                Text {
                    anchors.centerIn: parent
                    text: "󰏌"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(13)
                    color: Theme.fg
                }

                MouseArea {
                    id: openMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.entry && root.entry.url) {
                            RssService.openExternal(root.entry.url)
                            Sounds.play("launch")
                            root.panelCloseRequested()
                        }
                    }
                }
            }
        }

        // Scrollable article content + annotation card.
        Flickable {
            id: bodyFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: width
            contentHeight: contentCol.implicitHeight + 12
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: contentCol
                width: bodyFlick.width
                spacing: 9

                Text {
                    Layout.fillWidth: true
                    text: root.entry ? root.entry.title : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(15)
                    font.weight: Font.Bold
                    lineHeight: 1.2
                    color: Theme.fg
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        visible: root.entry && root.entry.author !== ""
                        text: root.entry ? root.entry.author : ""
                        textFormat: Text.PlainText
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgMuted
                    }

                    Text {
                        text: {
                            RssService.revision
                            return root.entry ? RssService.relativeTime(root.entry.publishedAt) : ""
                        }
                        font.family: Theme.fontFamilyNum
                        font.features: ({ "tnum": 1 })
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgFaint
                    }

                    Text {
                        visible: root.entry && root.entry.readingTime > 0
                        text: root.entry ? ("· " + root.entry.readingTime + "m") : ""
                        font.family: Theme.fontFamilyNum
                        font.features: ({ "tnum": 1 })
                        font.pixelSize: Theme.fs(10)
                        color: Theme.fgFaint
                    }

                    Item { Layout.fillWidth: true }
                }

                // Inline Annotation card (shown when editing or when a note exists).
                Rectangle {
                    visible: root.editingNote || root.savedNote !== ""
                    Layout.fillWidth: true
                    implicitHeight: noteCol.implicitHeight + 14
                    radius: Theme.r(8)
                    color: Qt.alpha(Theme.accent, 0.09)
                    border.width: Theme.bw(1)
                    border.color: Qt.alpha(Theme.accent, 0.35)

                    ColumnLayout {
                        id: noteCol
                        anchors.fill: parent
                        anchors.margins: 7
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 5

                            Text {
                                text: "󰠮"
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fs(11)
                                color: Theme.accent
                            }
                            Text {
                                text: "Annotation"
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(10)
                                font.weight: Font.DemiBold
                                color: Theme.accent
                                Layout.fillWidth: true
                            }

                            Rectangle {
                                visible: root.editingNote
                                width: saveTxt.implicitWidth + 12
                                height: 20
                                radius: Theme.r(5)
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
                            textFormat: Text.PlainText
                            wrapMode: Text.WordWrap
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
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
                            implicitHeight: Math.max(46, noteInput.contentHeight + 10)
                            radius: Theme.r(7)
                            color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.bg, 0.6)
                            border.width: Theme.bw(1)
                            border.color: noteInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                            TextEdit {
                                id: noteInput
                                anchors.fill: parent
                                anchors.margins: 5
                                textFormat: TextEdit.PlainText
                                wrapMode: TextEdit.Wrap
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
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
                                anchors.margins: 5
                                text: "Write a note for this article…"
                                font.family: Theme.fontFamilySans
                                font.pixelSize: Theme.fs(11)
                                color: Theme.fgFaint
                            }
                        }
                    }
                }

                // Compact hero thumbnail if present.
                Rectangle {
                    visible: heroImg.status === Image.Ready
                    Layout.fillWidth: true
                    height: heroImg.status === Image.Ready ? 148 : 0
                    radius: Theme.r(8)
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

                Text {
                    Layout.fillWidth: true
                    text: root.entry && root.entry.plainContent !== ""
                        ? root.entry.plainContent
                        : (root.entry ? root.entry.excerpt : "")
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    lineHeight: 1.42
                    color: Theme.fg
                }
            }
        }
    }
}
