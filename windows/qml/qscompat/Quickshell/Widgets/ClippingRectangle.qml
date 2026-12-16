import QtQuick

Rectangle {
    id: clipRect
    clip: true
    layer.enabled: radius > 0 && width > 0 && height > 0
    layer.effect: ShaderEffect {
        property real w: clipRect.width
        property real h: clipRect.height
        property real r: clipRect.radius
        fragmentShader: Qt.resolvedUrl("../../../shaders/rounded_art.frag.qsb")
    }
}
