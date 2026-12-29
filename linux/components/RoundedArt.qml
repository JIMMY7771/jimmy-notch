import QtQuick

Item {
    id: root
    property string source: ""
    property real radius: 6.5
    property string fallbackIcon: "music_note"
    property int fallbackSize: 13

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        visible: srcImg.status !== Image.Ready
        color: Qt.rgba(1, 1, 1, 0.08)
        Text {
            anchors.centerIn: parent
            text: root.fallbackIcon
            font.family: "Material Symbols Rounded"
            font.pixelSize: root.fallbackSize
            color: Qt.rgba(1, 1, 1, 0.75)
        }
    }

    Image {
        id: srcImg
        anchors.fill: parent
        visible: status === Image.Ready && artShader.status === ShaderEffect.Error
        source: root.source
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        mipmap: true
        smooth: true
    }

    ShaderEffect {
        id: artShader
        anchors.fill: parent
        visible: srcImg.status === Image.Ready && status !== ShaderEffect.Error
        property variant source: srcImg
        property real w: width
        property real h: height
        property real r: root.radius
        fragmentShader: Qt.resolvedUrl("../shaders/rounded_art.frag.qsb")
    }
}
