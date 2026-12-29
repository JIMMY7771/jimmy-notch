import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell.Widgets

Item {
    id: root

    property string mode: "default" // "default" | "charge" | "bt" | "prayer" | "hud" | "transfer"
    property string title: ""
    property string subtitle: ""
    property string trailing: ""
    property string iconText: "bolt"
    property string imageSource: ""
    property color accentColor: "#ffffff"
    property int ringPercent: -1
    property bool squareBadge: false

    // Maps notification icon/context to crisp monochrome #FFFFFF Droppy SF PNG assets
    function assetForIcon(iconName, titleStr, trailStr) {
        var k = String(iconName || "").toLowerCase();
        var ctx = (String(titleStr || "") + " " + String(trailStr || "")).toLowerCase();
        if (k === "gmail" || /\bgmail\b/.test(ctx)) return "gmail";
        if (k === "mail") return "mail";
        if (k === "bolt" || k === "power") return "charging";
        if (k === "battery_alert") return "battery-low";
        if (k === "battery_5_bar") return "battery-unplug";
        if (k === "headphones") return "airpods";
        if (k === "bluetooth_connected") return "bluetooth";
        if (k === "bedtime") return "prayer";
        if (k === "call") return "call";
        if (k === "chat_bubble" || k === "message" || k === "send") return "messages";
        if (k === "warning" || k === "error" || k === "thermostat" || k === "hard_drive") return "warning";
        if (k === "timer") return "timer";
        if (k === "check_circle" || k === "task_alt") return "check";
        if (k === "shield") return "shield";
        if (k === "graphic_eq" || k === "mic_off" || k === "smart_toy") return "voice";
        return "bell";
    }

    function iconUrlFor(iconName, titleStr, trailStr) {
        var ctx = (String(titleStr || "") + " " + String(trailStr || "")).toLowerCase();
        var pap = "file:///usr/share/icons/Papirus/48x48/apps/";
        if (/\bwhatsapp\b/.test(ctx)) return pap + "whatsapp-desktop.svg";
        if (/\btelegram\b/.test(ctx)) return pap + "org.telegram.desktop.svg";
        if (/\binstagram\b/.test(ctx)) return pap + "instagram.svg";
        if (/\b(twitter|x\.com)\b/.test(ctx)) return pap + "twitter.svg";
        if (/\bdiscord\b/.test(ctx)) return pap + "com.discordapp.Discord.svg";
        if (/\bspotify\b/.test(ctx)) return pap + "com.spotify.Client.svg";
        if (/\b(agy|antigravity)\b/.test(ctx)) return Qt.resolvedUrl("../assets/antigravity.png");
        if (/\b(opencode|oc\s*·)\b/.test(ctx)) return Qt.resolvedUrl("../assets/opencode.png");
        return Qt.resolvedUrl("../assets/notifs/" + root.assetForIcon(iconName, titleStr, trailStr) + ".png");
    }

    // 1) DROPPY MONOCHROME CHARGING / BATTERY PILL (Pure White SF Icon | Title + Sub | Crisp White % + Droppy Bar)
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 22
        anchors.rightMargin: 22
        anchors.topMargin: 6
        anchors.bottomMargin: 2
        visible: root.mode === "charge"
        spacing: 14

        Image {
            Layout.preferredWidth: 22
            Layout.preferredHeight: 22
            Layout.alignment: Qt.AlignVCenter
            source: Qt.resolvedUrl("../assets/notifs/" + root.assetForIcon(root.iconText, root.title, root.trailing) + ".png")
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            mipmap: true
            smooth: true
        }

        Column {
            spacing: 1
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: true

            Text {
                width: parent.width
                text: root.title
                color: "#FFFFFF"
                font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold; font.letterSpacing: -0.15
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: root.subtitle.length > 0
                text: root.subtitle
                color: Qt.rgba(1, 1, 1, 0.50)
                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Normal
                elide: Text.ElideRight
            }
        }

        Column {
            visible: root.trailing.length > 0
            Layout.alignment: Qt.AlignVCenter
            spacing: 4

            Text {
                anchors.right: parent.right
                text: root.trailing
                color: "#FFFFFF"
                font.family: "SF Pro Display"; font.pixelSize: 15; font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
            }

            Rectangle {
                id: batBarTrack
                anchors.right: parent.right
                width: 44; height: 4; radius: 2
                color: "#3A3A3D"

                property real animPct: 0
                readonly property real targetPct: Math.max(0, Math.min(100, root.ringPercent >= 0 ? root.ringPercent : 0))

                Connections {
                    target: root
                    function onVisibleChanged() {
                        if (root.visible && root.mode === "charge") batBarAnim.restart();
                    }
                    function onRingPercentChanged() {
                        if (root.visible && root.mode === "charge") batBarAnim.restart();
                    }
                }
                NumberAnimation {
                    id: batBarAnim
                    target: batBarTrack; property: "animPct"
                    from: 0; to: batBarTrack.targetPct
                    duration: 560; easing.type: Easing.OutCubic
                }

                Rectangle {
                    height: parent.height; radius: 2
                    width: Math.max(4, parent.width * (batBarTrack.animPct / 100.0))
                    color: "#FFFFFF"
                }
            }
        }
    }

    // 2) DROPPY MONOCHROME BLUETOOTH / AIRPODS PILL (Pure White SF Headphones | Name + Sub | Crisp White Ring)
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 22
        anchors.rightMargin: 20
        anchors.topMargin: 6
        anchors.bottomMargin: 2
        visible: root.mode === "bt"
        spacing: 14

        Image {
            Layout.preferredWidth: 22
            Layout.preferredHeight: 22
            Layout.alignment: Qt.AlignVCenter
            source: Qt.resolvedUrl("../assets/notifs/" + root.assetForIcon(root.iconText, root.title, root.trailing) + ".png")
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            mipmap: true
            smooth: true
        }

        Column {
            spacing: 1
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: true

            Text {
                width: parent.width
                text: root.title
                color: "#FFFFFF"
                font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold; font.letterSpacing: -0.15
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: root.subtitle.length > 0
                text: root.subtitle
                color: Qt.rgba(1, 1, 1, 0.50)
                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Normal
                elide: Text.ElideRight
            }
        }

        Item {
            id: btRingBox
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            Layout.alignment: Qt.AlignVCenter

            property real animPct: 0
            readonly property real targetPct: root.ringPercent >= 0 ? Math.max(0, Math.min(100, root.ringPercent)) : 100

            Connections {
                target: root
                function onVisibleChanged() {
                    if (root.visible && root.mode === "bt") btRingFillAnim.restart();
                }
                function onRingPercentChanged() {
                    if (root.visible && root.mode === "bt") btRingFillAnim.restart();
                }
            }

            NumberAnimation {
                id: btRingFillAnim
                target: btRingBox; property: "animPct"
                from: 0; to: btRingBox.targetPct
                duration: 560; easing.type: Easing.OutCubic
            }

            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                antialiasing: true
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: "#3A3A3D"
                    strokeWidth: 2.5; capStyle: ShapePath.RoundCap
                    PathAngleArc { centerX: 14; centerY: 14; radiusX: 11.5; radiusY: 11.5; startAngle: -90; sweepAngle: 360 }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: "#FFFFFF"
                    strokeWidth: 2.5; capStyle: ShapePath.RoundCap
                    PathAngleArc {
                        centerX: 14; centerY: 14; radiusX: 11.5; radiusY: 11.5
                        startAngle: -90
                        sweepAngle: btRingBox.animPct * 3.6
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                text: root.ringPercent >= 0 ? String(Math.round(btRingBox.targetPct)) : "ON"
                color: "#FFFFFF"
                font.family: "SF Pro Text"; font.pixelSize: 9; font.weight: Font.Bold
                font.features: ({ "tnum": 1 })
            }
        }
    }

    // 3) DROPPY MONOCHROME PRAYER / ADHAN PILL (Pure White SF Crescent | Prayer + Sub | Crisp White Time)
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 22
        anchors.rightMargin: 22
        anchors.topMargin: 6
        anchors.bottomMargin: 2
        visible: root.mode === "prayer"
        spacing: 14

        Image {
            Layout.preferredWidth: 22
            Layout.preferredHeight: 22
            Layout.alignment: Qt.AlignVCenter
            source: Qt.resolvedUrl("../assets/notifs/prayer.png")
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            mipmap: true
            smooth: true
        }

        Column {
            spacing: 1
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: true

            Text {
                width: parent.width
                text: root.title
                color: "#FFFFFF"
                font.family: "SF Pro Text"; font.pixelSize: 13; font.weight: Font.DemiBold; font.letterSpacing: -0.15
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                visible: root.subtitle.length > 0
                text: root.subtitle
                color: Qt.rgba(1, 1, 1, 0.50)
                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Normal
                elide: Text.ElideRight
            }
        }

        Text {
            visible: root.trailing.length > 0
            Layout.alignment: Qt.AlignVCenter
            text: root.trailing
            color: "#FFFFFF"
            font.family: "SF Pro Display"; font.pixelSize: 15; font.weight: Font.DemiBold
            font.features: ({ "tnum": 1 })
        }
    }

    // 3b) Exact Droppy macOS Notch Volume / Brightness HUD (SF Vector Icon + 16-Segment Continuous Bar)
    RowLayout {
        id: hudRow
        anchors.fill: parent
        anchors.leftMargin: 22
        anchors.rightMargin: 24
        anchors.topMargin: 10
        anchors.bottomMargin: 2
        visible: root.mode === "hud"
        spacing: 16

        readonly property int hudPct: Math.max(0, Math.min(100, root.ringPercent >= 0 ? root.ringPercent : 0))
        readonly property bool isBrightness: root.iconText.indexOf("brightness") === 0
        readonly property bool isMuted: !isBrightness && (root.iconText === "volume_off" || hudPct === 0)

        Item {
            Layout.preferredWidth: 24
            Layout.preferredHeight: 24
            Layout.alignment: Qt.AlignVCenter

            Shape {
                anchors.fill: parent
                visible: !hudRow.isBrightness
                preferredRendererType: Shape.CurveRenderer
                antialiasing: true
                smooth: true

                ShapePath {
                    strokeWidth: -1
                    fillColor: "#FFFFFF"
                    PathSvg {
                        path: "M3.4 9.1 H6.7 L11.5 5.1 C12.1 4.6 13.0 5.0 13.0 5.8 V18.2 C13.0 19.0 12.1 19.4 11.5 18.9 L6.7 14.9 H3.4 C2.6 14.9 2.0 14.3 2.0 13.5 V10.5 C2.0 9.7 2.6 9.1 3.4 9.1 Z"
                    }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: (!hudRow.isMuted && hudRow.hudPct >= 1) ? "#FFFFFF" : "transparent"
                    strokeWidth: 2.0; capStyle: ShapePath.RoundCap
                    PathSvg { path: "M15.8 9.2 C17.1 10.7 17.1 13.3 15.8 14.8" }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: (!hudRow.isMuted && hudRow.hudPct >= 38) ? "#FFFFFF" : "transparent"
                    strokeWidth: 2.0; capStyle: ShapePath.RoundCap
                    PathSvg { path: "M18.6 6.8 C20.9 9.7 20.9 14.3 18.6 17.2" }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: (!hudRow.isMuted && hudRow.hudPct >= 72) ? "#FFFFFF" : "transparent"
                    strokeWidth: 2.0; capStyle: ShapePath.RoundCap
                    PathSvg { path: "M21.2 4.5 C24.0 8.8 24.0 15.2 21.2 19.5" }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: hudRow.isMuted ? "#000000" : "transparent"
                    strokeWidth: 4.4; capStyle: ShapePath.RoundCap
                    PathSvg { path: "M3.8 4.2 L19.8 20.2" }
                }
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: hudRow.isMuted ? "#FFFFFF" : "transparent"
                    strokeWidth: 2.0; capStyle: ShapePath.RoundCap
                    PathSvg { path: "M3.8 4.2 L19.8 20.2" }
                }
            }

            Shape {
                anchors.fill: parent
                visible: hudRow.isBrightness
                preferredRendererType: Shape.CurveRenderer
                antialiasing: true
                smooth: true

                ShapePath {
                    strokeWidth: -1; fillColor: "#FFFFFF"
                    PathSvg { path: "M12 7.5 A4.5 4.5 0 1 1 11.99 7.5 Z" }
                }
                ShapePath {
                    fillColor: "transparent"; strokeColor: "#FFFFFF"
                    strokeWidth: 2.0; capStyle: ShapePath.RoundCap
                    PathSvg { path: "M12 2.4 V4.4 M12 19.6 V21.6 M2.4 12 H4.4 M19.6 12 H21.6 M5.2 5.2 L6.6 6.6 M17.4 17.4 L18.8 18.8 M18.8 5.2 L17.4 6.6 M6.6 17.4 L5.2 18.8" }
                }
            }
        }

        ClippingRectangle {
            id: segTrack
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            height: 6; radius: 3
            color: "#3A3A3D"

            Rectangle {
                anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                width: parent.width * (hudRow.isMuted ? 0.0 : (hudRow.hudPct / 100.0))
                color: "#FFFFFF"
                Behavior on width { NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
            }

            Repeater {
                model: 15
                delegate: Rectangle {
                    required property int index
                    x: Math.round(((index + 1) * segTrack.width) / 16.0) - 1
                    y: 0; width: 2; height: segTrack.height
                    color: "#000000"
                }
            }
        }
    }

    // 3c) PHONE DROP LIVE TRANSFER PILL (Minimal: Icon | Filename + % · ETA + Thin Bar)
    RowLayout {
        id: xferRow
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 10
        anchors.bottomMargin: 10
        visible: root.mode === "transfer"
        spacing: 12

        readonly property int pct: Math.max(0, Math.min(100, root.ringPercent >= 0 ? root.ringPercent : 0))

        Text {
            Layout.alignment: Qt.AlignVCenter
            text: root.iconText
            color: root.accentColor
            font.family: "Material Symbols Rounded"
            font.pixelSize: 20
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: root.title
                    color: "#FFFFFF"
                    font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.DemiBold; font.letterSpacing: -0.1
                    elide: Text.ElideMiddle
                }

                Text {
                    text: root.trailing
                    color: root.accentColor
                    font.family: "SF Pro Display"; font.pixelSize: 12; font.weight: Font.DemiBold
                    font.features: ({ "tnum": 1 })
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 3.5; radius: 2
                color: Qt.rgba(1, 1, 1, 0.14)

                Rectangle {
                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                    radius: 2
                    width: xferRow.pct > 0 ? Math.max(4, parent.width * (xferRow.pct / 100.0)) : 0
                    color: root.accentColor
                    Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                }
            }
        }
    }

    // 4) EXACT DROPPY NOTIFICATION PILL (Original Monochrome SF Icons / Photo | Bold Title + Subtitle | Muted "now")
    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        anchors.topMargin: 9
        anchors.bottomMargin: 9
        visible: root.mode !== "charge" && root.mode !== "bt" && root.mode !== "prayer" && root.mode !== "hud" && root.mode !== "transfer"
        spacing: 12

        Item {
            Layout.preferredWidth: (root.imageSource.length > 0 && peekImg.status === Image.Ready) ? 32 : 22
            Layout.preferredHeight: (root.imageSource.length > 0 && peekImg.status === Image.Ready) ? 32 : 22
            Layout.alignment: Qt.AlignVCenter

            ClippingRectangle {
                anchors.fill: parent
                visible: root.imageSource.length > 0 && peekImg.status === Image.Ready
                radius: root.squareBadge ? 10 : 16
                color: "#1C1C1E"

                Image {
                    id: peekImg
                    anchors.fill: parent
                    source: root.imageSource
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: false
                    mipmap: true
                    smooth: true
                    cache: true
                    sourceSize: Qt.size(128, 128)
                }
            }

            Image {
                anchors.fill: parent
                visible: root.imageSource.length === 0 || peekImg.status !== Image.Ready
                source: root.iconUrlFor(root.iconText, root.title, root.trailing)
                sourceSize: Qt.size(64, 64)
                fillMode: Image.PreserveAspectFit
                mipmap: true
                smooth: true
                onStatusChanged: {
                    if (status === Image.Error) {
                        var fb = Qt.resolvedUrl("../assets/notifs/" + root.assetForIcon(root.iconText, root.title, root.trailing) + ".png");
                        if (String(source) !== String(fb)) source = fb;
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 1

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: root.title
                    color: "#FFFFFF"
                    font.family: "SF Pro Text"; font.pixelSize: 12; font.weight: Font.Bold; font.letterSpacing: -0.1
                    elide: Text.ElideRight
                }

                Text {
                    text: (!root.squareBadge && root.trailing.length > 0 && root.trailing.length <= 6 && root.trailing.toLowerCase() !== root.title.toLowerCase()) ? root.trailing : "now"
                    color: Qt.rgba(1, 1, 1, 0.44)
                    font.family: "SF Pro Text"; font.pixelSize: 10; font.weight: Font.Normal
                }
            }

            Text {
                Layout.fillWidth: true
                visible: root.subtitle.length > 0
                text: root.subtitle
                color: Qt.rgba(1, 1, 1, 0.80)
                font.family: "SF Pro Text"; font.pixelSize: 11; font.weight: Font.Normal
                elide: Text.ElideRight
            }
        }
    }
}
