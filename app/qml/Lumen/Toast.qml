import QtQuick

// 轻提示：从底部浮起，3 秒后淡出
Item {
    id: root
    width: Math.min(parent.width - 48, label.implicitWidth + 48); height: 48
    anchors.horizontalCenter: parent.horizontalCenter
    property real shown: 0
    y: parent.height - 150 + (1 - shown) * 40
    opacity: shown
    visible: shown > 0.01
    Behavior on shown { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    function show(msg) { label.text = msg; shown = 1; hide.restart() }
    Timer { id: hide; interval: 3200; onTriggered: root.shown = 0 }

    Glass { anchors.fill: parent; radius: height / 2; tint: Qt.rgba(0.08, 0.1, 0.16, 0.72); elevation: 2 }
    Text {
        id: label
        anchors.centerIn: parent
        width: Math.min(implicitWidth, root.parent.width - 96)
        elide: Text.ElideRight
        color: Theme.text; font.family: Theme.font; font.pixelSize: 15
    }
}
