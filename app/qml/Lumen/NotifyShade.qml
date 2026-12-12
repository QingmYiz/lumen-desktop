import QtQuick

// 通知栏：从左上角下拉（平板习惯：左边通知、右边控制中心）
// 手指跟随下拉；卡片右滑清除；点按展开正文
Item {
    id: root
    property real progress: 0
    property bool dragging: false
    readonly property bool isOpen: progress > 0.5
    // 关着时不销毁渲染节点（透明 + 不接收输入），打开时不再卡第一帧
    property bool warm: false            // 启动预热：几乎透明地画几帧，提前编译着色器、上传文字纹理
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { enabled: !root.dragging; NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
    function open() { progress = 1 }
    function close() { progress = 0 }

    property date now: new Date()
    Timer { interval: 10000; running: root.progress > 0.005; repeat: true; triggeredOnStart: true; onTriggered: root.now = new Date() }

    Rectangle {
        anchors.fill: parent; color: Theme.scrim; opacity: root.progress * 0.8
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true }
    }

    Glass {
        id: panel
        width: 520
        frosted: root.progress > 0.995   // 开合动画中用纯色底，停稳后磨砂淡入
        height: parent.height - 66
        x: 20
        y: 54 - (1 - root.progress) * 60
        opacity: Math.min(1, root.progress * 1.4)
        scale: 0.94 + 0.06 * root.progress
        transformOrigin: Item.TopLeft
        radius: Theme.r3
        tint: Theme.glassTintStrong
        elevation: 2

        // 上滑收起
        DragHandler {
            target: null; xAxis.enabled: false
            acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Stylus
            onActiveChanged: if (!active && translation.y < -80) root.close()
        }

        Item {
            id: head
            width: parent.width; height: 112
            Text {
                x: 26; y: 18
                text: Qt.formatTime(root.now, "HH:mm")
                color: Theme.text; font.family: Theme.font; font.pixelSize: 44; font.weight: Font.Light
                font.features: { "tnum": 1 }
            }
            Text {
                x: 28; y: 76
                text: (root.now.getMonth() + 1) + "月" + root.now.getDate() + "日 " + ["星期日","星期一","星期二","星期三","星期四","星期五","星期六"][root.now.getDay()]
                      + (Desk.dnd ? "  ·  勿扰中" : "")
                color: Theme.textDim; font.family: Theme.font; font.pixelSize: 14
            }
            Pressable {
                anchors { right: parent.right; rightMargin: 20; top: parent.top; topMargin: 28 }
                visible: Notes.items.length > 0
                width: 96; height: 40; radius: 20
                onClicked: Notes.clear()
                Rectangle { anchors.fill: parent; radius: 20; color: Qt.rgba(1, 1, 1, 0.08) }
                Text { anchors.centerIn: parent; text: "全部清除"; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
            }
            Pressable {
                anchors { right: parent.right; rightMargin: 20; top: parent.top; topMargin: 28 }
                visible: Notes.items.length === 0
                width: 40; height: 40; radius: 20
                tip: Desk.dnd ? "关闭勿扰" : "开启勿扰"
                onClicked: Desk.toggleDnd()
                Rectangle { anchors.fill: parent; radius: 20; color: Desk.dnd ? Theme.accent : Qt.rgba(1, 1, 1, 0.08) }
                AppIcon { anchors.centerIn: parent; size: 20; name: "notifications-disabled" }
            }
            Rectangle { anchors.bottom: parent.bottom; x: 22; width: parent.width - 44; height: 1; color: Theme.glassStrokeLo }
        }

        ListView {
            anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 14; bottom: parent.bottom; bottomMargin: 18 }
            leftMargin: 20; rightMargin: 20
            clip: true
            spacing: 10
            model: Notes.items
            delegate: NotifyCard {
                required property var modelData
                width: panel.width - 40
                n: modelData
                onDismiss: Notes.dismiss(modelData.id)
            }
            add: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 260 }
                              NumberAnimation { property: "scale"; from: 0.92; to: 1; duration: 360; easing.type: Easing.OutBack } }
            remove: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 160 } }
            displaced: Transition { NumberAnimation { properties: "y"; duration: 320; easing.type: Easing.OutCubic } }
        }
        Column {
            anchors.centerIn: parent
            visible: Notes.items.length === 0
            spacing: 10
            AppIcon { anchors.horizontalCenter: parent.horizontalCenter; size: 56; name: "notifications"; opacity: 0.6 }
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "没有通知"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 16 }
        }
    }
}
