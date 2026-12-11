import QtQuick
import QtQuick.Shapes

// Authentic Droppy Inner Matte Smoked Surface (borderless velvety translucent cards, zero boxy white outlines!)
Rectangle {
    id: root

    property bool hovered: false
    property bool active: false
    property bool borderless: true
    property real baseAlpha: 0.065
    property real hoverAlpha: 0.12
    property real activeAlpha: 0.19
    property color tintColor: "#ffffff"

    color: "transparent"
    border.width: 0
    border.color: "transparent"

    readonly property bool isCustomTint: tintColor.r < 0.96 || tintColor.g < 0.96 || tintColor.b < 0.96
    readonly property real targetAlpha: active ? activeAlpha : (hovered ? hoverAlpha : baseAlpha)
    property real fillAlpha: targetAlpha
    Behavior on fillAlpha {
        NumberAnimation {
            duration: 150
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.32, 0.72, 0.0, 1.0, 1.0, 1.0]
        }
    }

    readonly property bool showGlass: fillAlpha > 0.004 || active || hovered
    readonly property bool showRim: showGlass && !borderless

    readonly property real aTop: Math.min(0.32, fillAlpha * 1.12)
    readonly property real aMid: Math.min(0.28, fillAlpha * 0.92)
    readonly property real aBot: Math.min(0.30, fillAlpha * 1.02)
    readonly property color fillTopCol: isCustomTint
        ? Qt.rgba(tintColor.r, tintColor.g, tintColor.b, aTop)
        : Qt.rgba(1.0, 1.0, 1.0, aTop)
    readonly property color fillMidCol: isCustomTint
        ? Qt.rgba(tintColor.r, tintColor.g, tintColor.b, aMid)
        : Qt.rgba(1.0, 1.0, 1.0, aMid)
    readonly property color fillBotCol: isCustomTint
        ? Qt.rgba(tintColor.r, tintColor.g, tintColor.b, aBot)
        : Qt.rgba(1.0, 1.0, 1.0, aBot)

    // Ultra-subtle specular hairline ONLY when borderless is explicitly false
    readonly property color rimTopCol: isCustomTint
        ? Qt.rgba(tintColor.r, tintColor.g, tintColor.b, active ? 0.22 : (hovered ? 0.14 : 0.08))
        : Qt.rgba(1.0, 1.0, 1.0, active ? 0.14 : (hovered ? 0.09 : 0.06))
    readonly property color rimMidCol: isCustomTint
        ? Qt.rgba(tintColor.r, tintColor.g, tintColor.b, active ? 0.06 : 0.02)
        : Qt.rgba(1.0, 1.0, 1.0, active ? 0.04 : 0.015)
    readonly property color rimBotCol: isCustomTint
        ? Qt.rgba(tintColor.r, tintColor.g, tintColor.b, active ? 0.12 : 0.05)
        : Qt.rgba(1.0, 1.0, 1.0, active ? 0.08 : 0.03)

    Shape {
        id: glassShape
        anchors.fill: parent
        visible: root.showGlass
        preferredRendererType: Shape.CurveRenderer
        antialiasing: true
        smooth: true
        z: -1

        readonly property real pad: root.showRim ? 0.5 : 0.0
        readonly property real sw: Math.max(2, width - pad * 2)
        readonly property real sh: Math.max(2, height - pad * 2)
        readonly property real r: Math.max(0, Math.min(root.radius, sw * 0.5, sh * 0.5))
        readonly property real c: r * 0.447715

        ShapePath {
            strokeWidth: root.showRim ? 0.9 : -1
            strokeColor: "transparent"
            strokeGradient: LinearGradient {
                x1: 0; y1: 0
                x2: 0; y2: glassShape.height
                GradientStop { position: 0.00; color: root.rimTopCol }
                GradientStop { position: 0.50; color: root.rimMidCol }
                GradientStop { position: 1.00; color: root.rimBotCol }
            }
            fillColor: "transparent"
            fillGradient: LinearGradient {
                x1: 0; y1: 0
                x2: 0; y2: glassShape.height
                GradientStop { position: 0.00; color: root.fillTopCol }
                GradientStop { position: 0.50; color: root.fillMidCol }
                GradientStop { position: 1.00; color: root.fillBotCol }
            }
            startX: glassShape.pad + glassShape.r; startY: glassShape.pad
            PathLine { x: glassShape.pad + glassShape.sw - glassShape.r; y: glassShape.pad }
            PathCubic {
                control1X: glassShape.pad + glassShape.sw - glassShape.c; control1Y: glassShape.pad
                control2X: glassShape.pad + glassShape.sw; control2Y: glassShape.pad + glassShape.c
                x: glassShape.pad + glassShape.sw; y: glassShape.pad + glassShape.r
            }
            PathLine { x: glassShape.pad + glassShape.sw; y: glassShape.pad + glassShape.sh - glassShape.r }
            PathCubic {
                control1X: glassShape.pad + glassShape.sw; control1Y: glassShape.pad + glassShape.sh - glassShape.c
                control2X: glassShape.pad + glassShape.sw - glassShape.c; control2Y: glassShape.pad + glassShape.sh
                x: glassShape.pad + glassShape.sw - glassShape.r; y: glassShape.pad + glassShape.sh
            }
            PathLine { x: glassShape.pad + glassShape.r; y: glassShape.pad + glassShape.sh }
            PathCubic {
                control1X: glassShape.pad + glassShape.c; control1Y: glassShape.pad + glassShape.sh
                control2X: glassShape.pad; control2Y: glassShape.pad + glassShape.sh - glassShape.c
                x: glassShape.pad; y: glassShape.pad + glassShape.sh - glassShape.r
            }
            PathLine { x: glassShape.pad; y: glassShape.pad + glassShape.r }
            PathCubic {
                control1X: glassShape.pad; control1Y: glassShape.pad + glassShape.c
                control2X: glassShape.pad + glassShape.c; control2Y: glassShape.pad
                x: glassShape.pad + glassShape.r; y: glassShape.pad
            }
        }
    }
}
