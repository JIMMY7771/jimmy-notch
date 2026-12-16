pragma Singleton
import QtQuick

QtObject {
    id: btRoot

    property bool _syncing: false

    property var defaultAdapter: QtObject {
        id: adapter
        property bool enabled: (typeof backend !== "undefined" && backend) ? backend.btEnabled : false
        property bool discovering: false
        onEnabledChanged: {
            if (!btRoot._syncing && typeof backend !== "undefined" && backend) {
                if (backend.btEnabled !== enabled) {
                    backend.setBtEnabled(enabled);
                }
            }
        }
    }

    property var adapters: [defaultAdapter]

    property var devices: QtObject {
        property var values: []
    }

    readonly property Connections _conn: Connections {
        target: (typeof backend !== "undefined" && backend) ? backend : null
        function onBtChanged() {
            btRoot._sync();
        }
    }

    property Component _devComp: Component {
        BluetoothDevice {}
    }

    function _sync() {
        if (typeof backend === "undefined" || !backend) return;
        _syncing = true;
        defaultAdapter.enabled = Boolean(backend.btEnabled);
        _syncing = false;
        try {
            var arr = JSON.parse(backend.btDevicesJson || "[]");
            var list = [];
            for (var i = 0; i < arr.length; i++) {
                var d = arr[i];
                var obj = _devComp.createObject(btRoot, {
                    name: String(d.name || "Bluetooth Device"),
                    address: String(d.address || ""),
                    icon: String(d.icon || "bluetooth"),
                    connected: Boolean(d.connected),
                    paired: Boolean(d.paired !== false),
                    bonded: Boolean(d.paired !== false),
                    trusted: true,
                    state: d.connected ? 1 : 0,
                    batteryAvailable: d.battery !== undefined && d.battery >= 0,
                    battery: (d.battery !== undefined && d.battery >= 0) ? (Number(d.battery) / 100.0) : 0
                });
                if (obj) list.push(obj);
            }
            devices.values = list;
        } catch (e) {}
    }

    Component.onCompleted: Qt.callLater(_sync)
}
