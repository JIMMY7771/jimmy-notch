import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Bluetooth
import "../components"

// Control Hub: Controls (with Wi-Fi & Bluetooth device pickers) / Notifs / Timer.
// All persistent state lives in `shell`.
Item {
    id: root
    property var shell: null

    // ---------- tab state (0=Controls, 1=Notifs, 2=Timer, 3=Drop) ----------
    property int localTab: 0
    readonly property bool shellHasTab: root.shell !== null && root.shell !== undefined && root.shell.hubTab !== undefined
    readonly property int tab: {
        var t = shellHasTab ? root.shell.hubTab : localTab;
        return (t >= 0 && t <= 3) ? t : 0;
    }
    function setTab(i) {
        picker = "";
        wifiPassSsid = "";
        if (btAdapter && btAdapter.discovering) btAdapter.discovering = false;
        if (shellHasTab) root.shell.hubTab = i;
        else root.localTab = i;
        if (i === 3) root.refreshDrop();
    }

    // Phone Drop state
    readonly property string toolsScript: Quickshell.env("HOME") + "/.config/quickshell/jimmy/notch_tools.py"
    property bool dropRunning: false
    property string dropMode: "lan"
    property string dropUrl: ""
    property string dropTsUrl: ""
    property string dropQr: ""
    property var dropFiles: []
    property bool dropBusy: false
    readonly property var dropTransfer: (root.shell && root.shell.dropTransfer) ? root.shell.dropTransfer : null

    function _runDropCmd(args) {
        if (dropProc.running) return;
        root.dropBusy = true;
        dropProc.buf = "";
        dropProc.command = ["python3", root.toolsScript].concat(args);
        dropProc.running = true;
    }

    function refreshDrop() { _runDropCmd(["drop-status"]); }
    function toggleDrop() { _runDropCmd([root.dropRunning ? "drop-stop" : "drop-start"]); }
    function toggleDropMode() { _runDropCmd(["drop-mode", root.dropMode === "tailscale" ? "lan" : "tailscale"]); }
    function pickDropFile() {
        Quickshell.execDetached(["python3", root.toolsScript, "drop-pick"]);
        if (root.shell && root.shell.closeNotch) root.shell.closeNotch();
    }
    function clearDropFiles() { _runDropCmd(["drop-clear"]); }
    onTabChanged: if (tab === 3) refreshDrop()
    Component.onCompleted: if (tab === 3) refreshDrop()

    // "" | "wifi" | "bt"
    property string picker: ""
    readonly property var notifs: (root.shell && root.shell.notifHistory) ? root.shell.notifHistory : []

    function notifBrandIcon(item) {
        if (!item) return Qt.resolvedUrl("../assets/notifs/bell.png");
        var app = String(item.app || "").toLowerCase();
        var title = String(item.title || "").toLowerCase();
        var sub = String(item.sub || "").toLowerCase();
        var ic = String(item.icon || "").toLowerCase();
        var ctx = app + " " + title + " " + sub;
        var pap = "file:///usr/share/icons/Papirus/48x48/apps/";
        if (/\bwhatsapp\b/.test(ctx)) return pap + "whatsapp-desktop.svg";
        if (/\btelegram\b/.test(ctx)) return pap + "org.telegram.desktop.svg";
        if (ic === "gmail" || /\bgmail\b/.test(ctx)) return pap + "gmail-desktop.svg";
        if (/\binstagram\b/.test(ctx)) return pap + "instagram.svg";
        if (/\b(twitter|x\.com)\b/.test(ctx)) return pap + "twitter.svg";
        if (/\bdiscord\b/.test(ctx)) return pap + "com.discordapp.Discord.svg";
        if (/\bspotify\b/.test(ctx)) return pap + "com.spotify.Client.svg";
        if (/\bbrave\b/.test(ctx)) return pap + "brave-browser.svg";
        if (/\bfirefox\b/.test(ctx)) return pap + "firefox-bin.svg";
        if (/\bslack\b/.test(ctx)) return pap + "slack.svg";
        if (/\b(agy|antigravity)\b/.test(ctx)) return Qt.resolvedUrl("../assets/antigravity.png");
        if (/\b(opencode|oc\s*·)\b/.test(ctx)) return Qt.resolvedUrl("../assets/opencode.png");
        if (ic === "bedtime" || /\b(adhan|fajr|dhuhr|asr|maghrib|isha|pray)\b/.test(ctx)) return Qt.resolvedUrl("../assets/notifs/adhan-cover.png");
        if (ic === "headphones" || /\b(airpods|buds|headphone)\b/.test(ctx)) return Qt.resolvedUrl("../assets/notifs/airpods.png");
        if (ic === "bluetooth_connected" || /\bbluetooth\b/.test(ctx)) return Qt.resolvedUrl("../assets/notifs/bluetooth.png");
        if (ic === "bolt" || ic === "power" || /\bcharg/.test(ctx)) return Qt.resolvedUrl("../assets/notifs/charging.png");
        if (ic === "battery_alert") return Qt.resolvedUrl("../assets/notifs/battery-low.png");
        if (ic === "battery_5_bar") return Qt.resolvedUrl("../assets/notifs/battery-unplug.png");
        if (ic === "timer" || /\b(timer|focus)\b/.test(ctx)) return Qt.resolvedUrl("../assets/notifs/timer.png");
        if (ic === "call") return Qt.resolvedUrl("../assets/notifs/call.png");
        if (ic === "shield") return Qt.resolvedUrl("../assets/notifs/shield.png");
        if (ic === "warning" || ic === "error" || ic === "thermostat" || ic === "hard_drive") return Qt.resolvedUrl("../assets/notifs/warning.png");
        if (ic === "mail") return Qt.resolvedUrl("../assets/notifs/mail.png");
        if (ic === "chat_bubble" || ic === "message" || ic === "send") return pap + "whatsapp-desktop.svg";
        if (ic === "check_circle" || ic === "task_alt") return Qt.resolvedUrl("../assets/notifs/check.png");
        if (ic === "graphic_eq" || ic === "mic_off" || ic === "smart_toy") return Qt.resolvedUrl("../assets/notifs/voice.png");
        return Qt.resolvedUrl("../assets/notifs/bell.png");
    }
    readonly property bool needsTallView: (tab === 0 && picker !== "") || (tab === 1 && notifs.length > 0) || tab === 3
    readonly property bool inputFocused: wifiPassIn.activeFocus

    Process {
        id: dropProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { dropProc.buf += l; } }
        onExited: {
            root.dropBusy = false;
            try {
                var d = JSON.parse(dropProc.buf || "{}");
                if (d && d.ok) {
                    root.dropRunning = Boolean(d.running);
                    root.dropMode = String(d.mode || "lan");
                    root.dropUrl = String(d.url || "");
                    root.dropTsUrl = String(d.tsUrl || "");
                    root.dropQr = String(d.qr || "");
                    root.dropFiles = Array.isArray(d.files) ? d.files : [];
                }
            } catch (e) {}
        }
    }

    // ---------- shared clock (only ticks while visible) ----------
    property double now: Date.now()
    Timer {
        interval: root.tab === 2 ? 200 : 30000
        running: root.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: root.now = Date.now()
    }

    function pad2(n) { return (n < 10 ? "0" : "") + n; }
    function fmtCountdown(ms) {
        var s = Math.ceil(Math.max(0, ms) / 1000);
        var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), ss = s % 60;
        return h > 0 ? (h + ":" + pad2(m) + ":" + pad2(ss)) : (pad2(m) + ":" + pad2(ss));
    }
    function fmtStopwatch(ms) {
        ms = Math.max(0, ms);
        var s = Math.floor(ms / 1000), t = Math.floor((ms % 1000) / 100);
        var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), ss = s % 60;
        return (h > 0 ? h + ":" + pad2(m) : pad2(m)) + ":" + pad2(ss) + "." + t;
    }
    function relTime(ts) {
        var d = Math.max(0, root.now - (ts || 0)) / 1000;
        if (d < 60) return "now";
        if (d < 3600) return Math.floor(d / 60) + "m";
        if (d < 86400) return Math.floor(d / 3600) + "h";
        return Math.floor(d / 86400) + "d";
    }
    function toast(title, sub, icon, accent) {
        if (root.shell && root.shell.triggerPeek) root.shell.triggerPeek(title, sub, icon, accent, "");
    }

    component Icon: Text {
        font.family: "Material Symbols Rounded"
        font.pixelSize: 16
        color: "#F5F5F7"
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }

    component PillButton: WaterGlass {
        id: pb
        property string icon: ""
        property string label: ""
        property color tint: "#ffffff"
        signal clicked()
        implicitWidth: pbRow.implicitWidth + 14
        implicitHeight: 22
        radius: height / 2
        borderless: true
        tintColor: pb.tint
        hovered: pbHov.hovered
        baseAlpha: 0.07; hoverAlpha: 0.14
        HoverHandler { id: pbHov }
        Row {
            id: pbRow
            anchors.centerIn: parent
            spacing: 4
            Icon { visible: pb.icon !== ""; text: pb.icon; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter; color: Qt.rgba(1, 1, 1, 0.9) }
            Text {
                visible: pb.label !== ""
                text: pb.label
                anchors.verticalCenter: parent.verticalCenter
                color: Qt.rgba(1, 1, 1, 0.88)
                font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
            }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pb.clicked() }
    }

    // ============================================================
    // Wi-Fi (nmcli) — state + interactive network picker
    // ============================================================
    property bool wifiOn: false
    property string wifiSsid: ""
    property var wifiNets: []
    property var wifiSaved: ({})
    property bool wifiScanning: false
    property string wifiBusySsid: ""
    property string wifiPassSsid: ""

    function wifiSignalIcon(sig) {
        if (sig >= 75) return "wifi";
        if (sig >= 50) return "network_wifi_3_bar";
        if (sig >= 25) return "network_wifi_2_bar";
        return "network_wifi_1_bar";
    }

    function refreshWifi() {
        if (!wifiStateProc.running) wifiStateProc.running = true;
        if (!wifiSsidProc.running) wifiSsidProc.running = true;
    }

    function toggleWifi() {
        if (wifiToggleProc.running) return;
        var target = !root.wifiOn;
        root.wifiOn = target;
        if (!target) { root.wifiSsid = ""; root.wifiNets = []; root.wifiPassSsid = ""; }
        wifiToggleProc.command = ["nmcli", "radio", "wifi", target ? "on" : "off"];
        wifiToggleProc.running = true;
    }

    function loadWifiList(rescan) {
        if (wifiListProc.running) return;
        root.wifiScanning = true;
        var flag = rescan ? "yes" : "no";
        wifiListProc.command = ["sh", "-c",
            "nmcli -t -f NAME,TYPE con show 2>/dev/null | awk -F: '$2==\"802-11-wireless\"{print \"S:\" $1}'; "
            + "nmcli -t -f ACTIVE,SIGNAL,SECURITY,SSID dev wifi list --rescan " + flag + " 2>/dev/null | sed 's/^/N:/'"];
        wifiListProc.running = true;
    }

    function connectWifi(ssid, password) {
        if (!ssid || wifiActProc.running) return;
        root.wifiBusySsid = ssid;
        root.wifiPassSsid = "";
        wifiActProc.actionKind = "connect";
        wifiActProc.targetSsid = ssid;
        if (password && password.length > 0) {
            wifiActProc.command = ["nmcli", "dev", "wifi", "connect", ssid, "password", password];
        } else {
            wifiActProc.command = ["nmcli", "dev", "wifi", "connect", ssid];
        }
        wifiActProc.running = true;
    }

    function disconnectWifi(ssid) {
        if (!ssid || wifiActProc.running) return;
        root.wifiBusySsid = ssid;
        wifiActProc.actionKind = "disconnect";
        wifiActProc.targetSsid = ssid;
        wifiActProc.command = ["nmcli", "con", "down", ssid];
        wifiActProc.running = true;
    }

    function openWifiPicker() {
        root.picker = "wifi";
        root.wifiPassSsid = "";
        if (root.wifiOn) loadWifiList(false);
    }

    Process {
        id: wifiStateProc
        command: ["nmcli", "radio", "wifi"]
        stdout: StdioCollector { onStreamFinished: root.wifiOn = this.text.trim() === "enabled" }
    }
    Process {
        id: wifiSsidProc
        command: ["sh", "-c", "nmcli -t -f ACTIVE,SSID dev wifi list --rescan no 2>/dev/null | grep '^yes' | head -n1 | cut -d: -f2-"]
        stdout: StdioCollector { onStreamFinished: root.wifiSsid = this.text.trim() }
    }
    Process {
        id: wifiToggleProc
        onExited: {
            root.refreshWifi();
            if (root.picker === "wifi" && root.wifiOn) wifiReloadDelay.restart();
        }
    }
    Timer { id: wifiReloadDelay; interval: 900; repeat: false; onTriggered: if (root.visible && root.picker === "wifi" && root.wifiOn) root.loadWifiList(true) }

    Process {
        id: wifiListProc
        stdout: StdioCollector {
            onStreamFinished: {
                root.wifiScanning = false;
                var lines = this.text.split("\n");
                var saved = {};
                var bySsid = {};
                for (var i = 0; i < lines.length; i++) {
                    var ln = lines[i];
                    if (!ln) continue;
                    if (ln.indexOf("S:") === 0) {
                        saved[ln.substring(2)] = true;
                    } else if (ln.indexOf("N:") === 0) {
                        var rest = ln.substring(2);
                        var p1 = rest.indexOf(":");
                        if (p1 < 0) continue;
                        var p2 = rest.indexOf(":", p1 + 1);
                        if (p2 < 0) continue;
                        var p3 = rest.indexOf(":", p2 + 1);
                        if (p3 < 0) continue;
                        var active = rest.substring(0, p1) === "yes";
                        var sig = parseInt(rest.substring(p1 + 1, p2), 10) || 0;
                        var sec = rest.substring(p2 + 1, p3);
                        var ssid = rest.substring(p3 + 1).replace(/\\:/g, ":").trim();
                        if (!ssid) continue;
                        var prev = bySsid[ssid];
                        if (!prev || active || (!prev.active && sig > prev.signal)) {
                            bySsid[ssid] = { ssid: ssid, active: active, signal: sig, secured: sec !== "" && sec !== "--", saved: Boolean(saved[ssid]) };
                        }
                    }
                }
                var out = [];
                var keys = Object.keys(bySsid);
                for (var k = 0; k < keys.length; k++) {
                    var item = bySsid[keys[k]];
                    item.saved = Boolean(saved[item.ssid]);
                    out.push(item);
                }
                out.sort(function(a, b) {
                    if (a.active !== b.active) return a.active ? -1 : 1;
                    if (a.saved !== b.saved) return a.saved ? -1 : 1;
                    return b.signal - a.signal;
                });
                root.wifiSaved = saved;
                root.wifiNets = out;
            }
        }
        onExited: root.wifiScanning = false
    }

    Process {
        id: wifiActProc
        property string actionKind: ""
        property string targetSsid: ""
        onExited: code => {
            var ssid = targetSsid;
            var kind = actionKind;
            root.wifiBusySsid = "";
            root.refreshWifi();
            if (root.picker === "wifi") root.loadWifiList(false);
            if (code === 0) {
                root.toast("Wi-Fi", kind === "disconnect" ? ("Disconnected " + ssid) : ("Connected to " + ssid), "wifi", "#0A84FF");
            } else if (kind === "connect") {
                root.toast("Wi-Fi", "Failed to connect " + ssid, "wifi_off", "#FF453A");
            }
        }
    }

    Timer {
        interval: 5000
        running: root.visible && root.tab === 0 && root.picker === ""
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshWifi()
    }

    // ============================================================
    // Bluetooth (Quickshell.Bluetooth) — toggle + device picker
    // ============================================================
    readonly property var btAdapter: Bluetooth.defaultAdapter
    readonly property bool btOn: btAdapter ? btAdapter.enabled : false
    readonly property bool btScanning: btAdapter ? btAdapter.discovering : false
    readonly property var btAllDevices: {
        var list = (Bluetooth.devices && Bluetooth.devices.values) ? Bluetooth.devices.values : [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var d = list[i];
            if (!d) continue;
            // Show connected, paired/bonded, or named discovered devices
            if (d.connected || d.bonded || d.paired || (d.name && d.name.trim().length > 0)) out.push(d);
        }
        out.sort(function(a, b) {
            if (Boolean(a.connected) !== Boolean(b.connected)) return a.connected ? -1 : 1;
            var ap = Boolean(a.bonded || a.paired), bp = Boolean(b.bonded || b.paired);
            if (ap !== bp) return ap ? -1 : 1;
            return String(a.name || a.address || "").localeCompare(String(b.name || b.address || ""));
        });
        return out;
    }
    readonly property var btConnected: {
        var out = [];
        for (var i = 0; i < btAllDevices.length; i++) if (btAllDevices[i].connected) out.push(btAllDevices[i]);
        return out;
    }
    readonly property string btSub: !btAdapter ? "Unavailable"
        : (!btOn ? "Off"
        : (btConnected.length === 0 ? "On"
        : (btConnected.length === 1 ? (btConnected[0].name || "1 device") : btConnected.length + " devices")))

    function btDeviceIcon(dev) {
        var ic = String((dev && dev.icon) || "").toLowerCase();
        var nm = String((dev && dev.name) || "").toLowerCase();
        if (ic.indexOf("head") >= 0 || /airpods|buds|pod|head|ear|sony|bose|beat/.test(nm)) return "headphones";
        if (ic.indexOf("audio") >= 0 || /speaker|charge|jbl|boom|flip|sound/.test(nm)) return "speaker";
        if (ic.indexOf("keyboard") >= 0) return "keyboard";
        if (ic.indexOf("mouse") >= 0) return "mouse";
        if (ic.indexOf("phone") >= 0) return "smartphone";
        return "bluetooth";
    }

    function openBtPicker() {
        root.picker = "bt";
    }

    function closePicker() {
        if (btAdapter && btAdapter.discovering) btAdapter.discovering = false;
        root.wifiPassSsid = "";
        root.picker = "";
    }

    onVisibleChanged: {
        if (visible) {
            root.now = Date.now();
            if (root.tab === 3) root.refreshDrop();
        } else if (btAdapter && btAdapter.discovering) btAdapter.discovering = false;
    }
    Component.onDestruction: {
        if (btAdapter && btAdapter.discovering) btAdapter.discovering = false;
    }

    // ============================================================
    // LAYOUT
    // ============================================================
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.topMargin: 2
        anchors.bottomMargin: 6
        spacing: 8
        clip: true

        // ---------- slim borderless top tab bar ----------
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.minimumHeight: 24
            Layout.preferredHeight: 24
            Layout.maximumHeight: 24
            spacing: 4

            Repeater {
                model: [
                    { icon: "tune", label: "Controls" },
                    { icon: "notifications", label: "Notifs" },
                    { icon: "timer", label: "Timer" },
                    { icon: "smartphone", label: "Drop" }
                ]
                delegate: Rectangle {
                    id: seg
                    required property var modelData
                    required property int index
                    readonly property bool sel: root.tab === index
                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 11
                    color: sel ? Qt.rgba(1, 1, 1, 0.13) : (segHov.hovered ? Qt.rgba(1, 1, 1, 0.06) : "transparent")
                    Behavior on color { ColorAnimation { duration: 140 } }
                    HoverHandler { id: segHov }
                    Row {
                        anchors.centerIn: parent; spacing: 4
                        Icon {
                            text: seg.modelData.icon; font.pixelSize: 12
                            anchors.verticalCenter: parent.verticalCenter
                            color: seg.sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.48)
                        }
                        Text {
                            text: seg.modelData.label
                            anchors.verticalCenter: parent.verticalCenter
                            color: seg.sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.48)
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: seg.sel ? Font.DemiBold : Font.Medium
                        }
                        Rectangle {
                            visible: seg.index === 1 && root.notifs.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            height: 13; width: Math.max(13, badgeTxt.implicitWidth + 7); radius: 6.5
                            color: "#FF453A"
                            Text {
                                id: badgeTxt
                                anchors.centerIn: parent
                                text: root.notifs.length > 9 ? "9+" : String(root.notifs.length)
                                color: "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 8; font.weight: Font.Bold
                            }
                        }
                    }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.setTab(seg.index) }
                }
            }
        }

        // ---------- pages ----------
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            // ===================== 0a) DROPPY MONOCHROME CONTROLS SQUIRCLES =====================
            RowLayout {
                anchors.fill: parent
                visible: root.tab === 0 && root.picker === ""
                spacing: 6

                Repeater {
                    model: [
                        { key: "wifi", label: "Wi-Fi", hasPicker: true },
                        { key: "bt", label: "Bluetooth", hasPicker: true },
                        { key: "dnd", label: "Focus", hasPicker: false },
                        { key: "awake", label: "Awake", hasPicker: false },
                        { key: "autohide", label: "Auto-Hide", hasPicker: false }
                    ]
                    delegate: Rectangle {
                        id: tile
                        required property var modelData
                        readonly property bool on: modelData.key === "wifi" ? root.wifiOn
                            : (modelData.key === "bt" ? root.btOn
                            : (modelData.key === "dnd" ? (root.shell ? !!root.shell.dnd : false)
                            : (modelData.key === "autohide" ? (root.shell ? !!root.shell.autoHide : false)
                            : (root.shell ? !!root.shell.stayAwake : false))))
                        readonly property string icon: modelData.key === "wifi" ? (on ? "wifi" : "wifi_off")
                            : (modelData.key === "bt" ? (on ? (root.btConnected.length > 0 ? "bluetooth_connected" : "bluetooth") : "bluetooth_disabled")
                            : (modelData.key === "dnd" ? (on ? "do_not_disturb_on" : "do_not_disturb_off")
                            : (modelData.key === "autohide" ? (on ? "vertical_align_top" : "visibility")
                            : (on ? "coffee" : "bedtime"))))
                        readonly property string sub: modelData.key === "wifi" ? (on ? (root.wifiSsid || "On") : "Off")
                            : (modelData.key === "bt" ? root.btSub
                            : (on ? "On" : "Off"))
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 18
                        color: tileHov.hovered ? "#1B1B1E" : "#121214"
                        Behavior on color { ColorAnimation { duration: 140 } }
                        HoverHandler { id: tileHov }

                        // Body click: opens device picker for Wi-Fi / BT, toggles Focus / Stay Awake
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (tile.modelData.key === "wifi") root.openWifiPicker();
                                else if (tile.modelData.key === "bt") root.openBtPicker();
                                else if (tile.modelData.key === "dnd") { if (root.shell && root.shell.setDnd) root.shell.setDnd(!root.shell.dnd); }
                                else if (tile.modelData.key === "autohide") { if (root.shell && root.shell.setAutoHide) root.shell.setAutoHide(!root.shell.autoHide); }
                                else if (root.shell && root.shell.setStayAwake) root.shell.setStayAwake(!root.shell.stayAwake);
                            }
                        }

                        // Subtle picker chevron on Wi-Fi & BT
                        Icon {
                            visible: tile.modelData.hasPicker
                            anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 10
                            text: "chevron_right"; font.pixelSize: 15
                            color: tileHov.hovered ? Qt.rgba(1, 1, 1, 0.72) : Qt.rgba(1, 1, 1, 0.22)
                            Behavior on color { ColorAnimation { duration: 140 } }
                        }

                        // Balanced centered Droppy layout: Monochrome circle badge + compact title/sub
                        Column {
                            anchors.centerIn: parent
                            width: parent.width - 14
                            spacing: 9

                            Rectangle {
                                id: tileIcon
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 40; height: 40; radius: 20
                                color: tile.on ? "#0A84FF" : (iconHov.hovered ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(1, 1, 1, 0.09))
                                Behavior on color { ColorAnimation { duration: 160 } }
                                HoverHandler { id: iconHov }
                                Icon {
                                    anchors.centerIn: parent
                                    text: tile.icon; font.pixelSize: 20
                                    color: tile.on ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.62)
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (tile.modelData.key === "wifi") root.toggleWifi();
                                        else if (tile.modelData.key === "bt") { if (root.btAdapter) root.btAdapter.enabled = !root.btAdapter.enabled; }
                                        else if (tile.modelData.key === "dnd") { if (root.shell && root.shell.setDnd) root.shell.setDnd(!root.shell.dnd); }
                                        else if (tile.modelData.key === "autohide") { if (root.shell && root.shell.setAutoHide) root.shell.setAutoHide(!root.shell.autoHide); }
                                        else if (root.shell && root.shell.setStayAwake) root.shell.setStayAwake(!root.shell.stayAwake);
                                    }
                                }
                            }

                            Column {
                                width: parent.width
                                spacing: 1
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: tile.modelData.label
                                    color: "#F5F5F7"; elide: Text.ElideRight
                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                                }
                                Text {
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    text: tile.sub
                                    color: tile.on ? Qt.rgba(1, 1, 1, 0.62) : Qt.rgba(1, 1, 1, 0.36)
                                    elide: Text.ElideRight
                                    font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Medium
                                }
                            }
                        }
                    }
                }
            }

            // ===================== 0b) WI-FI PICKER =====================
            ColumnLayout {
                anchors.fill: parent
                visible: root.tab === 0 && root.picker === "wifi"
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    PillButton { icon: "arrow_back"; onClicked: root.closePicker() }
                    Text {
                        Layout.fillWidth: true
                        text: root.wifiBusySsid ? ("Connecting " + root.wifiBusySsid + "…") : (root.wifiScanning ? "Scanning Wi-Fi…" : "Wi-Fi Networks")
                        color: "#F5F5F7"; elide: Text.ElideRight
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                    }
                    PillButton {
                        visible: root.wifiOn
                        icon: "refresh"; label: root.wifiScanning ? "…" : "Scan"
                        enabled: !root.wifiScanning
                        onClicked: root.loadWifiList(true)
                    }
                    PillButton {
                        label: root.wifiOn ? "On" : "Off"
                        tint: root.wifiOn ? "#0A84FF" : "#ffffff"
                        baseAlpha: root.wifiOn ? 0.28 : 0.07
                        onClicked: root.toggleWifi()
                    }
                }

                // Inline password prompt for unsaved secured networks
                Rectangle {
                    visible: root.wifiPassSsid !== ""
                    Layout.fillWidth: true
                    Layout.preferredHeight: 28
                    radius: 12
                    color: Qt.rgba(1, 1, 1, 0.08)
                    border.width: 1; border.color: Qt.rgba(0.04, 0.52, 1, 0.55)

                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 4
                        spacing: 6
                        Icon { text: "lock"; font.pixelSize: 13; color: "#64D2FF" }
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: wifiPassIn.text.length === 0
                                text: "Password for " + root.wifiPassSsid
                                color: Qt.rgba(1, 1, 1, 0.42)
                                font.family: "SF Pro Text"; font.pixelSize: 10
                            }
                            TextInput {
                                id: wifiPassIn
                                anchors.fill: parent
                                verticalAlignment: TextInput.AlignVCenter
                                echoMode: TextInput.Password
                                color: "#FFFFFF"
                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                                Keys.onReturnPressed: {
                                    var pw = text; text = ""; focus = false;
                                    root.connectWifi(root.wifiPassSsid, pw);
                                }
                                Keys.onEnterPressed: {
                                    var pw = text; text = ""; focus = false;
                                    root.connectWifi(root.wifiPassSsid, pw);
                                }
                                Keys.onEscapePressed: { text = ""; focus = false; root.wifiPassSsid = ""; }
                            }
                        }
                        PillButton {
                            label: "Join"; tint: "#0A84FF"; baseAlpha: 0.25
                            onClicked: {
                                var pw = wifiPassIn.text; wifiPassIn.text = ""; wifiPassIn.focus = false;
                                root.connectWifi(root.wifiPassSsid, pw);
                            }
                        }
                        PillButton {
                            icon: "close"
                            onClicked: { wifiPassIn.text = ""; wifiPassIn.focus = false; root.wifiPassSsid = ""; }
                        }
                    }
                }

                ListView {
                    id: wifiList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: root.wifiOn && root.wifiNets.length > 0
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.wifiNets
                    delegate: WaterGlass {
                        id: wRow
                        required property var modelData
                        readonly property bool busy: root.wifiBusySsid === modelData.ssid
                        width: wifiList.width
                        height: 30
                        radius: 11
                        borderless: true
                        hovered: wHov.hovered
                        tintColor: modelData.active ? "#0A84FF" : "#ffffff"
                        baseAlpha: modelData.active ? 0.14 : 0.045
                        hoverAlpha: modelData.active ? 0.20 : 0.10
                        HoverHandler { id: wHov }

                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 10
                            spacing: 8
                            Icon {
                                text: root.wifiSignalIcon(wRow.modelData.signal)
                                font.pixelSize: 15
                                color: wRow.modelData.active ? "#64D2FF" : Qt.rgba(1, 1, 1, 0.72)
                            }
                            Text {
                                Layout.fillWidth: true
                                text: wRow.modelData.ssid
                                color: "#F5F5F7"; elide: Text.ElideRight; maximumLineCount: 1
                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: wRow.modelData.active ? Font.DemiBold : Font.Medium
                            }
                            Text {
                                visible: wRow.busy || wRow.modelData.active || wRow.modelData.saved
                                text: wRow.busy ? "…" : (wRow.modelData.active ? "Connected" : "Saved")
                                color: wRow.modelData.active ? "#64D2FF" : Qt.rgba(1, 1, 1, 0.42)
                                font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.DemiBold
                            }
                            Icon {
                                visible: wRow.modelData.secured && !wRow.modelData.active
                                text: "lock"; font.pixelSize: 12; color: Qt.rgba(1, 1, 1, 0.4)
                            }
                            Icon {
                                visible: wRow.modelData.active
                                text: "check_circle"; font.pixelSize: 14; color: "#0A84FF"
                            }
                        }

                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (wRow.modelData.active) {
                                    root.disconnectWifi(wRow.modelData.ssid);
                                } else if (wRow.modelData.saved || !wRow.modelData.secured) {
                                    root.connectWifi(wRow.modelData.ssid, "");
                                } else {
                                    root.wifiPassSsid = wRow.modelData.ssid;
                                    wifiPassIn.text = "";
                                    wifiPassIn.forceActiveFocus();
                                }
                            }
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    visible: !root.wifiOn || root.wifiNets.length === 0
                    Text {
                        anchors.centerIn: parent
                        text: !root.wifiOn ? "Wi-Fi is turned off" : (root.wifiScanning ? "Scanning networks…" : "No networks found")
                        color: Qt.rgba(1, 1, 1, 0.45)
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                    }
                }
            }

            // ===================== 0c) BLUETOOTH PICKER =====================
            ColumnLayout {
                anchors.fill: parent
                visible: root.tab === 0 && root.picker === "bt"
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    PillButton { icon: "arrow_back"; onClicked: root.closePicker() }
                    Text {
                        Layout.fillWidth: true
                        text: root.btScanning ? "Scanning Bluetooth…" : "Bluetooth Devices"
                        color: "#F5F5F7"; elide: Text.ElideRight
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                    }
                    PillButton {
                        visible: root.btOn && root.btAdapter !== null
                        icon: root.btScanning ? "stop" : "bluetooth_searching"
                        label: root.btScanning ? "Stop" : "Scan"
                        tint: root.btScanning ? "#0A84FF" : "#ffffff"
                        baseAlpha: root.btScanning ? 0.24 : 0.07
                        onClicked: if (root.btAdapter) root.btAdapter.discovering = !root.btAdapter.discovering
                    }
                    PillButton {
                        visible: root.btAdapter !== null
                        label: root.btOn ? "On" : "Off"
                        tint: root.btOn ? "#0A84FF" : "#ffffff"
                        baseAlpha: root.btOn ? 0.28 : 0.07
                        onClicked: if (root.btAdapter) root.btAdapter.enabled = !root.btAdapter.enabled
                    }
                }

                ListView {
                    id: btList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: root.btOn && root.btAllDevices.length > 0
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.btAllDevices
                    delegate: WaterGlass {
                        id: bRow
                        required property var modelData
                        readonly property bool isConn: Boolean(modelData && modelData.connected)
                        readonly property bool isBusy: Boolean(modelData && (modelData.state === BluetoothDeviceState.Connecting || modelData.state === BluetoothDeviceState.Disconnecting))
                        readonly property int batPct: (modelData && modelData.batteryAvailable) ? Math.round(modelData.battery * 100) : -1
                        width: btList.width
                        height: 32
                        radius: 11
                        borderless: true
                        hovered: bHov.hovered
                        tintColor: isConn ? "#0A84FF" : "#ffffff"
                        baseAlpha: isConn ? 0.14 : 0.045
                        hoverAlpha: isConn ? 0.20 : 0.10
                        HoverHandler { id: bHov }

                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 8; anchors.rightMargin: 10
                            spacing: 8
                            Rectangle {
                                Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11
                                color: bRow.isConn ? "#0A84FF" : Qt.rgba(1, 1, 1, 0.10)
                                Icon { anchors.centerIn: parent; text: root.btDeviceIcon(bRow.modelData); font.pixelSize: 13; color: "#FFFFFF" }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: (bRow.modelData && bRow.modelData.name) ? bRow.modelData.name : (bRow.modelData ? bRow.modelData.address : "Device")
                                color: "#F5F5F7"; elide: Text.ElideRight; maximumLineCount: 1
                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: bRow.isConn ? Font.DemiBold : Font.Medium
                            }
                            Text {
                                text: bRow.isBusy ? "…"
                                    : (bRow.isConn ? (bRow.batPct >= 0 ? ("Connected · " + bRow.batPct + "%") : "Connected")
                                    : ((bRow.modelData && (bRow.modelData.bonded || bRow.modelData.paired)) ? "Paired" : "Available"))
                                color: bRow.isConn ? "#64D2FF" : Qt.rgba(1, 1, 1, 0.45)
                                font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.DemiBold
                            }
                        }

                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            enabled: !bRow.isBusy
                            onClicked: {
                                if (!bRow.modelData) return;
                                bRow.modelData.connected = !bRow.modelData.connected;
                            }
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    visible: !root.btOn || root.btAllDevices.length === 0
                    Text {
                        anchors.centerIn: parent
                        text: !root.btAdapter ? "No Bluetooth adapter" : (!root.btOn ? "Bluetooth is turned off" : (root.btScanning ? "Searching for devices…" : "No paired devices"))
                        color: Qt.rgba(1, 1, 1, 0.45)
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                    }
                }
            }

            // ===================== 1) NOTIFICATIONS =====================
            ColumnLayout {
                anchors.fill: parent
                visible: root.tab === 1
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    visible: root.notifs.length > 0
                    Text {
                        Layout.fillWidth: true
                        text: root.notifs.length + (root.notifs.length === 1 ? " notification" : " notifications")
                        color: Qt.rgba(1, 1, 1, 0.55)
                        font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                    }
                    PillButton {
                        icon: "clear_all"; label: "Clear all"
                        onClicked: if (root.shell && root.shell.clearNotifHistory) root.shell.clearNotifHistory()
                    }
                }

                ListView {
                    id: notifList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: root.notifs.length > 0
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.notifs
                    delegate: WaterGlass {
                        id: nRow
                        required property var modelData
                        required property int index
                        readonly property color acc: modelData.accent || "#0A84FF"
                        width: notifList.width
                        height: 34
                        radius: 12
                        borderless: true
                        hovered: nHov.hovered
                        baseAlpha: 0.045; hoverAlpha: 0.10
                        HoverHandler { id: nHov }

                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 7; anchors.rightMargin: 10
                            spacing: 9
                            Item {
                                id: nAvatarBox
                                Layout.preferredWidth: 24; Layout.preferredHeight: 24
                                Layout.alignment: Qt.AlignVCenter
                                readonly property string rawPhoto: String(nRow.modelData.image || "")
                                readonly property bool hasPhoto: rawPhoto.length > 0 && nPhoto.status === Image.Ready

                                ClippingRectangle {
                                    anchors.fill: parent
                                    radius: 12
                                    visible: nAvatarBox.hasPhoto
                                    color: "transparent"
                                    Image {
                                        id: nPhoto
                                        anchors.fill: parent
                                        source: nAvatarBox.rawPhoto
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true; mipmap: true; smooth: true
                                        sourceSize: Qt.size(48, 48)
                                    }
                                }

                                Image {
                                    anchors.centerIn: parent
                                    width: 22; height: 22
                                    visible: !parent.hasPhoto
                                    source: root.notifBrandIcon(nRow.modelData)
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true; mipmap: true; smooth: true
                                    sourceSize: Qt.size(48, 48)
                                    onStatusChanged: if (status === Image.Error) source = Qt.resolvedUrl("../assets/notifs/bell.png")
                                }

                                // Tiny platform badge on bottom-right when showing a contact photo
                                Image {
                                    visible: parent.hasPhoto
                                    width: 11; height: 11
                                    anchors.right: parent.right; anchors.bottom: parent.bottom
                                    anchors.rightMargin: -1; anchors.bottomMargin: -1
                                    source: root.notifBrandIcon(nRow.modelData)
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true; mipmap: true; smooth: true
                                    sourceSize: Qt.size(24, 24)
                                    onStatusChanged: if (status === Image.Error) source = Qt.resolvedUrl("../assets/notifs/bell.png")
                                }
                            }
                            Column {
                                Layout.fillWidth: true
                                spacing: 0
                                Text {
                                    width: parent.width
                                    text: nRow.modelData.title || nRow.modelData.app || "Notification"
                                    color: "#F5F5F7"; elide: Text.ElideRight; maximumLineCount: 1
                                    font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                                }
                                Text {
                                    width: parent.width
                                    visible: text !== ""
                                    text: String(nRow.modelData.sub || "").replace(/\s+/g, " ")
                                    color: Qt.rgba(1, 1, 1, 0.55); elide: Text.ElideRight; maximumLineCount: 1
                                    font.family: "SF Pro Text"; font.pixelSize: 10
                                }
                            }
                            Text {
                                text: nHov.hovered ? "" : root.relTime(nRow.modelData.ts)
                                color: Qt.rgba(1, 1, 1, 0.4)
                                font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Medium
                                visible: !nHov.hovered
                            }
                            Icon { visible: nHov.hovered; text: "close"; font.pixelSize: 14; color: Qt.rgba(1, 1, 1, 0.6) }
                        }
                        MouseArea {
                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                            onClicked: if (root.shell && root.shell.removeNotif) root.shell.removeNotif(nRow.index)
                        }
                    }
                }

                Column {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    visible: root.notifs.length === 0
                    Item { width: 1; height: Math.max(0, (parent.height - emptyN.implicitHeight) / 2) }
                    Column {
                        id: emptyN
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 4
                        Icon { anchors.horizontalCenter: parent.horizontalCenter; text: "notifications_paused"; font.pixelSize: 24; color: Qt.rgba(1, 1, 1, 0.3) }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "No Notifications"
                            color: Qt.rgba(1, 1, 1, 0.45)
                            font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Medium
                        }
                    }
                }
            }

            // ===================== 2) TIMER + STOPWATCH =====================
            RowLayout {
                anchors.fill: parent
                visible: root.tab === 2
                spacing: 8

                // ---- Countdown ----
                WaterGlass {
                    id: cdCard
                    readonly property double endMs: root.shell ? (root.shell.timerEndMs || 0) : 0
                    readonly property double totalMs: root.shell ? (root.shell.timerTotalMs || 0) : 0
                    readonly property bool cdActive: endMs > 0
                    readonly property double remain: cdActive ? Math.max(0, endMs - root.now) : 0
                    readonly property real prog: cdActive && totalMs > 0 ? Math.max(0, Math.min(1, remain / totalMs)) : 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 16
                    borderless: true
                    baseAlpha: 0.045

                    RowLayout {
                        anchors.fill: parent; anchors.margins: 10
                        spacing: 10

                        Item {
                            id: ring
                            readonly property real d: Math.min(66, Math.min(parent.height, 66))
                            Layout.preferredWidth: d; Layout.preferredHeight: d
                            Layout.alignment: Qt.AlignVCenter
                            Shape {
                                anchors.fill: parent
                                preferredRendererType: Shape.CurveRenderer; antialiasing: true
                                ShapePath {
                                    fillColor: "transparent"; strokeColor: Qt.rgba(1, 1, 1, 0.12)
                                    strokeWidth: 4; capStyle: ShapePath.RoundCap
                                    PathAngleArc { centerX: ring.d / 2; centerY: ring.d / 2; radiusX: ring.d / 2 - 3; radiusY: ring.d / 2 - 3; startAngle: -90; sweepAngle: 360 }
                                }
                                ShapePath {
                                    fillColor: "transparent"; strokeColor: "#FF9F0A"
                                    strokeWidth: cdCard.prog > 0 ? 4 : 0; capStyle: ShapePath.RoundCap
                                    PathAngleArc { centerX: ring.d / 2; centerY: ring.d / 2; radiusX: ring.d / 2 - 3; radiusY: ring.d / 2 - 3; startAngle: -90; sweepAngle: 360 * cdCard.prog }
                                }
                            }
                            Text {
                                anchors.centerIn: parent
                                text: cdCard.cdActive ? root.fmtCountdown(cdCard.remain) : "--:--"
                                color: cdCard.cdActive ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.45)
                                font.family: "SF Pro Display"; font.pixelSize: text.length > 5 ? 11 : 14; font.weight: Font.DemiBold
                                font.features: ({ "tnum": 1 })
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 6
                            Text {
                                text: "Timer"
                                color: Qt.rgba(1, 1, 1, 0.55)
                                font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                            }
                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2; rowSpacing: 4; columnSpacing: 4
                                Repeater {
                                    model: [1, 5, 10, 25]
                                    delegate: Rectangle {
                                        id: chip
                                        required property int modelData
                                        Layout.fillWidth: true; Layout.preferredHeight: 20; radius: 10
                                        color: chipHov.hovered ? Qt.rgba(1, 0.62, 0.04, 0.28) : Qt.rgba(1, 1, 1, 0.08)
                                        Behavior on color { ColorAnimation { duration: 120 } }
                                        HoverHandler { id: chipHov }
                                        Text {
                                            anchors.centerIn: parent
                                            text: chip.modelData + "m"
                                            color: chipHov.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.82)
                                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                                        }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: { if (root.shell && root.shell.startTimer) { root.shell.startTimer(chip.modelData * 60); root.now = Date.now(); } }
                                        }
                                    }
                                }
                            }
                            PillButton {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 20
                                icon: "close"; label: "Cancel"; tint: "#FF453A"
                                enabled: cdCard.cdActive
                                opacity: cdCard.cdActive ? 1 : 0.35
                                onClicked: if (root.shell && root.shell.cancelTimer) root.shell.cancelTimer()
                            }
                        }
                    }
                }

                // ---- Stopwatch ----
                WaterGlass {
                    id: swCard
                    readonly property bool running: root.shell ? !!root.shell.swRunning : false
                    readonly property double elapsed: root.shell
                        ? ((root.shell.swAccumMs || 0) + (running ? Math.max(0, root.now - (root.shell.swStartMs || 0)) : 0)) : 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 16
                    borderless: true
                    baseAlpha: 0.045

                    ColumnLayout {
                        anchors.fill: parent; anchors.margins: 10
                        spacing: 4
                        Text {
                            text: "Stopwatch"
                            color: Qt.rgba(1, 1, 1, 0.55)
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                        }
                        Text {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            text: root.fmtStopwatch(swCard.elapsed)
                            color: swCard.running || swCard.elapsed > 0 ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.45)
                            font.family: "SF Pro Display"; font.pixelSize: 26; font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            fontSizeMode: Text.HorizontalFit; minimumPixelSize: 14
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            PillButton {
                                Layout.fillWidth: true; Layout.preferredHeight: 24
                                icon: swCard.running ? "pause" : "play_arrow"
                                label: swCard.running ? "Pause" : (swCard.elapsed > 0 ? "Resume" : "Start")
                                tint: swCard.running ? "#FF9F0A" : "#30D158"
                                baseAlpha: 0.14; hoverAlpha: 0.22
                                onClicked: { if (root.shell && root.shell.toggleStopwatch) { root.shell.toggleStopwatch(); root.now = Date.now(); } }
                            }
                            PillButton {
                                Layout.preferredWidth: 64; Layout.preferredHeight: 24
                                icon: "restart_alt"; label: "Reset"
                                enabled: swCard.elapsed > 0 || swCard.running
                                opacity: enabled ? 1 : 0.35
                                onClicked: if (root.shell && root.shell.resetStopwatch) root.shell.resetStopwatch()
                            }
                        }
                    }
                }
            }

            // ===================== 3) PHONE DROP (iPhone <-> PC) =====================
            ColumnLayout {
                anchors.fill: parent
                visible: root.tab === 3
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Row {
                        spacing: 6
                        Layout.alignment: Qt.AlignVCenter
                        Rectangle {
                            width: 6; height: 6; radius: 3
                            anchors.verticalCenter: parent.verticalCenter
                            color: root.dropRunning ? "#30D158" : Qt.rgba(1, 1, 1, 0.28)
                        }
                        Text {
                            text: "Drop"
                            color: "#FFFFFF"
                            font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                        }
                        Text {
                            visible: root.dropFiles.length > 0
                            text: "· " + root.dropFiles.length
                            color: "#5AC8FA"
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                        }
                    }

                    Item { Layout.fillWidth: true }

                    PillButton {
                        icon: root.dropRunning ? "stop_circle" : "play_circle"
                        label: root.dropRunning ? "Stop" : "Start"
                        tint: root.dropRunning ? "#FF453A" : "#30D158"
                        baseAlpha: 0.14; hoverAlpha: 0.22
                        enabled: !root.dropBusy
                        onClicked: root.toggleDrop()
                    }
                    PillButton {
                        icon: "upload_file"; label: "Send"
                        tint: "#0A84FF"; baseAlpha: 0.14; hoverAlpha: 0.22
                        enabled: !root.dropBusy
                        onClicked: root.pickDropFile()
                    }
                }

                WaterGlass {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 14; borderless: true; baseAlpha: 0.04

                    RowLayout {
                        anchors.fill: parent; anchors.margins: 10; spacing: 12

                        // Left: Scannable QR code when server is active, or minimal icon
                        Rectangle {
                            Layout.preferredWidth: 98; Layout.preferredHeight: 98
                            Layout.alignment: Qt.AlignVCenter
                            radius: 12
                            color: root.dropRunning && root.dropQr !== "" ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.05)

                            Image {
                                visible: root.dropRunning && root.dropQr !== ""
                                anchors.fill: parent; anchors.margins: 5
                                source: root.dropQr
                                cache: false
                                fillMode: Image.PreserveAspectFit
                                smooth: false
                            }

                            Icon {
                                visible: !root.dropRunning || root.dropQr === ""
                                anchors.centerIn: parent
                                text: "phonelink"
                                font.pixelSize: 32
                                color: Qt.rgba(1, 1, 1, 0.35)
                            }
                        }

                        // Right: Essential info only (URL or Live Transfer + Compact Controls)
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                visible: !root.dropTransfer
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: root.dropRunning
                                        ? root.dropUrl.replace(/^https?:\/\//, "")
                                        : "Offline"
                                    color: root.dropRunning ? "#F5F5F7" : Qt.rgba(1, 1, 1, 0.45)
                                    font.family: "SF Pro Display"; font.pixelSize: 13; font.weight: Font.DemiBold
                                    font.features: ({ "tnum": 1 })
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: root.dropRunning ? "Scan QR · iPhone ↔ PC" : "Tap Start or Send"
                                    color: Qt.rgba(1, 1, 1, 0.44)
                                    font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Medium
                                    elide: Text.ElideRight
                                }
                            }

                            ColumnLayout {
                                id: dropXferBox
                                Layout.fillWidth: true
                                visible: root.dropTransfer !== null
                                spacing: 5
                                readonly property string xSt: root.dropTransfer ? String(root.dropTransfer.status || "") : ""
                                readonly property int xPct: root.dropTransfer ? Math.max(0, Math.min(100, Number(root.dropTransfer.pct || 0))) : 0
                                readonly property color xCol: xSt === "done" ? "#30D158" : (xSt === "error" ? "#FF453A" : "#0A84FF")

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Text {
                                        Layout.fillWidth: true
                                        text: root.dropTransfer
                                            ? ((dropXferBox.xSt === "done" ? "✓ " : (root.dropTransfer.dir === "up" ? "↓ " : "↑ ")) + String(root.dropTransfer.name || ""))
                                            : ""
                                        color: "#FFFFFF"
                                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                                        elide: Text.ElideMiddle
                                    }
                                    Text {
                                        text: dropXferBox.xSt === "done" ? "Done"
                                            : (dropXferBox.xSt === "error" ? "Failed"
                                            : (dropXferBox.xPct + "%" + (root.dropTransfer && root.dropTransfer.eta ? (" · " + root.dropTransfer.eta) : "")))
                                        color: dropXferBox.xCol
                                        font.family: "SF Pro Display"; font.pixelSize: 11; font.weight: Font.DemiBold
                                        font.features: ({ "tnum": 1 })
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 3.5; radius: 2
                                    color: Qt.rgba(1, 1, 1, 0.12)
                                    Rectangle {
                                        anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                                        radius: 2
                                        width: dropXferBox.xPct > 0 ? Math.max(4, parent.width * (dropXferBox.xPct / 100.0)) : 0
                                        color: dropXferBox.xCol
                                        Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: root.dropTransfer ? String(root.dropTransfer.sub || "") : ""
                                    color: Qt.rgba(1, 1, 1, 0.48)
                                    font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Medium
                                    font.features: ({ "tnum": 1 })
                                    elide: Text.ElideRight
                                }
                            }

                            Row {
                                spacing: 6
                                PillButton {
                                    visible: root.dropTsUrl !== ""
                                    icon: root.dropMode === "tailscale" ? "vpn_lock" : "wifi"
                                    label: root.dropMode === "tailscale" ? "Tailscale" : "Wi-Fi"
                                    tint: root.dropMode === "tailscale" ? "#30D158" : "#0A84FF"
                                    baseAlpha: 0.13; hoverAlpha: 0.22
                                    enabled: !root.dropBusy
                                    onClicked: root.toggleDropMode()
                                }
                                PillButton {
                                    icon: "folder_open"; label: "Files"
                                    onClicked: Quickshell.execDetached(["sh", "-c", "mkdir -p ~/Downloads/PhoneDrop && xdg-open ~/Downloads/PhoneDrop"])
                                }
                                PillButton {
                                    visible: root.dropFiles.length > 0
                                    icon: "close"
                                    tint: "#FF453A"
                                    onClicked: root.clearDropFiles()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
