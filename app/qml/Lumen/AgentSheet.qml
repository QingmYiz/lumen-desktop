import QtQuick
import QtQuick.Controls.Basic as QC

// Lumen 助手：会动手的智能体。左栏：对话 / 定时任务；中间：时间线（思考、工具卡片、审批、回答）；底部：输入与模型 / 权限设置。
Item {
    id: root
    property real progress: 0
    readonly property bool isOpen: progress > 0.5
    property bool warm: false
    property string tab: "chat"            // chat / sched
    signal toast(string msg)
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    function open(q) {
        progress = 1
        if (q) { tab = "chat"; Agent.send(q) }
        Qt.callLater(() => input.forceActiveFocus())
    }
    function close() { progress = 0; input.focus = false }

    readonly property bool narrow: width < 1000
    readonly property color ok: "#6ee7b7"
    readonly property color warn: "#fcd34d"
    readonly property color bad: "#fda4af"
    readonly property color cardBg: Qt.rgba(1, 1, 1, 0.055)
    readonly property color cardHi: Qt.rgba(1, 1, 1, 0.09)

    readonly property var toolMeta: ({
        read_file: ["document-preview", "读取"], list_dir: ["folder", "列目录"], glob: ["edit-find", "查找文件"],
        grep: ["search", "搜索内容"], write_file: ["document-new", "写入"], edit_file: ["document-edit", "编辑"],
        bash: ["utilities-terminal", "运行"], web_fetch: ["internet-web-browser", "打开网页"], web_search: ["search", "搜索网页"],
        system_info: ["computer", "查看系统"], list_windows: ["window", "查看窗口"], list_apps: ["applications-all", "查找应用"],
        open_app: ["system-run", "启动"], open_url: ["link", "打开"], window_layout: ["view-split-left-right", "排布窗口"],
        notify: ["notifications", "通知"], set_volume: ["audio-volume-high", "调音量"], set_brightness: ["brightness-high", "调亮度"],
        cloud_status: ["network-server-database", "云实例状态"], cloud_run: ["cloud-upload", "云端运行"],
        cloud_exec: ["network-server-database", "云端执行"], cloud_push: ["cloud-upload", "上传到云端"],
        cloud_pull: ["cloud-download", "从云端取回"], schedule_list: ["chronometer", "查看定时任务"],
        schedule_create: ["appointment-new", "新建定时任务"], schedule_delete: ["chronometer", "删除定时任务"],
        memory_read: ["bookmarks", "回忆"], memory_write: ["bookmarks", "记住"], update_todos: ["checkbox", "更新清单"] })
    function tm(n) { return toolMeta[n] || ["system-run", n] }

    function ago(ts) {
        const d = (Date.now() / 1000 - ts)
        if (d < 60) return "刚刚"
        if (d < 3600) return Math.floor(d / 60) + " 分钟前"
        if (d < 86400) return Math.floor(d / 3600) + " 小时前"
        return Math.floor(d / 86400) + " 天前"
    }
    function esc(s) { return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }
    function diffHtml(d) {
        const lines = d.split("\n").slice(0, 400)
        return lines.map(l => {
            const e = esc(l) || "&nbsp;"
            if (l.startsWith("+++") || l.startsWith("---")) return "<div style='margin:0;white-space:pre-wrap;color:#8b93a7'>" + e + "</div>"
            if (l.startsWith("@@")) return "<div style='margin:0;white-space:pre-wrap;color:#93c5fd'>" + e + "</div>"
            if (l.startsWith("+")) return "<div style='margin:0;white-space:pre-wrap;color:#86efac;background-color:#153628'>" + e + "</div>"
            if (l.startsWith("-")) return "<div style='margin:0;white-space:pre-wrap;color:#fca5a5;background-color:#3a1920'>" + e + "</div>"
            return "<div style='margin:0;white-space:pre-wrap;color:#cbd5e1'>" + e + "</div>"
        }).join("")
    }

    // ---------- 背景 ----------
    Rectangle { anchors.fill: parent; color: Theme.scrim; opacity: root.progress * 0.75
                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true } }

    Glass {
        id: panel
        objectName: "agentPanel"
        width: Math.min(1260, parent.width - 48)
        height: parent.height - 40
        y: 20
        x: parent.width - (width + 24) * root.progress
        radius: Theme.r3
        tint: Qt.rgba(0.045, 0.05, 0.095, 0.9)
        elevation: 2
        frosted: root.progress > 0.995
        MouseArea { anchors.fill: parent; onWheel: (w) => w.accepted = false }   // 吃掉点击，免得穿透到背景关闭

        // ================= 左栏 =================
        Item {
            id: rail
            visible: !root.narrow
            width: root.narrow ? 0 : 284
            anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
            Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Theme.glassStrokeLo }

            // 头部：光球 + 名称
            Row {
                id: brand
                x: 24; y: 26; spacing: 14
                Item {
                    width: 36; height: 36
                    Rectangle {
                        anchors.fill: parent; radius: 18
                        gradient: Gradient { GradientStop { position: 0; color: "#e9d5ff" } GradientStop { position: 0.55; color: Theme.p.c[0] } GradientStop { position: 1; color: Theme.p.c[2] } }
                        RotationAnimation on rotation { running: Agent.busy && root.isOpen; from: 0; to: 360; duration: 2400; loops: Animation.Infinite }
                    }
                    Rectangle { anchors.centerIn: parent; width: 14; height: 14; radius: 7; color: Qt.rgba(1, 1, 1, 0.85)
                        SequentialAnimation on scale { running: Agent.busy && root.isOpen; loops: Animation.Infinite
                            NumberAnimation { to: 0.6; duration: 600; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.0; duration: 600; easing.type: Easing.InOutSine } } }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    Text { text: "Lumen 助手"; color: Theme.text; font.family: Theme.font; font.pixelSize: 18; font.weight: Font.DemiBold }
                    Text { text: Agent.connected ? (Agent.hasKey ? "DeepSeek · 在线" : "未设置 API 密钥") : "正在连接助手服务…"
                           color: Agent.connected && Agent.hasKey ? Theme.textFaint : root.warn; font.family: Theme.font; font.pixelSize: 12 }
                }
            }

            // 对话 / 定时 切换
            Rectangle {
                id: seg
                x: 20; y: 84; width: parent.width - 40; height: 40; radius: 20
                color: Qt.rgba(1, 1, 1, 0.06)
                Rectangle {
                    width: parent.width / 2 - 4; height: parent.height - 8; y: 4; radius: 16
                    x: root.tab === "chat" ? 4 : parent.width / 2
                    color: Qt.rgba(1, 1, 1, 0.13)
                    Behavior on x { NumberAnimation { duration: 260; easing.type: Easing.OutQuint } }
                }
                Row {
                    anchors.fill: parent
                    Repeater {
                        model: [["chat", "对话"], ["sched", "定时任务"]]
                        delegate: Pressable {
                            required property var modelData
                            objectName: "tab_" + modelData[0]
                            width: seg.width / 2; height: seg.height
                            onClicked: root.tab = modelData[0]
                            Text { anchors.centerIn: parent; text: modelData[1] + (modelData[0] === "sched" && Agent.schedules.length ? "  " + Agent.schedules.length : "")
                                   color: root.tab === modelData[0] ? Theme.text : Theme.textDim; font.family: Theme.font; font.pixelSize: 14
                                   font.weight: root.tab === modelData[0] ? Font.DemiBold : Font.Normal }
                        }
                    }
                }
            }

            // 新对话 / 新任务
            Pressable {
                id: newBtn
                objectName: "newBtn"
                x: 20; y: 136; width: parent.width - 40; height: 46
                onClicked: { if (root.tab === "chat") { Agent.newSession(); input.forceActiveFocus() } else schedEditor.edit(null) }
                Rectangle { anchors.fill: parent; radius: 16; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
                            border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35) }
                Text { anchors.centerIn: parent; text: root.tab === "chat" ? "＋  新对话" : "＋  新建定时任务"
                       color: Theme.text; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.DemiBold }
            }

            // 会话列表
            ListView {
                id: sessList
                visible: root.tab === "chat"
                anchors { top: newBtn.bottom; topMargin: 14; left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 12 }
                leftMargin: 12; rightMargin: 12
                clip: true; spacing: 2
                model: Agent.sessions
                boundsBehavior: Flickable.StopAtBounds
                delegate: Pressable {
                    id: srow
                    required property var modelData
                    readonly property bool cur: modelData.id === Agent.currentId
                    width: sessList.width - 24; height: 58
                    onClicked: { root.tab = "chat"; Agent.open(modelData.id) }
                    function menu(x, y) { Theme.menu(x, y, [{ label: "删除对话", icon: "edit-delete", danger: true, act: () => Agent.deleteSession(srow.modelData.id) }]) }
                    onLongPressed: { const p = srow.mapToItem(null, width - 40, 20); menu(p.x, p.y) }
                    onRightClicked: (x, y) => menu(x, y)
                    Rectangle { anchors.fill: parent; radius: 14; color: srow.cur ? Qt.rgba(1, 1, 1, 0.10) : (srow.hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent") }
                    Rectangle {   // 状态点：运行中 / 等审批 / 出错
                        x: 12; anchors.verticalCenter: parent.verticalCenter; width: 8; height: 8; radius: 4
                        visible: srow.modelData.state !== "idle"
                        color: srow.modelData.state === "waiting" ? root.warn : srow.modelData.state === "error" ? root.bad : root.ok
                        SequentialAnimation on opacity { running: srow.modelData.state === "running" && root.isOpen; loops: Animation.Infinite
                            NumberAnimation { to: 0.3; duration: 500 } NumberAnimation { to: 1; duration: 500 } }
                    }
                    Column {
                        x: 28; width: parent.width - 40; anchors.verticalCenter: parent.verticalCenter; spacing: 3
                        Text { width: parent.width; elide: Text.ElideRight
                               text: (srow.modelData.origin === "schedule" ? "" : "") + srow.modelData.title
                               color: srow.cur ? Theme.text : Qt.rgba(1, 1, 1, 0.86); font.family: Theme.font; font.pixelSize: 14 }
                        Text { text: srow.modelData.state === "waiting" ? "等你批准" : root.ago(srow.modelData.updated) + (srow.modelData.cost > 0.0005 ? "  ·  $" + srow.modelData.cost.toFixed(3) : "")
                               color: srow.modelData.state === "waiting" ? root.warn : Theme.textFaint; font.family: Theme.font; font.pixelSize: 11 }
                    }
                }
                Text { visible: sessList.count === 0; anchors.centerIn: parent; text: "还没有对话"; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13 }
            }

            // 定时任务列表（左栏只放概览，详情在右边）
            ListView {
                id: schedList
                visible: root.tab === "sched"
                anchors { top: newBtn.bottom; topMargin: 14; left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 12 }
                leftMargin: 12; rightMargin: 12
                clip: true; spacing: 2
                model: Agent.schedules
                delegate: Pressable {
                    id: trow
                    required property var modelData
                    width: schedList.width - 24; height: 58
                    onClicked: schedEditor.edit(modelData)
                    Rectangle { anchors.fill: parent; radius: 14; color: schedEditor.task && schedEditor.task.id === trow.modelData.id ? Qt.rgba(1, 1, 1, 0.10) : (trow.hovered ? Qt.rgba(1, 1, 1, 0.05) : "transparent") }
                    Column {
                        x: 14; width: parent.width - 28; anchors.verticalCenter: parent.verticalCenter; spacing: 3
                        Text { width: parent.width; elide: Text.ElideRight; text: trow.modelData.name
                               color: trow.modelData.enabled ? Theme.text : Theme.textFaint; font.family: Theme.font; font.pixelSize: 14 }
                        Text { text: trow.modelData.running ? "运行中…" : trow.modelData.rule_h + "  ·  " + trow.modelData.next_h
                               color: trow.modelData.running ? root.ok : Theme.textFaint; font.family: Theme.font; font.pixelSize: 11 }
                    }
                }
            }
        }

        // ================= 主区域 =================
        Item {
            id: main
            anchors { top: parent.top; bottom: parent.bottom; left: rail.right; right: parent.right }

            // ---------- 顶栏 ----------
            Item {
                id: top
                width: parent.width; height: 76
                Text {
                    x: 32; anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - chipsRow.width - 120; elide: Text.ElideRight
                    text: root.tab === "sched" ? (schedEditor.task ? schedEditor.task.name : "新建定时任务") : (Agent.currentId ? Agent.title : "新对话")
                    color: Theme.text; font.family: Theme.font; font.pixelSize: 19; font.weight: Font.DemiBold
                }
                Row {
                    id: chipsRow
                    visible: root.tab === "chat"
                    anchors { right: closeBtn.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 8
                    Text { anchors.verticalCenter: parent.verticalCenter; visible: Agent.cost > 0
                           text: "$" + Agent.cost.toFixed(4) + (Agent.tokens ? "  ·  " + Math.round(Agent.tokens / 1000) + "k" : "")
                           color: Theme.textFaint; font.family: Theme.mono; font.pixelSize: 12; rightPadding: 6 }
                }
                Pressable {
                    id: closeBtn
                    objectName: "agentClose"
                    anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
                    width: 40; height: 40
                    onClicked: root.close()
                    Rectangle { anchors.fill: parent; radius: 20; color: closeBtn.hovered ? Qt.rgba(1, 1, 1, 0.1) : "transparent" }
                    Text { anchors.centerIn: parent; text: "✕"; color: Theme.textDim; font.pixelSize: 16 }
                }
                Rectangle { anchors.bottom: parent.bottom; x: 24; width: parent.width - 48; height: 1; color: Theme.glassStrokeLo }
            }

            // ---------- 对话 ----------
            Item {
                id: chat
                visible: root.tab === "chat"
                anchors { top: top.bottom; bottom: parent.bottom; left: parent.left; right: parent.right }
                readonly property real colW: Math.min(860, width - 64)

                // 任务清单（置顶，紧凑）
                Rectangle {
                    id: todoCard
                    visible: Agent.todos.length > 0
                    anchors { top: parent.top; topMargin: 12; horizontalCenter: parent.horizontalCenter }
                    width: chat.colW; height: visible ? todoCol.height + 24 : 0
                    radius: 18; color: root.cardBg; border.color: Theme.glassStrokeLo
                    property bool expanded: false
                    readonly property int doneN: Agent.todos.filter(t => t.status === "done").length
                    TapHandler { onTapped: todoCard.expanded = !todoCard.expanded }
                    Column {
                        id: todoCol
                        x: 18; y: 12; width: parent.width - 36; spacing: 6
                        Row {
                            spacing: 10
                            Text { text: "任务清单"; color: Theme.text; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                            Text { text: todoCard.doneN + " / " + Agent.todos.length; color: Theme.textFaint; font.family: Theme.mono; font.pixelSize: 12 }
                        }
                        Rectangle { width: parent.width; height: 4; radius: 2; color: Qt.rgba(1, 1, 1, 0.08)
                            Rectangle { height: parent.height; radius: 2; color: root.ok; width: parent.width * todoCard.doneN / Math.max(1, Agent.todos.length)
                                        Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutQuint } } } }
                        Repeater {
                            model: Agent.todos
                            delegate: Row {
                                required property var modelData
                                required property int index
                                visible: todoCard.expanded || modelData.status === "in_progress"
                                spacing: 10
                                Text { text: modelData.status === "done" ? "✓" : modelData.status === "in_progress" ? "◐" : "○"
                                       color: modelData.status === "done" ? root.ok : modelData.status === "in_progress" ? Theme.accent : Theme.textFaint
                                       font.pixelSize: 14; width: 16 }
                                Text { text: modelData.content; width: todoCol.width - 30; elide: Text.ElideRight
                                       color: modelData.status === "done" ? Theme.textFaint : Theme.text; font.strikeout: modelData.status === "done"
                                       font.family: Theme.font; font.pixelSize: 13 }
                            }
                        }
                    }
                }

                ListView {
                    id: timeline
                    objectName: "timeline"
                    anchors { top: todoCard.visible ? todoCard.bottom : parent.top; topMargin: 8; bottom: composer.top; bottomMargin: 8
                              left: parent.left; right: parent.right }
                    clip: true
                    model: Agent.timeline
                    spacing: 14
                    topMargin: 16; bottomMargin: 24
                    cacheBuffer: 1200
                    boundsBehavior: Flickable.DragOverBounds
                    property bool follow: true
                    onMovementStarted: follow = false
                    onMovementEnded: follow = atYEnd
                    Connections { target: Agent
                        function onStreamed() { if (timeline.follow) Qt.callLater(timeline.positionViewAtEnd) }
                        function onCurrentIdChanged() { timeline.follow = true } }
                    onCountChanged: if (follow) Qt.callLater(positionViewAtEnd)
                    add: Transition { ParallelAnimation {
                        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 280; easing.type: Easing.OutCubic }
                        NumberAnimation { property: "scale"; from: 0.97; to: 1; duration: 320; easing.type: Easing.OutQuint } } }

                    delegate: Item {
                        id: row
                        required property int index
                        required property string itemId
                        required property string kind
                        required property string text
                        required property string tool
                        required property string summary
                        required property string args
                        required property string state
                        required property string output
                        required property string diff
                        required property string preview
                        required property real secs
                        required property bool live
                        required property string risk
                        required property string call
                        width: timeline.width
                        readonly property bool hidden: row.kind === "tool" && row.tool === "update_todos" && row.state === "done"
                        visible: !hidden
                        height: hidden ? -timeline.spacing : (loader.item ? loader.item.height : 0)
                        Loader {
                            id: loader
                            x: (timeline.width - chat.colW) / 2
                            width: chat.colW
                            sourceComponent: row.kind === "user" ? userC : row.kind === "assistant" ? answerC : row.kind === "thinking" ? thinkC
                                           : row.kind === "tool" ? toolC : noticeC
                        }

                        Component {
                            id: userC
                            Item {
                                width: chat.colW; height: ub.height
                                Rectangle {
                                    id: ub
                                    anchors.right: parent.right
                                    width: Math.min(chat.colW * 0.8, ut.implicitWidth + 40); height: ut.height + 26
                                    radius: 22
                                    gradient: Gradient { orientation: Gradient.Horizontal
                                        GradientStop { position: 0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.26) }
                                        GradientStop { position: 1; color: Qt.rgba(Theme.p.c[1].r, Theme.p.c[1].g, Theme.p.c[1].b, 0.20) } }
                                    border.color: Qt.rgba(1, 1, 1, 0.08)
                                    TextEdit { id: ut; x: 20; y: 13; width: Math.min(implicitWidth, chat.colW * 0.8 - 40)
                                        text: row.text; readOnly: true; selectByMouse: true; wrapMode: Text.Wrap; color: Theme.text
                                        font.family: Theme.font; font.pixelSize: 15 }
                                }
                            }
                        }
                        Component {
                            id: answerC
                            TextEdit {
                                width: chat.colW
                                text: row.text + (row.live ? " ▍" : "")
                                textFormat: TextEdit.MarkdownText
                                readOnly: true; selectByMouse: true; wrapMode: Text.Wrap
                                color: Qt.rgba(1, 1, 1, 0.93); selectionColor: Theme.accent
                                font.family: Theme.font; font.pixelSize: 15
                                onLinkActivated: (l) => { if (/^https?:\/\//i.test(l)) Qt.openUrlExternally(l) }
                                leftPadding: 4; rightPadding: 4
                            }
                        }
                        Component {
                            id: thinkC
                            Item {
                                id: th
                                width: chat.colW
                                property bool expanded: false
                                height: thHead.height + (expanded ? thBody.height + 8 : 0)
                                Behavior on height { enabled: th.expanded; NumberAnimation { duration: 260; easing.type: Easing.OutQuint } }
                                clip: true
                                Pressable {
                                    id: thHead
                                    width: thLab.implicitWidth + 44; height: 26
                                    onClicked: th.expanded = !th.expanded
                                    Rectangle { anchors.fill: parent; radius: 16; color: thHead.hovered ? Qt.rgba(1, 1, 1, 0.07) : "transparent" }
                                    Text {
                                        id: thLab
                                        x: 12; anchors.verticalCenter: parent.verticalCenter
                                        text: (row.live ? "正在思考" : (row.secs >= 1 ? "思考了 " + row.secs.toFixed(row.secs < 10 ? 1 : 0) + " 秒" : "思考过程")) + "  " + (th.expanded ? "▾" : "▸")
                                        color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13; font.italic: true
                                        SequentialAnimation on opacity { running: row.live && root.isOpen; loops: Animation.Infinite
                                            NumberAnimation { to: 0.35; duration: 700; easing.type: Easing.InOutSine }
                                            NumberAnimation { to: 1; duration: 700; easing.type: Easing.InOutSine } }
                                    }
                                }
                                Rectangle {
                                    id: thBody
                                    y: thHead.height + 4; width: parent.width; height: Math.min(thText.implicitHeight + 24, 320)
                                    radius: 14; color: Qt.rgba(1, 1, 1, 0.035)
                                    Rectangle { x: 0; width: 2; height: parent.height - 16; y: 8; color: Qt.rgba(1, 1, 1, 0.12) }
                                    Flickable { anchors.fill: parent; anchors.margins: 12; contentHeight: thText.implicitHeight; clip: true
                                        Text { id: thText; width: parent.width; text: th.expanded ? row.text : ""; wrapMode: Text.Wrap
                                               color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13; lineHeight: 1.15 } }
                                }
                            }
                        }
                        Component {
                            id: toolC
                            Rectangle {
                                id: card
                                width: chat.colW
                                readonly property bool waiting: row.state === "waiting"
                                property bool expanded: waiting
                                height: tHead.height + (expanded ? tBody.height : 0) + (waiting ? approve.height + 4 : 0)
                                radius: 18
                                color: waiting ? Qt.rgba(0.99, 0.83, 0.3, 0.07) : root.cardBg
                                border.color: waiting ? Qt.rgba(0.99, 0.83, 0.3, 0.45) : Theme.glassStrokeLo
                                Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutQuint } }
                                clip: true
                                Pressable {
                                    id: tHead
                                    width: parent.width; height: 52
                                    onClicked: card.expanded = !card.expanded
                                    Image { x: 16; anchors.verticalCenter: parent.verticalCenter; width: 20; height: 20
                                            source: "image://icon/" + root.tm(row.tool)[0]; sourceSize: Qt.size(40, 40); opacity: 0.9 }
                                    Text { id: verb; x: 46; anchors.verticalCenter: parent.verticalCenter
                                           text: root.tm(row.tool)[1]; color: Theme.text; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.DemiBold }
                                    Text { anchors { left: verb.right; leftMargin: 10; right: stateBox.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                           text: row.summary; elide: Text.ElideMiddle; color: Theme.textDim; font.family: Theme.mono; font.pixelSize: 12 }
                                    Row {
                                        id: stateBox
                                        anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                                        spacing: 8
                                        Text { visible: row.risk === "cost"; text: "计费"; color: root.warn; font.family: Theme.font; font.pixelSize: 11
                                               anchors.verticalCenter: parent.verticalCenter }
                                        Text { visible: row.secs >= 1 && row.state !== "running"; text: row.secs.toFixed(row.secs < 10 ? 1 : 0) + "s"
                                               color: Theme.textFaint; font.family: Theme.mono; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter }
                                        Item {
                                            width: 18; height: 18; anchors.verticalCenter: parent.verticalCenter
                                            Rectangle {   // 运行中：转圈
                                                visible: row.state === "running"
                                                anchors.fill: parent; radius: 9; color: "transparent"
                                                border.width: 2; border.color: Qt.rgba(1, 1, 1, 0.15)
                                                Rectangle { width: 6; height: 6; radius: 3; color: Theme.accent; x: 6; y: -2 }
                                                RotationAnimation on rotation { running: row.state === "running" && root.isOpen; from: 0; to: 360; duration: 900; loops: Animation.Infinite }
                                            }
                                            Text { visible: row.state !== "running"; anchors.centerIn: parent
                                                   text: ({ done: "✓", error: "✗", blocked: "⛔", denied: "⊘", waiting: "?" })[row.state] || ""
                                                   color: ({ done: root.ok, error: root.bad, blocked: root.bad, denied: Theme.textFaint, waiting: root.warn })[row.state] || Theme.text
                                                   font.pixelSize: 14; font.bold: true }
                                        }
                                    }
                                }
                                // 展开：参数 / 输出 / diff
                                Column {
                                    id: tBody
                                    y: tHead.height; x: 14; width: parent.width - 28; spacing: 8
                                    bottomPadding: 14
                                    Rectangle {
                                        id: outBox
                                        width: parent.width; radius: 12; color: Qt.rgba(0, 0, 0, 0.28)
                                        readonly property string content: card.waiting && row.preview ? row.preview : (row.diff || row.output || row.args)
                                        readonly property bool isDiff: (card.waiting && row.preview && (row.tool === "edit_file" || row.tool === "write_file")) || (!card.waiting && row.diff !== "")
                                        height: Math.min(outText.implicitHeight + 20, 340)
                                        visible: content !== ""
                                        Flickable {
                                            anchors.fill: parent; anchors.margins: 10
                                            contentHeight: outText.implicitHeight; contentWidth: width; clip: true
                                            boundsBehavior: Flickable.StopAtBounds
                                            QC.ScrollBar.vertical: QC.ScrollBar { policy: QC.ScrollBar.AsNeeded }
                                            TextEdit {
                                                id: outText
                                                width: parent.width
                                                readOnly: true; selectByMouse: true
                                                textFormat: outBox.isDiff ? TextEdit.RichText : TextEdit.PlainText
                                                text: card.expanded ? (outBox.isDiff ? root.diffHtml(outBox.content) : outBox.content) : ""
                                                wrapMode: TextEdit.WrapAnywhere
                                                color: row.state === "error" || row.state === "blocked" ? root.bad : Qt.rgba(1, 1, 1, 0.78)
                                                font.family: Theme.mono; font.pixelSize: 12
                                            }
                                        }
                                    }
                                }
                                // 审批
                                Item {
                                    id: approve
                                    visible: card.waiting
                                    anchors.bottom: parent.bottom
                                    width: parent.width; height: 64
                                    Text { x: 18; anchors.verticalCenter: parent.verticalCenter
                                           text: row.risk === "cost" ? "会开机计费，确认执行？" : "允许执行这个操作？"
                                           color: root.warn; font.family: Theme.font; font.pixelSize: 13 }
                                    Row {
                                        anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                                        spacing: 8
                                        component Btn: Pressable {
                                            id: b
                                            property string label; property color fill: Qt.rgba(1, 1, 1, 0.08); property color ink: Theme.text
                                            width: bl.implicitWidth + 32; height: 40
                                            Rectangle { anchors.fill: parent; radius: 20; color: b.fill; border.color: Theme.glassStrokeLo
                                                        opacity: b.pressed ? 0.8 : 1 }
                                            Text { id: bl; anchors.centerIn: parent; text: b.label; color: b.ink; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.DemiBold }
                                        }
                                        Btn { objectName: "deny"; label: "拒绝"; onClicked: Agent.answer(row.call, "deny") }
                                        Btn { objectName: "always"; visible: row.risk !== "cost"; label: "本对话都允许"; onClicked: Agent.answer(row.call, "always") }
                                        Btn { objectName: "allow"; label: "允许"; fill: Theme.accent; ink: "#0b0f19"; onClicked: Agent.answer(row.call, "allow") }
                                    }
                                }
                            }
                        }
                        Component {
                            id: noticeC
                            Item {
                                width: chat.colW; height: nt.implicitHeight + 16
                                Rectangle { anchors.fill: parent; radius: 12; visible: row.kind === "error"; color: Qt.rgba(0.99, 0.4, 0.45, 0.10); border.color: Qt.rgba(0.99, 0.4, 0.45, 0.35) }
                                Text { id: nt; x: 14; y: 8; width: parent.width - 28; wrapMode: Text.Wrap; text: row.text
                                       horizontalAlignment: row.kind === "error" ? Text.AlignLeft : Text.AlignHCenter
                                       color: row.kind === "error" ? root.bad : Theme.textFaint; font.family: Theme.font; font.pixelSize: 13 }
                            }
                        }
                    }
                }

                // 空状态
                Column {
                    id: empty
                    visible: timeline.count === 0
                    anchors.centerIn: parent; anchors.verticalCenterOffset: -60
                    width: chat.colW; spacing: 22
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: Agent.hasKey ? "想让我做点什么？" : "先设置 API 密钥"
                           color: Theme.text; font.family: Theme.font; font.pixelSize: 30; font.weight: Font.Light }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; width: parent.width; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                           text: Agent.hasKey ? "我能读写文件、运行命令、上网查资料、操作窗口、管理定时任务，重活放到云端 GPU。改动和执行前会先问你。"
                                              : "助手用 DeepSeek 大模型，按量计费。密钥只存在本机，权限 600。"
                           color: Theme.textDim; font.family: Theme.font; font.pixelSize: 14; lineHeight: 1.25 }
                    Pressable {
                        visible: !Agent.hasKey
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 180; height: 48
                        onClicked: AI.enterKey()
                        Rectangle { anchors.fill: parent; radius: 24; color: Theme.accent }
                        Text { anchors.centerIn: parent; text: "设置 API 密钥"; color: "#0b0f19"; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                    }
                    Grid {
                        visible: Agent.hasKey
                        anchors.horizontalCenter: parent.horizontalCenter
                        columns: 2; spacing: 12
                        Repeater {
                            model: [["utilities-terminal", "整理下载文件夹", "把 ~/下载 里的文件按类型归到子文件夹，先给我看计划"],
                                    ["appointment-new", "每天早上的简报", "每天早上 8 点检查磁盘、内存和云实例状态，用通知告诉我"],
                                    ["cloud-upload", "云端 GPU 跑任务", "看看云实例的状态，告诉我现在开机跑一个 GPU 任务大概要做哪些准备"],
                                    ["search", "查资料并总结", "搜一下 GNOME 最新版本有哪些触屏和平板相关的改进，整理成要点"]]
                            delegate: Pressable {
                                id: sug
                                required property var modelData
                                width: (chat.colW - 12) / 2; height: 84
                                onClicked: Agent.send(modelData[2])
                                Rectangle { anchors.fill: parent; radius: 20; color: sug.hovered ? root.cardHi : root.cardBg; border.color: Theme.glassStrokeLo }
                                Image { x: 18; y: 18; width: 22; height: 22; source: "image://icon/" + sug.modelData[0]; sourceSize: Qt.size(44, 44) }
                                Text { x: 52; y: 18; text: sug.modelData[1]; color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                                Text { x: 52; y: 44; width: parent.width - 68; elide: Text.ElideRight; text: sug.modelData[2]
                                       color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                            }
                        }
                    }
                }

                // ---------- 输入区 ----------
                Rectangle {
                    id: composer
                    anchors { bottom: parent.bottom; bottomMargin: 20; horizontalCenter: parent.horizontalCenter }
                    width: chat.colW
                    height: Math.min(260, input.contentHeight + 30) + 52
                    radius: 26
                    color: Qt.rgba(1, 1, 1, 0.07)
                    border.color: input.activeFocus ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55) : Theme.glassStroke
                    Behavior on border.color { ColorAnimation { duration: 180 } }

                    Flickable {
                        id: inFlick
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18; topMargin: 14; rightMargin: 18 }
                        height: Math.min(260, input.contentHeight)
                        contentHeight: input.contentHeight; clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        TextEdit {
                            id: input
                            objectName: "agentInput"
                            width: inFlick.width
                            wrapMode: TextEdit.Wrap
                            color: Theme.text; font.family: Theme.font; font.pixelSize: 16
                            selectionColor: Theme.accent; selectByMouse: true
                            Keys.onReturnPressed: (e) => { if (e.modifiers & Qt.ShiftModifier) e.accepted = false; else submit() }
                            Keys.onEscapePressed: root.close()
                            function submit() { if (text.trim() !== "" && !Agent.busy) { Agent.send(text); text = "" } }
                            onCursorRectangleChanged: { if (cursorRectangle.y + cursorRectangle.height > inFlick.contentY + inFlick.height) inFlick.contentY = cursorRectangle.y + cursorRectangle.height - inFlick.height }
                            Text { visible: !input.text && !input.preeditText; text: Agent.busy ? (Agent.state === "waiting" ? "等你批准上面的操作…" : "正在工作，可以随时停止") : "让助手做点什么…  Shift+回车换行"
                                   color: Theme.textFaint; font: input.font }
                        }
                    }
                    // 底部工具条：模型 / 思考 / 权限 + 发送
                    Row {
                        anchors { left: parent.left; leftMargin: 12; bottom: parent.bottom; bottomMargin: 10 }
                        spacing: 6
                        component Pick: Pressable {
                            id: pk
                            property string label; property string icon; property var options   // [[值, 名称, 说明]]
                            property string value; signal picked(string v)
                            width: pkl.implicitWidth + (icon ? 44 : 26); height: 34
                            onClicked: {
                                const p = pk.mapToItem(null, 0, 0)
                                Theme.menu(p.x, p.y - 8 - pk.options.length * 46, pk.options.map(o => ({ label: (o[0] === pk.value ? "✓  " : "     ") + o[1] + (o[2] ? "  ·  " + o[2] : ""), act: () => pk.picked(o[0]) })))
                            }
                            Rectangle { anchors.fill: parent; radius: 17; color: pk.hovered ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(1, 1, 1, 0.05) }
                            Image { visible: !!pk.icon; x: 10; anchors.verticalCenter: parent.verticalCenter; width: 16; height: 16; source: pk.icon ? "image://icon/" + pk.icon : ""; sourceSize: Qt.size(32, 32); opacity: 0.8 }
                            Text { id: pkl; x: pk.icon ? 32 : 13; anchors.verticalCenter: parent.verticalCenter; text: pk.label; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                        }
                        Pick { objectName: "pickModel"; icon: "preferences-desktop-effects"
                               value: Agent.model; label: (Agent.models.find(m => m.id === Agent.model) || { label: "Flash" }).label
                               options: Agent.models.map(m => [m.id, m.label, m.desc]); onPicked: (v) => Agent.setModel(v) }
                        Pick { objectName: "pickEffort"; icon: "games-hint"
                               value: Agent.effort; label: ({ off: "不思考", low: "浅思考", high: "深思考", max: "极致思考" })[Agent.effort] || "深思考"
                               options: [["off", "不思考", "最快"], ["low", "浅思考", ""], ["high", "深思考", "默认"], ["max", "极致思考", "最慢"]]
                               onPicked: (v) => Agent.setEffort(v) }
                        Pick { objectName: "pickMode"; icon: Agent.mode === "full" ? "security-low" : Agent.mode === "auto_edit" ? "security-medium" : "security-high"
                               value: Agent.mode; label: ({ ask: "逐项询问", auto_edit: "自动改文件", full: "全自动" })[Agent.mode] || "逐项询问"
                               options: [["ask", "逐项询问", "改文件、运行命令前都问你"], ["auto_edit", "自动改文件", "运行命令前问你"], ["full", "全自动", "只有计费和危险操作才问"]]
                               onPicked: (v) => Agent.setMode(v) }
                    }
                    Pressable {
                        id: sendBtn
                        objectName: "agentSend"
                        anchors { right: parent.right; rightMargin: 10; bottom: parent.bottom; bottomMargin: 8 }
                        width: 40; height: 40
                        enabled: Agent.busy || input.text.trim() !== ""
                        onClicked: Agent.busy ? Agent.stop() : input.submit()
                        Rectangle { anchors.fill: parent; radius: 20; color: Agent.busy ? "#fb7185" : (sendBtn.enabled ? Theme.accent : Qt.rgba(1, 1, 1, 0.1))
                                    Behavior on color { ColorAnimation { duration: 160 } } }
                        Rectangle { visible: Agent.busy; anchors.centerIn: parent; width: 12; height: 12; radius: 3; color: "#0b0f19" }
                        Text { visible: !Agent.busy; anchors.centerIn: parent; text: "↑"; color: sendBtn.enabled ? "#0b0f19" : Theme.textFaint; font.pixelSize: 20; font.bold: true }
                    }
                }
            }

            // ---------- 定时任务编辑 ----------
            Flickable {
                id: schedEditor
                visible: root.tab === "sched"
                anchors { top: top.bottom; bottom: schedFooter.top; left: parent.left; right: parent.right }
                contentHeight: form.height + 40
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                QC.ScrollBar.vertical: QC.ScrollBar { policy: QC.ScrollBar.AsNeeded }
                property var task: null
                property var hist: []
                property string kind: "agent"
                property var toolsOn: []
                property bool notify: true
                readonly property string rule: ruleIn.text.trim()

                function edit(t) {
                    task = t
                    hist = []
                    nameIn.text = t ? t.name : ""
                    promptIn.text = t ? t.prompt : ""
                    kind = t ? t.kind : "agent"
                    ruleIn.text = t ? t.schedule : "0 8 * * *"
                    toolsOn = t ? (t.tools || []) : ["notify"]
                    notify = t ? t.notify !== false : true
                    root.tab = "sched"
                    if (t) Agent.loadHistory(t.id)
                }
                Connections { target: Agent
                    function onHistory(tid, items) { if (schedEditor.task && schedEditor.task.id === tid) schedEditor.hist = items }
                    function onSchedulesChanged() {
                        if (!schedEditor.task) return
                        const n = Agent.schedules.find(x => x.id === schedEditor.task.id)
                        if (n) { schedEditor.task = n; Agent.loadHistory(n.id) } else schedEditor.edit(null)
                    } }

                Column {
                    id: form
                    x: (parent.width - width) / 2; y: 28
                    width: Math.min(760, schedEditor.width - 64)
                    spacing: 18

                    component Label: Text { color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.DemiBold }
                    component Field: Rectangle {
                        property alias input: fi
                        property alias text: fi.text
                        property string hint
                        property bool multi: false
                        property bool mono: false
                        width: form.width; height: multi ? Math.max(110, fi.contentHeight + 28) : 50; radius: 16
                        color: Qt.rgba(1, 1, 1, 0.06); border.color: fi.activeFocus ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.55) : Theme.glassStrokeLo
                        TextEdit { id: fi; x: 16; y: parent.multi ? 14 : (parent.height - contentHeight) / 2; width: parent.width - 32
                                   wrapMode: TextEdit.Wrap; color: Theme.text; font.family: parent.mono ? Theme.mono : Theme.font; font.pixelSize: 15
                                   selectByMouse: true; selectionColor: Theme.accent
                                   Text { visible: !fi.text; text: parent.parent.hint; color: Theme.textFaint; font: fi.font } }
                    }
                    component Chip: Pressable {
                        id: ch
                        property string label; property bool on: false
                        width: chl.implicitWidth + 28; height: 38
                        Rectangle { anchors.fill: parent; radius: 19; color: ch.on ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.85) : Qt.rgba(1, 1, 1, 0.07)
                                    border.color: Theme.glassStrokeLo }
                        Text { id: chl; anchors.centerIn: parent; text: ch.label; color: ch.on ? "#0b0f19" : Theme.text; font.family: Theme.font; font.pixelSize: 13
                               font.weight: ch.on ? Font.DemiBold : Font.Normal }
                    }

                    Text { visible: !schedEditor.task; width: parent.width; wrapMode: Text.Wrap
                           text: "小技巧：也可以直接在对话里说“每天早上 8 点帮我……”，助手会替你建好。"
                           color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13 }

                    // 已有任务：状态条
                    Rectangle {
                        visible: !!schedEditor.task
                        width: parent.width; height: 72; radius: 18; color: root.cardBg; border.color: Theme.glassStrokeLo
                        Column { x: 18; anchors.verticalCenter: parent.verticalCenter; spacing: 4
                            Text { text: schedEditor.task ? (schedEditor.task.running ? "运行中…" : "下次运行：" + schedEditor.task.next_h) : ""
                                   color: schedEditor.task && schedEditor.task.running ? root.ok : Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                            Text { text: schedEditor.task ? (schedEditor.task.last_result || "还没运行过") : ""; width: 420; elide: Text.ElideRight
                                   color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 } }
                        Row { anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                              spacing: 8
                            Chip { objectName: "schedToggle"; label: schedEditor.task && schedEditor.task.enabled ? "暂停" : "启用"
                                   onClicked: Agent.toggleSchedule(schedEditor.task.id, !schedEditor.task.enabled) }
                            Chip { objectName: "schedRun"; label: "立即运行"; on: true; onClicked: { Agent.runSchedule(schedEditor.task.id); root.toast("已开始运行") } } }
                    }

                    Label { text: "名称" }
                    Field { id: nameIn; objectName: "schedName"; hint: "比如：早间简报" }

                    Label { text: "做什么" }
                    Row { spacing: 8
                        Chip { label: "让助手完成"; on: schedEditor.kind === "agent"; onClicked: schedEditor.kind = "agent" }
                        Chip { label: "运行命令"; on: schedEditor.kind === "shell"; onClicked: schedEditor.kind = "shell" } }
                    Field { id: promptIn; objectName: "schedPrompt"; multi: true
                            hint: schedEditor.kind === "agent" ? "用自然语言描述任务，比如：检查磁盘和内存，有异常就通知我" : "bash 命令，比如：~/bin/backup.sh" }

                    Label { text: "什么时候" }
                    Flow { width: parent.width; spacing: 8
                        Repeater {
                            model: [["0 8 * * *", "每天 08:00"], ["0 9 * * 1-5", "工作日 09:00"], ["0 22 * * *", "每天 22:00"], ["0 10 * * 6,0", "周末 10:00"],
                                    ["every 1h", "每小时"], ["every 30m", "每 30 分钟"]]
                            delegate: Chip { required property var modelData; label: modelData[1]; on: schedEditor.rule === modelData[0]
                                             onClicked: ruleIn.text = modelData[0] }
                        } }
                    Field { id: ruleIn; objectName: "schedRule"; hint: "cron 五段式（分 时 日 月 周），或 every 2h，或 at 2026-12-31 20:00"
                            mono: true }

                    Label { visible: schedEditor.kind === "agent"; text: "无人值守时允许自动执行（其余操作会跳过并在结果里说明）" }
                    Flow {
                        visible: schedEditor.kind === "agent"
                        width: parent.width; spacing: 8
                        Repeater {
                            model: Agent.tools.filter(t => t.risk !== "read" && t.risk !== "cost")
                            delegate: Chip {
                                required property var modelData
                                label: root.tm(modelData.name)[1] + (modelData.risk === "cost" ? " · 计费" : "")
                                on: schedEditor.toolsOn.indexOf(modelData.name) >= 0
                                onClicked: { const a = schedEditor.toolsOn.slice(); const i = a.indexOf(modelData.name)
                                             if (i >= 0) a.splice(i, 1); else a.push(modelData.name); schedEditor.toolsOn = a }
                            }
                        }
                    }
                    Row { spacing: 8
                        Chip { label: schedEditor.notify ? "✓ 完成后通知我" : "完成后通知我"; on: schedEditor.notify; onClicked: schedEditor.notify = !schedEditor.notify } }

                    // 运行记录
                    Label { visible: schedEditor.hist.length > 0; text: "最近运行" }
                    Repeater {
                        model: schedEditor.hist
                        delegate: Pressable {
                            id: hr
                            required property var modelData
                            width: form.width; height: 62
                            onClicked: if (modelData.session) { root.tab = "chat"; Agent.open(modelData.session) }
                            Rectangle { anchors.fill: parent; radius: 14; color: hr.hovered ? root.cardHi : root.cardBg }
                            Text { x: 16; anchors.verticalCenter: parent.verticalCenter; text: hr.modelData.ok ? "✓" : "✗"
                                   color: hr.modelData.ok ? root.ok : root.bad; font.pixelSize: 16; font.bold: true }
                            Column { x: 44; width: parent.width - 60; anchors.verticalCenter: parent.verticalCenter; spacing: 3
                                Text { text: new Date(hr.modelData.start * 1000).toLocaleString(Qt.locale("zh_CN"), "MM-dd HH:mm") + "  ·  " + hr.modelData.secs + " 秒"
                                             + (hr.modelData.cost ? "  ·  $" + hr.modelData.cost.toFixed(4) : "") + (hr.modelData.session ? "  ·  查看过程 ›" : "")
                                       color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                                Text { width: parent.width; elide: Text.ElideRight; text: (hr.modelData.summary || "").replace(/\n/g, " ")
                                       color: Theme.text; font.family: Theme.font; font.pixelSize: 13 } }
                        }
                    }
                }
            }

            // 固定在底部的操作栏：无论屏幕多高，“创建 / 保存”按钮始终可见可点
            Item {
                id: schedFooter
                visible: root.tab === "sched"
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: 76
                Rectangle { anchors { top: parent.top; left: parent.left; right: parent.right } height: 1; color: Theme.glassStrokeLo }
                Row {
                    x: (parent.width - Math.min(760, parent.width - 64)) / 2
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 10
                    Pressable {
                        objectName: "schedSave"
                        width: 140; height: 48
                        enabled: nameIn.text.trim() !== "" && promptIn.text.trim() !== "" && schedEditor.rule !== ""
                        opacity: enabled ? 1 : 0.4
                        onClicked: {
                            const t = { name: nameIn.text.trim(), prompt: promptIn.text.trim(), kind: schedEditor.kind, schedule: schedEditor.rule,
                                        tools: schedEditor.kind === "agent" ? schedEditor.toolsOn : [], notify: schedEditor.notify }
                            if (schedEditor.task) t.id = schedEditor.task.id
                            Agent.saveSchedule(t)
                            root.toast(schedEditor.task ? "已保存" : "已创建定时任务")
                        }
                        Rectangle { anchors.fill: parent; radius: 24; color: Theme.accent }
                        Text { anchors.centerIn: parent; text: schedEditor.task ? "保存修改" : "创建"; color: "#0b0f19"; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold }
                    }
                    Pressable {
                        visible: !!schedEditor.task
                        width: 100; height: 48
                        onClicked: { Agent.deleteSchedule(schedEditor.task.id); schedEditor.edit(null) }
                        Rectangle { anchors.fill: parent; radius: 24; color: Qt.rgba(0.99, 0.4, 0.45, 0.14); border.color: Qt.rgba(0.99, 0.4, 0.45, 0.4) }
                        Text { anchors.centerIn: parent; text: "删除"; color: root.bad; font.family: Theme.font; font.pixelSize: 15 }
                    }
                }
            }
        }
    }

    Connections {
        target: Agent
        function onError(m) { root.toast(m) }
    }
}
