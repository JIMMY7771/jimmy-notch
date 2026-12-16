import QtQuick

QtObject {
    id: root
    property string text: ""
    signal streamFinished()

    function reset() {
        text = "";
    }

    function push(chunk) {
        text += String(chunk).replace(/\r\n/g, "\n");
    }

    function finish() {
        streamFinished();
    }
}
