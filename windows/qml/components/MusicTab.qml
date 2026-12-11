import QtQuick
import QtQuick.Layouts

ColumnLayout {
    id: musicRoot
    property var media: ({})
    spacing: 12

    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 14
        color: "#11141C"
        border.width: 1
        border.color: "#1F2430"

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                spacing: 14

                // Minimal reactive music badge / visualizer
                Rectangle {
                    width: 68
                    height: 68
                    radius: 16
                    color: "#0A0D14"
                    border.width: 1
                    border.color: musicRoot.media.playing ? "#4ADE80" : "#273043"

                    Row {
                        anchors.centerIn: parent
                        spacing: 5
                        Repeater {
                            model: [18, 34, 24, 30]
                            delegate: Rectangle {
                                required property int index
                                required property int modelData
                                width: 5
                                height: musicRoot.media.playing ? modelData : 10
                                radius: 3
                                anchors.verticalCenter: parent.verticalCenter
                                color: musicRoot.media.playing ? "#4ADE80" : "#475569"

                                SequentialAnimation on height {
                                    running: musicRoot.media.playing
                                    loops: Animation.Infinite
                                    NumberAnimation { to: 10 + (index * 5) % 14; duration: 280 + index * 70 }
                                    NumberAnimation { to: modelData; duration: 280 + index * 70 }
                                }
                            }
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        Layout.fillWidth: true
                        text: musicRoot.media.hasMedia ? musicRoot.media.title : "Nothing Playing"
                        color: "#F8FAFC"
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        text: musicRoot.media.hasMedia
                              ? (musicRoot.media.artist || musicRoot.media.app || "Windows Media")
                              : "Play Spotify, YouTube, or VLC on Windows"
                        color: "#94A3B8"
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                    Text {
                        visible: Boolean(musicRoot.media.app)
                        text: "Source · " + (musicRoot.media.app || "")
                        color: "#38BDF8"
                        font.pixelSize: 10
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // Playback controls
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 18

                Rectangle {
                    width: 56
                    height: 40
                    radius: 20
                    color: "#171C28"
                    border.width: 1
                    border.color: "#273043"
                    Text { anchors.centerIn: parent; text: "Prev"; color: "#E2E8F0"; font.pixelSize: 12 }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: backend.mediaAction("prev")
                    }
                }

                Rectangle {
                    width: 96
                    height: 44
                    radius: 22
                    color: musicRoot.media.playing ? "#4ADE80" : "#F8FAFC"
                    Text {
                        anchors.centerIn: parent
                        text: musicRoot.media.playing ? "Pause" : "Play"
                        color: "#08090D"
                        font.pixelSize: 13
                        font.weight: Font.Bold
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: backend.mediaAction("play_pause")
                    }
                }

                Rectangle {
                    width: 56
                    height: 40
                    radius: 20
                    color: "#171C28"
                    border.width: 1
                    border.color: "#273043"
                    Text { anchors.centerIn: parent; text: "Next"; color: "#E2E8F0"; font.pixelSize: 12 }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: backend.mediaAction("next")
                    }
                }
            }
        }
    }
}
