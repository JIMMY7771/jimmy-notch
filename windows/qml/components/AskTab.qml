import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: askRoot
    spacing: 8

    ListModel { id: chatModel }

    Connections {
        target: backend
        function onAiReplyReady(ok, reply) {
            chatModel.append({ role: ok ? "assistant" : "error", body: reply });
            chatList.positionViewAtEnd();
        }
    }

    function submitPrompt() {
        var txt = promptInput.text.trim();
        if (!txt || backend.aiBusy) return;
        chatModel.append({ role: "user", body: txt });
        promptInput.text = "";
        chatList.positionViewAtEnd();
        backend.sendAiPrompt(txt);
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 12
        color: "#0E1118"
        border.width: 1
        border.color: "#1F2430"
        clip: true

        ColumnLayout {
            anchors.centerIn: parent
            width: parent.width - 36
            visible: chatModel.count === 0
            spacing: 6

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: "Jimmy AI"
                color: "#F8FAFC"
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: "Ask anything, use /remember <fact> for SQLite memory, or /clear.\nConfig: " + backend.envPath
                color: "#64748B"
                font.pixelSize: 11
            }
        }

        ListView {
            id: chatList
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8
            model: chatModel
            clip: true

            delegate: Rectangle {
                id: bubble
                required property string role
                required property string body
                width: chatList.width
                height: msgTxt.implicitHeight + 14
                radius: 10
                color: bubble.role === "user" ? "#1E293B" : (bubble.role === "error" ? "#3B1821" : "#131722")
                border.width: 1
                border.color: bubble.role === "user" ? "#334155" : (bubble.role === "error" ? "#F87171" : "#1F2430")

                Text {
                    id: msgTxt
                    anchors.fill: parent
                    anchors.margins: 7
                    text: (bubble.role === "user" ? "You: " : "") + bubble.body
                    color: bubble.role === "error" ? "#FCA5A5" : "#E2E8F0"
                    font.pixelSize: 12
                    wrapMode: Text.WordWrap
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        TextField {
            id: promptInput
            Layout.fillWidth: true
            height: 36
            placeholderText: backend.aiBusy ? "Thinking..." : "Ask Jimmy anything..."
            color: "#F8FAFC"
            placeholderTextColor: "#64748B"
            font.pixelSize: 12
            background: Rectangle {
                radius: 10
                color: "#11141C"
                border.width: 1
                border.color: promptInput.activeFocus ? "#38BDF8" : "#222733"
            }
            onAccepted: askRoot.submitPrompt()
        }

        Rectangle {
            width: 68
            height: 36
            radius: 10
            color: backend.aiBusy ? "#334155" : "#38BDF8"

            Text {
                anchors.centerIn: parent
                text: backend.aiBusy ? "..." : "Send"
                color: "#08090D"
                font.pixelSize: 12
                font.weight: Font.Bold
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: askRoot.submitPrompt()
            }
        }
    }
}
