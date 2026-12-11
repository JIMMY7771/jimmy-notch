import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: hubRoot
    property var hud: ({})
    spacing: 10

    // Weather + Wi-Fi status pill
    Rectangle {
        Layout.fillWidth: true
        height: 44
        radius: 12
        color: "#11141C"
        border.width: 1
        border.color: "#1F2430"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            Text {
                text: backend.weatherText
                color: "#F8FAFC"
                font.pixelSize: 12
                font.weight: Font.DemiBold
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            Text {
                text: backend.wifiSsid ? ("Wi-Fi · " + backend.wifiSsid) : "Ethernet / Offline"
                color: "#38BDF8"
                font.pixelSize: 11
                elide: Text.ElideRight
            }
        }
    }

    // Volume slider card
    Rectangle {
        Layout.fillWidth: true
        height: 52
        radius: 12
        color: "#11141C"
        border.width: 1
        border.color: "#1F2430"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            Rectangle {
                width: 48
                height: 26
                radius: 8
                color: backend.muted ? "#3F1D2B" : "#172554"
                Text {
                    anchors.centerIn: parent
                    text: backend.muted ? "Mute" : "Vol"
                    color: backend.muted ? "#FDA4AF" : "#93C5FD"
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: backend.toggleMute()
                }
            }

            Slider {
                id: volSlider
                Layout.fillWidth: true
                from: 0
                to: 100
                stepSize: 1
                value: backend.volume
                onMoved: backend.changeVolume(Math.round(value))
            }

            Text {
                text: backend.volume + "%"
                color: "#CBD5E1"
                font.pixelSize: 11
                Layout.preferredWidth: 34
                horizontalAlignment: Text.AlignRight
            }
        }
    }

    // Brightness slider (auto-shown on laptops with WMI support)
    Rectangle {
        Layout.fillWidth: true
        height: 52
        radius: 12
        color: "#11141C"
        border.width: 1
        border.color: "#1F2430"
        visible: backend.brightness >= 0

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            Text {
                text: "Bright"
                color: "#FACC15"
                font.pixelSize: 11
                font.weight: Font.DemiBold
                Layout.preferredWidth: 48
            }

            Slider {
                Layout.fillWidth: true
                from: 5
                to: 100
                stepSize: 1
                value: backend.brightness >= 0 ? backend.brightness : 70
                onMoved: backend.changeBrightness(Math.round(value))
            }

            Text {
                text: backend.brightness + "%"
                color: "#CBD5E1"
                font.pixelSize: 11
                Layout.preferredWidth: 34
                horizontalAlignment: Text.AlignRight
            }
        }
    }

    // Quick action tiles
    GridLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        columns: 3
        rowSpacing: 8
        columnSpacing: 8

        Repeater {
            model: [
                { label: backend.stayAwake ? "Awake: ON" : "Stay Awake", active: backend.stayAwake, accent: "#FACC15", act: "awake" },
                { label: "Screenshot", active: false, accent: "#4ADE80", act: "shot" },
                { label: backend.autostart ? "Startup: ON" : "Auto Start", active: backend.autostart, accent: "#38BDF8", act: "startup" },
                { label: "Lock PC", active: false, accent: "#A78BFA", act: "lock" },
                { label: "Sleep", active: false, accent: "#60A5FA", act: "sleep" },
                { label: "Refresh", active: false, accent: "#94A3B8", act: "refresh" }
            ]
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 12
                color: modelData.active ? "#1E293B" : "#11141C"
                border.width: 1
                border.color: modelData.active ? modelData.accent : "#1F2430"

                Text {
                    anchors.centerIn: parent
                    text: modelData.label
                    color: modelData.active ? modelData.accent : "#E2E8F0"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (modelData.act === "awake") backend.toggleStayAwake();
                        else if (modelData.act === "shot") backend.captureScreenshot();
                        else if (modelData.act === "startup") backend.toggleAutostart();
                        else if (modelData.act === "lock") backend.runPower("lock");
                        else if (modelData.act === "sleep") backend.runPower("sleep");
                        else if (modelData.act === "refresh") backend.refreshExtras();
                    }
                }
            }
        }
    }
}
