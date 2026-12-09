import QtQuick

// 剪贴板历史（Klipper）：右侧滑入。点一条 = 复制回剪贴板；链接可直接打开，命令可直接交给云端 / 本机终端
// 疑似密钥的条目只显示打码，原文不进界面、不进 AI
Item {
    id: root
    property real progress: 0
    readonly property bool isOpen: progress > 0.5
    property int sel: 0
    // 关着时不销毁渲染节点（透明 + 不接收输入），打开时不再卡第一帧
    property bool warm: false            // 启动预热：几乎透明地画几帧，提前编译着色器、上传文字纹理
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
    function open() { Desk.refreshClip(); sel = 0; progress = 1; root.forceActiveFocus() }
    function close() { progress = 0; root.focus = false }

    Keys.onEscapePressed: close()
    Keys.onDownPressed: sel = Math.min(Desk.clipboard.length - 1, sel + 1)
    Keys.onUpPressed: sel = Math.max(0, sel - 1)
    Keys.onReturnPressed: if (Desk.clipboard[sel]) { Desk.copyClip(Desk.clipboard[sel].index); close() }

    Rectangle { anchors.fill: parent; color: Theme.scrim; opacity: root.progress * 0.7
                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true } }

    Glass {
        id: panel
        width: Math.min(560, parent.width * 0.42)
        height: parent.height - 40
        y: 20
        x: parent.width - (width + 20) * root.progress
        radius: Theme.r3
        tint: Theme.glassTintStrong
        elevation: 2
        DragHandler { target: null; yAxis.enabled: false
                      onActiveChanged: if (!active && translation.x > 120) root.close() }

        Item {
            id: head
            width: parent.width; height: 84
            AppIcon { x: 28; anchors.verticalCenter: parent.verticalCenter; size: 34; name: "edit-paste" }
            Column {
                x: 76; anchors.verticalCenter: parent.verticalCenter
                Text { text: "剪贴板"; color: Theme.text; font.family: Theme.font; font.pixelSize: 19; font.weight: Font.DemiBold }
                Text { text: Desk.clipboard.length + " 条 · 点按复制 · Ctrl Shift V"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
            Pressable {
                anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
                width: 92; height: 40; radius: 20
                tip: "清空全部剪贴板历史"
                onClicked: Desk.clearClip()
                Rectangle { anchors.fill: parent; radius: 20; color: Qt.rgba(0.98, 0.44, 0.52, 0.18) }
                Text { anchors.centerIn: parent; text: "全部清空"; color: "#fda4af"; font.family: Theme.font; font.pixelSize: 13 }
            }
            Rectangle { anchors.bottom: parent.bottom; x: 24; width: parent.width - 48; height: 1; color: Theme.glassStrokeLo }
        }

        ListView {
            id: list
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom; margins: 14 }
            clip: true
            spacing: 8
            model: Desk.clipboard
            currentIndex: root.sel
            delegate: Pressable {
                id: row
                required property var modelData
                required property int index
                width: list.width; height: Math.max(64, txt.implicitHeight + 30)
                radius: 18; pressScale: 0.985
                onClicked: { Desk.copyClip(modelData.index); root.close() }
                onRightClicked: (x, y) => menu(x, y)
                onLongPressed: { const p = mapToItem(null, width / 2, height / 2); menu(p.x, p.y) }
                function menu(x, y) {
                    const it = [{ label: "复制", icon: "edit-copy", act: "clipcopy", payload: String(modelData.index) }]
                    if (modelData.kind === "link") it.push({ label: "在浏览器打开", icon: "internet-web-browser", act: "openfile", payload: modelData.text })
                    if (modelData.kind === "cmd") it.push({ label: "交给云端执行", icon: "cloud-upload", act: "run", payload: modelData.text })
                    Theme.menu(x, y, it)
                }
                Rectangle { anchors.fill: parent; radius: 18
                            color: root.sel === index ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.05)
                            border.color: Theme.glassStrokeLo }
                Rectangle {
                    id: badge
                    x: 14; y: 16; width: 34; height: 34; radius: 10
                    color: row.modelData.secret ? Qt.rgba(0.98, 0.75, 0.2, 0.2) : row.modelData.kind === "link" ? Qt.rgba(0.38, 0.65, 0.98, 0.2)
                         : row.modelData.kind === "cmd" ? Qt.rgba(0.2, 0.83, 0.6, 0.2) : Qt.rgba(1, 1, 1, 0.08)
                    Text { anchors.centerIn: parent; color: Theme.text; font.pixelSize: 15; font.family: Theme.mono
                           text: row.modelData.secret ? "🔒" : row.modelData.kind === "link" ? "↗" : row.modelData.kind === "cmd" ? ">_" : "T" }
                }
                Text {
                    id: txt
                    anchors { left: badge.right; leftMargin: 14; right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                    text: row.modelData.text
                    wrapMode: Text.WrapAnywhere; maximumLineCount: 3; elide: Text.ElideRight
                    color: row.modelData.secret ? "#fcd34d" : Theme.text
                    font.family: row.modelData.kind === "cmd" ? Theme.mono : Theme.font; font.pixelSize: 14; lineHeight: 1.15
                }
            }
            Text {
                visible: list.count === 0
                anchors.centerIn: parent
                text: "剪贴板是空的"
                color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 16
            }
        }
    }
}
