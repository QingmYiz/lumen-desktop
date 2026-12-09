import QtQuick

// 全部应用：从底部拉起的抽屉，手指跟随；在顶部向下拖可关闭
Item {
    id: root
    property real progress: 0
    property bool dragging: false
    signal launch(string appId)
    property string cat: ""
    readonly property var shown: {
        const base = Apps.filter(q.text)
        return cat ? base.filter(a => root.catOf(a.categories) === cat) : base
    }
    function catOf(c) {
        const m = [["开发", ["Development", "IDE"]], ["网络", ["Network", "WebBrowser"]], ["办公", ["Office"]], ["图形", ["Graphics"]],
                   ["影音", ["AudioVideo", "Audio", "Video"]], ["游戏", ["Game"]], ["系统", ["System", "Settings", "Monitor"]], ["工具", ["Utility", "Accessibility"]]]
        const set = (c || "").split(";")
        for (const [n, ks] of m) if (ks.some(k => set.indexOf(k) >= 0)) return n
        return "其他"
    }
    // 关着时不销毁渲染节点（透明 + 不接收输入），打开时不再卡第一帧
    property bool warm: false            // 启动预热：几乎透明地画几帧，提前编译着色器、上传文字纹理
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { enabled: !root.dragging; NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    function open() { progress = 1; Qt.callLater(() => q.forceActiveFocus()) }
    function close() { progress = 0; q.text = ""; cat = ""; q.focus = false }

    Rectangle { anchors.fill: parent; color: Theme.scrim; opacity: root.progress
                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true } }

    Glass {
        id: sheet
        width: parent.width - 48
        height: parent.height - 90
        x: 24
        y: parent.height - (parent.height - 66) * root.progress
        radius: Theme.r3
        tint: Qt.rgba(0.05, 0.06, 0.10, 0.82)
        elevation: 2
        frosted: root.progress > 0.995   // 开合动画中用纯色底，停稳后磨砂淡入

        Item {
            id: top
            width: parent.width; height: 128
            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 12; width: 44; height: 5; radius: 3; color: Theme.textFaint }
            DragHandler {
                target: null; xAxis.enabled: false
                property real start: 1
                onActiveChanged: {
                    if (active) { start = root.progress; root.dragging = true }
                    else { root.dragging = false; root.progress = root.progress < 0.75 ? 0 : 1 }
                }
                onTranslationChanged: root.progress = Math.max(0, Math.min(1, start - translation.y / (root.height - 66)))
            }
            // 搜索框（拼音首字母也行）
            Rectangle {
                id: sbox
                x: 32; y: 28; width: Math.min(420, parent.width * 0.4); height: 46; radius: 23
                color: Qt.rgba(1, 1, 1, 0.08); border.color: q.activeFocus ? Theme.accent : Theme.stroke
                Text { x: 18; anchors.verticalCenter: parent.verticalCenter; text: "⌕"; color: Theme.textDim; font.pixelSize: 20 }
                TextInput {
                    id: q
                    objectName: "drawerSearch"
                    anchors { left: parent.left; leftMargin: 44; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                    color: Theme.text; font.family: Theme.font; font.pixelSize: 15
                    selectByMouse: true
                    onTextChanged: root.cat = ""
                    Keys.onEscapePressed: text ? text = "" : root.close()
                    Keys.onReturnPressed: if (root.shown.length) root.launch(root.shown[0].id)
                    Text { visible: !q.text; text: "搜索应用（支持拼音首字母）"; color: Theme.textFaint; font: q.font }
                }
            }
            Text { anchors { left: sbox.right; leftMargin: 18; verticalCenter: sbox.verticalCenter }
                   text: root.shown.length + " 个应用"; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13 }
            // 分类
            Row {
                x: 32; y: 86; spacing: 8
                Repeater {
                    model: [""].concat(Apps.categories)
                    delegate: Pressable {
                        required property string modelData
                        readonly property bool on: root.cat === modelData && !q.text
                        width: cl.implicitWidth + 28; height: 34; radius: 17
                        onClicked: { q.text = ""; root.cat = modelData }
                        Rectangle { anchors.fill: parent; radius: 17; color: parent.on ? Theme.accent : Qt.rgba(1, 1, 1, 0.07) }
                        Text { id: cl; anchors.centerIn: parent; text: modelData || "全部"
                               color: parent.on ? "#0b0f19" : Theme.textDim; font.family: Theme.font; font.pixelSize: 13
                               font.weight: parent.on ? Font.DemiBold : Font.Normal }
                    }
                }
            }
        }

        GridView {
            id: grid
            anchors { left: parent.left; right: parent.right; top: top.bottom; bottom: parent.bottom; leftMargin: 24; rightMargin: 24; bottomMargin: 16 }
            readonly property int cols: Math.max(4, Math.floor(width / 150))
            cellWidth: width / cols; cellHeight: 138
            clip: true
            model: root.shown
            flickDeceleration: 2400
            // 顶部继续下拉时关闭（像安卓抽屉）
            onVerticalOvershootChanged: if (verticalOvershoot < -110 && dragging) root.close()
            boundsBehavior: Flickable.DragOverBounds
            delegate: Pressable {
                required property var modelData
                width: grid.cellWidth; height: grid.cellHeight
                onClicked: root.launch(modelData.id)
                tip: modelData.comment || modelData.generic || ""
                onRightClicked: (x, y) => menu(x, y)
                onLongPressed: { const p = mapToItem(null, width / 2, height / 2); menu(p.x, p.y) }
                function menu(x, y) {
                    Theme.menu(x, y, [
                        { label: "打开", icon: "document-open", act: "launch", payload: modelData.id },
                        Apps.isPinned(modelData.id) ? { label: "从 Dock 移除", icon: "list-remove", act: "unpin", payload: modelData.id }
                                                    : { label: "固定到 Dock", icon: "pin", act: "pin", payload: modelData.id } ])
                }
                AppIcon { anchors.horizontalCenter: parent.horizontalCenter; y: 16; size: 64; plate: true; name: parent.modelData.icon }
                Text {
                    anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 88; leftMargin: 6; rightMargin: 6 }
                    horizontalAlignment: Text.AlignHCenter
                    text: parent.modelData.name; elide: Text.ElideRight; maximumLineCount: 2; wrapMode: Text.Wrap
                    color: Theme.text; font.family: Theme.font; font.pixelSize: 13
                }
            }
        }
    }
}
