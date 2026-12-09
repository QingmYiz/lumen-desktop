import QtQuick

// 可交互区域（触屏 + 鼠标）
// 触屏：按下弹性缩小、从手指位置扩散光斑、长按；移动超过阈值就让出事件给外层滑动手势
// 鼠标：悬停高亮 + 手型光标、悬停半秒浮出提示、右键菜单
Item {
    id: root
    signal clicked()
    signal longPressed()
    signal rightClicked(real x, real y)       // 场景坐标
    property real pressScale: 0.95
    property bool ripple: true
    property bool hoverFx: true
    property real radius: Theme.r2
    property string tip: ""
    readonly property bool pressed: tap.pressed
    readonly property bool hovered: hover.hovered

    scale: tap.pressed ? pressScale : 1
    Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

    // 悬停高亮（只对鼠标）
    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: Theme.hover
        opacity: root.hoverFx && hover.hovered && !tap.pressed ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        z: 99
    }

    Item {
        anchors.fill: parent
        clip: true
        z: 100
        Rectangle {
            id: spot
            property real cx: 0; property real cy: 0
            x: cx - width / 2; y: cy - height / 2
            width: 0; height: width; radius: width / 2
            color: Qt.rgba(1, 1, 1, 0.14)
            opacity: 0
        }
    }

    ParallelAnimation {
        id: rippleAnim
        NumberAnimation { target: spot; property: "width"; from: 12; to: Math.max(root.width, root.height) * 2.2; duration: 520; easing.type: Easing.OutCubic }
        NumberAnimation { target: spot; property: "opacity"; from: 1; to: 0; duration: 640; easing.type: Easing.OutQuad }
    }

    HoverHandler {
        id: hover
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
        cursorShape: Qt.PointingHandCursor
        onHoveredChanged: {
            if (hovered && root.tip !== "") tipTimer.restart()
            else { tipTimer.stop(); if (root.tip !== "") Theme.hideTip() }
        }
    }
    Timer { id: tipTimer; interval: 520; onTriggered: Theme.showTip(root.tip, root) }

    TapHandler {
        id: tap
        // DragThreshold：手指一旦移动超过阈值就让出事件，外层的滑动手势（上滑关闭、右滑清除）才能接管
        gesturePolicy: TapHandler.DragThreshold
        longPressThreshold: 0.45
        onPressedChanged: {
            if (pressed) { tipTimer.stop(); Theme.hideTip() }
            if (pressed && root.ripple) { spot.cx = point.position.x; spot.cy = point.position.y; rippleAnim.restart() }
        }
        onTapped: root.clicked()
        onLongPressed: root.longPressed()
    }
    TapHandler {
        acceptedButtons: Qt.RightButton
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onTapped: root.rightClicked(point.scenePosition.x, point.scenePosition.y)
    }
}
