import QtQuick
import QtQuick.Shapes

Item {
    id: root

    property bool hovered: false
    property bool sleepy: false
    property bool working: false
    property bool listening: false
    property bool thinking: false
    property bool speaking: false
    property bool musicPlaying: false
    property bool compact: false
    property bool reducedAnimation: false
    property string stateMode: "" // "idle"|"listening"|"thinking"|"speaking"|"working"|"success"|"error"|"sleeping"
    property string reactMood: "" // "" | "charge" | "full" | "unplug" | "bt" | "notif" | "success" | "error"
    property real batteryPct: 0.8
    property real eyeScaleY: 1.0
    property real reactBounce: 1.0
    property real speakPulse: 1.0
    property real chargeFill: 0.0
    property real chargeGlow: 1.0
    property real powerDim: 1.0
    property int blinkCount: 0
    property real gazeX: 0.0   // -1..1
    property real gazeY: 0.25  // -0.25..1
    property bool cursorNear: false

    readonly property string effectiveState: {
        if (stateMode.length > 0) return stateMode;
        if (sleepy) return "sleeping";
        if (reactMood === "error") return "error";
        if (reactMood === "success") return "success";
        if (listening) return "listening";
        if (speaking) return "speaking";
        if (thinking) return "thinking";
        if (working) return "working";
        return "idle";
    }

    readonly property bool alertState: hovered || cursorNear || (reactMood.length > 0 && reactMood !== "unplug" && reactMood !== "charge" && reactMood !== "full") || effectiveState === "listening" || effectiveState === "error"
    readonly property color moodColor: {
        if (reactMood === "charge" || reactMood === "full" || reactMood === "unplug") return "#ffffff";
        if (effectiveState === "error") return "#ffb4ab";
        if (effectiveState === "success") return "#7ef5a2";
        if (effectiveState === "listening" || reactMood === "notif") return "#f4b2e2";
        if (effectiveState === "speaking") return "#a875ff";
        if (effectiveState === "thinking") return "#c8b5f5";
        if (effectiveState === "working" || reactMood === "bt") return "#bd95ff";
        return "#ffffff";
    }
    readonly property real sleepyBreath: (effectiveState === "sleeping") ? 0.45 : 1.0

    implicitWidth: compact ? 36 : 80
    implicitHeight: compact ? 20 : 28

    onReactMoodChanged: {
        if (reactMood === "charge") {
            powerOffAnim.stop();
            fullChargeAnim.stop();
            chargeFillAnim.restart();
        } else if (reactMood === "full") {
            powerOffAnim.stop();
            chargeFillAnim.stop();
            fullChargeAnim.restart();
        } else if (reactMood === "unplug") {
            chargeFillAnim.stop();
            fullChargeAnim.stop();
            powerOffAnim.restart();
        } else {
            powerDim = 1.0;
            chargeGlow = 1.0;
            reactBounce = 1.0;
        }
        if (reactMood.length > 0 && reactMood !== "unplug" && reactMood !== "full" && !root.reducedAnimation) reactBounceAnim.restart();
    }
    onEffectiveStateChanged: {
        if ((effectiveState === "success" || effectiveState === "error" || effectiveState === "listening") && !root.reducedAnimation) {
            reactBounceAnim.restart();
        }
    }

    Timer {
        id: blinkTimer
        interval: 3800
        running: root.visible && root.effectiveState !== "sleeping" && root.reactMood !== "unplug" && !root.reducedAnimation
        repeat: true
        onTriggered: {
            root.blinkCount = (root.blinkCount + 1) % 4;
            if (root.blinkCount === 0) doubleBlinkAnim.restart();
            else blinkAnim.restart();
            interval = 2800 + Math.floor(Math.random() * 2600);
        }
    }

    SequentialAnimation {
        id: reactBounceAnim
        loops: root.effectiveState === "success" ? 7 : 1
        NumberAnimation { target: root; property: "reactBounce"; from: 1.0; to: 1.22; duration: 160; easing.type: Easing.OutBack; easing.overshoot: 1.4 }
        NumberAnimation { target: root; property: "reactBounce"; from: 1.22; to: 1.0; duration: 260; easing.type: Easing.OutCubic }
        onStopped: root.reactBounce = 1.0
    }

    // Power-on fill: fills bottom-to-top in white twice
    SequentialAnimation {
        id: chargeFillAnim
        PropertyAction { target: root; property: "powerDim"; value: 1.0 }
        SequentialAnimation {
            loops: 2
            PropertyAction { target: root; property: "chargeFill"; value: 0.05 }
            NumberAnimation { target: root; property: "chargeFill"; from: 0.05; to: Math.max(0.24, Math.min(1.0, root.batteryPct)); duration: 650; easing.type: Easing.OutCubic }
        }
    }

    // Continuous subtle charging wave while in charge mood (skip dip if already ~100%)
    SequentialAnimation on chargeFill {
        running: root.visible && root.reactMood === "charge" && !chargeFillAnim.running && !root.reducedAnimation && root.batteryPct < 0.99
        loops: Animation.Infinite
        NumberAnimation { to: Math.min(1.0, Math.max(0.24, root.batteryPct) + 0.12); duration: 900; easing.type: Easing.InOutSine }
        NumberAnimation { to: Math.max(0.18, root.batteryPct - 0.03); duration: 900; easing.type: Easing.InOutSine }
    }

    // 100% maxed-out steady bigger + bright white
    SequentialAnimation {
        id: fullChargeAnim
        PropertyAction { target: root; property: "powerDim"; value: 1.0 }
        PropertyAction { target: root; property: "chargeFill"; value: 1.0 }
        NumberAnimation { target: root; property: "reactBounce"; to: 1.18; duration: 220; easing.type: Easing.OutBack }
    }

    SequentialAnimation on chargeGlow {
        running: root.visible && root.reactMood === "full" && !fullChargeAnim.running && !root.reducedAnimation
        loops: Animation.Infinite
        NumberAnimation { from: 1.1; to: 1.65; duration: 650; easing.type: Easing.InOutSine }
        NumberAnimation { from: 1.65; to: 1.1; duration: 650; easing.type: Easing.InOutSine }
    }

    // Power-off dim (white eyes stay white, just lower brightness)
    SequentialAnimation {
        id: powerOffAnim
        NumberAnimation { target: root; property: "powerDim"; from: 1.0; to: 0.70; duration: 280; easing.type: Easing.OutCubic }
        PauseAnimation { duration: 1500 }
        NumberAnimation { target: root; property: "powerDim"; to: 1.0; duration: 380; easing.type: Easing.InOutSine }
    }

    SequentialAnimation on speakPulse {
        running: root.visible && (root.effectiveState === "speaking" || root.effectiveState === "listening") && !root.reducedAnimation
        loops: Animation.Infinite
        NumberAnimation { from: 0.90; to: 1.14; duration: 220; easing.type: Easing.InOutSine }
        NumberAnimation { from: 1.14; to: 0.90; duration: 220; easing.type: Easing.InOutSine }
    }

    SequentialAnimation {
        id: blinkAnim
        NumberAnimation { target: root; property: "eyeScaleY"; from: 1.0; to: 0.08; duration: 55; easing.type: Easing.InQuad }
        NumberAnimation { target: root; property: "eyeScaleY"; from: 0.08; to: 1.0; duration: 90; easing.type: Easing.OutBack; easing.overshoot: 0.8 }
    }

    SequentialAnimation {
        id: doubleBlinkAnim
        NumberAnimation { target: root; property: "eyeScaleY"; from: 1.0; to: 0.08; duration: 50; easing.type: Easing.InQuad }
        NumberAnimation { target: root; property: "eyeScaleY"; from: 0.08; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
        PauseAnimation { duration: 110 }
        NumberAnimation { target: root; property: "eyeScaleY"; from: 1.0; to: 0.08; duration: 50; easing.type: Easing.InQuad }
        NumberAnimation { target: root; property: "eyeScaleY"; from: 0.08; to: 1.0; duration: 85; easing.type: Easing.OutBack; easing.overshoot: 0.8 }
    }

    // Static dim opacity when sleeping (zero idle GPU/CPU wakeups)

    // 8-State OLED Jimmy Eyes with smooth state transitions & 165Hz blinks
    Row {
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: root.effectiveState === "sleeping" ? 0 : (((root.effectiveState === "thinking" || root.effectiveState === "working") ? 0.0 : root.gazeX) * (root.compact ? 3.5 : 11))
        anchors.verticalCenterOffset: root.effectiveState === "sleeping" ? 1 : (((root.effectiveState === "thinking" || root.effectiveState === "working") ? -0.85 : root.gazeY) * (root.compact ? 1.8 : 3.2))
        spacing: root.compact ? 6 : (root.alertState ? 15 : 13)

        Behavior on anchors.horizontalCenterOffset { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
        Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
        Behavior on spacing { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Repeater {
            model: 2
            delegate: Item {
                required property int index
                readonly property bool isRight: index === 1
                readonly property real eyeW: root.compact ? 9 : (root.alertState ? 15 : 14)
                readonly property real eyeH: {
                    if (root.effectiveState === "sleeping") return root.compact ? 2.5 : 3.0;
                    if (root.effectiveState === "working") return root.compact ? 10.0 : 15.0;
                    if (root.effectiveState === "success") return root.compact ? 11.0 : 16.5;
                    if (root.alertState) return root.compact ? 13.0 : 19.5;
                    return root.compact ? 12.0 : 18.0;
                }
                readonly property real perspectiveScale: (root.effectiveState === "sleeping") ? 1.0 : (root.reactBounce * ((root.effectiveState === "speaking" || root.effectiveState === "listening") ? root.speakPulse : 1.0))

                width: eyeW
                height: eyeH
                anchors.verticalCenter: parent.verticalCenter
                rotation: {
                    if (root.effectiveState === "sleeping") return 0;
                    if (root.effectiveState === "error") return isRight ? 10 : -10;
                    return 0;
                }
                scale: perspectiveScale

                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutBack; easing.overshoot: 0.6 } }
                Behavior on rotation { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

                transform: Scale {
                    origin.x: eyeW / 2
                    origin.y: eyeH / 2
                    yScale: (root.effectiveState === "sleeping") ? 1.0 : root.eyeScaleY
                }

                // Studio-smooth GPU CurveRenderer pure white capsule eye (zero polygon faceting or clip aliasing)
                Item {
                    id: eyeCore
                    anchors.fill: parent
                    opacity: root.powerDim
                    readonly property real w: Math.max(2, width)
                    readonly property real h: Math.max(2, height)
                    readonly property real r: Math.min(w * 0.5, h * 0.5)
                    readonly property real c: r * 0.447715
                    property real errorMix: 0.0
                    property real workMix: 1.0
                    property real successMix: 0.0
                    SequentialAnimation on errorMix {
                        running: root.visible && root.effectiveState === "error" && !root.reducedAnimation
                        loops: Animation.Infinite
                        NumberAnimation { from: 0.0; to: 1.0; duration: 650; easing.type: Easing.InOutSine }
                        NumberAnimation { from: 1.0; to: 0.0; duration: 650; easing.type: Easing.InOutSine }
                    }
                    SequentialAnimation on workMix {
                        running: root.visible && (root.effectiveState === "working" || root.effectiveState === "thinking") && !root.reducedAnimation
                        loops: Animation.Infinite
                        NumberAnimation { from: 0.12; to: 0.92; duration: 600; easing.type: Easing.InOutSine }
                        NumberAnimation { from: 0.92; to: 0.12; duration: 600; easing.type: Easing.InOutSine }
                    }
                    SequentialAnimation on successMix {
                        running: root.visible && root.effectiveState === "success" && !root.reducedAnimation
                        loops: Animation.Infinite
                        NumberAnimation { from: 0.0; to: 1.0; duration: 480; easing.type: Easing.InOutSine }
                        NumberAnimation { from: 1.0; to: 0.0; duration: 480; easing.type: Easing.InOutSine }
                    }
                    readonly property color eyeFill: {
                        if (root.effectiveState === "error") {
                            var m = eyeCore.errorMix;
                            return Qt.rgba(1.0, 0.48 + 0.44 * m, 0.48 + 0.44 * m, 0.78 + 0.10 * m);
                        }
                        if (root.effectiveState === "working" || root.effectiveState === "thinking") {
                            return Qt.rgba(1.0, 1.0, 1.0, eyeCore.workMix);
                        }
                        if (root.effectiveState === "success") {
                            var s = eyeCore.successMix;
                            return Qt.rgba(0.38 + 0.62 * s, 0.68 + 0.32 * s, 1.0, 0.86 + 0.04 * s);
                        }
                        if (root.reactMood === "charge") return Qt.rgba(1, 1, 1, 0.18);
                        return "#ffffff";
                    }

                    component EyeCapsuleShape: Shape {
                        property color capsuleColor: "#ffffff"
                        width: eyeCore.w
                        height: eyeCore.h
                        preferredRendererType: Shape.CurveRenderer
                        antialiasing: true

                        ShapePath {
                            strokeWidth: -1
                            strokeColor: "transparent"
                            fillColor: capsuleColor
                            startX: eyeCore.r; startY: 0
                            PathLine { x: eyeCore.w - eyeCore.r; y: 0 }
                            PathCubic {
                                control1X: eyeCore.w - eyeCore.c; control1Y: 0
                                control2X: eyeCore.w; control2Y: eyeCore.c
                                x: eyeCore.w; y: eyeCore.r
                            }
                            PathLine { x: eyeCore.w; y: eyeCore.h - eyeCore.r }
                            PathCubic {
                                control1X: eyeCore.w; control1Y: eyeCore.h - eyeCore.c
                                control2X: eyeCore.w - eyeCore.c; control2Y: eyeCore.h
                                x: eyeCore.w - eyeCore.r; y: eyeCore.h
                            }
                            PathLine { x: eyeCore.r; y: eyeCore.h }
                            PathCubic {
                                control1X: eyeCore.c; control1Y: eyeCore.h
                                control2X: 0; control2Y: eyeCore.h - eyeCore.c
                                x: 0; y: eyeCore.h - eyeCore.r
                            }
                            PathLine { x: 0; y: eyeCore.r }
                            PathCubic {
                                control1X: 0; control1Y: eyeCore.c
                                control2X: eyeCore.c; control2Y: 0
                                x: eyeCore.r; y: 0
                            }
                        }
                    }

                    EyeCapsuleShape {
                        anchors.fill: parent
                        capsuleColor: eyeCore.eyeFill
                    }

                    // Bottom-to-top pure white fill while charging (matching exact curved eye shape)
                    Item {
                        visible: root.reactMood === "charge"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: Math.max(0, Math.min(parent.height, parent.height * root.chargeFill))
                        clip: true

                        EyeCapsuleShape {
                            x: 0
                            y: parent.height - eyeCore.h
                            capsuleColor: "#ffffff"
                        }
                    }
                }
            }
        }
    }
}
