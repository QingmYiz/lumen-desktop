import QtQuick
import QtQuick.Window

// 窗口手柄：独立小窗口，KWin 桥接脚本把它放在“当前应用窗口”顶部居中
// 收起：小横条 + 一个随时能点的 ✕（一下就关掉当前应用）
//   横条往下拉 = 小窗；往上推 = 回主页；点横条 = 展开
// 展开：上排 全屏 / 小窗 / 最小化 / 关闭 / 主页；下排 多分屏布局（二分 / 主次三分 / 三列 / 四宫格 / 六宫格）
Window {
    id: win
    title: "LumenHandle"
    flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    transientParent: null
    property bool mainActive: false
    visible: KWin.tablet && !demo && !mainActive
    property bool expanded: false
    width: expanded ? 404 : 172
    height: expanded ? 150 : 32

    function run(op) {
        expanded = false
        if (op === "home") KWin.home()
        else if (op.indexOf("L") === 0) KWin.layout(op.slice(1))
        else KWin.targetOp(op)
    }
    Timer { id: collapse; interval: 5000; onTriggered: if (!hov.hovered) win.expanded = false }
    onExpandedChanged: if (expanded) collapse.restart()
    HoverHandler { id: hov; onHoveredChanged: if (!hovered && win.expanded) collapse.restart() }

    // ---------- 收起：横条 + 关闭 ----------
    Item {
        anchors.fill: parent
        visible: !win.expanded
        Item {
            id: grip
            width: 112; height: parent.height
            anchors.horizontalCenter: parent.horizontalCenter
            Rectangle {
                anchors.centerIn: parent
                width: hov.hovered ? 92 : 76; height: 14; radius: 7
                color: Qt.rgba(0, 0, 0, 0.32)
                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Rectangle { anchors.centerIn: parent; width: parent.width - 16; height: 5; radius: 2.5; color: Qt.rgba(1, 1, 1, 0.92) }
            }
            TapHandler { onTapped: win.expanded = true }
            DragHandler {
                target: null; xAxis.enabled: false
                onActiveChanged: if (!active) {
                    if (translation.y > 40) win.run("float")
                    else if (translation.y < -10) win.run("home")
                }
            }
        }
        Rectangle {           // 关闭：右侧小圆钮（鼠标、手指都能直接点）
            objectName: "handleClose"
            width: 26; height: 26; radius: 13
            anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
            color: cm.pressed ? "#e11d48" : cm.containsMouse ? Qt.rgba(0.88, 0.11, 0.28, 0.85) : Qt.rgba(0, 0, 0, 0.32)
            Behavior on color { ColorAnimation { duration: 120 } }
            Text { anchors.centerIn: parent; text: "✕"; color: "white"; font.pixelSize: 12 }
            MouseArea { id: cm; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onClicked: win.run("close") }
        }
    }

    // ---------- 展开：操作 + 分屏布局 ----------
    Rectangle {
        anchors.fill: parent
        anchors.margins: 4
        visible: win.expanded
        radius: 26
        color: Qt.rgba(0.07, 0.08, 0.13, 0.94)
        border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.12)
        Column {
            anchors.centerIn: parent
            spacing: 6
            Row {
                spacing: 2
                anchors.horizontalCenter: parent.horizontalCenter
                Repeater {
                    model: [["全屏", "max", "view-fullscreen"], ["小窗", "float", "window-duplicate"],
                            ["最小化", "min", "window-minimize"], ["关闭", "close", "window-close"], ["主页", "home", "go-home"]]
                    delegate: Rectangle {
                        required property var modelData
                        width: 74; height: 56; radius: 18
                        color: ma.pressed ? Qt.rgba(1, 1, 1, 0.18) : ma.containsMouse ? Qt.rgba(1, 1, 1, 0.09) : "transparent"
                        AppIcon { anchors.horizontalCenter: parent.horizontalCenter; y: 7; size: 22; name: parent.modelData[2] }
                        Text {
                            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 6 }
                            text: parent.modelData[0]
                            color: parent.modelData[1] === "close" ? "#fda4af" : "white"
                            font.family: Theme.font; font.pixelSize: 11
                        }
                        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: win.run(parent.modelData[1]) }
                    }
                }
            }
            Rectangle { width: 360; height: 1; color: Qt.rgba(1, 1, 1, 0.08); anchors.horizontalCenter: parent.horizontalCenter }
            Row {
                spacing: 4
                anchors.horizontalCenter: parent.horizontalCenter
                Repeater {
                    model: [["2", "二分"], ["3", "主次"], ["3c", "三列"], ["4", "四宫"], ["6", "六宫"]]
                    delegate: Rectangle {
                        required property var modelData
                        width: 70; height: 62; radius: 16
                        color: la.pressed ? Qt.rgba(1, 1, 1, 0.18) : la.containsMouse ? Qt.rgba(1, 1, 1, 0.09) : "transparent"
                        LayoutGlyph { kind: parent.modelData[0]; width: 38; height: 24; y: 9; anchors.horizontalCenter: parent.horizontalCenter
                                      fill: la.containsMouse ? Theme.accent : Qt.rgba(1, 1, 1, 0.8) }
                        Text { anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 7 }
                               text: parent.modelData[1]; color: Qt.rgba(1, 1, 1, 0.85); font.family: Theme.font; font.pixelSize: 11 }
                        MouseArea { id: la; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: win.run("L" + parent.modelData[0]) }
                    }
                }
            }
        }
    }
}
