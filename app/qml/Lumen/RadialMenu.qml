import QtQuick

// 径向菜单：在桌面任意处长按，6 个动作环绕手指展开（单手、手写笔都顺手）
Item {
    id: root
    anchors.fill: parent
    property real cx: 0; property real cy: 0
    property real progress: 0
    signal action(string act)
    visible: progress > 0.01
    Behavior on progress { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    readonly property var items: [
        { label: "意图", icon: "search", act: "intent" },
        { label: "应用", icon: "view-app-grid-symbolic", act: "apps" },
        { label: "控制", icon: "preferences-system", act: "control" },
        { label: "截图", icon: "spectacle", act: "screenshot" },
        { label: "云端", icon: "cpu", act: "island" },
        { label: "AI", icon: "help-hint", act: "ai" }
    ]
    function openAt(x, y) {
        cx = Math.max(130, Math.min(width - 130, x)); cy = Math.max(130, Math.min(height - 130, y))
        progress = 1
    }
    function close() { progress = 0 }

    Rectangle { anchors.fill: parent; color: Theme.scrim; opacity: root.progress * 0.6
                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true } }

    Rectangle {
        x: root.cx - width / 2; y: root.cy - height / 2
        width: 70 * root.progress; height: width; radius: width / 2
        color: Qt.rgba(1, 1, 1, 0.12); border.color: Theme.glassStroke
    }

    Repeater {
        model: root.items
        delegate: Pressable {
            required property var modelData
            required property int index
            readonly property real ang: -Math.PI / 2 + index * 2 * Math.PI / root.items.length
            readonly property real rad: 104 * root.progress
            width: 76; height: 76
            x: root.cx + Math.cos(ang) * rad - width / 2
            y: root.cy + Math.sin(ang) * rad - height / 2
            scale: 0.4 + 0.6 * root.progress
            opacity: root.progress
            onClicked: { root.close(); root.action(modelData.act) }
            Glass { anchors.fill: parent; radius: width / 2; tint: Qt.rgba(0.08, 0.1, 0.16, 0.78); elevation: 1 }
            AppIcon { anchors.horizontalCenter: parent.horizontalCenter; y: 13; size: 28; name: parent.modelData.icon }
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: 46; text: parent.modelData.label
                   color: Theme.text; font.family: Theme.font; font.pixelSize: 12 }
        }
    }
}
