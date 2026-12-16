pragma Singleton
import QtQuick

QtObject {
    id: upRoot

    property bool onBattery: false
    property var displayDevice: QtObject {
        property bool isLaptopBattery: false
        property real percentage: 1.0
        property int state: 4
        property real timeToFull: 0
        property real timeToEmpty: 0
    }

    readonly property Connections _conn: Connections {
        target: (typeof backend !== "undefined" && backend) ? backend : null
        function onHudChanged() {
            upRoot._sync();
        }
    }

    function _sync() {
        if (typeof backend === "undefined" || !backend) return;
        try {
            var h = JSON.parse(backend.hudJson || "{}");
            var hasBat = Boolean(h.hasBattery);
            var plugged = h.plugged !== false;
            var pct = (typeof h.batteryPct === "number") ? Math.max(0, Math.min(100, h.batteryPct)) : 100;
            displayDevice.isLaptopBattery = hasBat;
            displayDevice.percentage = pct / 100.0;
            displayDevice.state = !hasBat ? 4 : (plugged ? (pct >= 100 ? 4 : 1) : 2);
            onBattery = hasBat && !plugged;
        } catch (e) {}
    }

    Component.onCompleted: Qt.callLater(_sync)
}
