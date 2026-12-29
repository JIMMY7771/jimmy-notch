import QtQuick

Item {
    id: root

    property real cornerRadius: 22
    property real earRadius: 12
    property real glowStrength: 0.14
    property bool activeGlow: false
    property bool dragHover: false
    property bool pureBlack: false
    property bool cleanEdge: false
    property bool floatingMode: false
    property real specularX: 0.0
    property color accentTint: "transparent"
    property real accentStrength: 0.0

    Behavior on specularX { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
    Behavior on accentTint { ColorAnimation { duration: 130; easing.type: Easing.OutCubic } }
    Behavior on accentStrength { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    Behavior on cornerRadius {
        NumberAnimation {
            duration: 145
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.22, 1.0, 0.36, 1.0, 1.0, 1.0]
        }
    }

    readonly property real w: Math.max(12, width)
    readonly property real h: Math.max(4, height)
    readonly property real earR: floatingMode ? 0 : Math.max(0, Math.min(earRadius, h * 0.72, w * 0.28))
    readonly property real padX: earR + 18
    readonly property real padTop: floatingMode ? 12 : 0
    readonly property real padBot: 18

    // Fallback obsidian pill if GPU shader fails to compile (e.g. VM / llvmpipe / old driver)
    Rectangle {
        anchors.fill: parent
        visible: notchShader.status === ShaderEffect.Error
        radius: root.cornerRadius
        color: "#09090C"
        border.width: 1
        border.color: root.dragHover ? "#A875FF" : Qt.rgba(1, 1, 1, 0.14)
    }

    // Real GPU GLSL Fragment Shader: 16x SSAA True-Euclidean C1 Droppy Dynamic Island + Ambient Shadow
    ShaderEffect {
        id: notchShader
        x: -root.padX
        y: -root.padTop
        width: root.w + root.padX * 2
        height: root.h + root.padTop + root.padBot
        visible: status !== ShaderEffect.Error

        property real totalW: width
        property real totalH: height
        property real padTop: root.padTop
        property real boxW: root.w
        property real boxH: root.h
        property real earR: root.earR
        property real cornerR: root.cornerRadius
        property real compactMode: (!root.pureBlack && !root.dragHover && root.h < 120) ? 1.0 : 0.0
        property real pureBlack: root.pureBlack ? 1.0 : 0.0
        property real dragHover: root.dragHover ? 1.0 : 0.0
        property real specularX: root.specularX
        property real accentStrength: root.pureBlack ? 0.0 : root.accentStrength
        property real floatingMode: root.floatingMode ? 1.0 : 0.0
        property color accentColor: root.accentTint

        Behavior on pureBlack { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        Behavior on dragHover { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        fragmentShader: Qt.resolvedUrl("../shaders/liquid_notch.frag.qsb")
    }
}
