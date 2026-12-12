import QtQuick

// 首页 v3（平板式）
// 上：左侧时钟 + 问 AI；右侧小组件（设备 / 日历 / 云端算力 / 最近文件）
// 下：常用应用格（统一底板图标，按使用习惯排序）
// 窗口不再占首页 —— 在多任务里（Dock 上滑停住 / Ctrl Tab）
Item {
    id: root
    signal launch(string appId)
    signal toast(string msg)
    signal longPress(real x, real y)
    signal askAI(string q)
    signal openControl()
    signal openShade()
    signal openIsland()
    signal openSearch()
    signal cloud(string act, string payload)
    signal openFile(string path, string name)
    signal act(string name)
    signal launchFrom(string appId, string icon, rect r)
    function refreshPredict() { apps = Apps.predicted(16) }
    property alias list: grid
    property var apps: Apps.predicted(16)
    onVisibleChanged: if (visible) refreshPredict()
    Connections {
        target: Apps
        function onChanged() { root.refreshPredict() }
    }

    property date now: new Date()
    Timer { interval: 15000; running: true; repeat: true; onTriggered: { root.now = new Date() } }
    readonly property string greet: {
        const h = now.getHours()
        return h < 5 ? "夜深了" : h < 9 ? "早上好" : h < 12 ? "上午好" : h < 14 ? "中午好" : h < 18 ? "下午好" : h < 22 ? "晚上好" : "夜深了"
    }
    readonly property var weekdays: ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]

    // 空白处下拉 → 搜索（长按菜单由 Main 处理）
    DragHandler {
        target: null; xAxis.enabled: false
        acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Stylus
        onActiveChanged: if (!active && translation.y > 90) root.openSearch()
    }

    // 小组件的统一外壳：浅色磨砂，圆角 28
    component Widget: Pressable {
        property string title
        radius: 28; pressScale: 0.98
        Glass { anchors.fill: parent; radius: 28; tint: Theme.widgetTint; edge: 0.22; elevation: 0.6 }
        Text { visible: parent.title !== ""; x: 20; y: 16; text: parent.title
               color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13; font.weight: Font.Medium }
    }

    // 环形仪表
    component Ring: Item {
        id: ring
        property real value: 0          // 0..100
        property string label
        property color tone: Theme.accent
        width: 92; height: 118
        Canvas {
            id: cv
            width: 84; height: 84; anchors.horizontalCenter: parent.horizontalCenter
            // 只在数值变化 ≥1 时重画一次（不做过渡动画：以前每 2 秒触发 0.5 秒逐帧重画，整屏跟着重绘）
            property int v: Math.round(ring.value)
            onVChanged: requestPaint()
            renderStrategy: Canvas.Cooperative
            onPaint: {
                const c = getContext("2d"); c.reset()
                const r = 36, cx = 42, cy = 42, a0 = -Math.PI / 2
                c.lineWidth = 8; c.lineCap = "round"
                c.strokeStyle = Qt.rgba(1, 1, 1, 0.14); c.beginPath(); c.arc(cx, cy, r, 0, Math.PI * 2); c.stroke()
                c.strokeStyle = ring.tone; c.beginPath(); c.arc(cx, cy, r, a0, a0 + Math.PI * 2 * Math.max(0.01, Math.min(1, v / 100))); c.stroke()
            }
            renderTarget: Canvas.FramebufferObject
        }
        Text { anchors.centerIn: cv; text: Math.round(ring.value); color: Theme.text
               font.family: Theme.font; font.pixelSize: 22; font.weight: Font.Medium; font.features: { "tnum": 1 } }
        Text { anchors { horizontalCenter: parent.horizontalCenter; top: cv.bottom; topMargin: 8 }
               text: ring.label; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
    }

    readonly property real m: 56                       // 页边距
    readonly property real gw: width - m * 2           // 内容宽

    // ================= 左上：时钟 =================
    Column {
        id: clock
        x: root.m; y: 8
        spacing: 2
        Text {
            text: Qt.formatTime(root.now, "HH:mm")
            color: Theme.text; font.family: Theme.font; font.pixelSize: 118; font.weight: Font.Light
            font.letterSpacing: -4; font.features: { "tnum": 1 }
            style: Text.Raised; styleColor: Qt.rgba(0, 0, 0, 0.12)
        }
        Text {
            leftPadding: 4
            text: (root.now.getMonth() + 1) + "月" + root.now.getDate() + "日  " + root.weekdays[root.now.getDay()] + "  ·  " + root.greet
            color: Theme.textDim; font.family: Theme.font; font.pixelSize: 19; font.weight: Font.Medium
        }
        Item { width: 1; height: 22 }
        // 问 AI：搜索胶囊样式
        Pressable {
            id: aiPill
            objectName: "aiPill"
            width: 500; height: 64; radius: 32; pressScale: 0.98
            tip: "Ctrl Space"
            onClicked: root.askAI("")
            Glass { anchors.fill: parent; radius: 32; tint: Theme.widgetTint; edge: 0.22; elevation: 0.6 }
            Rectangle {
                id: orb
                x: 14; anchors.verticalCenter: parent.verticalCenter
                width: 38; height: 38; radius: 19
                gradient: Gradient { orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Theme.p.c[0] } GradientStop { position: 1; color: Theme.p.c[2] } }
                Rectangle { anchors.centerIn: parent; width: 14; height: 14; radius: 7; color: "white"; opacity: 0.92 }
            }
            Text { anchors { left: orb.right; leftMargin: 14; verticalCenter: parent.verticalCenter }
                   text: AI.hasKey ? "问 AI 任何事…" : "问 AI · 先设置 " + AI.providerName + " 密钥"
                   color: Theme.textDim; font.family: Theme.font; font.pixelSize: 16 }
            Text { anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter }
                   text: AI.providerName; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
        }
        Item { width: 1; height: 12 }
        // 通知入口
        Pressable {
            visible: Notes.items.length > 0
            width: noteRow.width + 30; height: 36; radius: 18
            onClicked: root.openShade()
            tip: "通知栏（左上角下拉）"
            Glass { anchors.fill: parent; radius: 18; tint: Theme.widgetTint; elevation: 0.3 }
            Row {
                id: noteRow
                anchors.centerIn: parent; spacing: 8
                Rectangle { width: 7; height: 7; radius: 3.5; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                Text { text: Notes.items.length + " 条通知" + (Desk.dnd ? "（勿扰中）" : ""); color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
            }
        }
    }

    // ================= 右上：小组件 =================
    Flow {
        id: widgets
        objectName: "widgets"
        x: 600; y: 22
        width: parent.width - x - root.m
        spacing: 18
        readonly property real unit: 186
        readonly property real half: (width - spacing) / 2

        // ---- 设备 ----
        Widget {
            title: "设备"
            width: widgets.half; height: widgets.unit
            tip: "系统监视器"
            onClicked: Apps.launchFirst(["net.nokyan.Resources", "org.gnome.SystemMonitor", "gnome-system-monitor", "org.kde.plasma-systemmonitor", "htop"])
            Row {
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 14 }
                spacing: 12
                Ring { value: Desk.stats.cpu || 0; label: "CPU"; tone: Theme.p.c[2] }
                Ring { value: Desk.stats.mem || 0; label: "内存 " + (Desk.stats.memUsed || 0) + "G"; tone: Theme.p.c[0] }
                Ring { value: Desk.stats.disk || 0; label: "存储"; tone: Theme.p.c[3] }
                Ring { value: Math.max(0, Sys.battery); label: Sys.charging ? "充电中" : "电量"
                       tone: Sys.battery < 20 && !Sys.charging ? "#fb7185" : "#34d399" }
            }
        }

        // ---- 云端算力 ----
        Widget {
            id: cloud
            objectName: "cloudCard"
            width: widgets.half; height: widgets.unit
            readonly property bool on: Compute.status === "running"
            readonly property bool nogpu: Compute.mode === "non_gpu"
            title: "云端算力"
            tip: "展开算力面板"
            onClicked: Compute.needLogin ? root.cloud("autodl-login", "") : root.openIsland()
            Sparkline {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 2 }
                height: 70; values: Compute.history; color: cloud.nogpu ? "#60a5fa" : "#34d399"; visible: cloud.on; opacity: 0.6
            }
            Column {
                x: 20; y: 44; width: parent.width - 150
                spacing: 4
                Text { text: Compute.needLogin ? "未登录 AutoDL" : cloud.on ? (cloud.nogpu ? "无卡模式" : (Compute.gpu || "GPU")) : (Compute.gpu || "云端") ; elide: Text.ElideRight; width: parent.width
                       color: Theme.text; font.family: Theme.font; font.pixelSize: 26; font.weight: Font.Medium }
                Text { width: parent.width; elide: Text.ElideRight
                       text: Compute.needLogin ? "登录后才能开卡、看实例和计费"
                                      : cloud.on ? "已花 ¥" + Compute.cost.toFixed(3) + (Compute.idleLeft >= 0 ? " · " + Compute.idleLeft + " 秒后关" : "")
                                      : "已关机 · 不计费"
                       color: cloud.on ? "#86efac" : Theme.textDim; font.family: Theme.font; font.pixelSize: 14 }
                Text { width: parent.width; elide: Text.ElideRight
                       text: "开卡顺序 " + (Compute.prefer || "vGPU-32GB vGPU-48GB").split(" ").join(" → ")
                       color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 11 }
            }
            // 大圆形电源键
            Pressable {
                anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter; verticalCenterOffset: 8 }
                width: 92; height: 92; radius: 46
                tip: Compute.needLogin ? "登录 AutoDL" : cloud.on ? "关机" : "开卡（首选没货自动换下一台）"
                onClicked: if (Compute.needLogin) root.cloud("autodl-login", ""); else if (Compute.busy === "") root.cloud(cloud.on ? "off" : "boot", cloud.on ? "" : "gpu")
                Text { visible: Compute.needLogin && Compute.busy === ""; anchors.centerIn: parent; text: "登录"; color: "#0b0f19"
                       font.family: Theme.font; font.pixelSize: 20; font.weight: Font.DemiBold; z: 2 }
                Rectangle { anchors.fill: parent; radius: 46
                            color: cloud.on ? Qt.rgba(0.98, 0.44, 0.52, 0.85) : Qt.rgba(1, 1, 1, 0.92) }
                Text { visible: Compute.busy !== ""; anchors.centerIn: parent; text: "…"; color: cloud.on ? "white" : "#0b0f19"; font.pixelSize: 34 }
                Canvas {
                    visible: Compute.busy === "" && !Compute.needLogin
                    anchors.centerIn: parent; width: 40; height: 40
                    property bool on: cloud.on
                    onOnChanged: requestPaint()
                    onPaint: {
                        const c = getContext("2d"); c.reset()
                        c.strokeStyle = on ? "white" : "#0b0f19"; c.lineWidth = 4; c.lineCap = "round"
                        c.beginPath(); c.arc(20, 22, 14, -Math.PI / 2 + 0.75, -Math.PI / 2 - 0.75 + Math.PI * 2); c.stroke()
                        c.beginPath(); c.moveTo(20, 4); c.lineTo(20, 20); c.stroke()
                    }
                }
            }
            Pressable {
                visible: !cloud.on && !Compute.needLogin
                anchors { right: parent.right; rightMargin: 124; bottom: parent.bottom; bottomMargin: 16 }
                width: 76; height: 30; radius: 15
                tip: "无卡模式：下载、传文件，¥0.1/时"
                onClicked: if (Compute.busy === "") root.cloud("boot", "nogpu")
                Rectangle { anchors.fill: parent; radius: 15; color: Qt.rgba(1, 1, 1, 0.12) }
                Text { anchors.centerIn: parent; text: "无卡开机"; color: Theme.text; font.family: Theme.font; font.pixelSize: 12 }
            }
        }

        // ---- 日历 ----
        Widget {
            id: cal
            width: widgets.unit; height: 44 + 3 * 44 + 14
            tip: "日历"
            Text { x: 20; y: 18; text: root.weekdays[root.now.getDay()]; color: "#ff6b6b"; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.DemiBold }
            Text { x: 16; y: 36; text: root.now.getDate(); color: Theme.text; font.family: Theme.font; font.pixelSize: 64; font.weight: Font.Light; font.features: { "tnum": 1 } }
            Text { x: 20; anchors.bottom: parent.bottom; anchors.bottomMargin: 18
                   text: root.now.getFullYear() + " 年 " + (root.now.getMonth() + 1) + " 月"
                   color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
        }

        // ---- 最近文件 ----
        Widget {
            id: recent
            title: "最近文件"
            width: widgets.width - widgets.unit - widgets.spacing; height: 44 + 3 * 44 + 14
            hoverFx: false; ripple: false; pressScale: 1
            property var files: []
            function reload() { files = Desk.recentFiles(2) }
            Component.onCompleted: reload()
            Timer { interval: 60000; running: true; repeat: true; onTriggered: recent.reload() }
            Pressable {
                anchors { right: parent.right; rightMargin: 12; top: parent.top; topMargin: 10 }
                width: 80; height: 28; radius: 14
                onClicked: Apps.openFiles("")
                Text { anchors.centerIn: parent; text: "全部 ›"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
            }
            Column {
                x: 8; y: 44; width: parent.width - 16
                Repeater {
                    model: recent.files
                    delegate: Pressable {
                        required property var modelData
                        width: parent.width; height: 44; radius: 14; pressScale: 0.98
                        tip: modelData.path
                        onClicked: root.openFile(modelData.path, modelData.name)
                        onRightClicked: (x, y) => Theme.menu(x, y, [
                            { label: "打开", icon: "document-open", act: "openfile", payload: modelData.path },
                            { label: "在文件管理器中显示", icon: "folder-open", act: "showdir", payload: modelData.path },
                            { label: "复制路径", icon: "edit-copy", act: "copy", payload: modelData.path } ])
                        AppIcon { x: 12; anchors.verticalCenter: parent.verticalCenter; size: 26; name: Apps.mimeIcon(modelData.path) }
                        Text { x: 50; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 260; elide: Text.ElideMiddle
                               text: modelData.name; color: Theme.text; font.family: Theme.font; font.pixelSize: 14 }
                        Text { anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                               width: 200; horizontalAlignment: Text.AlignRight; elide: Text.ElideMiddle
                               text: modelData.dir; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                    }
                }
                Text { visible: recent.files.length === 0; x: 12; height: 44; verticalAlignment: Text.AlignVCenter
                       text: "还没有最近文件"; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13 }
            }
            // 快捷操作
            Row {
                anchors { left: parent.left; leftMargin: 18; bottom: parent.bottom; bottomMargin: 14 }
                spacing: 10
                Repeater {
                    model: [["截图", "screenshot", "camera-photo"], ["文件", "files", "system-file-manager"], ["终端", "terminal", "utilities-terminal"],
                            ["通知", "notes", "preferences-desktop-notification"], ["控制", "control", "preferences-system"]]
                    delegate: Pressable {
                        required property var modelData
                        width: qa.implicitWidth + 50; height: 36; radius: 18
                        onClicked: root.act(modelData[1])
                        Rectangle { anchors.fill: parent; radius: 18; color: Qt.rgba(1, 1, 1, 0.10); border.color: Qt.rgba(1, 1, 1, 0.08) }
                        AppIcon { x: 12; anchors.verticalCenter: parent.verticalCenter; size: 18; name: modelData[2] }
                        Text { id: qa; x: 36; anchors.verticalCenter: parent.verticalCenter; text: modelData[0]
                               color: Theme.text; font.family: Theme.font; font.pixelSize: 13 }
                    }
                }
            }
        }
    }

    // ================= 下：常用应用 =================
    Text {
        id: appsHdr
        x: root.m + 4
        anchors { top: widgets.bottom; topMargin: 30 }
        text: "常用"
        color: Theme.textDim; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.Medium
    }
    GridView {
        id: grid
        objectName: "homeGrid"
        anchors { left: parent.left; leftMargin: root.m - 8; right: parent.right; rightMargin: root.m - 8; top: appsHdr.bottom; topMargin: 10 }
        readonly property int cols: Math.max(6, Math.floor(width / 150))
        readonly property int rows: Math.max(1, Math.floor((root.height - y) / cellHeight))
        height: rows * cellHeight
        cellWidth: width / cols; cellHeight: 128
        interactive: false
        model: root.apps.slice(0, cols * rows)
        keyNavigationEnabled: true
        currentIndex: -1
        Keys.onReturnPressed: if (currentIndex >= 0) root.launch(root.apps[currentIndex].id)
        delegate: Pressable {
            id: cell
            required property var modelData
            required property int index
            width: grid.cellWidth; height: grid.cellHeight
            radius: 24; hoverFx: true
            tip: modelData.comment || modelData.generic || ""
            onClicked: { const p = ico.mapToItem(null, 0, 0); root.launchFrom(modelData.id, modelData.icon, Qt.rect(p.x, p.y, ico.width, ico.height)) }
            onRightClicked: (x, y) => menu(x, y)
            onLongPressed: { const p = mapToItem(null, width / 2, height / 2); menu(p.x, p.y) }
            function menu(x, y) {
                Theme.menu(x, y, [
                    { label: "打开", icon: "document-open", act: "launch", payload: modelData.id },
                    Apps.isPinned(modelData.id) ? { label: "从 Dock 移除", icon: "list-remove", act: "unpin", payload: modelData.id }
                                                : { label: "固定到 Dock", icon: "pin", act: "pin", payload: modelData.id } ])
            }
            Rectangle { anchors.fill: parent; anchors.margins: 4; radius: 24; color: "transparent"
                        border.width: 2; border.color: Theme.accent; visible: grid.activeFocus && grid.currentIndex === cell.index }
            AppIcon { id: ico; anchors.horizontalCenter: parent.horizontalCenter; y: 10; size: 72; plate: true; name: cell.modelData.icon }
            Text {
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 92; leftMargin: 8; rightMargin: 8 }
                horizontalAlignment: Text.AlignHCenter
                text: cell.modelData.name.replace(/ (文件管理器|编辑器|终端)$/, "")
                elide: Text.ElideRight
                color: Theme.text; font.family: Theme.font; font.pixelSize: 13
                style: Text.Raised; styleColor: Qt.rgba(0, 0, 0, 0.25)
            }
        }
    }
}
