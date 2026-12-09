import QtQuick

// 悬停提示：浮在目标上方（放不下就放下方），淡入 + 轻微上浮
Item {
    id: root
    anchors.fill: parent
    property var target: null
    property string text: ""
    property real shown: 0
    Behavior on shown { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

    Connections {
        target: Theme
        function onTipRequested(t, item) { root.text = t; root.target = item; root.place(); root.shown = 1 }
        function onTipHidden() { root.shown = 0 }
    }
    function place() {
        if (!target) return
        const p = target.mapToItem(root, target.width / 2, 0)
        const above = p.y - bubble.height - 10
        bubble.x = Math.max(8, Math.min(root.width - bubble.width - 8, p.x - bubble.width / 2))
        bubble.y = above > 8 ? above : target.mapToItem(root, 0, target.height).y + 10
    }

    Rectangle {
        id: bubble
        visible: root.shown > 0.01
        opacity: root.shown
        transform: Translate { y: (1 - root.shown) * 4 }
        width: label.implicitWidth + 24; height: 32
        radius: 10
        color: Qt.rgba(0.06, 0.07, 0.12, 0.92)
        border.color: Theme.stroke
        Text { id: label; anchors.centerIn: parent; text: root.text; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
    }
}
