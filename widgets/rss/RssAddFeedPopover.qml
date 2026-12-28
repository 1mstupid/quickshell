import QtQuick
import QtQuick.Layouts
import "../../services"

// Add Feed modal popover: accepts RSS/Atom URL or YouTube @handle / channel URL.
Rectangle {
    id: root

    property bool active: false
    property string errorText: ""
    property int selectedCategoryIdx: 0
    readonly property bool textInputActive: urlInput.activeFocus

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
        const val = urlInput.text.trim()
        if (val === "") {
            errorText = "Enter a feed URL or YouTube @handle"
            return
        }
        errorText = ""
        const cats = RssService.categories || []
        const catTitle = (cats.length > 0 && selectedCategoryIdx < cats.length)
            ? cats[selectedCategoryIdx].title : ""
        RssService.addFeed(val, catTitle)
    }

    Connections {
        target: RssService
        function onFeedAdded(ok, message) {
            if (!root.active)
                return
            if (ok)
                root.close()
            else
                root.errorText = message
        }
    }

    visible: active
    anchors.fill: parent
    color: Qt.rgba(0, 0, 0, 0.48)
    radius: Theme.r(14)

    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 440)
        implicitHeight: modalCol.implicitHeight + 28
        radius: Theme.r(14)
        color: Theme.softSkin ? Theme.surfaceBg : Theme.bg
        border.width: Theme.outlined ? Theme.outlineWidth : Theme.bw(1)
        border.color: Theme.outlined ? Theme.outlineColor : Theme.surfaceBorderStrong

        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            id: modalCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "󰐕"
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fs(15)
                    color: Theme.accent
                }
                Text {
                    text: "Add Feed"
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(14)
                    font.weight: Font.DemiBold
                    color: Theme.fg
                    Layout.fillWidth: true
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 36
                radius: Theme.r(9)
                color: Theme.softSkin ? Theme.surfaceRecessed : Qt.alpha(Theme.fg, 0.08)
                border.width: Theme.bw(1)
                border.color: urlInput.activeFocus ? Theme.accent : Theme.surfaceBorder

                TextInput {
                    id: urlInput
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    verticalAlignment: TextInput.AlignVCenter
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    color: Theme.fg
                    selectionColor: Qt.alpha(Theme.accent, 0.35)
                    selectedTextColor: Theme.fg
                    clip: true

                    Keys.onEscapePressed: event => {
                        root.close()
                        event.accepted = true
                    }

                    Keys.onReturnPressed: event => {
                        root.submit()
                        event.accepted = true
                    }

                    Keys.onEnterPressed: event => {
                        root.submit()
                        event.accepted = true
                    }

                    Keys.onTabPressed: event => {
                        const cats = RssService.categories || []
                        if (cats.length > 0)
                            root.selectedCategoryIdx = (root.selectedCategoryIdx + 1) % cats.length
                        event.accepted = true
                    }
                }

                Text {
                    visible: urlInput.text === ""
                    anchors.left: parent.left
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "RSS/Atom URL or YouTube @handle / channel URL"
                    font.family: Theme.fontFamilySans
                    font.pixelSize: Theme.fs(12)
                    color: Theme.fgFaint
                }
            }

            // Category picker pills (when categories exist).
            Flow {
                visible: (RssService.categories || []).length > 0
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: RssService.categories || []

                    Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool chosen: root.selectedCategoryIdx === index
                        width: cLbl.implicitWidth + 16
                        height: 24
                        radius: Theme.full(24)
                        color: chosen ? Theme.accent : Theme.surfaceRecessed

                        Text {
                            id: cLbl
                            anchors.centerIn: parent
                            text: modelData.title
                            font.family: Theme.fontFamilySans
                            font.pixelSize: Theme.fs(11)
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
                wrapMode: Text.WordWrap
                font.family: Theme.fontFamilySans
                font.pixelSize: Theme.fs(11)
                color: Theme.alert
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: cancelLbl.implicitWidth + 20
                    height: 30
                    radius: Theme.r(8)
                    color: cancelMa.containsMouse ? Theme.surfaceHover : Theme.surfaceRecessed

                    Text {
                        id: cancelLbl
                        anchors.centerIn: parent
                        text: "Cancel"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
                        color: Theme.fgMuted
                    }

                    MouseArea {
                        id: cancelMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.close()
                    }
                }

                Rectangle {
                    width: addLbl.implicitWidth + 22
                    height: 30
                    radius: Theme.r(8)
                    color: RssService.addingFeed ? Qt.alpha(Theme.accent, 0.5) : Theme.accent

                    Text {
                        id: addLbl
                        anchors.centerIn: parent
                        text: RssService.addingFeed ? "Adding…" : "Subscribe"
                        font.family: Theme.fontFamilySans
                        font.pixelSize: Theme.fs(12)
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
