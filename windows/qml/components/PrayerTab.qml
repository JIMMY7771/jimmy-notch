import QtQuick
import QtQuick.Layouts

ColumnLayout {
    id: prayerRoot
    property var prayer: ({})
    readonly property var cities: ["Casablanca", "Rabat", "Khouribga", "Marrakech", "Tangier", "Agadir", "Fes"]
    spacing: 10

    // City picker row
    RowLayout {
        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: prayerRoot.cities
            delegate: Rectangle {
                required property string modelData
                height: 24
                radius: 12
                implicitWidth: cityTxt.implicitWidth + 14
                color: (prayerRoot.prayer.city === modelData) ? "#1E293B" : "#11141C"
                border.width: 1
                border.color: (prayerRoot.prayer.city === modelData) ? "#4ADE80" : "#1F2430"

                Text {
                    id: cityTxt
                    anchors.centerIn: parent
                    text: modelData
                    color: (prayerRoot.prayer.city === modelData) ? "#4ADE80" : "#94A3B8"
                    font.pixelSize: 10
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: backend.setCity(modelData)
                }
            }
        }
    }

    // Next prayer hero card
    Rectangle {
        Layout.fillWidth: true
        height: 62
        radius: 12
        color: "#11141C"
        border.width: 1
        border.color: "#1F2430"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16

            ColumnLayout {
                spacing: 2
                Text { text: "Next Prayer · " + (prayerRoot.prayer.city || "Casablanca"); color: "#94A3B8"; font.pixelSize: 11 }
                Text { text: prayerRoot.prayer.nextName || "--"; color: "#F8FAFC"; font.pixelSize: 18; font.weight: Font.Bold }
            }
            Item { Layout.fillWidth: true }
            Text {
                text: prayerRoot.prayer.nextTime || "--:--"
                color: "#4ADE80"
                font.pixelSize: 22
                font.weight: Font.Bold
            }
        }
    }

    // Daily prayer list
    RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 8

        Repeater {
            model: prayerRoot.prayer.items || []
            delegate: Rectangle {
                required property var modelData
                readonly property bool isNext: modelData.name === prayerRoot.prayer.nextName
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 12
                color: isNext ? "#14261E" : "#11141C"
                border.width: 1
                border.color: isNext ? "#4ADE80" : "#1F2430"

                ColumnLayout {
                    anchors.centerIn: parent
                    spacing: 6
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: modelData.name
                        color: isNext ? "#4ADE80" : "#94A3B8"
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }
                    Text {
                        Layout.alignment: Qt.AlignHCenter
                        text: modelData.time
                        color: "#F8FAFC"
                        font.pixelSize: 15
                        font.weight: Font.Bold
                    }
                }
            }
        }
    }
}
