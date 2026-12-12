import QtQuick
import QtWayland.Compositor

// 鼠标指针：画在旋转后的舞台里，所以永远和画面同向。
// 指着应用窗口时显示应用自己要的光标（文字 I 形、手形、调整大小…），指着桌面时显示箭头。
// 手指一碰就隐藏，动鼠标再出现。
Item {
    id: root
    property var seat
    property bool overClient: false        // 指针焦点在应用表面上
    property bool clientHidden: false      // 应用要求隐藏光标（看视频、玩游戏）
    readonly property point p: parent.mapFromItem(null, Input.x, Input.y)
    anchors.fill: parent
    enabled: false                          // 不接收任何输入

    Connections {
        target: root.seat
        function onMouseFocusChanged(newFocus, oldFocus) { root.overClient = newFocus !== null }
        function onCursorSurfaceRequest(surface, hx, hy, client) { root.clientHidden = surface === null }
    }

    WaylandCursorItem {
        id: client
        seat: root.seat
        inputEventsEnabled: false
        x: root.p.x; y: root.p.y
        visible: root.overClient && !root.clientHidden
    }
    Canvas {                                // 桌面上的箭头：白底黑边，高 22
        id: arrow
        x: root.p.x - 1; y: root.p.y - 1
        width: 24; height: 26
        visible: !client.visible && !(root.overClient && root.clientHidden)
        onPaint: {
            const c = getContext("2d"); c.reset()
            c.beginPath()
            c.moveTo(2, 2); c.lineTo(2, 20); c.lineTo(7, 15.5); c.lineTo(10.5, 23); c.lineTo(13.5, 21.6)
            c.lineTo(10.2, 14.3); c.lineTo(17, 14.3); c.closePath()
            c.fillStyle = "white"; c.fill()
            c.lineWidth = 1.4; c.lineJoin = "round"; c.strokeStyle = "black"; c.stroke()
        }
    }
}
