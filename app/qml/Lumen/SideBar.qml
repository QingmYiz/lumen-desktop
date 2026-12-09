import QtQuick
import QtQuick.Window

// 侧滑应用栏：贴在屏幕右边缘的一条细把手（KWin 桥接脚本负责摆位置）
// 从右边往左滑 / 点一下 / 鼠标悬停 → 展开常用应用竖栏
// 点应用 = 和当前前台窗口一起分屏打开（已经分屏就再加一格，最多六格）
Window {
    id: win
    title: "LumenSidebar"
    flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    transientParent: null
    property bool mainActive: false
    visible: !demo && !mainActive          // 平板模式、桌面模式都有
    property bool open: false
    readonly property var apps: (Apps.hasPins ? Apps.pinned : Apps.predicted(8)).slice(0, 8)
    width: open ? 112 : 26
    height: open ? Math.min(760, 96 + apps.length * 76) : 150

    Timer { id: shut; interval: 5000; onTriggered: if (!hov.hovered) win.open = false }
    onOpenChanged: if (open) shut.restart()
    HoverHandler { id: hov; onHoveredChanged: hovered ? (win.open = true) : shut.restart() }

    // ---------- 收起：细把手 ----------
    Item {
        anchors.fill: parent
        visible: !win.open
        Rectangle {
            anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
            width: 6; height: 84; radius: 3
            color: Qt.rgba(1, 1, 1, 0.78)
            border.width: 1; border.color: Qt.rgba(0, 0, 0, 0.25)
        }
        MouseArea {           // 点一下或往左滑都能展开（鼠标、手指通用）
            objectName: "sideGrip"
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            property real sx: 0
            onPressed: (m) => sx = m.x
            onPositionChanged: (m) => { if (m.x - sx < -12) win.open = true }
            onClicked: win.open = true
        }
    }

    // ---------- 展开：应用竖栏 ----------
    Rectangle {
        anchors.fill: parent
        anchors { topMargin: 4; bottomMargin: 4; leftMargin: 6; rightMargin: 6 }
        visible: win.open
        radius: 30
        color: Qt.rgba(0.07, 0.08, 0.13, 0.94)
        border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.12)
        DragHandler { target: null; yAxis.enabled: false
                      onActiveChanged: if (!active && translation.x > 30) win.open = false }   // 往右划收起
        Column {
            anchors { top: parent.top; topMargin: 16; horizontalCenter: parent.horizontalCenter }
            spacing: 12
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "分屏打开"
                   color: Qt.rgba(1, 1, 1, 0.6); font.family: Theme.font; font.pixelSize: 11 }
            Repeater {
                model: win.apps
                delegate: Item {
                    required property var modelData
                    width: 64; height: 64
                    objectName: "side_" + modelData.id
                    scale: am.pressed ? 0.9 : 1
                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    AppIcon { anchors.centerIn: parent; size: 56; plate: true; name: parent.modelData.icon }
                    MouseArea { id: am; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: { win.open = false; KWin.launchSplit(parent.modelData.id) } }
                }
            }
            Rectangle {      // 收起
                width: 44; height: 30; radius: 15; anchors.horizontalCenter: parent.horizontalCenter
                color: xm.containsMouse ? Qt.rgba(1, 1, 1, 0.12) : "transparent"
                Text { anchors.centerIn: parent; text: "›"; color: "white"; font.pixelSize: 22 }
                MouseArea { id: xm; anchors.fill: parent; hoverEnabled: true; onClicked: win.open = false }
            }
        }
    }
}
