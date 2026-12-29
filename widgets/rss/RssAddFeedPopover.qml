import QtQuick
import QtQuick.Layouts
import "../../services"

// Compact multi-feed Add Feed popover: accepts one or more RSS/Atom URLs or YouTube @handles (one per line).
Rectangle {
    id: root

    property bool active: false
    property string errorText: ""
    property int selectedCategoryIdx: 0
    readonly property bool textInputActive: urlInput.activeFocus
    readonly property int parsedCount: RssService.parseFeedTargets(urlInput.text).length

    signal closed()
    signal reclaimFocus()

    function open() {
        errorText = ""
        urlInput.text = ""
        selectedCategoryIdx = 0
        active = true
        Qt.callLater(() => urlInput.forceActiveFocus())
    }

    function close() {
        active = false
        urlInput.focus = false
        closed()
        reclaimFocus()
    }

    function submit() {
        const targets = RssService.parseFeedTargets(urlInput.text)
        if (targets.length === 0) {
            errorText = "Enter at least one feed URL or YouTube @handle"
            return
        }
        errorText = ""
        const cats = RssService.categories || []
        const catTitle = (cats.length > 0 && selectedCategoryIdx < cats.length)
            ? cats[selectedCategoryIdx].title : ""
        RssService.addFeeds(urlInput.text, catTitle)
    }

    Connections {
        target: RssService
        function onFeedAdded(ok, message, failedTargets) {
            if (!root.active)
                return
            if (ok) {
                root.close()
                return
            }
            root.errorText = message || "Failed to add feed"
            if (Array.isArray(failedTargets) && failedTargets.length > 0) {
                urlInput.text = failedTargets.join("\n")
                Qt.callLater(() => {
                    urlInput.forceActiveFocus()
                    urlInput.cursorPosition = urlInput.text.length
                })
            }
        }
    }

    visible: active
    anchors.fill: parent
    color: Qt.rgba(0, 0, 0, 0.48)
    radius: Theme.r(12)

    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - 40, 410)
        implicitHeight: modalCol.implicitHeight + 22
        radius: Theme.r(12)
        color: Theme.softSkin ? Theme.surfaceBg : Theme.bg
        border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorderStrong

        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            id: modalCol
            anchors.fill: parent
            anchors.margins: 11
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Text {
                    text: "󰐕"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(14)
                    color: Theme.accent
                }
                Text {
                    text: "Add Feeds"
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(13)
                    font.weight: Font.DemiBold
                    color: Theme.fg
                    Layout.fillWidth: true
                }
                Text {
                    visible: root.parsedCount > 0
                    text: root.parsedCount + (root.parsedCount === 1 ? " feed" : " feeds")
                    font.family: Theme.fontFamilyNum
                    font.features: ({ "tnum": 1 })
                    font.pixelSize: Theme.fs(10)
                    color: Theme.accent
                }
            }

            // Multi-line feed URL / @handle editor (one per line, # comments ignored).
            Rectangle {
                Layout.fillWidth: true
                height: 88
                radius: Theme.r(8)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                border.width: Theme.bw(1)
                border.color: urlInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                Flickable {
                    id: inputFlick
                    anchors.fill: parent
                    anchors.margins: 7
                    clip: true
                    contentWidth: width
                    contentHeight: Math.max(height, urlInput.contentHeight)
                    boundsBehavior: Flickable.StopAtBounds

                    TextEdit {
                        id: urlInput
                        width: inputFlick.width
                        height: Math.max(inputFlick.height, contentHeight)
                        textFormat: TextEdit.PlainText
                        wrapMode: TextEdit.WrapAnywhere
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        color: Theme.fg
                        selectionColor: Qt.alpha(Theme.accent, 0.35)
                        selectedTextColor: Theme.fg

                        Keys.onEscapePressed: event => {
                            root.close()
                            event.accepted = true
                        }

                        Keys.onPressed: event => {
                            const k = event.key
                            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                            const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                            if (k === Qt.Key_Tab) {
                                const cats = RssService.categories || []
                                if (cats.length > 0)
                                    root.selectedCategoryIdx = (root.selectedCategoryIdx + 1) % cats.length
                                event.accepted = true
                                return
                            }
                            if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                                if (ctrl) {
                                    root.submit()
                                    event.accepted = true
                                    return
                                }
                                if (!shift && urlInput.text.indexOf("\n") === -1 && urlInput.text.trim() !== "") {
                                    root.submit()
                                    event.accepted = true
                                    return
                                }
                            }
                        }
                    }
                }

                Text {
                    visible: urlInput.text === ""
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.margins: 7
                    text: "One RSS/Atom URL or YouTube @handle per line…"
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(11)
                    color: Theme.fgFaint
                }
            }

            // Category picker pills (when categories exist).
            Flow {
                visible: (RssService.categories || []).length > 0
                Layout.fillWidth: true
                spacing: 5

                Repeater {
                    model: RssService.categories || []

                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool chosen: root.selectedCategoryIdx === index
                        width: cLbl.implicitWidth + 14
                        height: 21
                        radius: Theme.full(21)
                        color: chosen ? Theme.accent : Theme.surfaceRecessed

                        Text {
                            id: cLbl
                            anchors.centerIn: parent
                            text: modelData.title
                            textFormat: Text.PlainText
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(10)
                            font.weight: chosen ? Font.DemiBold : Font.Normal
                            color: chosen ? Theme.onAccent : Theme.fgMuted
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectedCategoryIdx = index
                        }
                    }
                }
            }

            Text {
                visible: root.errorText !== ""
                Layout.fillWidth: true
                text: root.errorText
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(10)
                color: Theme.alert
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: addLbl.implicitWidth + 20
                    height: 26
                    radius: Theme.r(7)
                    color: RssService.addingFeed ? Qt.alpha(Theme.accent, 0.55) : Theme.accent

                    Text {
                        id: addLbl
                        anchors.centerIn: parent
                        text: RssService.addingFeed
                            ? (RssService.addProgressTotal > 1
                                ? ("Adding " + Math.min(RssService.addProgressDone + 1, RssService.addProgressTotal) + "/" + RssService.addProgressTotal + "…")
                                : "Adding…")
                            : (root.parsedCount > 1 ? ("Subscribe (" + root.parsedCount + ")") : "Subscribe")
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(11)
                        font.weight: Font.DemiBold
                        color: Theme.onAccent
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: !RssService.addingFeed
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.submit()
                    }
                }
            }
        }
    }
}
