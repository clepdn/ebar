import QtQuick 2.15
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import Quickshell.Services.Pipewire
import QtQuick.Effects

PanelWindow {
    id: root

    property var niriWindowsList: []
    property var niriWorkspacesList: []

    function windowIcon(appId) {
        if (!appId) return Quickshell.iconPath("application-x-executable")
        var entry = DesktopEntries.heuristicLookup(appId)
        if (entry && entry.icon)
            return Quickshell.iconPath(entry.icon, "application-x-executable")
        return Quickshell.iconPath(appId, "application-x-executable")
    }

    function px(val) {
        return val / screen.devicePixelRatio
    }

    visible: true
    implicitHeight: px(60)
    exclusiveZone: implicitHeight
    exclusionMode: ExclusionMode.Auto
    implicitWidth: screen.width
    color: "black"

    anchors {
        top: true
    }

    property var activeWorkspace: niriWorkspacesList.find(
        function(ws) { return ws.output === root.screen.name && ws.is_active }) || null

    property var monitorWindows: {
        if (!root.activeWorkspace) return []
        var wsId = root.activeWorkspace.id
        var wins = niriWindowsList.filter(function(w) { return w.workspace_id === wsId })
        wins.sort(function(a, b) {
            var ap = a.layout && a.layout.pos_in_scrolling_layout
            var bp = b.layout && b.layout.pos_in_scrolling_layout
            if (ap && bp) return ap[0] !== bp[0] ? ap[0] - bp[0] : ap[1] - bp[1]
            var ax = a.layout && a.layout.tile_pos_in_workspace_view ? a.layout.tile_pos_in_workspace_view[0] : 0
            var bx = b.layout && b.layout.tile_pos_in_workspace_view ? b.layout.tile_pos_in_workspace_view[0] : 0
            return ax - bx
        })
        return wins.map(function(w) {
            return Object.assign({}, w, {inViewport: w.is_focused})
        })
    }

    Process {
        id: focusWindowProcess
        property int targetId: 0
        command: ["niri", "msg", "action", "focus-window", "--id", targetId.toString()]
    }

    property bool idleInhibitActive: false

    IdleInhibitor {
        enabled: root.idleInhibitActive
        window: root
    }

    property var activeTrayMenu: null
    property int trayMenuAnchorX: 0
    property var activeSubmenuEntry: null

    TrayMenuPopup {
        id: trayMenuPopup
        bar: root
    }

    TraySubmenuPopup {
        bar: root
        mainPopup: trayMenuPopup
    }

    AudioPopup {
        id: audioPopup
        bar: root
    }

    // Left: window list
    Row {
        anchors {
            left: parent.left
            leftMargin: px(10)
            verticalCenter: parent.verticalCenter
        }
        height: parent.height
        spacing: 6

        Repeater {
            model: root.monitorWindows

            Item {
                id: windowItem
                required property var modelData
                height: parent.height
                width: 28

                Rectangle {
                    anchors.centerIn: parent
                    width: 26
                    height: 26
                    radius: 6
                    color: windowItem.modelData.inViewport ? "#555" : (hoverArea.containsMouse ? "#2a2a2a" : "transparent")
                    border.color: windowItem.modelData.inViewport ? "#888" : (hoverArea.containsMouse ? "#555" : "transparent")
                    border.width: 1

                    IconImage {
                        anchors.centerIn: parent
                        implicitSize: 16
                        source: windowIcon(windowItem.modelData.app_id)
                        layer.enabled: !windowItem.modelData.inViewport
                        layer.effect: MultiEffect {
                            saturation: -1
                        }
                    }
                }

                MouseArea {
                    id: hoverArea
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        focusWindowProcess.targetId = windowItem.modelData.id
                        focusWindowProcess.running = true
                    }
                }
            }
        }
    }

    // Right: idle inhibit + audio + tray + clock
    Row {
        anchors {
            right: parent.right
            rightMargin: px(10)
            verticalCenter: parent.verticalCenter
        }
        height: parent.height
        spacing: px(4)

        Item {
            width: 28
            height: parent.height

            Rectangle {
                anchors.centerIn: parent
                width: 26
                height: 26
                radius: 6
                color: root.idleInhibitActive ? "#3a2a10" : (idleInhibitArea.containsMouse ? "#1a1a1a" : "transparent")
                border.color: root.idleInhibitActive ? "#c08030" : (idleInhibitArea.containsMouse ? "#555" : "transparent")
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "󰅶"
                    font.family: "Maple Mono"
                    font.pixelSize: 16
                    color: root.idleInhibitActive ? "#c08030" : "#888"
                }
            }

            MouseArea {
                id: idleInhibitArea
                anchors.fill: parent
                hoverEnabled: true
                onClicked: root.idleInhibitActive = !root.idleInhibitActive
            }
        }

        Item {
            width: audioContent.width + 8
            height: parent.height

            Row {
                id: audioContent
                anchors.centerIn: parent
                spacing: 4

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "󰓃"
                    font.family: "Maple Mono"
                    font.pixelSize: 16
                    color: "white"
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Math.round((Pipewire.defaultAudioSink?.audio.volume ?? 0) * 100) + "%"
                    font.family: "Inter"
                    font.pixelSize: 13
                    font.weight: 700
                    color: "white"
                }
            }

            MouseArea {
                anchors.fill: parent
                onWheel: (wheel) => {
                    if (!Pipewire.defaultAudioSink) return
                    var delta = wheel.angleDelta.y > 0 ? 0.01 : -0.01
                    Pipewire.defaultAudioSink.audio.volume = Math.max(0, Math.min(1, Pipewire.defaultAudioSink.audio.volume + delta))
                }
                onClicked: audioPopup.visible = !audioPopup.visible
            }
        }

        Repeater {
            model: SystemTray.items

            Item {
                id: trayItem
                required property SystemTrayItem modelData
                width: 24
                height: parent.height

                Image {
                    anchors.centerIn: parent
                    width: 16
                    height: 16
                    source: trayItem.modelData.icon
                    sourceSize: Qt.size(16, 16)
                    smooth: true
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onClicked: function(event) {
                        if (event.button === Qt.LeftButton) {
                            if (trayItem.modelData.hasMenu) {
                                if (trayMenuPopup.visible && root.activeTrayMenu === trayItem.modelData.menu) {
                                    trayMenuPopup.visible = false
                                } else {
                                    root.trayMenuAnchorX = trayItem.mapToItem(null, 0, 0).x
                                    root.activeTrayMenu = trayItem.modelData.menu
                                    trayMenuPopup.visible = true
                                }
                            } else {
                                trayItem.modelData.activate()
                            }
                        }
                    }
                }
            }
        }

        Text {
            id: timeText
            width: px(120)
            height: parent.height
            verticalAlignment: Text.AlignVCenter
            color: "white"
            font.family: "Inter"
            font.pixelSize: 16
            font.weight: 700
            text: Qt.formatDateTime(new Date(), "h:mm AP")
        }
    }

    Timer {
        interval: 1000
        running: true
        repeat: true
        onTriggered: timeText.text = Qt.formatDateTime(new Date(), "h:mm AP")
    }
}
