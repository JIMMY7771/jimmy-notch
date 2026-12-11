import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: monRoot
    property var hud: ({})
    property string shellOut: "PowerShell ready. Type a command below (e.g. ipconfig, Get-Date)."
    spacing: 8

    Connections {
        target: backend
        function onShellOutputReady(out) {
            monRoot.shellOut = out;
        }
    }

    // 4 compact stat cards
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Repeater {
            model: [
                { title: "CPU", val: (monRoot.hud.cpu || 0) + "%", sub: monRoot.hud.uptime || "", accent: "#38BDF8" },
                { title: "RAM", val: (monRoot.hud.ramPct || 0) + "%", sub: monRoot.hud.ramText || "", accent: "#A78BFA" },
                { title: "Disk", val: (monRoot.hud.diskPct || 0) + "%", sub: monRoot.hud.diskFree || "", accent: "#4ADE80" },
                { title: "Battery", val: monRoot.hud.hasBattery ? ((monRoot.hud.batteryPct || 0) + "%") : "AC", sub: monRoot.hud.plugged ? "Plugged" : "Battery", accent: "#FACC15" }
            ]
            delegate: Rectangle {
                required property var modelData
                Layout.fillWidth: true
                height: 66
                radius: 12
                color: "#11141C"
                border.width: 1
                border.color: "#1F2430"

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 2

                    Text { text: modelData.title; color: "#94A3B8"; font.pixelSize: 10 }
                    Text { text: modelData.val; color: modelData.accent; font.pixelSize: 16; font.weight: Font.Bold }
                    Text { text: modelData.sub; color: "#64748B"; font.pixelSize: 9; elide: Text.ElideRight; Layout.fillWidth: true }
                }
            }
        }
    }

    // Quick PowerShell output box
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 12
        color: "#090B10"
        border.width: 1
        border.color: "#1F2430"
        clip: true

        Flickable {
            anchors.fill: parent
            anchors.margins: 10
            contentHeight: termOut.implicitHeight
            clip: true

            Text {
                id: termOut
                width: parent.width
                text: monRoot.shellOut
                color: "#CBD5E1"
                font.family: "Consolas"
                font.pixelSize: 11
                wrapMode: Text.WrapAnywhere
            }
        }
    }

    // Quick command input
    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        TextField {
            id: cmdInput
            Layout.fillWidth: true
            height: 34
            placeholderText: "PS> Run quick PowerShell command..."
            color: "#F8FAFC"
            placeholderTextColor: "#64748B"
            font.family: "Consolas"
            font.pixelSize: 11
            background: Rectangle {
                radius: 10
                color: "#11141C"
                border.width: 1
                border.color: cmdInput.activeFocus ? "#4ADE80" : "#222733"
            }
            onAccepted: {
                var c = text.trim();
                if (!c) return;
                monRoot.shellOut = "PS> " + c + "\nRunning...";
                backend.runShell(c);
                text = "";
            }
        }
    }
}
