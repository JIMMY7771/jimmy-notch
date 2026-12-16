import QtQuick

QtObject {
    property int nodeId: 1
    property string name: "windows_default_sink"
    property string description: "Speaker"
    property string nickname: "Speaker"
    property bool isSink: true
    property bool isStream: false
    property bool ready: true
    property var properties: ({})
    property var audio: QtObject {
        property real volume: 0.5
        property bool muted: false
    }
}
