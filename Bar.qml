import QtQuick 2.15
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import Quickshell.Services.Pipewire

PanelWindow {
    id: root

    property var niriWindowsList: []
    property var niriWorkspacesList: []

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

    // shared font metrics for measuring pill widths so the highlight knows where to slide
    FontMetrics {
        id: pillFm
        font.family: "Inter"
        font.pixelSize: 13
        font.weight: Font.Bold
    }

    function pillWidth(appId) {
        return pillFm.advanceWidth(appId ?? "") + 16
    }

    property int focusedWindowIndex: {
        var wins = root.monitorWindows
        for (var i = 0; i < wins.length; i++) {
            if (wins[i].inViewport) return i
        }
        return -1
    }

    property real focusedPillX: {
        if (root.focusedWindowIndex < 0) return 0
        var x = 0
        for (var i = 0; i < root.focusedWindowIndex; i++) {
            x += pillWidth(root.monitorWindows[i].app_id)
        }
        return x
    }

    property real focusedPillWidth: {
        if (root.focusedWindowIndex < 0) return 0
        return pillWidth(root.monitorWindows[root.focusedWindowIndex].app_id)
    }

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
            return Object.assign({}, w, {inViewport: w.is_focused, onCurrentWorkspace: true})
        })
    }

    function windowsForWorkspace(wsId) {
        var wins = niriWindowsList.filter(function(w) { return w.workspace_id === wsId })
        wins.sort(function(a, b) {
            var ap = a.layout && a.layout.pos_in_scrolling_layout
            var bp = b.layout && b.layout.pos_in_scrolling_layout
            if (ap && bp) return ap[0] !== bp[0] ? ap[0] - bp[0] : ap[1] - bp[1]
            return 0
        })
        return wins
    }

    // windows in workspaces above the current one, ordered farthest -> closest
    property var aboveWindows: {
        if (!root.activeWorkspace) return []
        var output = root.screen.name
        var activeIdx = root.activeWorkspace.idx
        var aboveWs = niriWorkspacesList
            .filter(function(ws) { return ws.output === output && ws.idx < activeIdx })
            .sort(function(a, b) { return a.idx - b.idx })
        var result = []
        aboveWs.forEach(function(ws) {
            result = result.concat(windowsForWorkspace(ws.id))
        })
        return result
    }

    // windows in workspaces below the current one, ordered closest -> farthest
    property var belowWindows: {
        if (!root.activeWorkspace) return []
        var output = root.screen.name
        var activeIdx = root.activeWorkspace.idx
        var belowWs = niriWorkspacesList
            .filter(function(ws) { return ws.output === output && ws.idx > activeIdx })
            .sort(function(a, b) { return a.idx - b.idx })
        var result = []
        belowWs.forEach(function(ws) {
            result = result.concat(windowsForWorkspace(ws.id))
        })
        return result
    }

    Process {
        id: focusWindowProcess
        property int targetId: 0
        command: ["niri", "msg", "action", "focus-window", "--id", targetId.toString()]
    }

    Process {
        id: focusWorkspaceUp
        command: ["niri", "msg", "action", "focus-workspace-up"]
    }

    Process {
        id: focusWorkspaceDown
        command: ["niri", "msg", "action", "focus-workspace-down"]
    }

    Component {
        id: windowPill

        Item {
            id: windowItem
            required property var modelData
            height: parent.height
            width: winLabel.implicitWidth + 16

            Rectangle {
                anchors.centerIn: parent
                width: winLabel.implicitWidth + 16
                height: 26
                radius: 0
                color: (!windowItem.modelData.inViewport && hoverArea.containsMouse) ? "#2a2a2a" : "transparent"
                border.color: "transparent"
                border.width: 1

                Text {
                    id: winLabel
                    anchors.centerIn: parent
                    text: windowItem.modelData.app_id ?? ""
                    color: windowItem.modelData.inViewport
                        ? "white"
                        : (windowItem.modelData.onCurrentWorkspace ? "#b0b0b0" : "#888")
                    font.family: "Inter"
                    font.pixelSize: 13
                    font.weight: 700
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

    // Single background strip behind the whole left Row. Pills sit transparently on top.
    Rectangle {
        id: leftStripBg
        x: leftRow.x
        width: leftRow.width
        height: 26
        anchors.verticalCenter: parent.verticalCenter
        color: "#1a1a1a"
    }

    // Sliding highlight that tracks the focused pill. Renders ON TOP of the strip bg
    // (declared after it). The focused pill's own bg/border are transparent so this shows.
    Rectangle {
        id: focusHighlight
        visible: root.focusedWindowIndex >= 0
        anchors.verticalCenter: parent.verticalCenter
        x: leftRow.x + root.focusedPillX
        width: root.focusedPillWidth
        height: 26
        radius: 0
        color: "#555"
        border.color: "#888"
        border.width: 1

        Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    }

    // Left: window list — flat strip with arrows acting as visual separators
    Row {
        id: leftRow
        anchors {
            left: parent.left
            leftMargin: px(10)
            verticalCenter: parent.verticalCenter
        }
        height: parent.height
        spacing: 0

        Repeater {
            model: root.monitorWindows
            delegate: windowPill
        }

        Item {
            visible: root.aboveWindows.length > 0
            width: visible ? 28 : 0
            height: parent.height

            // 1px bar-bg divider on the left side of the arrow, punches a gap into the strip
            Rectangle {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 26
                color: root.color
            }
            // 1px bar-bg divider on the right side
            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 26
                color: root.color
            }

            Rectangle {
                anchors.centerIn: parent
                width: 26
                height: 26
                radius: 0
                color: upArea.containsMouse ? "#2a2a2a" : "transparent"
                border.color: "transparent"
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "↑"
                    color: "#888"
                    font.family: "Inter"
                    font.pixelSize: 14
                    font.weight: 700
                }
            }

            MouseArea {
                id: upArea
                anchors.fill: parent
                hoverEnabled: true
                onClicked: focusWorkspaceUp.running = true
            }
        }

        Repeater {
            model: root.aboveWindows
            delegate: windowPill
        }

        Item {
            visible: root.belowWindows.length > 0
            width: visible ? 28 : 0
            height: parent.height

            // 1px bar-bg divider on the left side of the arrow
            Rectangle {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 26
                color: root.color
            }
            // 1px bar-bg divider on the right side
            Rectangle {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 26
                color: root.color
            }

            Rectangle {
                anchors.centerIn: parent
                width: 26
                height: 26
                radius: 0
                color: downArea.containsMouse ? "#2a2a2a" : "transparent"
                border.color: "transparent"
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "↓"
                    color: "#888"
                    font.family: "Inter"
                    font.pixelSize: 14
                    font.weight: 700
                }
            }

            MouseArea {
                id: downArea
                anchors.fill: parent
                hoverEnabled: true
                onClicked: focusWorkspaceDown.running = true
            }
        }

        Repeater {
            model: root.belowWindows
            delegate: windowPill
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
