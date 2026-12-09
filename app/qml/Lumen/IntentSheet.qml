import QtQuick

// 意图面板：输入一句话 → 实时出结果卡片（应用、窗口、算式、云端指令、系统指令、AI）
Item {
    id: root
    property real progress: 0                  // 0 关闭 .. 1 打开
    readonly property bool isOpen: progress > 0.5
    signal run(var r)
    // 关着时不销毁渲染节点（透明 + 不接收输入），打开时不再卡第一帧
    property bool warm: false            // 启动预热：几乎透明地画几帧，提前编译着色器、上传文字纹理
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    property var results: []
    // 文件搜索是异步的：结果回来时插到「网页搜索」前面
    Connections {
        target: Desk
        function onFilesFound(q, files) {
            if (q !== input.text.trim() || !files.length) return
            const r = root.results.filter(x => x.kind !== "file")
            const add = files.slice(0, 5).map(f => ({ kind: "file", title: f.name, subtitle: f.dir, icon: Apps.mimeIcon(f.path),
                                                      action: "openfile", payload: f.path, score: 2, accent: "" }))
            const wi = r.findIndex(x => x.action === "web" || x.action === "ask")
            if (wi < 0) r.push(...add); else r.splice(wi, 0, ...add)
            root.results = r
        }
    }
    property int sel: 0

    function open(t) { input.text = t || ""; results = input.text ? Intent.query(input.text) : []; progress = 1; input.forceActiveFocus() }
    function close() { progress = 0; input.focus = false }
    function fire(i) { if (results[i]) { const r = results[i]; close(); root.run(r) } }

    // 背景压暗；点空白处关闭
    Rectangle {
        anchors.fill: parent
        color: Theme.scrim
        opacity: root.progress
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true }
    }

    Glass {
        id: panel
        width: Math.min(760, parent.width - 64)
        height: Math.min(parent.height - 160, 84 + Math.max(1, root.results.length) * 74 + 24)
        anchors.horizontalCenter: parent.horizontalCenter
        y: 110 + (1 - root.progress) * 60
        opacity: root.progress
        scale: 0.94 + 0.06 * root.progress
        radius: Theme.r3
        tint: Qt.rgba(0.06, 0.07, 0.12, 0.80)
        elevation: 2
        Behavior on height { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

        Item {
            id: field
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: 84
            Rectangle {
                x: 28; anchors.verticalCenter: parent.verticalCenter
                width: 24; height: 24; radius: 12
                gradient: Gradient { GradientStop { position: 0; color: Theme.p.c[0] } GradientStop { position: 1; color: Theme.p.c[1] } }
            }
            TextInput {
                id: input
                anchors { left: parent.left; leftMargin: 70; right: parent.right; rightMargin: 28; verticalCenter: parent.verticalCenter }
                color: Theme.text; font.family: Theme.font; font.pixelSize: 24
                selectionColor: Theme.accent; selectedTextColor: "#000"
                inputMethodHints: Qt.ImhNoPredictiveText
                clip: true
                onTextChanged: { root.results = Intent.query(text); root.sel = 0; Desk.searchFiles(text) }
                Keys.onEscapePressed: root.close()
                Keys.onReturnPressed: root.fire(root.sel)
                Keys.onEnterPressed: root.fire(root.sel)
                Keys.onDownPressed: root.sel = Math.min(root.results.length - 1, root.sel + 1)
                Keys.onUpPressed: root.sel = Math.max(0, root.sel - 1)
                Text {
                    visible: !input.text
                    text: "说出你想做的事…"
                    color: Theme.textFaint; font: input.font
                }
            }
            Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 24; rightMargin: 24 } height: 1; color: Theme.glassStrokeLo }
        }

        ListView {
            id: list
            anchors { left: parent.left; right: parent.right; top: field.bottom; bottom: parent.bottom; margins: 12 }
            model: root.results
            spacing: 2
            clip: true
            interactive: contentHeight > height
            delegate: Pressable {
                id: row
                required property var modelData
                required property int index
                width: list.width; height: 72
                pressScale: 0.98
                onClicked: root.fire(index)
                opacity: 0
                property real dx: 18
                transform: Translate { x: row.dx }
                Component.onCompleted: anim.start()
                SequentialAnimation {
                    id: anim
                    PauseAnimation { duration: 28 * row.index }
                    ParallelAnimation {
                        NumberAnimation { target: row; property: "opacity"; to: 1; duration: 220 }
                        NumberAnimation { target: row; property: "dx"; to: 0; duration: 380; easing.type: Easing.OutCubic }
                    }
                }
                Rectangle {
                    anchors.fill: parent; radius: 18
                    color: row.index === root.sel ? Qt.rgba(1, 1, 1, 0.09) : "transparent"
                    Behavior on color { ColorAnimation { duration: Theme.fast } }
                }
                Rectangle {
                    visible: row.modelData.accent !== ""
                    x: 0; anchors.verticalCenter: parent.verticalCenter
                    width: 3; height: 30; radius: 2; color: row.modelData.accent || "transparent"
                }
                AppIcon { x: 18; anchors.verticalCenter: parent.verticalCenter; size: 40; name: row.modelData.icon }
                Column {
                    anchors { left: parent.left; leftMargin: 74; right: kind.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 3
                    Text { width: parent.width; text: row.modelData.title; elide: Text.ElideRight
                           color: Theme.text; font.family: Theme.font; font.pixelSize: 17 }
                    Text { width: parent.width; visible: text !== ""; text: row.modelData.subtitle; elide: Text.ElideRight
                           color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
                }
                Text {
                    id: kind
                    anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
                    text: ({app: "应用", window: "窗口", calc: "计算", cloud: "云端", system: "系统", ai: "AI", web: "网页", file: "文件"})[row.modelData.kind] || ""
                    color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12
                }
            }
        }
        Text {
            visible: root.results.length === 0
            anchors { horizontalCenter: parent.horizontalCenter; top: field.bottom; topMargin: 26 }
            text: "应用名 / 拼音首字母 · 算式 · “跑 …” · “下载 …” · 开卡 / 关机"
            color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 14
        }
    }
}
