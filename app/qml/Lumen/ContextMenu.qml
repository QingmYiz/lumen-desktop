import QtQuick

// 右键菜单（触屏长按也可调起）：磨砂玻璃卡片，从点击处弹出，键盘上下选择、回车执行
Item {
    id: root
    anchors.fill: parent
    property var items: []
    property real progress: 0
    property int sel: -1
    signal triggered(var item)
    visible: progress > 0.01 || activeFocus
    Behavior on progress { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    Connections {
        target: Theme
        function onMenuRequested(x, y, items) { root.open(x, y, items) }
    }
    function open(x, y, list) {
        items = list || []; sel = -1
        const estH = items.length * 40 + 12
        menu.x = Math.max(8, Math.min(width - menu.width - 8, x))
        menu.y = Math.max(8, Math.min(height - estH - 8, y))
        progress = 1
        root.forceActiveFocus()
    }
    function close() { progress = 0; root.focus = false }
    function fire(i) { const it = items[i]; close(); if (it) root.triggered(it) }

    Keys.onEscapePressed: close()
    Keys.onDownPressed: if (items.length > 0) sel = (sel + 1) % items.length
    Keys.onUpPressed: if (items.length > 0) sel = (sel - 1 + items.length) % items.length
    Keys.onReturnPressed: if (sel >= 0) fire(sel)

    // 点菜单外任意处关闭，且这一下不穿透到下面
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: root.close(); onWheel: (w) => w.accepted = true }

    Glass {
        id: menu
        width: 220
        height: col.height + 12
        radius: 18
        tint: Theme.glassTintStrong
        elevation: 2
        opacity: root.progress
        scale: 0.9 + 0.1 * root.progress
        transformOrigin: Item.TopLeft
        Column {
            id: col
            x: 6; y: 6; width: parent.width - 12
            Repeater {
                model: root.items
                delegate: Pressable {
                    required property var modelData
                    required property int index
                    width: col.width; height: 40
                    radius: 12; pressScale: 0.98; ripple: false
                    onClicked: root.fire(index)
                    Rectangle { anchors.fill: parent; radius: 12; color: Theme.hover; visible: root.sel === index }
                    AppIcon { x: 12; anchors.verticalCenter: parent.verticalCenter; size: 18; name: modelData.icon || "" ; visible: !!modelData.icon }
                    Text {
                        x: modelData.icon ? 40 : 14; anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: modelData.danger ? "#fda4af" : Theme.text
                        font.family: Theme.font; font.pixelSize: 14
                    }
                    Text {
                        anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        text: modelData.key || ""
                        color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12
                    }
                }
            }
        }
    }
}
