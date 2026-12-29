import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io

Item {
    id: root

    property string city: "Detecting..."
    property string hijri: ""
    property string prevName: "Isha"
    property string prevTime: "--:--"
    property string nextName: "Fajr"
    property string nextTime: "--:--"
    property string remaining: ""
    property int remainingSec: -1
    property real progress: 0.25
    property bool adhanMuted: false
    property bool adhanPlaying: false
    property int preMin: 5
    property bool pickingCity: false
    property real orbPulse: 0.0
    readonly property bool inputFocused: pickingCity && citySearchIn.activeFocus

    readonly property string athanScript: String(Qt.resolvedUrl("../scripts/athan.py")).replace(/^file:\/\//, "")
    property bool athanBootstrapped: false
    readonly property var cities: ["Casablanca", "Rabat", "Marrakech", "Tanger", "Fes", "Agadir", "Khouribga", "Oujda"]

    // Droppy OLED Celestial Palette (crisp neon accent per prayer)
    readonly property color prayerAccent: {
        if (root.nextName === "Fajr") return "#38BDF8";
        if (root.nextName === "Dhuhr") return "#FACC15";
        if (root.nextName === "Asr") return "#FB923C";
        if (root.nextName === "Maghrib") return "#FB7185";
        return "#818CF8";
    }
    readonly property string prayerHex: {
        if (root.nextName === "Fajr") return "#38BDF8";
        if (root.nextName === "Dhuhr") return "#FACC15";
        if (root.nextName === "Asr") return "#FB923C";
        if (root.nextName === "Maghrib") return "#FB7185";
        return "#818CF8";
    }
    readonly property string prayerCoreHex: {
        if (root.nextName === "Fajr") return "#BAE6FD";
        if (root.nextName === "Dhuhr") return "#FEF08A";
        if (root.nextName === "Asr") return "#FED7AA";
        if (root.nextName === "Maghrib") return "#FECDD3";
        return "#C7D2FE";
    }
    readonly property string prayerGlowRgba: {
        if (root.nextName === "Fajr") return "rgba(56, 189, 248, 0.72)";
        if (root.nextName === "Dhuhr") return "rgba(250, 204, 21, 0.72)";
        if (root.nextName === "Asr") return "rgba(251, 146, 60, 0.72)";
        if (root.nextName === "Maghrib") return "rgba(251, 113, 133, 0.72)";
        return "rgba(129, 140, 248, 0.72)";
    }
    readonly property string prayerFillTop: {
        if (root.nextName === "Fajr") return "rgba(56, 189, 248, 0.24)";
        if (root.nextName === "Dhuhr") return "rgba(250, 204, 21, 0.24)";
        if (root.nextName === "Asr") return "rgba(251, 146, 60, 0.24)";
        if (root.nextName === "Maghrib") return "rgba(251, 113, 133, 0.24)";
        return "rgba(129, 140, 248, 0.24)";
    }
    readonly property string prayerHaloRgba: {
        if (root.nextName === "Fajr") return "rgba(56, 189, 248, 0.36)";
        if (root.nextName === "Dhuhr") return "rgba(250, 204, 21, 0.36)";
        if (root.nextName === "Asr") return "rgba(251, 146, 60, 0.36)";
        if (root.nextName === "Maghrib") return "rgba(251, 113, 133, 0.36)";
        return "rgba(129, 140, 248, 0.36)";
    }
    readonly property color prayerPillBg: Qt.rgba(prayerAccent.r, prayerAccent.g, prayerAccent.b, 0.14)

    readonly property string liveCountdown: {
        if (root.remainingSec > 0) {
            var h = Math.floor(root.remainingSec / 3600);
            var m = Math.floor((root.remainingSec % 3600) / 60);
            var s = root.remainingSec % 60;
            var mm = (m < 10 ? "0" : "") + m;
            var ss = (s < 10 ? "0" : "") + s;
            if (h > 0) return h + "h " + mm + "m";
            return m + "m " + ss + "s";
        }
        return root.remaining || "--";
    }

    function colorForPrayer(key) {
        if (key === "Fajr") return "#38BDF8";
        if (key === "Dhuhr") return "#FACC15";
        if (key === "Asr") return "#FB923C";
        if (key === "Maghrib") return "#FB7185";
        return "#A5B4FC";
    }

    property var prayers: [
        { key: "Fajr", label: "Fajr", time: "--:--" },
        { key: "Dhuhr", label: "Dhuhr", time: "--:--" },
        { key: "Asr", label: "Asr", time: "--:--" },
        { key: "Maghrib", label: "Maghrib", time: "--:--" },
        { key: "Isha", label: "Isha", time: "--:--" }
    ]

    function runAthanCmd(args) {
        if (athanCmdProc.running) athanCmdProc.running = false;
        athanCmdProc.buf = "";
        athanCmdProc.command = ["python3", root.athanScript].concat(args);
        athanCmdProc.running = true;
    }

    function cyclePreMin() {
        var opts = [0, 5, 10, 15];
        var next = opts[(opts.indexOf(root.preMin) + 1) % opts.length];
        root.preMin = next;
        root.runAthanCmd(["--set-pre", String(next)]);
    }

    function applyData(raw) {
        try {
            var d = JSON.parse(raw || "{}");
            if (d.city) root.city = String(d.city);
            root.hijri = String(d.hijri || "");
            if (d.prev) root.prevName = String(d.prev);
            if (d.prevTime) root.prevTime = String(d.prevTime);
            if (d.next) root.nextName = String(d.next);
            if (d.nextTime) root.nextTime = String(d.nextTime);
            root.remaining = String(d.remaining || "");
            if (typeof d.remainingSec === "number") root.remainingSec = Math.max(0, Math.floor(d.remainingSec));
            root.adhanMuted = Boolean(d.muted);
            root.adhanPlaying = Boolean(d.playing);
            if (typeof d.preMin === "number") root.preMin = d.preMin;
            if (typeof d.progress === "number") root.progress = Math.max(0.0, Math.min(1.0, d.progress));
            var sched = d.all || d.schedule || {};
            var keys = ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"];
            var list = [];
            for (var i = 0; i < keys.length; i++) {
                list.push({ key: keys[i], label: keys[i], time: String(sched[keys[i]] || "--:--") });
            }
            root.prayers = list;
            arcCanvas.requestPaint();
        } catch (e) {}
    }

    onVisibleChanged: {
        if (visible) {
            athanFile.reload();
            caelestiaAthanFile.reload();
            if (!athanBootstrapped && root.nextTime === "--:--") {
                athanBootstrapped = true;
                root.runAthanCmd(["--once"]);
            }
            arcCanvas.requestPaint();
        } else {
            root.pickingCity = false;
        }
    }
    onOrbPulseChanged: if (visible && !pickingCity) arcCanvas.requestPaint()

    FileView {
        id: athanFile
        path: Quickshell.env("HOME") + "/.local/share/jimmy/athan/bar.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: athanFile.reload()
        onLoaded: root.applyData(athanFile.text())
        onLoadFailed: {
            if (!root.athanBootstrapped) {
                root.athanBootstrapped = true;
                root.runAthanCmd(["--once"]);
            }
        }
    }

    FileView {
        id: caelestiaAthanFile
        path: Quickshell.env("HOME") + "/.local/share/caelestia-athan/bar.json"
        watchChanges: true; blockLoading: true; printErrors: false
        onFileChanged: caelestiaAthanFile.reload()
        onLoaded: if (!athanFile.text()) root.applyData(caelestiaAthanFile.text())
    }

    Process {
        id: athanCmdProc
        property string buf: ""
        stdout: SplitParser { onRead: l => { athanCmdProc.buf += l; } }
        onExited: {
            if (athanCmdProc.buf.trim().length > 0) root.applyData(athanCmdProc.buf.trim());
            athanFile.reload();
        }
    }

    Timer {
        interval: 1000
        running: root.visible && root.remainingSec > 0
        repeat: true
        onTriggered: root.remainingSec = Math.max(0, root.remainingSec - 1)
    }

    SequentialAnimation {
        running: root.visible && !root.pickingCity
        loops: Animation.Infinite
        NumberAnimation { target: root; property: "orbPulse"; from: 0.0; to: 1.0; duration: 950; easing.type: Easing.InOutSine }
        NumberAnimation { target: root; property: "orbPulse"; from: 1.0; to: 0.0; duration: 950; easing.type: Easing.InOutSine }
    }

    // 1) Clean Matte City Selector Overlay
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.topMargin: 2
        anchors.bottomMargin: 4
        visible: root.pickingCity
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Rectangle {
                width: 30; height: 30; radius: 15
                color: backMa.pressed ? "#18181B" : (backHov.hovered ? "#2E2E34" : "#202024")
                border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.08)
                HoverHandler { id: backHov }

                Shape {
                    anchors.centerIn: parent
                    width: 14; height: 14
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true; smooth: true
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: "#E5E5EA"
                        strokeWidth: 2.0; capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                        PathSvg { path: "M9 3 L5 7 L9 11" }
                    }
                }
                MouseArea { id: backMa; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.pickingCity = false }
            }

            Text {
                text: "City"
                color: "#FFFFFF"
                font.family: "SF Pro Display"; font.pixelSize: 15; font.weight: Font.Bold
            }

            // Worldwide City Search Input
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                radius: 14
                color: "#141418"
                border.width: 1
                border.color: citySearchIn.activeFocus ? Qt.rgba(root.prayerAccent.r, root.prayerAccent.g, root.prayerAccent.b, 0.55) : Qt.rgba(1, 1, 1, 0.10)

                TextInput {
                    id: citySearchIn
                    anchors.fill: parent
                    anchors.leftMargin: 11
                    anchors.rightMargin: 11
                    verticalAlignment: TextInput.AlignVCenter
                    color: "#FFFFFF"
                    font.family: "SF Pro Text"; font.pixelSize: 11
                    clip: true
                    selectByMouse: true
                    Keys.onReturnPressed: {
                        var q = text.trim();
                        if (q.length > 0) {
                            root.city = q;
                            root.pickingCity = false;
                            text = "";
                            root.runAthanCmd(["--set-city", q]);
                        }
                    }
                    Keys.onEscapePressed: root.pickingCity = false
                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: citySearchIn.text.length === 0
                        text: "Type any city + Enter..."
                        color: "#6C6C76"
                        font.family: "SF Pro Text"; font.pixelSize: 11
                    }
                }
            }

            // Auto-detect Location Button
            Rectangle {
                width: 30; height: 28; radius: 14
                color: autoLocMa.pressed ? "#18181B" : (autoLocHov.hovered ? "#2E2E34" : "#202024")
                border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.08)
                HoverHandler { id: autoLocHov }
                Text {
                    anchors.centerIn: parent
                    text: "my_location"
                    font.family: "Material Symbols Rounded"; font.pixelSize: 15
                    color: autoLocHov.hovered ? root.prayerAccent : "#D4D4DC"
                }
                MouseArea {
                    id: autoLocMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.city = "Detecting...";
                        root.pickingCity = false;
                        root.runAthanCmd(["--auto-city"]);
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: 4
            rowSpacing: 8
            columnSpacing: 8

            Repeater {
                model: root.cities
                delegate: Rectangle {
                    id: cTile
                    required property string modelData
                    readonly property bool isCur: modelData.toLowerCase() === root.city.toLowerCase()
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 12
                    color: isCur ? root.prayerPillBg : (cHov.hovered ? "#202025" : "#141417")
                    border.width: 1
                    border.color: isCur ? Qt.rgba(root.prayerAccent.r, root.prayerAccent.g, root.prayerAccent.b, 0.45) : Qt.rgba(1, 1, 1, 0.06)
                    Behavior on color { ColorAnimation { duration: 130 } }

                    HoverHandler { id: cHov }

                    Text {
                        anchors.centerIn: parent
                        text: cTile.modelData
                        color: cTile.isCur ? root.prayerAccent : "#D4D4DC"
                        font.family: "SF Pro Text"; font.pixelSize: 12
                        font.weight: cTile.isCur ? Font.DemiBold : Font.Medium
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.city = cTile.modelData;
                            root.pickingCity = false;
                            root.runAthanCmd(["--set-city", cTile.modelData]);
                        }
                    }
                }
            }
        }
    }

    // 2) Main Droppy OLED Prayer Dashboard
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.topMargin: 2
        anchors.bottomMargin: 4
        visible: !root.pickingCity
        spacing: 8

        // ROW 1: Hero Time & Prayer Name on Left  |  Countdown Pill + 3 Circular Controls on Right
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 52
            spacing: 8

            Column {
                Layout.alignment: Qt.AlignVCenter
                spacing: 1

                Row {
                    spacing: 8

                    Text {
                        id: heroTimeTxt
                        text: root.nextTime
                        color: "#FFFFFF"
                        font.family: "SF Pro Display"
                        font.pixelSize: 32
                        font.weight: Font.Bold
                        font.letterSpacing: -0.7
                        font.features: ({ "tnum": 1 })
                    }

                    Text {
                        anchors.baseline: heroTimeTxt.baseline
                        text: root.nextName
                        color: root.prayerAccent
                        font.family: "SF Pro Display"
                        font.pixelSize: 18
                        font.weight: Font.DemiBold
                    }
                }

                // Clean City Switcher + Hijri Date
                Row {
                    spacing: 6

                    Item {
                        width: cityRow.implicitWidth
                        height: 16
                        HoverHandler { id: cityHov }

                        Row {
                            id: cityRow
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3
                            Text {
                                text: root.city
                                color: cityHov.hovered ? "#FFFFFF" : "#A4A4AC"
                                font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.Medium
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }
                            Text {
                                text: "▾"
                                color: cityHov.hovered ? root.prayerAccent : "#6C6C76"
                                font.family: "SF Pro Text"; font.pixelSize: 10
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.pickingCity = true
                        }
                    }

                    Text {
                        visible: root.hijri.length > 0 && root.width >= 430
                        text: "·  " + root.hijri
                        color: "#6A6A74"
                        font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Normal
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Seamless Borderless Live Countdown directly on background (no pill box!)
            Row {
                id: cdRow
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 10
                spacing: 6

                Rectangle {
                    width: 5; height: 5; radius: 2.5
                    color: root.prayerAccent
                    opacity: 0.45 + root.orbPulse * 0.55
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    text: root.liveCountdown
                    color: root.prayerAccent
                    font.family: "SF Pro Text"
                    font.pixelSize: 13
                    font.weight: Font.Bold
                    font.features: ({ "tnum": 1 })
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            // Seamless Borderless Play / Stop Adhan Icon
            Rectangle {
                Layout.preferredWidth: 26; Layout.preferredHeight: 26; radius: 13
                color: root.adhanPlaying
                    ? Qt.rgba(1, 0.27, 0.23, 0.22)
                    : (playMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : (playHov.hovered ? Qt.rgba(1, 1, 1, 0.09) : "transparent"))
                scale: playMa.pressed ? 0.90 : 1.0
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 6
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                HoverHandler { id: playHov }

                Shape {
                    visible: !root.adhanPlaying
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: 1
                    width: 10; height: 11
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true; smooth: true
                    ShapePath {
                        strokeWidth: -1
                        fillColor: playHov.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.78)
                        PathSvg { path: "M 1.0,1.6 C 1.0,0.8 1.9,0.3 2.7,0.8 L 8.8,4.6 C 9.5,5.0 9.5,6.0 8.8,6.4 L 2.7,10.2 C 1.9,10.7 1.0,10.2 1.0,9.4 Z" }
                    }
                }
                Rectangle {
                    visible: root.adhanPlaying
                    anchors.centerIn: parent
                    width: 9; height: 9; radius: 2
                    color: "#FF453A"
                }

                MouseArea {
                    id: playMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.runAthanCmd(root.adhanPlaying ? ["--stop"] : ["--test", root.nextName || "Asr"])
                }
            }

            // Seamless Borderless Mute / Unmute Adhan Icon
            Rectangle {
                Layout.preferredWidth: 26; Layout.preferredHeight: 26; radius: 13
                color: root.adhanMuted
                    ? Qt.rgba(1, 0.27, 0.23, 0.18)
                    : (muteMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : (muteHov.hovered ? Qt.rgba(1, 1, 1, 0.09) : "transparent"))
                scale: muteMa.pressed ? 0.90 : 1.0
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 6
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                HoverHandler { id: muteHov }

                Shape {
                    anchors.centerIn: parent
                    width: 24; height: 24
                    scale: 15.0 / 24.0
                    transformOrigin: Item.Center
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true; smooth: true

                    ShapePath {
                        strokeWidth: -1
                        fillColor: root.adhanMuted ? "#FF6961" : (muteHov.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.78))
                        PathSvg { path: "M3.4 9.1 H6.7 L11.5 5.1 C12.1 4.6 13.0 5.0 13.0 5.8 V18.2 C13.0 19.0 12.1 19.4 11.5 18.9 L6.7 14.9 H3.4 C2.6 14.9 2.0 14.3 2.0 13.5 V10.5 C2.0 9.7 2.6 9.1 3.4 9.1 Z" }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: root.adhanMuted ? "transparent" : (muteHov.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.78))
                        strokeWidth: 2.0; capStyle: ShapePath.RoundCap
                        PathSvg { path: "M15.8 9.2 C17.1 10.7 17.1 13.3 15.8 14.8 M18.6 6.8 C20.9 9.7 20.9 14.3 18.6 17.2" }
                    }
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: root.adhanMuted ? "#FF6961" : "transparent"
                        strokeWidth: 2.2; capStyle: ShapePath.RoundCap
                        PathSvg { path: "M4.0 4.0 L20.0 20.0" }
                    }
                }

                MouseArea {
                    id: muteMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.runAthanCmd(["--toggle-mute"])
                }
            }

            // Seamless Borderless Pre-Alert Text (5m / 10m / 15m / Off)
            Rectangle {
                Layout.preferredHeight: 26
                Layout.preferredWidth: preTxt.implicitWidth + 10
                radius: 13
                color: preMa.pressed ? Qt.rgba(1, 1, 1, 0.14) : (preHov.hovered ? Qt.rgba(1, 1, 1, 0.09) : "transparent")
                scale: preMa.pressed ? 0.92 : 1.0
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 6
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }

                HoverHandler { id: preHov }

                Text {
                    id: preTxt
                    anchors.centerIn: parent
                    text: root.preMin > 0 ? (root.preMin + "m") : "Off"
                    color: root.preMin > 0 ? (preHov.hovered ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.76)) : "#6C6C76"
                    font.family: "SF Pro Text"
                    font.pixelSize: 11
                    font.weight: Font.Bold
                    font.features: ({ "tnum": 1 })
                }

                MouseArea {
                    id: preMa
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.cyclePreMin()
                }
            }
        }

        // ROW 2: Luminous Celestial Solar Horizon Arc (Droppy Neon Glow + Breathing Orb)
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            spacing: 10

            Text {
                text: root.prevName + " " + root.prevTime
                color: "#6C6C76"
                font.family: "SF Pro Text"
                font.pixelSize: 11
                font.weight: Font.Medium
                font.features: ({ "tnum": 1 })
                Layout.alignment: Qt.AlignVCenter
            }

            Canvas {
                id: arcCanvas
                Layout.fillWidth: true
                Layout.fillHeight: true
                antialiasing: true
                renderStrategy: Canvas.Cooperative

                onPaint: {
                    var ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    if (width < 30 || height < 14) return;

                    var padX = 8;
                    var spanW = width - padX * 2;
                    var baseY = height - 6;
                    var archH = Math.min(18, height - 12);
                    var prog = Math.max(0.03, Math.min(0.98, root.progress));

                    function arcY(t) {
                        return baseY - Math.sin(t * Math.PI) * archH;
                    }

                    // Full subtle ghost horizon arc
                    ctx.beginPath();
                    for (var i = 0; i <= 48; i++) {
                        var t = i / 48.0;
                        var x = padX + t * spanW;
                        var y = arcY(t);
                        if (i === 0) ctx.moveTo(x, y);
                        else ctx.lineTo(x, y);
                    }
                    ctx.strokeStyle = "rgba(255, 255, 255, 0.13)";
                    ctx.lineWidth = 1.6;
                    ctx.lineCap = "round";
                    ctx.stroke();

                    // Active illuminated celestial arc up to current progress
                    var steps = Math.max(2, Math.round(prog * 48));
                    var tipX = padX + prog * spanW;
                    var tipY = arcY(prog);

                    // Soft radial gradient under active arc
                    var fillGrad = ctx.createLinearGradient(0, baseY - archH, 0, baseY + 2);
                    fillGrad.addColorStop(0.0, root.prayerFillTop);
                    fillGrad.addColorStop(1.0, "rgba(0, 0, 0, 0.0)");
                    ctx.beginPath();
                    ctx.moveTo(padX, baseY);
                    for (var k = 0; k <= steps; k++) {
                        var tk = (k / steps) * prog;
                        ctx.lineTo(padX + tk * spanW, arcY(tk));
                    }
                    ctx.lineTo(tipX, baseY);
                    ctx.closePath();
                    ctx.fillStyle = fillGrad;
                    ctx.fill();

                    // Luminous glowing stroke
                    ctx.save();
                    ctx.shadowColor = root.prayerGlowRgba;
                    ctx.shadowBlur = 10;
                    ctx.beginPath();
                    for (var s = 0; s <= steps; s++) {
                        var ts = (s / steps) * prog;
                        var sx = padX + ts * spanW;
                        var sy = arcY(ts);
                        if (s === 0) ctx.moveTo(sx, sy);
                        else ctx.lineTo(sx, sy);
                    }
                    ctx.strokeStyle = root.prayerHex;
                    ctx.lineWidth = 2.4;
                    ctx.lineCap = "round";
                    ctx.stroke();
                    ctx.restore();

                    // Breathing glowing celestial orb
                    var haloR = 7.5 + root.orbPulse * 4.0;
                    var orbGrad = ctx.createRadialGradient(tipX, tipY, 1.0, tipX, tipY, haloR);
                    orbGrad.addColorStop(0.0, root.prayerHaloRgba);
                    orbGrad.addColorStop(1.0, "rgba(0, 0, 0, 0.0)");
                    ctx.beginPath();
                    ctx.arc(tipX, tipY, haloR, 0, Math.PI * 2);
                    ctx.fillStyle = orbGrad;
                    ctx.fill();

                    ctx.save();
                    ctx.shadowColor = root.prayerGlowRgba;
                    ctx.shadowBlur = 8;
                    ctx.beginPath();
                    ctx.arc(tipX, tipY, 3.6, 0, Math.PI * 2);
                    ctx.fillStyle = root.prayerCoreHex;
                    ctx.fill();
                    ctx.restore();
                }
            }

            Text {
                text: root.nextTime
                color: root.prayerAccent
                font.family: "SF Pro Text"
                font.pixelSize: 11
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                Layout.alignment: Qt.AlignVCenter
            }
        }

        // ROW 3: 5 Ultra-Clean OLED Prayer Tiles (Zero Glossy Box Clutter)
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 62
            spacing: 7

            Repeater {
                model: root.prayers
                delegate: Rectangle {
                    id: pTile
                    required property var modelData
                    required property int index
                    readonly property bool isNext: modelData.key === root.nextName
                    readonly property color pCol: root.colorForPrayer(modelData.key)

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    radius: 14
                    color: tileHov.hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent"
                    border.width: 0
                    Behavior on color { ColorAnimation { duration: 150 } }

                    HoverHandler { id: tileHov }

                    Column {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: pTile.isNext ? -2 : 0
                        spacing: 3

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: pTile.modelData.label
                            color: pTile.isNext ? pTile.pCol : "#9898A2"
                            font.family: "SF Pro Text"
                            font.pixelSize: pTile.isNext ? 13 : 12
                            font.weight: pTile.isNext ? Font.Bold : Font.DemiBold
                            font.letterSpacing: 0.2
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: pTile.modelData.time
                            color: pTile.isNext ? "#FFFFFF" : "#E4E4EA"
                            font.family: "SF Pro Display"
                            font.pixelSize: pTile.isNext ? 19 : 17
                            font.weight: pTile.isNext ? Font.Bold : Font.DemiBold
                            font.letterSpacing: -0.3
                            font.features: ({ "tnum": 1 })
                        }
                    }

                    // Minimal luminous bottom indicator bar on active next prayer
                    Rectangle {
                        visible: pTile.isNext
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 24
                        height: 2.5
                        radius: 1.25
                        color: pTile.pCol
                    }
                }
            }
        }
    }
}
