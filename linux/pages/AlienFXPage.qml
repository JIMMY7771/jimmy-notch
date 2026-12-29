import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import "../components"

Item {
    id: root

    property bool lightsOn: true
    property int brightness: 100
    property string preset: "custom"
    property string effect: "color"
    property color tint: "#7C3AED"
    property bool busy: false

    property int cpuTemp: 0
    property int gpuTemp: 0
    property int cpuFanRpm: 0
    property int gpuFanRpm: 0
    property string thermalProfile: "balanced"
    property bool boostActive: false
    property string kbdTitle: "Keyboard RGB"
    property string kbdDevice: ""
    property string kbdBackend: "none"
    property bool kbdHasRgb: true
    property bool kbdHasBacklight: true
    property bool kbdHasApp: false
    property string kbdAppCmd: ""

    readonly property string homeDir: Quickshell.env("HOME")
    readonly property string kbdScript: String(Qt.resolvedUrl("../scripts/kbd_rgb.py")).replace(/^file:\/\//, "")
    readonly property string statePath: homeDir + "/.local/state/jimmy/kbd-rgb.json"

    readonly property var quickModes: [
        { id: "white",     label: "White",   kind: "preset" },
        { id: "aurora",    label: "Aurora",  kind: "preset" },
        { id: "cyberpunk", label: "Cyber",   kind: "preset" },
        { id: "morph",     label: "Morph",   kind: "effect", c1: "#00E5FF", c2: "#7C3AED" },
        { id: "breath",    label: "Breath",  kind: "effect", c1: "#00E5FF", c2: "#000000" },
        { id: "rainbow",   label: "Rainbow", kind: "effect", c1: "#FF1838", c2: "#00D9FF" }
    ]

    readonly property var quickColors: [
        "#00D9FF",
        "#00FF9C",
        "#FFB020",
        "#FF1838",
        "#7C3AED",
        "#FFFFFF"
    ]

    function currentModeLabel() {
        if (root.busy) return "Applying…";
        if (!root.lightsOn) return "Off";
        var eff = String(root.effect || "color");
        var pre = String(root.preset || "custom");
        var name = (pre !== "custom") ? pre : eff;
        if (name === "cyberpunk") return "Cyber";
        if (name === "breath") return "Breath";
        return name.charAt(0).toUpperCase() + name.slice(1);
    }

    function isModeActive(m) {
        if (!root.lightsOn) return false;
        if (m.kind === "preset") return root.preset === m.id;
        return root.preset === "custom" && root.effect === m.id;
    }

    function applyState() {
        var raw = String(stateFile.text() || "").trim();
        if (!raw) return;
        try {
            var d = JSON.parse(raw);
            if (!d || typeof d !== "object") return;
            root.lightsOn = Boolean(d.on);
            root.brightness = Math.max(0, Math.min(100, Number(d.brightness) || 0));
            root.preset = String(d.preset || "custom");
            root.effect = String(d.effect || "color");
            if (d.tint) root.tint = String(d.tint);
        } catch (e) {}
    }

    function applyTelemetry(raw) {
        try {
            var d = JSON.parse(String(raw || "").trim());
            if (!d || typeof d !== "object") return;
            if (d.cpu) root.cpuTemp = Math.round(Number(d.cpu.temp || 0));
            if (d.gpu) root.gpuTemp = Math.round(Number(d.gpu.temp || 0));
            if (d.fans && Array.isArray(d.fans.items)) {
                root.cpuFanRpm = d.fans.items.length > 0 ? Math.round(Number(d.fans.items[0].rpm || 0)) : 0;
                root.gpuFanRpm = d.fans.items.length > 1 ? Math.round(Number(d.fans.items[1].rpm || 0)) : 0;
            }
            if (d.control && !centerAction.running) {
                root.thermalProfile = String(d.control.thermal_profile || "balanced");
                root.boostActive = Boolean(d.control.boost_active);
            }
            if (d.keyboard) {
                root.kbdBackend = String(d.keyboard.backend || "none");
                root.kbdTitle = String(d.keyboard.title || "Keyboard RGB");
                root.kbdDevice = String(d.keyboard.device || "");
                root.kbdHasRgb = Boolean(d.keyboard.has_rgb);
                root.kbdHasBacklight = Boolean(d.keyboard.has_backlight);
                root.kbdHasApp = Boolean(d.keyboard.has_app);
                root.kbdAppCmd = String(d.keyboard.app_cmd || "");
            }
            if (d.lighting && !actionProc.running) {
                root.lightsOn = Boolean(d.lighting.on);
                root.brightness = Math.max(0, Math.min(100, Number(d.lighting.brightness) || 0));
                root.preset = String(d.lighting.preset || "custom");
                root.effect = String(d.lighting.effect || "color");
                if (d.lighting.tint) root.tint = String(d.lighting.tint);
            }
        } catch (e) {}
    }

    function refreshTelemetry() {
        if (!telemetryProc.running && !centerAction.running) {
            telemetryProc.buf = "";
            telemetryProc.running = true;
        }
    }

    function runCtl(args) {
        if (actionProc.running) return;
        root.busy = true;
        actionProc.command = ["python3", root.kbdScript].concat(args);
        actionProc.running = true;
    }

    function runCenter(args) {
        if (telemetryProc.running) telemetryProc.running = false;
        if (centerAction.running) centerAction.running = false;
        centerAction.command = ["python3", root.kbdScript].concat(args);
        centerAction.running = true;
    }

    function toggleLights() {
        root.lightsOn = !root.lightsOn;
        runCtl(["toggle"]);
    }

    function setBrightness(pct) {
        var v = Math.max(0, Math.min(100, Math.round(pct)));
        root.brightness = v;
        root.lightsOn = v > 0;
        runCtl(["brightness", String(v)]);
    }

    function setPreset(name) {
        root.preset = name;
        root.lightsOn = name !== "off";
        runCtl(["preset", name]);
    }

    function setEffect(eff, c1, c2) {
        root.effect = eff;
        root.preset = "custom";
        root.lightsOn = eff !== "off";
        var cmd = ["effect", eff];
        if (c1) cmd.push(c1);
        if (c2) cmd.push(c2);
        runCtl(cmd);
    }

    function setColor(hex) {
        root.tint = hex;
        root.preset = "custom";
        root.effect = "color";
        root.lightsOn = true;
        runCtl(["color", hex]);
    }

    function setThermal(profile) {
        root.thermalProfile = profile;
        root.boostActive = false;
        runCenter(["thermal", profile]);
    }

    function toggleBoost() {
        var nextBoost = !root.boostActive;
        root.boostActive = nextBoost;
        runCenter(["fan", nextBoost ? "boost" : "auto"]);
    }

    function openGui() {
        if (!root.kbdAppCmd) return;
        Quickshell.execDetached([
            "/bin/sh", "-c",
            "exec \"$1\"", "_", root.kbdAppCmd
        ]);
    }

    Component.onCompleted: {
        applyState();
        refreshTelemetry();
    }
    onVisibleChanged: {
        if (visible) {
            stateFile.reload();
            refreshTelemetry();
        }
    }

    FileView {
        id: stateFile
        path: root.statePath
        watchChanges: true
        blockLoading: true
        printErrors: false
        onFileChanged: stateFile.reload()
        onLoaded: root.applyState()
    }

    Process {
        id: actionProc
        onExited: {
            root.busy = false;
            stateFile.reload();
        }
    }

    Process {
        id: centerAction
        onExited: root.refreshTelemetry()
    }

    Process {
        id: telemetryProc
        property string buf: ""
        command: ["python3", root.kbdScript, "state", "--json"]
        stdout: SplitParser { onRead: l => { telemetryProc.buf += l + "\n"; } }
        onExited: root.applyTelemetry(telemetryProc.buf)
    }

    Timer {
        interval: 3000
        running: root.visible
        repeat: true
        onTriggered: {
            stateFile.reload();
            root.refreshTelemetry();
        }
    }

    // Pure Seamless Apple Liquid Glass Layout (matching WidgetsPage System & HubPage grammar)
    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.topMargin: 4
        anchors.bottomMargin: 6
        spacing: 9

        // ROW 1: Vector Star Emblem + AlienFX Title + Live Temps/RPM + Vector Toggle Pills
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            // Crisp GPU-Bezier 4-point AlienFX star
            Item {
                Layout.preferredWidth: 16
                Layout.preferredHeight: 16
                Layout.alignment: Qt.AlignVCenter
                Shape {
                    anchors.centerIn: parent
                    width: 16; height: 16
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true
                    opacity: root.busy ? 0.5 : (root.lightsOn ? 1.0 : 0.42)
                    ShapePath {
                        fillColor: root.lightsOn ? Qt.rgba(root.tint.r, root.tint.g, root.tint.b, 0.28) : "transparent"
                        strokeColor: root.lightsOn ? root.tint : "#8E8E93"
                        strokeWidth: 1.55
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        PathSvg { path: "M 8 1.5 Q 8 8 14.5 8 Q 8 8 8 14.5 Q 8 8 1.5 8 Q 8 8 8 1.5 Z" }
                    }
                }
            }

            Text {
                text: root.kbdTitle
                color: "#F5F5F7"
                font.family: "SF Pro Display"
                font.pixelSize: 13
                font.weight: Font.Bold
                Layout.alignment: Qt.AlignVCenter
            }

            // Clean tabular telemetry readout (elides safely, zero layout jump)
            Text {
                visible: root.cpuTemp > 0 || root.kbdBackend === "none"
                text: root.cpuTemp > 0
                    ? ("CPU " + root.cpuTemp + "°" + (root.gpuTemp > 0 ? (" · GPU " + root.gpuTemp + "°") : ""))
                    : root.kbdDevice
                color: (root.cpuTemp >= 85 || root.gpuTemp >= 85) ? "#FF6961" : Qt.rgba(1, 1, 1, 0.50)
                font.family: "SF Pro Text"
                font.pixelSize: 10
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                elide: Text.ElideRight
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
            }
            Item { visible: root.cpuTemp <= 0 && root.kbdBackend !== "none"; Layout.fillWidth: true }

            // Hardware RGB App Pill (auto-shown only when detected)
            WaterGlass {
                visible: root.kbdHasApp
                Layout.preferredWidth: 54
                Layout.preferredHeight: 24
                radius: 12
                borderless: true
                hovered: appHov.hovered
                baseAlpha: 0.045; hoverAlpha: 0.11
                HoverHandler { id: appHov }
                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Text {
                        text: "App"
                        color: Qt.rgba(1, 1, 1, 0.82)
                        font.family: "SF Pro Text"
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Shape {
                        width: 10; height: 10
                        anchors.verticalCenter: parent.verticalCenter
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: Qt.rgba(1, 1, 1, 0.72)
                            strokeWidth: 1.4
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathSvg { path: "M 2.5 7.5 L 7.5 2.5 M 3.5 2.5 L 7.5 2.5 L 7.5 6.5" }
                        }
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openGui()
                }
            }

            // Power On/Off Pill (fixed width, zero jump between On & Off)
            WaterGlass {
                Layout.preferredWidth: 54
                Layout.preferredHeight: 24
                radius: 12
                borderless: true
                active: root.lightsOn
                hovered: pwrHov.hovered
                tintColor: "#ffffff"
                baseAlpha: 0.045; hoverAlpha: 0.12; activeAlpha: 0.18
                HoverHandler { id: pwrHov }
                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Shape {
                        width: 12; height: 12
                        anchors.verticalCenter: parent.verticalCenter
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true
                        ShapePath {
                            fillColor: "transparent"
                            strokeColor: root.lightsOn ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.55)
                            strokeWidth: 1.45
                            capStyle: ShapePath.RoundCap
                            PathSvg { path: "M 6 1.8 L 6 5.6 M 3.4 3.5 A 3.8 3.8 0 1 0 8.6 3.5" }
                        }
                    }
                    Text {
                        text: root.lightsOn ? "On" : "Off"
                        color: root.lightsOn ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.62)
                        font.family: "SF Pro Text"
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleLights()
                }
            }
        }

        // ROW 2: Apple Liquid Glass Brightness Capsule (exact WidgetsPage System slider) + Color Swatches Capsule
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            // Brightness Slider Capsule (exact WidgetsPage grammar: vector Sun + pill fill bar, zero ball thumb)
            WaterGlass {
                id: fxBriSlider
                Layout.fillWidth: true
                Layout.preferredWidth: 58
                height: 30
                radius: 15
                borderless: true
                hovered: fxBriHov.hovered
                baseAlpha: 0.045
                hoverAlpha: 0.09
                HoverHandler { id: fxBriHov }

                property real dragRatio: root.brightness / 100.0
                readonly property real ratio: fxBriMa.pressed ? dragRatio : (root.lightsOn ? root.brightness / 100.0 : 0.0)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    // Exact WidgetsPage 8-ray GPU Vector Sun Icon
                    Item {
                        Layout.preferredWidth: 16
                        Layout.preferredHeight: 16
                        Layout.alignment: Qt.AlignVCenter
                        Shape {
                            anchors.centerIn: parent
                            width: 15; height: 15
                            preferredRendererType: Shape.CurveRenderer
                            antialiasing: true
                            opacity: root.lightsOn ? 1.0 : 0.42
                            ShapePath {
                                fillColor: "#F5F5F7"; strokeColor: "transparent"
                                PathSvg { path: "M 7.5 4.7 A 2.8 2.8 0 1 0 7.5 10.3 A 2.8 2.8 0 1 0 7.5 4.7 Z" }
                            }
                            ShapePath {
                                fillColor: "transparent"; strokeColor: "#F5F5F7"
                                strokeWidth: 1.45; capStyle: ShapePath.RoundCap
                                PathSvg { path: "M 7.5 1.5 L 7.5 3.0 M 7.5 12.0 L 7.5 13.5 M 1.5 7.5 L 3.0 7.5 M 12.0 7.5 L 13.5 7.5 M 3.3 3.3 L 4.3 4.3 M 10.7 10.7 L 11.7 11.7 M 11.7 3.3 L 10.7 4.3 M 4.3 10.7 L 3.3 11.7" }
                            }
                        }
                    }

                    Item {
                        id: fxBriTrack
                        Layout.fillWidth: true
                        height: 18
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            height: fxBriHov.hovered || fxBriMa.pressed ? 8 : 7
                            radius: height / 2
                            color: Qt.rgba(1, 1, 1, 0.14)
                            Behavior on height { NumberAnimation { duration: 100 } }
                            Rectangle {
                                visible: fxBriSlider.ratio > 0
                                height: parent.height
                                radius: height / 2
                                width: Math.max(height, parent.width * Math.max(0, Math.min(1, fxBriSlider.ratio)))
                                color: (fxBriHov.hovered || fxBriMa.pressed) ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.80)
                                Behavior on width { enabled: !fxBriMa.pressed; NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                                Behavior on color { ColorAnimation { duration: 100 } }
                            }
                        }
                        MouseArea {
                            id: fxBriMa
                            anchors.fill: parent
                            enabled: !root.busy
                            cursorShape: Qt.PointingHandCursor
                            function setFromX(mx) {
                                fxBriSlider.dragRatio = Math.max(0, Math.min(1, mx / Math.max(1, fxBriTrack.width)));
                            }
                            onPressed: mouse => setFromX(mouse.x)
                            onPositionChanged: mouse => { if (pressed) setFromX(mouse.x); }
                            onReleased: root.setBrightness(Math.round(fxBriSlider.dragRatio * 100))
                        }
                    }

                    Text {
                        text: Math.round(fxBriSlider.ratio * 100) + "%"
                        color: Qt.rgba(1, 1, 1, 0.72)
                        font.family: "SF Pro Text"
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.features: ({ "tnum": 1 })
                        Layout.preferredWidth: 32
                        horizontalAlignment: Text.AlignRight
                    }
                }
            }

            // Color Swatches Capsule (matching 30px height & 15px radius)
            WaterGlass {
                Layout.fillWidth: true
                Layout.preferredWidth: 42
                height: 30
                radius: 15
                borderless: true
                hovered: colBarHov.hovered
                baseAlpha: 0.045
                hoverAlpha: 0.075
                HoverHandler { id: colBarHov }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 0

                    Repeater {
                        model: root.quickColors
                        delegate: Item {
                            id: swItem
                            required property string modelData
                            readonly property bool sel: root.lightsOn && root.preset === "custom" && root.effect === "color" && Qt.colorEqual(root.tint, modelData)
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Rectangle {
                                anchors.centerIn: parent
                                width: 16
                                height: 16
                                radius: 8
                                color: swItem.modelData
                                border.width: swItem.sel ? 2 : 0
                                border.color: "#FFFFFF"
                                scale: swH.hovered ? 1.12 : 1.0
                                Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
                                HoverHandler { id: swH }
                                MouseArea {
                                    anchors.fill: parent
                                    anchors.margins: -3
                                    enabled: !root.busy
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.setColor(swItem.modelData)
                                }
                            }
                        }
                    }
                }
            }
        }

        // ROW 3: Unified Borderless Liquid Glass Segmented Lighting Modes Capsule
        WaterGlass {
            Layout.fillWidth: true
            height: 28
            radius: 14
            borderless: true
            baseAlpha: 0.045
            hoverAlpha: 0.065

            RowLayout {
                anchors.fill: parent
                anchors.margins: 2
                spacing: 2

                Repeater {
                    model: root.quickModes
                    delegate: Rectangle {
                        id: modeSeg
                        required property var modelData
                        readonly property bool sel: root.isModeActive(modelData)
                        Layout.preferredWidth: 1
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 12
                        color: sel ? Qt.rgba(1, 1, 1, 0.16) : (mSegH.hovered ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
                        Behavior on color { ColorAnimation { duration: 140 } }
                        HoverHandler { id: mSegH }

                        Text {
                            anchors.centerIn: parent
                            text: modeSeg.modelData.label
                            color: modeSeg.sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.58)
                            font.family: "SF Pro Text"
                            font.pixelSize: 10
                            font.weight: modeSeg.sel ? Font.DemiBold : Font.Medium
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: !root.busy
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (modeSeg.modelData.kind === "preset") root.setPreset(modeSeg.modelData.id);
                                else root.setEffect(modeSeg.modelData.id, modeSeg.modelData.c1, modeSeg.modelData.c2);
                            }
                        }
                    }
                }
            }
        }

        // ROW 4: Exact WidgetsPage Thermal Segmented Capsule + 3-Blade Vector Fan G-Mode Pill
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            WaterGlass {
                Layout.fillWidth: true
                height: 28
                radius: 14
                borderless: true
                baseAlpha: 0.045
                hoverAlpha: 0.065

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 2
                    spacing: 2

                    Repeater {
                        model: [
                            { id: "quiet",       label: "Quiet" },
                            { id: "balanced",    label: "Balanced" },
                            { id: "performance", label: "Perf" }
                        ]
                        delegate: Rectangle {
                            id: thSeg
                            required property var modelData
                            readonly property bool sel: !root.boostActive && root.thermalProfile === modelData.id
                            Layout.preferredWidth: 1
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 12
                            color: sel ? Qt.rgba(1, 1, 1, 0.16) : (thSegH.hovered ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
                            Behavior on color { ColorAnimation { duration: 140 } }
                            HoverHandler { id: thSegH }

                            Text {
                                anchors.centerIn: parent
                                text: thSeg.modelData.label
                                color: thSeg.sel ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.56)
                                font.family: "SF Pro Text"
                                font.pixelSize: 10
                                font.weight: thSeg.sel ? Font.DemiBold : Font.Medium
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.setThermal(thSeg.modelData.id)
                            }
                        }
                    }
                }
            }

            // Exact WidgetsPage 3-Blade Vector Fan G-Mode Pill
            WaterGlass {
                id: gModePill
                Layout.preferredWidth: 96
                height: 28
                radius: 14
                borderless: true
                active: root.boostActive
                hovered: gmHov.hovered
                tintColor: root.boostActive ? "#64D2FF" : "#ffffff"
                baseAlpha: 0.045; hoverAlpha: 0.10; activeAlpha: 0.18
                HoverHandler { id: gmHov }

                Row {
                    anchors.centerIn: parent
                    spacing: 6

                    Item {
                        width: 13; height: 13
                        anchors.verticalCenter: parent.verticalCenter
                        RotationAnimation on rotation {
                            from: 0; to: 360; duration: 900
                            loops: Animation.Infinite
                            running: root.visible && root.boostActive
                        }
                        Repeater {
                            model: [0, 120, 240]
                            delegate: Shape {
                                required property int modelData
                                anchors.fill: parent
                                rotation: modelData
                                transformOrigin: Item.Center
                                preferredRendererType: Shape.CurveRenderer
                                antialiasing: true
                                ShapePath {
                                    fillColor: root.boostActive ? "#64D2FF" : "#F2F2F7"
                                    strokeColor: "transparent"
                                    PathSvg { path: "M 6.5 6.0 C 5.2 4.6 4.4 2.4 5.9 1.4 C 7.4 0.5 9.1 2.0 8.5 3.9 C 8.1 5.0 7.3 5.6 6.5 6.0 Z" }
                                }
                            }
                        }
                        Rectangle {
                            anchors.centerIn: parent
                            width: 3; height: 3; radius: 1.5
                            color: root.boostActive ? "#64D2FF" : "#FFFFFF"
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.boostActive ? "G-Mode" : "Auto"
                        color: root.boostActive ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.82)
                        font.family: "SF Pro Text"
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleBoost()
                }
            }
        }
    }
}
