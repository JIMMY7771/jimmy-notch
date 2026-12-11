import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "components"

ApplicationWindow {
    id: root
    visible: true
    width: 560
    height: 410
    color: "transparent"
    flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.Tool

    property bool expanded: false
    property bool pinned: false
    property bool peekVisible: false
    property string peekTitle: ""
    property string peekSubtitle: ""
    property color peekAccent: "#4ade80"
    property int tabIndex: 0

    // Same accent logic as the Linux shell: peek wins, then media/charging.
    readonly property color accentColor: root.peekVisible
        ? root.peekAccent
        : (root.media.playing ? "#38BDF8" : (root.hud.plugged ? "#4ADE80" : "#A78BFA"))
    readonly property real accentStrength: root.expanded ? 0.55 : (root.peekVisible ? 0.75 : 0.0)

    readonly property var hud: {
        try { return JSON.parse(backend.hudJson); } catch (e) { return {}; }
    }
    readonly property var media: {
        try { return JSON.parse(backend.mediaJson); } catch (e) { return {}; }
    }
    readonly property var prayer: {
        try { return JSON.parse(backend.prayerJson); } catch (e) { return {}; }
    }

    readonly property int targetWidth: {
        if (backend.fullscreenHidden && !expanded) return 1;
        if (expanded) return 520;
        if (peekVisible) return 310;
        return media.hasMedia ? 268 : 196;
    }

    readonly property int targetHeight: {
        if (backend.fullscreenHidden && !expanded) return 1;
        if (expanded) return 368;
        if (peekVisible) return 46;
        return 34;
    }

    function syncMask() {
        // The shader frame paints a soft shadow around the notch, so the clickable
        // region includes that padding (earR + 18 on the sides, 18 below).
        var padX = 30;
        var padBot = 18;
        var nx = Math.round((root.width - notch.width) / 2) - padX;
        backend.updateHitRegion(Math.max(0, nx), 0,
                                Math.round(notch.width + padX * 2),
                                Math.round(notch.height + padBot), root.expanded);
    }

    function openExpanded(idx) {
        if (idx !== undefined && idx >= 0) root.tabIndex = idx;
        root.expanded = true;
        collapseTimer.stop();
        root.syncMask();
    }

    function closeExpanded() {
        root.pinned = false;
        root.expanded = false;
        root.syncMask();
    }

    function toggleExpanded() {
        if (root.expanded) closeExpanded();
        else openExpanded();
    }

    Component.onCompleted: Qt.callLater(syncMask)

    Connections {
        target: backend
        function onPeekRequested(title, subtitle, accent) {
            root.peekTitle = title;
            root.peekSubtitle = subtitle;
            root.peekAccent = accent;
            root.peekVisible = true;
            peekTimer.restart();
            root.syncMask();
        }
        function onStateChanged() {
            Qt.callLater(root.syncMask);
        }
    }

    Timer {
        id: peekTimer
        interval: 2800
        onTriggered: {
            root.peekVisible = false;
            root.syncMask();
        }
    }

    Timer {
        id: hoverOpenTimer
        interval: 220
        onTriggered: {
            if (hoverArea.containsMouse && !root.expanded) {
                root.openExpanded();
            }
        }
    }

    Timer {
        id: collapseTimer
        interval: 420
        onTriggered: {
            if (!hoverArea.containsMouse && !root.pinned) {
                root.expanded = false;
                root.syncMask();
            }
        }
    }

    // Obsidian Dynamic Notch container anchored top-center
    Item {
        id: notch
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: root.targetWidth
        height: root.targetHeight
        opacity: (backend.fullscreenHidden && !root.expanded) ? 0.0 : 1.0

        Behavior on width {
            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
        }
        Behavior on height {
            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
        }
        Behavior on opacity {
            NumberAnimation { duration: 180 }
        }

        onWidthChanged: root.syncMask()
        onHeightChanged: root.syncMask()

        // GPU liquid-glass notch: same GLSL shader as the Linux build
        NotchFrame {
            id: frame
            anchors.fill: parent
            cornerRadius: root.expanded ? 22 : 17
            earRadius: 12
            accentTint: root.accentColor
            accentStrength: root.accentStrength
            pureBlack: !root.expanded && !root.peekVisible
        }

        HoverHandler {
            id: hoverArea
            onHoveredChanged: {
                if (hovered) {
                    collapseTimer.stop();
                    if (!root.expanded) hoverOpenTimer.start();
                } else {
                    hoverOpenTimer.stop();
                    if (root.expanded && !root.pinned) collapseTimer.start();
                }
            }
        }

        // Collapsed / Peek Pill view
        Item {
            anchors.fill: parent
            visible: !root.expanded

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openExpanded()
            }

            // Peek notification mode
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 10
                visible: root.peekVisible

                Rectangle {
                    width: 8
                    height: 8
                    radius: 4
                    color: root.peekAccent
                }
                Text {
                    text: root.peekTitle
                    color: "#F8FAFC"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Text {
                    Layout.fillWidth: true
                    text: root.peekSubtitle
                    color: "#94A3B8"
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                }
            }

            // Idle pill mode
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                spacing: 8
                visible: !root.peekVisible

                Rectangle {
                    width: 7
                    height: 7
                    radius: 4
                    color: root.media.playing ? "#4ade80" : (root.hud.plugged ? "#38bdf8" : "#a78bfa")
                }

                Text {
                    text: backend.clockText
                    color: "#F8FAFC"
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }

                Text {
                    Layout.fillWidth: true
                    visible: Boolean(root.media.hasMedia)
                    text: root.media.title || ""
                    color: "#CBD5E1"
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }

                Item {
                    Layout.fillWidth: true
                    visible: !root.media.hasMedia
                }

                Text {
                    text: root.hud.hasBattery ? (root.hud.batteryPct + "%") : ("CPU " + (root.hud.cpu || 0) + "%")
                    color: root.hud.plugged ? "#4ade80" : "#94A3B8"
                    font.pixelSize: 11
                    font.weight: Font.Medium
                }
            }
        }

        // Expanded Panel view
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            anchors.topMargin: 10
            spacing: 10
            visible: root.expanded
            opacity: root.expanded ? 1.0 : 0.0

            Behavior on opacity { NumberAnimation { duration: 160 } }

            // Header bar: Tabs + Pin + Close
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: ["Hub", "Music", "Ask", "Monitor", "Prayer"]
                    delegate: Rectangle {
                        required property int index
                        required property string modelData
                        height: 26
                        radius: 13
                        implicitWidth: tabLbl.implicitWidth + 20
                        color: root.tabIndex === index ? "#1E293B" : "transparent"
                        border.width: root.tabIndex === index ? 1 : 0
                        border.color: "#38BDF8"

                        Text {
                            id: tabLbl
                            anchors.centerIn: parent
                            text: modelData
                            color: root.tabIndex === index ? "#F8FAFC" : "#94A3B8"
                            font.pixelSize: 11
                            font.weight: root.tabIndex === index ? Font.DemiBold : Font.Normal
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.tabIndex = index
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                // Pin toggle
                Rectangle {
                    width: 26
                    height: 26
                    radius: 13
                    color: root.pinned ? "#1E293B" : "#11141C"
                    border.width: 1
                    border.color: root.pinned ? "#FACC15" : "#222733"

                    Text {
                        anchors.centerIn: parent
                        text: root.pinned ? "P" : "p"
                        color: root.pinned ? "#FACC15" : "#94A3B8"
                        font.pixelSize: 11
                        font.weight: Font.Bold
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.pinned = !root.pinned
                    }
                }

                // Close button
                Rectangle {
                    width: 26
                    height: 26
                    radius: 13
                    color: "#11141C"
                    border.width: 1
                    border.color: "#222733"

                    Text {
                        anchors.centerIn: parent
                        text: "×"
                        color: "#CBD5E1"
                        font.pixelSize: 14
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.closeExpanded()
                    }
                }
            }

            // Active page container
            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: root.tabIndex

                HubTab { hud: root.hud }
                MusicTab { media: root.media }
                AskTab {}
                MonitorTab { hud: root.hud }
                PrayerTab { prayer: root.prayer }
            }
        }

        Shortcut {
            sequence: "Escape"
            onActivated: if (root.expanded) root.closeExpanded()
        }
    }
}
