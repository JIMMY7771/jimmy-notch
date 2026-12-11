import QtQuick
import QtQuick.Shapes

Item {
    id: root
    property color iconColor: "#ffffff"
    property real strokeW: Math.max(1.8, width * 0.11)
    implicitWidth: 18
    implicitHeight: 18

    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        antialiasing: true
        smooth: true

        ShapePath {
            fillColor: "transparent"
            strokeColor: root.iconColor
            strokeWidth: root.strokeW
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: root.width * 0.42
                centerY: root.height * 0.42
                radiusX: root.width * 0.28
                radiusY: root.height * 0.28
                startAngle: 0
                sweepAngle: 360
            }
        }
        ShapePath {
            fillColor: "transparent"
            strokeColor: root.iconColor
            strokeWidth: root.strokeW * 1.1
            capStyle: ShapePath.RoundCap
            startX: root.width * 0.63
            startY: root.height * 0.63
            PathLine { x: root.width * 0.87; y: root.height * 0.87 }
        }
    }
}
