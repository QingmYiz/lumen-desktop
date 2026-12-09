import QtQuick

// AI 面板：右侧滑入。流式回答，代码块下方直接给“云端运行 / 本机运行 / 复制”按钮
Item {
    id: root
    property real progress: 0
    readonly property bool isOpen: progress > 0.5
    signal copy(string text)
    signal toast(string msg)
    // 关着时不销毁渲染节点（透明 + 不接收输入），打开时不再卡第一帧
    property bool warm: false            // 启动预热：几乎透明地画几帧，提前编译着色器、上传文字纹理
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    function open(q) { progress = 1; if (q) AI.ask(q); Qt.callLater(() => input.forceActiveFocus()) }
    function close() { progress = 0; input.focus = false }

    readonly property bool busy: AI.state === "starting" || AI.state === "thinking" || AI.state === "answering"

    Rectangle { anchors.fill: parent; color: Theme.scrim; opacity: root.progress * 0.7
                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true } }

    Glass {
        id: panel
        width: Math.min(640, parent.width * 0.46)
        height: parent.height - 40
        y: 20
        x: parent.width - (width + 20) * root.progress
        radius: Theme.r3
        tint: Qt.rgba(0.05, 0.06, 0.11, 0.86)
        elevation: 2

        // 右滑关闭
        DragHandler {
            target: null; yAxis.enabled: false
            onActiveChanged: if (!active && translation.x > 120) root.close()
        }

        // ---------- 头部 ----------
        Item {
            id: head
            width: parent.width; height: 84
            Rectangle {
                id: orb
                x: 28; anchors.verticalCenter: parent.verticalCenter
                width: 34; height: 34; radius: 17
                gradient: Gradient { GradientStop { position: 0; color: "#c4b5fd" } GradientStop { position: 1; color: Theme.p.c[0] } }
                RotationAnimation on rotation { running: root.busy; from: 0; to: 360; duration: 1600; loops: Animation.Infinite }
                SequentialAnimation on scale { running: root.busy; loops: Animation.Infinite
                    NumberAnimation { to: 1.15; duration: 500; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 1.0; duration: 500; easing.type: Easing.InOutSine } }
            }
            Column {
                anchors { left: orb.right; leftMargin: 16; verticalCenter: parent.verticalCenter }
                Text { text: "Lumen AI"; color: Theme.text; font.family: Theme.font; font.pixelSize: 19; font.weight: Font.DemiBold }
                Text {
                    text: AI.status !== "" ? AI.status : AI.providerName + " · " + AI.model + (AI.hasKey ? "" : " · 未设置密钥")
                    color: AI.state === "error" ? "#fda4af" : Theme.textDim
                    font.family: Theme.font; font.pixelSize: 13
                    width: panel.width - 200; elide: Text.ElideRight
                }
            }
            Pressable {
                anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
                width: 72; height: 40
                onClicked: AI.reset()
                Rectangle { anchors.fill: parent; radius: 20; color: Qt.rgba(1, 1, 1, 0.08) }
                Text { anchors.centerIn: parent; text: "新对话"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
            Rectangle { anchors.bottom: parent.bottom; x: 24; width: parent.width - 48; height: 1; color: Theme.glassStrokeLo }
        }

        // ---------- 对话 ----------
        ListView {
            id: list
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: inputBox.top; margins: 20 }
            model: AI.messages
            spacing: 16
            clip: true
            onCountChanged: Qt.callLater(positionViewAtEnd)
            Connections { target: AI; function onToken() { if (!list.moving) list.positionViewAtEnd() } }

            delegate: Item {
                id: msg
                required property var modelData
                readonly property bool mine: modelData.role === "user"
                width: list.width
                height: bubble.height + (chips.visible ? chips.height + 10 : 0)

                Rectangle {
                    id: bubble
                    anchors.right: msg.mine ? parent.right : undefined
                    width: Math.min(list.width * (msg.mine ? 0.82 : 1), body.implicitWidth + 36)
                    height: body.implicitHeight + 28
                    radius: 20
                    color: msg.mine ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.20) : Qt.rgba(1, 1, 1, 0.06)
                    Text {
                        id: body
                        x: 18; y: 14
                        width: Math.min(implicitWidth, (msg.mine ? list.width * 0.82 : list.width) - 36)
                        text: msg.modelData.content || (msg.modelData.live ? "…" : "")
                        textFormat: msg.mine ? Text.PlainText : Text.MarkdownText
                        wrapMode: Text.Wrap
                        color: Theme.text; font.family: Theme.font; font.pixelSize: 15
                        lineHeight: 1.18
                        onLinkActivated: (l) => Qt.openUrlExternally(l)
                    }
                }
                Column {
                    id: chips
                    visible: !msg.mine && !msg.modelData.live && msg.modelData.blocks.length > 0
                    anchors { top: bubble.bottom; topMargin: 10 }
                    spacing: 8
                    Repeater {
                        model: chips.visible ? msg.modelData.blocks : []
                        delegate: Row {
                            required property string modelData
                            spacing: 8
                            component Chip: Pressable {
                                id: c
                                property string label; property color tone: Qt.rgba(1, 1, 1, 0.08)
                                width: lab.implicitWidth + 28; height: 38
                                Rectangle { anchors.fill: parent; radius: 19; color: c.tone; border.color: Theme.glassStrokeLo }
                                Text { id: lab; anchors.centerIn: parent; text: c.label; color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                            }
                            Text { anchors.verticalCenter: parent.verticalCenter; width: 150; elide: Text.ElideRight
                                   text: modelData.split("\n")[0]; color: Theme.textFaint; font.family: Theme.mono; font.pixelSize: 12 }
                            Chip { label: "云端运行"; tone: Qt.rgba(0.2, 0.83, 0.6, 0.20)
                                   onClicked: { Compute.runJob(modelData); root.toast("已交给云端执行") } }
                            Chip { label: "本机终端"; onClicked: Sys.run("konsole --hold -e bash -c " + JSON.stringify(modelData)) }
                            Chip { label: "复制"; onClicked: root.copy(modelData) }
                        }
                    }
                }
            }
        }
        Column {
            visible: AI.messages.length === 0
            anchors { left: parent.left; right: parent.right; top: head.bottom; margins: 32; topMargin: 40 }
            spacing: 12
            Text { text: "问点什么"; color: Theme.text; font.family: Theme.font; font.pixelSize: 26; font.weight: Font.Light }
            Text { width: parent.width; wrapMode: Text.Wrap
                   text: AI.hasKey ? "云端大模型，按量计费、不占显卡。回答里的命令可以一键在终端或云端执行。"
                                   : "先选一家服务商，再粘贴你的 API 密钥（只保存在本机 ~/.config/lumen，权限 600）。"
                   color: Theme.textDim; font.family: Theme.font; font.pixelSize: 14; lineHeight: 1.2 }
            // 服务商选择
            Flow {
                width: parent.width; spacing: 8
                Repeater {
                    model: AI.providers
                    delegate: Pressable {
                        required property var modelData
                        readonly property bool on: AI.provider === modelData.id
                        width: pl.implicitWidth + 30; height: 40; radius: 20
                        onClicked: AI.setProvider(modelData.id)
                        Rectangle { anchors.fill: parent; radius: 20; color: on ? Theme.accent : Qt.rgba(1, 1, 1, 0.07); border.color: Theme.glassStrokeLo }
                        Text { id: pl; anchors.centerIn: parent; text: modelData.name; color: on ? "#0b0f19" : Theme.text
                               font.family: Theme.font; font.pixelSize: 14; font.weight: on ? Font.DemiBold : Font.Normal }
                    }
                }
            }
            Pressable {
                width: kl.implicitWidth + 40; height: 46; radius: 23
                onClicked: AI.enterKey()
                Rectangle { anchors.fill: parent; radius: 23; color: AI.hasKey ? Qt.rgba(1, 1, 1, 0.07) : Theme.accent }
                Text { id: kl; anchors.centerIn: parent; text: AI.hasKey ? "更换 API 密钥" : "设置 API 密钥"
                       color: AI.hasKey ? Theme.text : "#0b0f19"; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
            }
            Item { width: 1; height: 4 }
            Repeater {
                model: !AI.hasKey ? [] : ["用 PyTorch 写一个 MNIST 训练脚本", "怎么在 KDE 里设置触屏手势？", "解释一下这条报错是什么意思"]
                delegate: Pressable {
                    required property string modelData
                    width: sug.implicitWidth + 32; height: 44
                    onClicked: AI.ask(modelData)
                    Rectangle { anchors.fill: parent; radius: 22; color: Qt.rgba(1, 1, 1, 0.07); border.color: Theme.glassStrokeLo }
                    Text { id: sug; anchors.centerIn: parent; text: modelData; color: Theme.text; font.family: Theme.font; font.pixelSize: 14 }
                }
            }
        }

        // ---------- 输入 ----------
        Rectangle {
            id: inputBox
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 20 }
            height: Math.max(60, input.contentHeight + 32)
            radius: 26
            color: Qt.rgba(1, 1, 1, 0.08); border.color: Theme.glassStroke
            TextEdit {
                id: input
                anchors { left: parent.left; leftMargin: 22; right: send.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                wrapMode: TextEdit.Wrap
                color: Theme.text; font.family: Theme.font; font.pixelSize: 16
                selectionColor: Theme.accent
                Keys.onReturnPressed: (e) => { if (e.modifiers & Qt.ShiftModifier) e.accepted = false; else submit() }
                Keys.onEscapePressed: root.close()
                function submit() { if (text.trim() !== "") { AI.ask(text); text = "" } }
                Text { visible: !input.text; text: root.busy ? "回答中…" : "输入问题，回车发送"; color: Theme.textFaint; font: input.font }
            }
            Pressable {
                id: send
                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                width: 44; height: 44
                onClicked: root.busy ? AI.stop() : input.submit()
                Rectangle { anchors.fill: parent; radius: 22; color: root.busy ? "#fb7185" : Theme.accent }
                Text { anchors.centerIn: parent; text: root.busy ? "■" : "↑"; color: "#0b0f19"; font.pixelSize: 20; font.bold: true }
            }
        }
    }
}
