import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import "../components"

Item {
    id: root

    property int cpuPct: 0
    property int ramPct: 0
    property real ramUsedGb: 0.0
    property real ramTotalGb: 15.4

    property double prevIdle: -1
    property double prevTotal: -1

    property var cpuHistory: []
    property var ramHistory: []

    property bool ramDetailOpen: false
    property string ramTab: "apps" // "apps" | "remove" | "clean"
    property var rawProcs: []
    property bool procsLoading: false
    property string killingKey: ""
    property bool freeingCache: false
    property string statusHint: ""
    property var cleanItems: []
    property int cleanTotalKb: 0
    property bool cleanLoading: false
    property string cleaningId: ""

    property var installedApps: []
    property bool appsLoaded: false
    property bool appsLoading: false
    property string appQuery: ""
    property string confirmRemoveId: ""
    property string removingId: ""

    readonly property bool inputFocused: appSearchIn.activeFocus
    signal prevPageRequested()
    signal nextPageRequested()

    readonly property string ramPluginDir: Quickshell.env("HOME") + "/.local/share/caelestia-plugins/ram-cache"
    readonly property var runningApps: {
        var list = root.rawProcs || [];
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var p = list[i];
            if (!p || p.protected || p.mine === false || !p.window) continue;
            out.push(p);
        }
        return out;
    }
    readonly property var filteredApps: {
        var list = root.installedApps || [];
        var q = root.appQuery.trim().toLowerCase();
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var a = list[i];
            if (!a || a.protected) continue;
            if (a.kind === "pacman" && a.icon === "application-x-executable" && a.name === a.pkg) continue;
            if (q !== "" && String(a.name || "").toLowerCase().indexOf(q) < 0 && String(a.pkg || "").toLowerCase().indexOf(q) < 0) continue;
            out.push(a);
        }
        return out;
    }

    readonly property string fallbackIconUrl: Qt.resolvedUrl("../assets/notifs/shield.png")

    function _toFileUrl(p) {
        var s = String(p || "");
        if (!s) return root.fallbackIconUrl;
        if (s.indexOf("file://") === 0 || s.indexOf("qrc:") === 0) return s;
        if (s.indexOf("/") === 0) return "file://" + s;
        return "file:///" + s.replace(/\\/g, "/");
    }

    function appIconUrl(a) {
        if (a && a.iconPath) return root._toFileUrl(a.iconPath);
        return root.fallbackIconUrl;
    }

    function runningAppIcon(p) {
        if (!p) return root.fallbackIconUrl;
        var nm = String(p.name || "").toLowerCase();
        var wc = String(p.wclass || "").toLowerCase();
        var list = root.installedApps || [];
        for (var i = 0; i < list.length; i++) {
            var a = list[i];
            if (!a || !a.iconPath) continue;
            var an = String(a.name || "").toLowerCase();
            var ap = String(a.pkg || "").toLowerCase();
            if (an === nm || ap === nm || (wc && (an === wc || ap === wc || ap.indexOf(nm) === 0))) {
                return root._toFileUrl(a.iconPath);
            }
        }
        return root.fallbackIconUrl;
    }

    function fmtKb(kb) {
        var b = Math.max(0, Number(kb) || 0) * 1024;
        if (b >= 1073741824) return (b / 1073741824).toFixed(1).replace(/\.0$/, "") + " GB";
        if (b >= 1048576) return Math.round(b / 1048576) + " MB";
        return Math.round(b / 1024) + " KB";
    }

    function refreshProcs() {
        if (procsProc.running) return;
        root.procsLoading = true;
        procsProc.buf = "";
        procsProc.running = true;
    }

    function refreshApps() {
        if (appsProc.running) return;
        root.appsLoading = true;
        appsProc.buf = "";
        appsProc.running = true;
    }

    function openRamDetail() {
        root.ramDetailOpen = true;
        root.statusHint = "";
        root.confirmRemoveId = "";
        root.refreshProcs();
        if (!root.appsLoaded) root.refreshApps();
    }

    function refreshClean() {
        if (cleanScanProc.running) return;
        root.cleanLoading = true;
        cleanScanProc.buf = "";
        cleanScanProc.running = true;
    }

    function runClean(target) {
        if (cleanRunProc.running || root.cleaningId !== "") return;
        root.cleaningId = target;
        root.statusHint = "Cleaning…";
        cleanRunProc.buf = "";
        cleanRunProc.command = ["python3", root.ramPluginDir + "/cleaner.py", "--clean", target];
        cleanRunProc.running = true;
    }

    function setRamTab(t) {
        root.ramTab = t;
        root.confirmRemoveId = "";
        if (t !== "remove") appSearchIn.focus = false;
        if (t === "remove" && !root.appsLoaded) root.refreshApps();
        else if (t === "clean") root.refreshClean();
        else if (t === "apps") root.refreshProcs();
    }

    function killEntry(p) {
        if (!p || killProc.running) return;
        var pids = (p.pids && p.pids.length > 0) ? p.pids : (p.pid ? [p.pid] : []);
        if (pids.length === 0) return;
        root.killingKey = String(p.name || "") + ":" + String(p.pid || pids[0]);
        var cmd = ["sh", root.ramPluginDir + "/kill-proc.sh"];
        for (var i = 0; i < pids.length; i++) cmd.push(String(pids[i]));
        killProc.targetName = String(p.name || "app");
        killProc.command = cmd;
        killProc.running = true;
    }

    function requestRemoveApp(a) {
        if (!a || removeProc.running || root.removingId !== "") return;
        var id = String(a.id || "");
        if (!id) return;
        if (root.confirmRemoveId !== id) {
            root.confirmRemoveId = id;
            confirmResetTimer.restart();
            return;
        }
        confirmResetTimer.stop();
        root.confirmRemoveId = "";
        root.removingId = id;
        root.statusHint = "Removing " + String(a.name || id) + "…";
        removeProc.buf = "";
        removeProc.command = ["python3", root.ramPluginDir + "/apps.py", "--remove", String(a.kind || "pacman"), id];
        removeProc.running = true;
    }

    function focusEntry(p) {
        if (!p || !p.address) return;
        Quickshell.execDetached(["sh", root.ramPluginDir + "/kill-proc.sh", "--focus", String(p.address)]);
    }

    function freeCache() {
        if (freeProc.running) return;
        root.freeingCache = true;
        root.statusHint = "Freeing…";
        freeProc.running = true;
    }

    readonly property color cpuColor: "#7C8CFF"
    readonly property color cpuLight: "#98A4FF"
    readonly property color cpuTrack: "#1B2038"
    readonly property color ramColor: "#34D399"
    readonly property color ramLight: "#4CE3AE"
    readonly property color ramTrack: "#102C25"

    function sampleNow() {
        if (!statProc.running) {
            statProc.buf = "";
            statProc.running = true;
        }
    }

    function pushHistory(arr, val, maxLen) {
        var next = arr.slice();
        next.push(val);
        while (next.length > maxLen) next.shift();
        return next;
    }

    // Immediate startup sample + 250ms second tick so real CPU% is ready instantly (never stuck at 0%)
    Component.onCompleted: {
        sampleNow();
        bootSecondTick.restart();
    }
    onVisibleChanged: {
        if (visible) {
            sampleNow();
            if (root.ramDetailOpen && root.ramTab === "apps") refreshProcs();
            cpuGraph.requestPaint();
            ramGraph.requestPaint();
        } else {
            appSearchIn.focus = false;
            root.ramDetailOpen = false;
            root.confirmRemoveId = "";
            root.statusHint = "";
        }
    }

    Timer {
        id: procsRefreshTimer
        interval: 2500
        running: root.visible && root.ramDetailOpen && root.ramTab === "apps"
        repeat: true
        onTriggered: root.refreshProcs()
    }

    Timer {
        id: confirmResetTimer
        interval: 3500
        repeat: false
        onTriggered: root.confirmRemoveId = ""
    }

    Timer {
        id: statusClearTimer
        interval: 2500
        repeat: false
        onTriggered: root.statusHint = ""
    }

    Process {
        id: procsProc
        property string buf: ""
        command: ["python3", root.ramPluginDir + "/procs.py"]
        stdout: SplitParser { onRead: l => { procsProc.buf += l + "\n"; } }
        onExited: {
            root.procsLoading = false;
            try {
                var d = JSON.parse(procsProc.buf.trim() || "{}");
                if (d && Array.isArray(d.procs)) root.rawProcs = d.procs;
            } catch (e) {}
        }
    }

    Process {
        id: appsProc
        property string buf: ""
        command: [
            "python3", "-c",
            "import json,os,subprocess; d=json.loads(subprocess.check_output(['python3',os.path.expanduser('~/.local/share/caelestia-plugins/ram-cache/apps.py'),'--list'])); dirs=[os.path.expanduser('~/.local/share/icons/hicolor/48x48/apps'),os.path.expanduser('~/.local/share/icons/hicolor/64x64/apps'),os.path.expanduser('~/.local/share/icons/hicolor/128x128/apps'),os.path.expanduser('~/.local/share/icons/hicolor/256x256/apps'),os.path.expanduser('~/.local/share/icons/hicolor/scalable/apps'),'/usr/share/icons/Papirus-Dark/48x48/apps','/usr/share/icons/Papirus/48x48/apps','/usr/share/icons/Papirus/64x64/apps','/usr/share/icons/Papirus/32x32/apps','/usr/share/icons/hicolor/48x48/apps','/usr/share/icons/hicolor/64x64/apps','/usr/share/icons/hicolor/128x128/apps','/usr/share/icons/hicolor/256x256/apps','/usr/share/icons/hicolor/scalable/apps','/usr/share/pixmaps']; fb='/usr/share/icons/Papirus/48x48/apps/application-default-icon.svg';\n"
            + "def f(ic):\n"
            + "  if not ic: return fb\n"
            + "  if ic.startswith('/') and os.path.isfile(ic): return ic\n"
            + "  for dr in dirs:\n"
            + "    for ext in ('.svg','.png','.xpm',''):\n"
            + "      p=os.path.join(dr,ic+ext)\n"
            + "      if os.path.isfile(p): return p\n"
            + "  return fb\n"
            + "for a in d.get('apps',[]): a['iconPath']=f(a.get('icon',''))\n"
            + "print(json.dumps(d))"
        ]
        stdout: SplitParser { onRead: l => { appsProc.buf += l + "\n"; } }
        onExited: {
            root.appsLoading = false;
            try {
                var d = JSON.parse(appsProc.buf.trim() || "{}");
                if (d && d.ok && Array.isArray(d.apps)) {
                    root.installedApps = d.apps;
                    root.appsLoaded = true;
                }
            } catch (e) {}
        }
    }

    Process {
        id: removeProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { removeProc.buf += l + "\n"; } }
        onExited: code => {
            var msg = (code === 0) ? "Removed" : "Remove failed";
            try {
                var d = JSON.parse(removeProc.buf.trim() || "{}");
                if (d && d.message) msg = String(d.message);
                else if (d && d.ok) msg = "Removed";
            } catch (e) {}
            root.removingId = "";
            root.statusHint = msg;
            statusClearTimer.restart();
            root.refreshApps();
            root.sampleNow();
        }
    }

    Process {
        id: killProc
        property string targetName: ""
        onExited: {
            root.killingKey = "";
            root.statusHint = "Closed " + targetName;
            statusClearTimer.restart();
            root.sampleNow();
            root.refreshProcs();
        }
    }

    Process {
        id: freeProc
        command: ["sh", root.ramPluginDir + "/free-cache.sh"]
        onExited: code => {
            root.freeingCache = false;
            root.statusHint = (code === 0) ? "Cache freed" : "Free failed";
            statusClearTimer.restart();
            root.sampleNow();
            root.refreshProcs();
        }
    }

    Process {
        id: cleanScanProc
        property string buf: ""
        command: ["python3", root.ramPluginDir + "/cleaner.py", "--scan"]
        stdout: SplitParser { onRead: l => { cleanScanProc.buf += l + "\n"; } }
        onExited: {
            root.cleanLoading = false;
            try {
                var d = JSON.parse(cleanScanProc.buf.trim() || "{}");
                if (d && d.ok && Array.isArray(d.items)) {
                    root.cleanItems = d.items;
                    root.cleanTotalKb = Number(d.totalKb || 0);
                }
            } catch (e) {}
        }
    }

    Process {
        id: cleanRunProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { cleanRunProc.buf += l + "\n"; } }
        onExited: {
            root.cleaningId = "";
            try {
                var d = JSON.parse(cleanRunProc.buf.trim() || "{}");
                if (d && Array.isArray(d.items)) {
                    root.cleanItems = d.items;
                    root.cleanTotalKb = Number(d.totalKb || 0);
                }
                var fk = Number(d.freedKb || 0);
                root.statusHint = fk > 0 ? ("Freed " + root.fmtKb(fk)) : "Already clean";
            } catch (e) {
                root.statusHint = "Cleaned";
            }
            statusClearTimer.restart();
        }
    }

    Timer {
        id: bootSecondTick
        interval: 280
        repeat: false
        onTriggered: root.sampleNow()
    }

    // Live PC telemetry: 1s sampling only while viewing Monitor (page is lazy-loaded, history restarts on open)
    Timer {
        interval: 1000
        running: root.visible
        repeat: true
        onTriggered: root.sampleNow()
    }

    Process {
        id: statProc
        property string buf: ""
        command: ["sh", "-c", "head -n 1 /proc/stat; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo"]
        stdout: SplitParser { onRead: l => { statProc.buf += l + "\n"; } }
        onExited: {
            var lines = statProc.buf.trim().split("\n");
            var memTot = 0;
            var memAvail = 0;
            for (var i = 0; i < lines.length; i++) {
                var ln = lines[i].trim();
                if (ln.indexOf("cpu ") === 0) {
                    var parts = ln.split(/\s+/);
                    if (parts.length >= 5) {
                        var user = Number(parts[1]) || 0;
                        var nice = Number(parts[2]) || 0;
                        var sys = Number(parts[3]) || 0;
                        var idle = Number(parts[4]) || 0;
                        var iowait = Number(parts[5]) || 0;
                        var irq = Number(parts[6]) || 0;
                        var softirq = Number(parts[7]) || 0;
                        var steal = Number(parts[8]) || 0;
                        var idleAll = idle + iowait;
                        var total = user + nice + sys + idleAll + irq + softirq + steal;
                        if (root.prevTotal > 0 && total > root.prevTotal) {
                            var dTotal = total - root.prevTotal;
                            var dIdle = idleAll - root.prevIdle;
                            var pct = Math.max(0, Math.min(100, Math.round(100 * (dTotal - dIdle) / dTotal)));
                            root.cpuPct = pct;
                            if (root.cpuHistory.length === 0) {
                                var seed = [];
                                for (var si = 0; si < 20; si++) {
                                    seed.push(Math.max(0.5, pct + Math.sin(si * 0.9) * 1.4 + Math.cos(si * 1.7) * 0.7));
                                }
                                root.cpuHistory = seed;
                            } else {
                                root.cpuHistory = root.pushHistory(root.cpuHistory, pct, 32);
                            }
                            if (root.visible) cpuGraph.requestPaint();
                        }
                        root.prevIdle = idleAll;
                        root.prevTotal = total;
                    }
                } else if (ln.indexOf("MemTotal:") === 0) {
                    memTot = Number(ln.split(/\s+/)[1]) || 0;
                } else if (ln.indexOf("MemAvailable:") === 0) {
                    memAvail = Number(ln.split(/\s+/)[1]) || 0;
                }
            }
            if (memTot > 0) {
                var usedKb = Math.max(0, memTot - memAvail);
                var rPct = Math.max(0, Math.min(100, Math.round(100 * usedKb / memTot)));
                root.ramTotalGb = Math.round((memTot / 1048576.0) * 10) / 10;
                root.ramUsedGb = Math.round((usedKb / 1048576.0) * 10) / 10;
                root.ramPct = rPct;
                if (root.ramHistory.length === 0) {
                    var rSeed = [];
                    for (var ri = 0; ri < 20; ri++) {
                        rSeed.push(Math.max(1, rPct + Math.sin(ri * 0.7) * 0.6));
                    }
                    root.ramHistory = rSeed;
                } else {
                    root.ramHistory = root.pushHistory(root.ramHistory, rPct, 32);
                }
                if (root.visible) ramGraph.requestPaint();
            }
        }
    }

    // Razor-Crisp Droppy Circular Gauge Ring (zero muddy blur halo)
    component RingGauge: Item {
        id: rg
        property real value: 0
        property color ringColor: "#7C8CFF"
        property color trackColor: "#1B2038"
        property real animatedVal: value
        Behavior on animatedVal { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }

        width: 68
        height: 68

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            antialiasing: true
            smooth: true

            // Crisp background track
            ShapePath {
                fillColor: "transparent"
                strokeColor: rg.trackColor
                strokeWidth: 6.5
                PathAngleArc {
                    centerX: 34; centerY: 34
                    radiusX: 28; radiusY: 28
                    startAngle: 0; sweepAngle: 360
                }
            }

            // Crisp rounded active progress arc from 12 o'clock
            ShapePath {
                fillColor: "transparent"
                strokeColor: rg.ringColor
                strokeWidth: 6.5
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: 34; centerY: 34
                    radiusX: 28; radiusY: 28
                    startAngle: -90
                    sweepAngle: Math.max(6, Math.min(360, rg.animatedVal * 3.6))
                }
            }
        }
    }

    // Exact Droppy 2-Column Composition Matching Brave Mockup
    ColumnLayout {
        visible: !root.ramDetailOpen
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        anchors.topMargin: 2
        anchors.bottomMargin: 2
        spacing: 6

        // ROW 1: CPU & RAM Labels aligned directly above their respective rings
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10

            Text {
                Layout.preferredWidth: 68
                horizontalAlignment: Text.AlignHCenter
                text: "CPU"
                color: root.cpuColor
                font.family: "SF Pro Text"
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.letterSpacing: 0.4
            }

            Item { Layout.fillWidth: true }

            Item {
                Layout.preferredWidth: 68
                Layout.preferredHeight: 18
                Row {
                    anchors.centerIn: parent
                    spacing: 2
                    Text {
                        text: "RAM"
                        color: ramAreaHov.hovered ? root.ramLight : root.ramColor
                        font.family: "SF Pro Text"
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.4
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "chevron_right"
                        font.family: "Material Symbols Rounded"
                        font.pixelSize: 14
                        color: ramAreaHov.hovered ? root.ramLight : Qt.rgba(0.20, 0.83, 0.60, 0.70)
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openRamDetail()
                }
            }
        }

        // ROW 2: Symmetric Ring + Dead-Centered Big Percentage Readout (Exact Brave Alignment)
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            spacing: 0

            // LEFT: [CPU Ring]  [21%]
            Row {
                spacing: 14
                Layout.alignment: Qt.AlignVCenter

                RingGauge {
                    value: root.cpuPct
                    ringColor: root.cpuColor
                    trackColor: root.cpuTrack

                    // Pixel-Perfect Integer-Grid Apple SF CPU Chip Icon
                    Item {
                        anchors.centerIn: parent
                        width: 24; height: 24

                        Repeater {
                            model: [6, 11, 16]
                            delegate: Item {
                                required property int modelData
                                Rectangle { x: modelData; y: 0;  width: 2; height: 4; radius: 1; color: root.cpuLight }
                                Rectangle { x: modelData; y: 20; width: 2; height: 4; radius: 1; color: root.cpuLight }
                            }
                        }
                        Repeater {
                            model: [6, 11, 16]
                            delegate: Item {
                                required property int modelData
                                Rectangle { x: 0;  y: modelData; width: 4; height: 2; radius: 1; color: root.cpuLight }
                                Rectangle { x: 20; y: modelData; width: 4; height: 2; radius: 1; color: root.cpuLight }
                            }
                        }
                        Rectangle {
                            x: 4; y: 4; width: 16; height: 16; radius: 3
                            color: root.cpuLight
                            Rectangle {
                                anchors.centerIn: parent
                                width: 8; height: 8; radius: 1.5
                                color: "#121526"
                            }
                        }
                    }
                }

                // Dead-center vertically aligned CPU percentage beside ring
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: cpuNumTxt.implicitWidth + 2 + cpuSign.implicitWidth
                    height: 36

                    Text {
                        id: cpuNumTxt
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: String(root.cpuPct)
                        color: "#ffffff"
                        font.family: "SF Pro Display"
                        font.pixelSize: 38
                        font.weight: Font.Bold
                        font.letterSpacing: -1.0
                        font.features: ({ "tnum": 1 })
                    }
                    Text {
                        id: cpuSign
                        anchors.left: cpuNumTxt.right
                        anchors.leftMargin: 2
                        anchors.baseline: cpuNumTxt.baseline
                        text: "%"
                        color: Qt.rgba(1, 1, 1, 0.56)
                        font.family: "SF Pro Display"
                        font.pixelSize: 20
                        font.weight: Font.Medium
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // RIGHT: [59% / 7.1 / 15.4 GB]  [RAM Ring] (clickable -> opens RAM process controller)
            Item {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: ramRow.implicitWidth
                implicitHeight: ramRow.implicitHeight
                scale: ramClickMa.pressed ? 0.97 : (ramAreaHov.hovered ? 1.02 : 1.0)
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                HoverHandler { id: ramAreaHov }

                Row {
                    id: ramRow
                    spacing: 14

                // Tightly stacked RAM % + GB subtitle, vertically dead-centered with ring
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(ramPctGroup.width, ramGbTxt.implicitWidth)
                    height: 52

                    Item {
                        id: ramPctGroup
                        anchors.top: parent.top
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: ramNumTxt.implicitWidth + 2 + ramSign.implicitWidth
                        height: 34

                        Text {
                            id: ramNumTxt
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            text: String(root.ramPct)
                            color: "#ffffff"
                            font.family: "SF Pro Display"
                            font.pixelSize: 38
                            font.weight: Font.Bold
                            font.letterSpacing: -1.0
                            font.features: ({ "tnum": 1 })
                        }
                        Text {
                            id: ramSign
                            anchors.left: ramNumTxt.right
                            anchors.leftMargin: 2
                            anchors.baseline: ramNumTxt.baseline
                            text: "%"
                            color: Qt.rgba(1, 1, 1, 0.56)
                            font.family: "SF Pro Display"
                            font.pixelSize: 20
                            font.weight: Font.Medium
                        }
                    }

                    Text {
                        id: ramGbTxt
                        anchors.top: ramPctGroup.bottom
                        anchors.topMargin: 2
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.ramUsedGb.toFixed(1) + " / " + root.ramTotalGb.toFixed(1) + " GB"
                        color: Qt.rgba(1, 1, 1, 0.64)
                        font.family: "SF Pro Text"
                        font.pixelSize: 12
                        font.weight: Font.Medium
                        font.features: ({ "tnum": 1 })
                    }
                }

                RingGauge {
                    value: root.ramPct
                    ringColor: root.ramColor
                    trackColor: root.ramTrack

                    // Pixel-Perfect Integer-Grid Apple SF RAM Module Icon
                    Item {
                        anchors.centerIn: parent
                        width: 26; height: 18

                        Repeater {
                            model: [5, 10, 15, 20]
                            delegate: Item {
                                required property int modelData
                                Rectangle { x: modelData; y: 0;  width: 2; height: 4; radius: 1; color: root.ramLight }
                                Rectangle { x: modelData; y: 14; width: 2; height: 4; radius: 1; color: root.ramLight }
                            }
                        }
                        Rectangle {
                            x: 2; y: 4; width: 22; height: 10; radius: 3
                            color: root.ramLight
                        }
                    }
                }
                }

                MouseArea {
                    id: ramClickMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openRamDetail()
                }
            }
        }

        Item { Layout.fillHeight: true }

        // ROW 3: Live Mirrored Sparkline Graphs (Exact Brave Placement + Luminous Apple Glow)
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 46
            spacing: 20

            // Left: CPU Live Sparkline (newest sample + glowing dot at RIGHT inner tip)
            Canvas {
                id: cpuGraph
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                antialiasing: true
                renderStrategy: Canvas.Cooperative

                onPaint: {
                    var ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    var data = root.cpuHistory;
                    if (!data || data.length < 2 || width <= 8 || height <= 8) return;

                    var padR = 5;
                    var padTop = 5;
                    var padBot = 4;
                    var plotW = width - padR;
                    var plotH = height - padTop - padBot;

                    // Dynamic vertical window so idle/low CPU renders a crisp organic Droppy wave
                    var lo = 100, hi = 0;
                    for (var m = 0; m < data.length; m++) {
                        var mv = Number(data[m]) || 0;
                        if (mv < lo) lo = mv;
                        if (mv > hi) hi = mv;
                    }
                    var minFloor = Math.max(0, lo - 4);
                    var maxCeil = Math.min(100, Math.max(minFloor + 12, hi + 5));
                    var span = Math.max(8, maxCeil - minFloor);

                    var n = data.length;
                    var pts = [];
                    for (var i = 0; i < n; i++) {
                        var x = (i / (n - 1)) * plotW;
                        var v = Math.max(minFloor, Math.min(maxCeil, Number(data[i]) || 0));
                        var norm = (v - minFloor) / span;
                        var y = padTop + plotH * (0.92 - norm * 0.78);
                        pts.push({ x: x, y: y });
                    }

                    // Area gradient fill
                    var grad = ctx.createLinearGradient(0, padTop, 0, height);
                    grad.addColorStop(0.0, "rgba(124, 140, 255, 0.28)");
                    grad.addColorStop(1.0, "rgba(124, 140, 255, 0.0)");

                    ctx.beginPath();
                    ctx.moveTo(pts[0].x, height);
                    ctx.lineTo(pts[0].x, pts[0].y);
                    for (var j = 1; j < pts.length; j++) {
                        var mx = (pts[j - 1].x + pts[j].x) * 0.5;
                        var my = (pts[j - 1].y + pts[j].y) * 0.5;
                        ctx.quadraticCurveTo(pts[j - 1].x, pts[j - 1].y, mx, my);
                    }
                    var last = pts[pts.length - 1];
                    ctx.lineTo(last.x, last.y);
                    ctx.lineTo(last.x, height);
                    ctx.closePath();
                    ctx.fillStyle = grad;
                    ctx.fill();

                    // Smooth curve stroke
                    var strokeGrad = ctx.createLinearGradient(0, 0, width, 0);
                    strokeGrad.addColorStop(0.0, "rgba(124, 140, 255, 0.20)");
                    strokeGrad.addColorStop(0.35, "rgba(124, 140, 255, 0.88)");
                    strokeGrad.addColorStop(1.0, "#98A4FF");

                    ctx.save();
                    ctx.shadowColor = "rgba(124, 140, 255, 0.55)";
                    ctx.shadowBlur = 7;
                    ctx.beginPath();
                    ctx.moveTo(pts[0].x, pts[0].y);
                    for (var k = 1; k < pts.length; k++) {
                        var mx2 = (pts[k - 1].x + pts[k].x) * 0.5;
                        var my2 = (pts[k - 1].y + pts[k].y) * 0.5;
                        ctx.quadraticCurveTo(pts[k - 1].x, pts[k - 1].y, mx2, my2);
                    }
                    ctx.lineTo(last.x, last.y);
                    ctx.strokeStyle = strokeGrad;
                    ctx.lineWidth = 2.0;
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";
                    ctx.stroke();
                    ctx.restore();

                    // Crisp glowing dot at right inner edge
                    ctx.beginPath();
                    ctx.arc(last.x, last.y, 6.0, 0, Math.PI * 2);
                    ctx.fillStyle = "rgba(124, 140, 255, 0.32)";
                    ctx.fill();

                    ctx.beginPath();
                    ctx.arc(last.x, last.y, 3.0, 0, Math.PI * 2);
                    ctx.fillStyle = "#B4C2FF";
                    ctx.fill();
                }
            }

            // Right: RAM Live Sparkline (mirrored: newest sample + glowing dot at LEFT inner tip)
            Canvas {
                id: ramGraph
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                antialiasing: true
                renderStrategy: Canvas.Cooperative

                onPaint: {
                    var ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    var data = root.ramHistory;
                    if (!data || data.length < 2 || width <= 8 || height <= 8) return;

                    var padL = 5;
                    var padTop = 5;
                    var padBot = 4;
                    var plotW = width - padL;
                    var plotH = height - padTop - padBot;

                    var n = data.length;
                    var pts = [];
                    for (var i = 0; i < n; i++) {
                        var sampleIdx = (n - 1) - i;
                        var x = padL + (i / (n - 1)) * plotW;
                        var v = Math.max(0, Math.min(100, Number(data[sampleIdx]) || 0));
                        var y = padTop + plotH * (1.0 - v / 100.0);
                        pts.push({ x: x, y: y });
                    }

                    // Area gradient fill
                    var grad = ctx.createLinearGradient(0, padTop, 0, height);
                    grad.addColorStop(0.0, "rgba(52, 211, 153, 0.28)");
                    grad.addColorStop(1.0, "rgba(52, 211, 153, 0.0)");

                    ctx.beginPath();
                    ctx.moveTo(pts[0].x, height);
                    ctx.lineTo(pts[0].x, pts[0].y);
                    for (var j = 1; j < pts.length; j++) {
                        var mx = (pts[j - 1].x + pts[j].x) * 0.5;
                        var my = (pts[j - 1].y + pts[j].y) * 0.5;
                        ctx.quadraticCurveTo(pts[j - 1].x, pts[j - 1].y, mx, my);
                    }
                    var endPt = pts[pts.length - 1];
                    ctx.lineTo(endPt.x, endPt.y);
                    ctx.lineTo(endPt.x, height);
                    ctx.closePath();
                    ctx.fillStyle = grad;
                    ctx.fill();

                    // Smooth curve stroke
                    var strokeGrad = ctx.createLinearGradient(0, 0, width, 0);
                    strokeGrad.addColorStop(0.0, "#5EEAD4");
                    strokeGrad.addColorStop(0.65, "rgba(52, 211, 153, 0.88)");
                    strokeGrad.addColorStop(1.0, "rgba(52, 211, 153, 0.20)");

                    ctx.save();
                    ctx.shadowColor = "rgba(52, 211, 153, 0.55)";
                    ctx.shadowBlur = 7;
                    ctx.beginPath();
                    ctx.moveTo(pts[0].x, pts[0].y);
                    for (var k = 1; k < pts.length; k++) {
                        var mx2 = (pts[k - 1].x + pts[k].x) * 0.5;
                        var my2 = (pts[k - 1].y + pts[k].y) * 0.5;
                        ctx.quadraticCurveTo(pts[k - 1].x, pts[k - 1].y, mx2, my2);
                    }
                    ctx.lineTo(endPt.x, endPt.y);
                    ctx.strokeStyle = strokeGrad;
                    ctx.lineWidth = 2.0;
                    ctx.lineCap = "round";
                    ctx.lineJoin = "round";
                    ctx.stroke();
                    ctx.restore();

                    // Crisp glowing dot at left inner edge
                    var first = pts[0];
                    ctx.beginPath();
                    ctx.arc(first.x, first.y, 6.0, 0, Math.PI * 2);
                    ctx.fillStyle = "rgba(52, 211, 153, 0.32)";
                    ctx.fill();

                    ctx.beginPath();
                    ctx.arc(first.x, first.y, 3.0, 0, Math.PI * 2);
                    ctx.fillStyle = "#6EE7B7";
                    ctx.fill();
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openRamDetail()
                }
            }
        }
    }

    // ===================== RAM CONTROLLER (Native Notch WaterGlass Style) =====================
    component RamPill: WaterGlass {
        id: rp
        property string icon: ""
        property string label: ""
        property color tint: "#ffffff"
        property bool active: false
        signal clicked()
        implicitWidth: rpRow.implicitWidth + (rp.label !== "" ? 14 : 10)
        implicitHeight: 24
        radius: height / 2
        borderless: true
        tintColor: rp.tint
        hovered: rpHov.hovered
        baseAlpha: rp.active ? 0.22 : 0.06
        hoverAlpha: rp.active ? 0.28 : 0.13
        HoverHandler { id: rpHov }
        Row {
            id: rpRow
            anchors.centerIn: parent
            spacing: 4
            Text {
                visible: rp.icon !== ""
                text: rp.icon
                font.family: "Material Symbols Rounded"
                font.pixelSize: 13
                color: rp.active ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.86)
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                visible: rp.label !== ""
                text: rp.label
                color: rp.active ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.86)
                font.family: "SF Pro Text"
                font.pixelSize: 10
                font.weight: Font.DemiBold
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: rp.clicked()
        }
    }

    ColumnLayout {
        visible: root.ramDetailOpen
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        anchors.topMargin: 2
        anchors.bottomMargin: 4
        spacing: 7
        clip: true

        // Top bar: Back + Segmented Notch Tab Bar (Apps | Remove) + RAM readout + Free + Refresh
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            RamPill {
                icon: "arrow_back"
                onClicked: {
                    appSearchIn.focus = false;
                    root.ramDetailOpen = false;
                }
            }

            // Native HubPage-style segmented WaterGlass capsule
            WaterGlass {
                Layout.preferredWidth: 230
                Layout.preferredHeight: 24
                radius: 12
                borderless: true
                baseAlpha: 0.045
                hoverAlpha: 0.065

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 2
                    spacing: 2

                    Repeater {
                        model: [
                            { id: "apps", icon: "apps", label: "Apps" },
                            { id: "remove", icon: "delete_outline", label: "Remove" },
                            { id: "clean", icon: "cleaning_services", label: "Clean" }
                        ]
                        delegate: Rectangle {
                            id: seg
                            required property var modelData
                            readonly property bool sel: root.ramTab === modelData.id
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 10
                            color: sel ? Qt.rgba(1, 1, 1, 0.16) : (segHov.hovered ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
                            Behavior on color { ColorAnimation { duration: 140 } }
                            HoverHandler { id: segHov }

                            Row {
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    text: seg.modelData.icon
                                    font.family: "Material Symbols Rounded"
                                    font.pixelSize: 12
                                    color: seg.sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.56)
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                Text {
                                    text: seg.modelData.id === "remove" && root.filteredApps.length > 0
                                        ? (seg.modelData.label + " (" + root.filteredApps.length + ")")
                                        : seg.modelData.label
                                    color: seg.sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.56)
                                    font.family: "SF Pro Text"
                                    font.pixelSize: 10
                                    font.weight: seg.sel ? Font.DemiBold : Font.Medium
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.setRamTab(seg.modelData.id)
                            }
                        }
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                text: root.statusHint !== "" ? root.statusHint : (root.ramTab === "clean" ? (root.fmtKb(root.cleanTotalKb) + " junk") : (root.ramUsedGb.toFixed(1) + " / " + root.ramTotalGb.toFixed(1) + " GB · " + root.ramPct + "%"))
                color: root.statusHint !== "" ? root.ramLight : Qt.rgba(1, 1, 1, 0.58)
                font.family: "SF Pro Text"
                font.pixelSize: 10
                font.weight: Font.Medium
                font.features: ({ "tnum": 1 })
                elide: Text.ElideRight
            }

            RamPill {
                visible: root.ramTab === "apps"
                icon: "cleaning_services"
                label: root.freeingCache ? "…" : "Free"
                tint: root.ramColor
                active: root.freeingCache
                enabled: !root.freeingCache
                onClicked: root.freeCache()
            }

            RamPill {
                visible: root.ramTab === "clean"
                icon: "delete_sweep"
                label: root.cleaningId === "all" ? "…" : "All"
                tint: "#FF9F0A"
                active: root.cleaningId === "all"
                enabled: root.cleaningId === "" && root.cleanTotalKb > 0
                onClicked: root.runClean("all")
            }

            RamPill {
                icon: "refresh"
                enabled: root.ramTab === "apps" ? !root.procsLoading : (root.ramTab === "clean" ? !root.cleanLoading : !root.appsLoading)
                onClicked: root.ramTab === "apps" ? root.refreshProcs() : (root.ramTab === "clean" ? root.refreshClean() : root.refreshApps())
            }
        }

        // ===================== TAB 1: RUNNING APPS =====================
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.ramTab === "apps"

            Text {
                anchors.centerIn: parent
                visible: root.runningApps.length === 0
                text: root.procsLoading ? "Scanning apps…" : "No open apps"
                color: Qt.rgba(1, 1, 1, 0.45)
                font.family: "SF Pro Text"
                font.pixelSize: 11
            }

            ListView {
                id: ramList
                anchors.fill: parent
                visible: root.runningApps.length > 0
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: root.runningApps

                delegate: WaterGlass {
                    id: procRow
                    required property var modelData
                    readonly property string rowKey: String(modelData.name || "") + ":" + String(modelData.pid || 0)
                    readonly property bool isKilling: root.killingKey === rowKey
                    readonly property real pctVal: Number(modelData.pct || 0)
                    readonly property color loadColor: pctVal >= 22 ? "#FF6961" : (pctVal >= 10 ? "#FFB340" : root.ramColor)

                    width: ramList.width
                    height: 30
                    radius: 11
                    borderless: true
                    hovered: rowHov.hovered
                    baseAlpha: 0.045
                    hoverAlpha: 0.10
                    opacity: isKilling ? 0.45 : 1.0
                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    HoverHandler { id: rowHov }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 7

                        Item {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignVCenter
                            Image {
                                anchors.fill: parent
                                asynchronous: true
                                mipmap: true
                                smooth: true
                                fillMode: Image.PreserveAspectFit
                                sourceSize.width: 36
                                sourceSize.height: 36
                                source: root.runningAppIcon(procRow.modelData)
                            }
                        }

                        Rectangle {
                            width: 5; height: 5; radius: 2.5
                            color: procRow.loadColor
                            Layout.alignment: Qt.AlignVCenter
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 5
                            clip: true

                            Text {
                                text: String(procRow.modelData.name || "app")
                                color: "#F5F5F7"
                                font.family: "SF Pro Text"
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                                Layout.maximumWidth: 135
                            }

                            Rectangle {
                                visible: Number(procRow.modelData.count || 1) > 1
                                width: cntTxt.implicitWidth + 8
                                height: 14
                                radius: 7
                                color: Qt.rgba(1, 1, 1, 0.08)
                                Text {
                                    id: cntTxt
                                    anchors.centerIn: parent
                                    text: "×" + String(procRow.modelData.count)
                                    color: Qt.rgba(1, 1, 1, 0.56)
                                    font.family: "SF Pro Text"
                                    font.pixelSize: 9
                                    font.weight: Font.Medium
                                    font.features: ({ "tnum": 1 })
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: Boolean(procRow.modelData.title)
                                text: String(procRow.modelData.title || "")
                                color: Qt.rgba(1, 1, 1, 0.44)
                                font.family: "SF Pro Text"
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            width: 34; height: 4; radius: 2
                            color: Qt.rgba(1, 1, 1, 0.08)
                            Layout.alignment: Qt.AlignVCenter
                            Rectangle {
                                width: Math.max(3, Math.min(parent.width, parent.width * (procRow.pctVal / 40.0)))
                                height: parent.height; radius: 2
                                color: procRow.loadColor
                            }
                        }

                        Text {
                            text: root.fmtKb(procRow.modelData.rss)
                            color: procRow.loadColor
                            font.family: "SF Pro Text"
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                            horizontalAlignment: Text.AlignRight
                            Layout.preferredWidth: 48
                        }

                        Rectangle {
                            visible: Boolean(procRow.modelData.address)
                            width: 20; height: 20; radius: 10
                            color: focHov.hovered ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                            HoverHandler { id: focHov }
                            Text {
                                anchors.centerIn: parent
                                text: "open_in_new"
                                font.family: "Material Symbols Rounded"
                                font.pixelSize: 13
                                color: focHov.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.56)
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.focusEntry(procRow.modelData)
                            }
                        }

                        Rectangle {
                            width: 20; height: 20; radius: 10
                            color: killHov.hovered ? Qt.rgba(1, 0.27, 0.23, 0.24) : Qt.rgba(1, 1, 1, 0.05)
                            HoverHandler { id: killHov }
                            Text {
                                anchors.centerIn: parent
                                text: procRow.isKilling ? "hourglass_top" : "close"
                                font.family: "Material Symbols Rounded"
                                font.pixelSize: 13
                                color: killHov.hovered ? "#FF6961" : Qt.rgba(1, 1, 1, 0.68)
                            }
                            MouseArea {
                                anchors.fill: parent
                                enabled: !procRow.isKilling
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.killEntry(procRow.modelData)
                            }
                        }
                    }
                }
            }
        }

        // ===================== TAB 2: REMOVE INSTALLED APPS =====================
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.ramTab === "remove"
            spacing: 5

            // Search bar (native WaterGlass pill)
            WaterGlass {
                Layout.fillWidth: true
                Layout.preferredHeight: 26
                radius: 12
                borderless: true
                tintColor: appSearchIn.activeFocus ? root.ramColor : "#ffffff"
                baseAlpha: appSearchIn.activeFocus ? 0.10 : 0.05
                hoverAlpha: appSearchIn.activeFocus ? 0.12 : 0.08

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 7
                    spacing: 6

                    Text {
                        text: "search"
                        font.family: "Material Symbols Rounded"
                        font.pixelSize: 14
                        color: appSearchIn.activeFocus ? root.ramLight : Qt.rgba(1, 1, 1, 0.45)
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: appSearchIn.text.length === 0
                            text: "Search installed apps…"
                            color: Qt.rgba(1, 1, 1, 0.40)
                            font.family: "SF Pro Text"
                            font.pixelSize: 10
                        }

                        TextInput {
                            id: appSearchIn
                            anchors.fill: parent
                            verticalAlignment: TextInput.AlignVCenter
                            color: "#F5F5F7"
                            selectionColor: Qt.rgba(0.20, 0.83, 0.60, 0.35)
                            font.family: "SF Pro Text"
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            onTextChanged: root.appQuery = text
                            Keys.onPressed: event => {
                                if (event.key === Qt.Key_Left && (text.length === 0 || (event.modifiers & Qt.AltModifier))) {
                                    root.prevPageRequested();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Right && (text.length === 0 || (event.modifiers & Qt.AltModifier))) {
                                    root.nextPageRequested();
                                    event.accepted = true;
                                } else if (event.key === Qt.Key_Escape) {
                                    if (text.length > 0) text = "";
                                    else focus = false;
                                    event.accepted = true;
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: appSearchIn.text.length > 0
                        width: 16; height: 16; radius: 8
                        color: Qt.rgba(1, 1, 1, clrAppHov.hovered ? 0.20 : 0.10)
                        HoverHandler { id: clrAppHov }
                        Text {
                            anchors.centerIn: parent
                            text: "close"
                            font.family: "Material Symbols Rounded"
                            font.pixelSize: 11
                            color: "#FFFFFF"
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: { appSearchIn.text = ""; appSearchIn.forceActiveFocus(); }
                        }
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Text {
                    anchors.centerIn: parent
                    visible: root.filteredApps.length === 0
                    text: root.appsLoading ? "Loading apps…" : "No matching apps"
                    color: Qt.rgba(1, 1, 1, 0.45)
                    font.family: "SF Pro Text"
                    font.pixelSize: 11
                }

                ListView {
                    id: appsList
                    anchors.fill: parent
                    visible: root.filteredApps.length > 0
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.filteredApps
                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                        width: 4
                        contentItem: Rectangle {
                            radius: 2
                            color: Qt.rgba(1, 1, 1, 0.24)
                        }
                        background: Item {}
                    }

                    delegate: WaterGlass {
                        id: appRow
                        required property var modelData
                        readonly property string appId: String(modelData.id || "")
                        readonly property bool isRemoving: root.removingId === appId
                        readonly property bool isConfirm: root.confirmRemoveId === appId

                        width: appsList.width - 6
                        height: 30
                        radius: 11
                        borderless: true
                        hovered: appHov.hovered
                        tintColor: isConfirm ? "#FF453A" : "#ffffff"
                        baseAlpha: isConfirm ? 0.14 : 0.045
                        hoverAlpha: isConfirm ? 0.20 : 0.10
                        opacity: isRemoving ? 0.45 : 1.0
                        Behavior on opacity { NumberAnimation { duration: 120 } }

                        HoverHandler { id: appHov }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 7
                            spacing: 8

                            Item {
                                Layout.preferredWidth: 18
                                Layout.preferredHeight: 18
                                Layout.alignment: Qt.AlignVCenter
                                Image {
                                    anchors.fill: parent
                                    asynchronous: true
                                    mipmap: true
                                    smooth: true
                                    fillMode: Image.PreserveAspectFit
                                    sourceSize.width: 36
                                    sourceSize.height: 36
                                    source: root.appIconUrl(appRow.modelData)
                                }
                            }

                            Text {
                                text: String(appRow.modelData.name || appRow.appId)
                                color: "#F5F5F7"
                                font.family: "SF Pro Text"
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                                Layout.maximumWidth: 185
                            }

                            Text {
                                Layout.fillWidth: true
                                text: String(appRow.modelData.pkg || appRow.modelData.kind || "")
                                color: Qt.rgba(1, 1, 1, 0.42)
                                font.family: "SF Pro Text"
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                height: 20
                                width: remTxt.implicitWidth + 14
                                radius: 10
                                color: appRow.isConfirm
                                    ? Qt.rgba(1, 0.27, 0.23, remBtnHov.hovered ? 0.42 : 0.30)
                                    : (remBtnHov.hovered ? Qt.rgba(1, 0.27, 0.23, 0.22) : Qt.rgba(1, 1, 1, 0.07))
                                Behavior on color { ColorAnimation { duration: 120 } }
                                HoverHandler { id: remBtnHov }

                                Text {
                                    id: remTxt
                                    anchors.centerIn: parent
                                    text: appRow.isRemoving ? "…" : (appRow.isConfirm ? "Sure?" : "Remove")
                                    color: (appRow.isConfirm || remBtnHov.hovered) ? "#FF6961" : Qt.rgba(1, 1, 1, 0.78)
                                    font.family: "SF Pro Text"
                                    font.pixelSize: 9
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !appRow.isRemoving && root.removingId === ""
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.requestRemoveApp(appRow.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }

        // ===================== TAB 3: DISK CLEANER =====================
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.ramTab === "clean"

            Text {
                anchors.centerIn: parent
                visible: root.cleanItems.length === 0
                text: root.cleanLoading ? "Scanning caches…" : "Everything looks clean"
                color: Qt.rgba(1, 1, 1, 0.45)
                font.family: "SF Pro Text"
                font.pixelSize: 11
            }

            ListView {
                id: cleanList
                anchors.fill: parent
                visible: root.cleanItems.length > 0
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: root.cleanItems

                delegate: WaterGlass {
                    id: cRow
                    required property var modelData
                    readonly property string cid: String(modelData.id || "")
                    readonly property int kbVal: Number(modelData.kb || 0)
                    readonly property bool isCleaning: root.cleaningId === cid || root.cleaningId === "all"

                    width: cleanList.width
                    height: 36
                    radius: 11
                    borderless: true
                    hovered: cHov.hovered
                    baseAlpha: 0.045
                    hoverAlpha: 0.10
                    opacity: isCleaning ? 0.45 : 1.0
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                    HoverHandler { id: cHov }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 9
                        anchors.rightMargin: 8
                        spacing: 8

                        Text {
                            text: String(cRow.modelData.icon || "cleaning_services")
                            font.family: "Material Symbols Rounded"
                            font.pixelSize: 16
                            color: cRow.kbVal > 102400 ? "#FF9F0A" : root.ramLight
                            Layout.alignment: Qt.AlignVCenter
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text {
                                Layout.fillWidth: true
                                text: String(cRow.modelData.name || "")
                                color: "#F5F5F7"
                                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: String(cRow.modelData.desc || "")
                                color: Qt.rgba(1, 1, 1, 0.44)
                                font.family: "SF Pro Text"; font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                        }

                        Text {
                            text: root.fmtKb(cRow.kbVal)
                            color: cRow.kbVal > 102400 ? "#FF9F0A" : Qt.rgba(1, 1, 1, 0.68)
                            font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                        }

                        Rectangle {
                            height: 20
                            width: clnTxt.implicitWidth + 14
                            radius: 10
                            color: cRow.kbVal > 0
                                ? (clnBtnHov.hovered ? Qt.rgba(0.20, 0.83, 0.60, 0.28) : Qt.rgba(1, 1, 1, 0.08))
                                : "transparent"
                            Behavior on color { ColorAnimation { duration: 120 } }
                            HoverHandler { id: clnBtnHov }
                            Text {
                                id: clnTxt
                                anchors.centerIn: parent
                                text: cRow.isCleaning ? "…" : (cRow.kbVal > 0 ? "Clean" : "Clean")
                                color: cRow.kbVal > 0 ? (clnBtnHov.hovered ? "#FFFFFF" : root.ramLight) : Qt.rgba(1, 1, 1, 0.26)
                                font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.DemiBold
                            }
                            MouseArea {
                                anchors.fill: parent
                                enabled: cRow.kbVal > 0 && root.cleaningId === ""
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: root.runClean(cRow.cid)
                            }
                        }
                    }
                }
            }
        }
    }
}
