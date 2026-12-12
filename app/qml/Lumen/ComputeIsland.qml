import QtQuick

// 算力岛：顶部中央的胶囊。收起时显示状态/花费/倒计时，点开展开成控制面板（弹簧动画）
Item {
    id: root
    objectName: "island"
    property bool expanded: false
    signal toast(string msg)
    signal loginRequested()

    readonly property string st: Compute.status
    readonly property bool on: st === "running"
    readonly property bool transit: st === "starting" || st === "stopping" || Compute.busy !== ""
    readonly property bool nogpu: Compute.mode === "non_gpu"
    readonly property color dot: transit ? "#fbbf24" : on ? (nogpu ? "#60a5fa" : "#34d399") : Qt.rgba(1, 1, 1, 0.35)

    width: expanded ? 460 : pill.implicitWidth
    height: expanded ? 290 + Math.max(1, Compute.instances.length) * 50 : 36
    Behavior on width { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
    Behavior on height { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    function fmtTime(s) {
        const h = Math.floor(s / 3600), m = Math.floor(s % 3600 / 60), ss = s % 60
        return (h ? h + ":" : "") + (h ? String(m).padStart(2, "0") : m) + ":" + String(ss).padStart(2, "0")
    }
    // 通知岛：新通知到达时短暂“吞下”它
    property var note: null
    Connections { target: Notes; function onArrived(n) { if (Desk.dnd) return; root.note = n; noteTimer.restart() } }
    Timer { id: noteTimer; interval: 4200; onTriggered: root.note = null }

    readonly property string summary: root.note ? root.note.summary + (root.note.body ? "  ·  " + root.note.body.replace(/<[^>]*>/g, "").split("\n")[0] : "")
        : Compute.busy !== "" ? Compute.busy
        : st === "running" ? (nogpu ? "无卡" : Compute.gpu) + " · ¥" + Compute.cost.toFixed(3)
              + (Compute.idleLeft >= 0 ? " · " + Compute.idleLeft + " 秒后关机" : Compute.guardState === "hold" ? " · 已暂停看门狗" : "")
        : st === "shutdown" ? (Compute.gpu || "云端") + " · 已关机"
        : Compute.needLogin ? "登录 AutoDL · 点此登录"
        : st === "unknown" ? "云端 · 未连接" : "云端 · " + st

    Glass {
        anchors.fill: parent
        radius: root.expanded ? Theme.r3 : height / 2
        tint: Qt.rgba(0.02, 0.03, 0.06, root.expanded ? 0.78 : 0.55)
        elevation: root.expanded ? 2 : 0.5
        shadow: root.expanded || !WM.covered        // 应用在前台时不往应用画面上投影
        Behavior on radius { NumberAnimation { duration: Theme.med; easing.type: Easing.OutCubic } }
    }

    // ---------- 收起态 ----------
    Row {
        id: pill
        property real implicitWidth: childrenRect.width + 34
        anchors.horizontalCenter: parent.horizontalCenter
        y: 9
        spacing: 9
        opacity: root.expanded ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        AppIcon {
            visible: root.note !== null
            size: 20; name: root.note ? root.note.icon : ""
            anchors.verticalCenter: parent.verticalCenter
        }
        Rectangle {
            visible: root.note === null
            width: 10; height: 10; radius: 5; color: root.dot
            anchors.verticalCenter: parent.verticalCenter
            SequentialAnimation on opacity {
                running: root.transit || (root.on && Compute.idleLeft >= 0 && Compute.idleLeft <= 10)
                loops: Animation.Infinite
                onRunningChanged: if (!running) parent.opacity = 1
                NumberAnimation { to: 0.25; duration: 420 } NumberAnimation { to: 1; duration: 420 }
            }
        }
        Text {
            text: root.summary
            width: Math.min(implicitWidth, 560); elide: Text.ElideRight
            color: Theme.text; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.Medium
            font.features: { "tnum": 1 }
        }
    }

    Pressable {
        anchors.fill: parent
        visible: !root.expanded
        ripple: false
        onClicked: { if (Compute.needLogin) root.loginRequested(); else { root.expanded = true; Compute.refresh() } }
    }

    // ---------- 展开态 ----------
    Item {
        anchors.fill: parent
        anchors.margins: 22
        opacity: root.expanded ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.med } }

        Row {
            id: head
            spacing: 12
            Rectangle { width: 12; height: 12; radius: 6; color: root.dot; anchors.verticalCenter: parent.verticalCenter }
            Column {
                Text { text: (Compute.gpu || "云端算力") + (root.nogpu && root.on ? "（无卡模式）" : "")
                       color: Theme.text; font.family: Theme.font; font.pixelSize: 19; font.weight: Font.DemiBold }
                Text { text: (Compute.region || "AutoDL") + " · " + (root.on ? "¥" + Compute.price.toFixed(2) + "/时 · 已运行 " + root.fmtTime(Compute.uptime)
                                                                         : "关机不计费 · 有卡按实例价格 · 无卡 ¥0.10/时")
                       color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
        }
        Text {
            anchors { right: parent.right; top: parent.top }
            text: "¥" + Compute.cost.toFixed(3)
            visible: root.on
            color: Theme.accent; font.family: Theme.font; font.pixelSize: 24; font.weight: Font.Light
            font.features: { "tnum": 1 }
        }

        Sparkline {
            id: spark
            anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 16 }
            height: 62
            values: Compute.history
            color: root.nogpu ? "#60a5fa" : "#34d399"
            Text {
                anchors { left: parent.left; bottom: parent.bottom; bottomMargin: 4 }
                text: root.on ? (root.nogpu ? "无卡模式：空闲 10 分钟自动关机"
                                            : "GPU " + Compute.gpuUtil.toFixed(0) + "%" + (Compute.idleLeft >= 0 ? " · 空闲，" + Compute.idleLeft + " 秒后自动关机" : ""))
                              : "关机状态 —— 用时现开，空闲 30 秒自动关"
                color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12
            }
        }

        // 实例列表：点一台设为默认；开卡时按「有卡顺序」自动换卡
        Column {
            id: insts
            anchors { left: parent.left; right: parent.right; top: spark.bottom; topMargin: 18 }
            spacing: 6
            Text { text: "实例  ·  有卡顺序：" + (Compute.prefer || "vGPU-32GB vGPU-48GB").split(" ").join(" → ") + " → 其余"
                   color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            Repeater {
                model: Compute.instances
                delegate: Pressable {
                    required property var modelData
                    width: insts.width; height: 44; radius: 14; pressScale: 0.98
                    tip: modelData.current ? "默认实例" : "设为默认实例"
                    onClicked: if (!modelData.current) Compute.use(modelData.uuid)
                    Rectangle { anchors.fill: parent; radius: 14; color: modelData.current ? Qt.rgba(1, 1, 1, 0.12) : Qt.rgba(1, 1, 1, 0.05) }
                    Rectangle { x: 14; anchors.verticalCenter: parent.verticalCenter; width: 8; height: 8; radius: 4
                                color: modelData.status === "running" ? "#34d399" : Qt.rgba(1, 1, 1, 0.3) }
                    Text { x: 32; anchors.verticalCenter: parent.verticalCenter
                           text: modelData.gpu + "  ·  " + modelData.region + "  ·  ¥" + modelData.price.toFixed(2) + "/时"
                           color: Theme.text; font.family: Theme.font; font.pixelSize: 14 }
                    Text { anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                           text: modelData.current ? "默认" : modelData.status === "running" ? "运行中" : "已关机"
                           color: modelData.current ? Theme.accent : Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                }
            }
        }

        Row {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            spacing: 10
            property real bw: (width - spacing * 3) / 4
            component Btn: Pressable {
                id: b
                property string label
                property color tone: Theme.glassHi
                property bool enabled2: true
                width: parent.bw; height: 52
                opacity: enabled2 ? 1 : 0.35
                Rectangle { anchors.fill: parent; radius: 16; color: b.tone; border.color: Theme.glassStrokeLo }
                Text { anchors.centerIn: parent; text: b.label; color: Theme.text; font.family: Theme.font; font.pixelSize: 15 }
            }
            Btn { label: "开卡"; tip: "按有卡顺序开机，首选没货自动换下一台"; tone: Qt.rgba(0.2, 0.83, 0.6, 0.22); enabled2: !root.on && !root.transit
                  onClicked: if (enabled2) { Compute.boot("gpu"); root.toast("开卡中：首选没货会自动换下一台…") } }
            Btn { label: "无卡开机"; tone: Qt.rgba(0.38, 0.65, 0.98, 0.20); enabled2: !root.on && !root.transit
                  onClicked: if (enabled2) Compute.boot("nogpu") }
            Btn { label: "暂停 20 分"; enabled2: root.on
                  onClicked: if (enabled2) Compute.hold("20m") }
            Btn { label: "关机"; tone: Qt.rgba(0.98, 0.44, 0.52, 0.24); enabled2: root.on && !root.transit
                  onClicked: if (enabled2) Compute.off() }
        }
    }
}
