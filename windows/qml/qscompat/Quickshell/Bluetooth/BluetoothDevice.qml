import QtQuick

QtObject {
    id: dev
    property string name: ""
    property string address: ""
    property string icon: "bluetooth"
    property bool connected: false
    property bool paired: true
    property bool bonded: true
    property bool trusted: true
    property int state: 0
    property bool batteryAvailable: false
    property real battery: 0.0

    function connect() {
        if (typeof backend !== "undefined" && backend) backend.btConnectDevice(address, true);
    }

    function disconnect() {
        if (typeof backend !== "undefined" && backend) backend.btConnectDevice(address, false);
    }
}
