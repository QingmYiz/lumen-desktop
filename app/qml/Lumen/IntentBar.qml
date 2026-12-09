import QtQuick

// 意图栏：底部常驻的胶囊。点按 → 意图面板；向上拖 → 全部应用（手指跟随）
Item {
    id: root
    signal open()
    signal drawer(real progress, bool released)
    width: 620; height: 64

    property var hints: ["打开应用、切换窗口", "算式：(3+4)*2^5", "跑 python train.py", "下载 Qwen/Qwen2.5-7B-Instruct", "开卡 / 关机 / 暂停 1 小时", "音量 40 · 截图 · 锁屏"]
    property int hintIdx: 0
    Timer { interval: 3600; running: true; repeat: true; onTriggered: root.hintIdx = (root.hintIdx + 1) % root.hints.length }

    // 上滑把手
    Rectangle {
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.top; bottomMargin: 12 }
        width: 44; height: 5; radius: 3; color: Theme.textFaint
    }

    Pressable {
        anchors.fill: parent
        pressScale: 0.97
        onClicked: root.open()
        Glass { anchors.fill: parent; radius: height / 2; tint: Qt.rgba(1, 1, 1, 0.10); elevation: 1.2 }
        // 光点：意图引擎的“呼吸”
        Rectangle {
            id: orb
            x: 22; anchors.verticalCenter: parent.verticalCenter
            width: 22; height: 22; radius: 11
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.p.c[0] }
                GradientStop { position: 1; color: Theme.p.c[1] }
            }
            SequentialAnimation on scale { loops: Animation.Infinite
                NumberAnimation { to: 1.18; duration: 1600; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 1600; easing.type: Easing.InOutSine } }
        }
        Text {
            id: ph
            anchors { left: orb.right; leftMargin: 16; verticalCenter: parent.verticalCenter }
            text: "想做什么？  " + root.hints[root.hintIdx]
            color: Theme.textDim; font.family: Theme.font; font.pixelSize: 17
            Behavior on text { SequentialAnimation {
                NumberAnimation { target: ph; property: "opacity"; to: 0; duration: 180 }
                PropertyAction {}
                NumberAnimation { target: ph; property: "opacity"; to: 1; duration: 260 } } }
        }
        Text {
            anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
            text: "Meta + 空格"
            color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12
        }
    }

    DragHandler {
        target: null
        xAxis.enabled: false
        onTranslationChanged: root.drawer(Math.max(0, -translation.y) / 500, false)
        onActiveChanged: if (!active) root.drawer(Math.max(0, -translation.y) / 500, true)
    }
}
