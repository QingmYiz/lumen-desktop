import QtQuick

// 控制中心 + 通知中心（安卓下拉栏式）：从右上落下
// 上：快捷开关 8 格 + 亮度 / 音量滑条 + 正在播放；下：通知列表（右滑清除）
Item {
    id: root
    objectName: "control"
    property real progress: 0
    property bool dragging: false
    readonly property bool isOpen: progress > 0.5
    signal action(string act)
    // 关着时不销毁渲染节点（透明 + 不接收输入），打开时不再卡第一帧
    property bool warm: false            // 启动预热：几乎透明地画几帧，提前编译着色器、上传文字纹理
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { enabled: !root.dragging; NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
    function open() { Sys.refresh(); progress = 1 }
    function close() { progress = 0 }

    Rectangle { anchors.fill: parent; color: Theme.scrim; opacity: root.progress * 0.8
                MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true } }

    // 滑条组件：整条可拖，手指 / 鼠标位置即数值；滚轮微调
    component Slider: Item {
        id: sl
        property real value: 0
        property string label
        property string icon
        signal moved(real v)
        height: 56
        Rectangle { anchors.fill: parent; radius: 28; color: Qt.rgba(1, 1, 1, 0.08) }
        Rectangle {
            height: parent.height; radius: 28
            width: Math.max(height, parent.width * Math.max(0, Math.min(1, sl.value)))
            gradient: Gradient { orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Qt.darker(Theme.accent, 1.5) } GradientStop { position: 1; color: Theme.accent } }
            Behavior on width { enabled: !dr.active; NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
        }
        AppIcon { x: 16; anchors.verticalCenter: parent.verticalCenter; size: 24; name: sl.icon }
        Text { x: 50; anchors.verticalCenter: parent.verticalCenter; text: sl.label + "  " + Math.round(Math.max(0, sl.value) * 100)
               color: Theme.text; style: Text.Raised; styleColor: Qt.rgba(0, 0, 0, 0.25); font.family: Theme.font; font.pixelSize: 15; font.weight: Font.Medium }
        DragHandler { id: dr; target: null; yAxis.enabled: false
            onCentroidChanged: if (active) sl.moved(Math.max(0, Math.min(1, centroid.position.x / sl.width))) }
        TapHandler { onTapped: (p) => sl.moved(p.position.x / sl.width) }
        WheelHandler { onWheel: (e) => sl.moved(Math.max(0, Math.min(1, sl.value + (e.angleDelta.y > 0 ? 0.05 : -0.05)))) }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
    }

    Glass {
        id: panel
        width: 500
        frosted: root.progress > 0.995   // 开合动画中用纯色底，停稳后磨砂淡入
        height: col.height + 44
        x: parent.width - width - 20
        y: 54 - (1 - root.progress) * 40
        opacity: root.progress
        scale: 0.94 + 0.06 * root.progress
        transformOrigin: Item.TopRight
        radius: Theme.r3
        tint: Theme.glassTintStrong
        elevation: 2

        Column {
            id: col
            x: 22; y: 22; width: parent.width - 44
            spacing: 14

            Grid {
                columns: 4; spacing: 10
                property real cw: (col.width - 30) / 4
                component Tile: Pressable {
                    id: t
                    property string label; property string icon; property bool active: false; property string act
                    width: parent.cw; height: 86; radius: 22
                    tip: label
                    onClicked: root.action(act)
                    Rectangle { anchors.fill: parent; radius: 22
                                color: t.active ? Theme.accent : Qt.rgba(1, 1, 1, 0.08)
                                Behavior on color { ColorAnimation { duration: Theme.med } } }
                    AppIcon { anchors.horizontalCenter: parent.horizontalCenter; y: 14; size: 28; name: t.icon }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; anchors.bottom: parent.bottom; anchors.bottomMargin: 12
                           text: t.label; color: t.active ? "#0b0f19" : Theme.text; font.family: Theme.font; font.pixelSize: 13
                           font.weight: t.active ? Font.DemiBold : Font.Normal }
                }
                Tile { label: Network.wifiOn ? (Network.ssid || "Wi-Fi") : "Wi-Fi 已关"; icon: "network-wireless"; active: Network.wifiOn; act: "wifi"; tip: "Wi-Fi 列表" }
                Tile { label: "蓝牙"; icon: "network-bluetooth"; active: Network.btOn; act: "bt"; tip: "蓝牙设备" }
                Tile { label: "夜间模式"; icon: "redshift-status-on"; active: Desk.nightLight; act: "night" }
                Tile { label: "勿扰"; icon: "notifications-disabled"; active: Desk.dnd; act: "dnd" }
                Tile { label: Sys.muted ? "已静音" : "声音"; icon: Sys.muted ? "audio-volume-muted" : "audio-volume-high"; active: Sys.muted; act: "mute" }
                Tile { label: "旋转锁定"; icon: "object-rotate-right"; active: Device.rotationLocked; act: "rotlock" }
                Tile { label: "截图"; icon: "spectacle"; act: "screenshot" }
                Tile { label: "息屏"; icon: "system-suspend"; act: "blank" }
                Tile { label: "开机进入 Lumen"; icon: "system-reboot"; active: Sys.bootIntoLumen; act: "bootlumen"
                       tip: Sys.bootIntoLumen ? "开机自动进入 Lumen（关掉则进 GNOME）" : "现在开机进 GNOME；打开后开机直接进 Lumen" }
                Tile { label: WM.tablet ? "平板模式" : "桌面模式"; icon: WM.tablet ? "tablet" : "computer"; active: WM.tablet; act: "tablet"; tip: WM.tablet ? "应用全屏、无标题栏，顶部手柄操作窗口" : "普通桌面窗口（带标题栏）" }
                Tile { label: Compute.status === "running" ? "关机" : "开卡"; icon: Compute.status === "running" ? "system-shutdown" : "cpu"
                       active: Compute.status === "running"; act: Compute.status === "running" ? "off" : "boot" }
                // 电源：再点一次才执行
                Repeater {
                    model: [["注销", "system-log-out", "logout"], ["重启", "system-reboot", "reboot"], ["关机", "system-shutdown", "poweroff"]]
                    delegate: Tile {
                        required property var modelData
                        property bool armed: false
                        label: armed ? "确认" + modelData[0] : modelData[0]; icon: modelData[1]; active: armed
                        act: armed ? modelData[2] : "arm"
                        Timer { interval: 3000; running: parent.armed; onTriggered: parent.armed = false }
                        onClicked: if (!armed) Qt.callLater(() => armed = true)
                    }
                }
            }

            Slider { width: col.width; label: "亮度"; icon: "brightness-high"; value: Desk.brightness; visible: Desk.brightness >= 0
                     onMoved: (v) => Desk.setBrightness(v) }
            Slider { width: col.width; label: "音量"; icon: "audio-volume-high"; value: Sys.volume; onMoved: (v) => Sys.setVolume(v) }

            // 正在播放
            Rectangle {
                visible: Desk.media.player !== undefined
                width: col.width; height: 76; radius: 22
                color: Qt.rgba(1, 1, 1, 0.07)
                Image { id: art; x: 12; anchors.verticalCenter: parent.verticalCenter; width: 52; height: 52
                        source: Desk.media.art || ""; fillMode: Image.PreserveAspectCrop; visible: status === Image.Ready }
                AppIcon { x: 12; anchors.verticalCenter: parent.verticalCenter; size: 52; name: "media-playback-start"; visible: !art.visible }
                Column {
                    anchors { left: art.right; leftMargin: 14; right: ctl.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    Text { width: parent.width; elide: Text.ElideRight; text: Desk.media.title || Desk.media.app || ""
                           color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.Medium }
                    Text { width: parent.width; elide: Text.ElideRight; text: (Desk.media.artist || "") + (Desk.media.app ? "  ·  " + Desk.media.app : "")
                           color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12 }
                }
                Row {
                    id: ctl
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    Repeater {
                        model: [["⏮", "Previous"], [Desk.media.status === "Playing" ? "⏸" : "▶", "PlayPause"], ["⏭", "Next"]]
                        delegate: Pressable {
                            required property var modelData
                            width: 44; height: 44; radius: 22
                            onClicked: Desk.mediaCmd(modelData[1])
                            Text { anchors.centerIn: parent; text: modelData[0]; color: Theme.text; font.pixelSize: 20 }
                        }
                    }
                }
            }

            // 系统一行
            Text {
                width: col.width
                text: "电量 " + Sys.battery + "%" + (Sys.charging ? " 充电中" : "") + "  ·  CPU " + (Desk.stats.cpu || 0) + "%  ·  内存 "
                      + (Desk.stats.memUsed || 0) + "/" + (Desk.stats.memTotal || 0) + " GB"
                color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12
            }

            // 通知已移到左侧通知栏
            Pressable {
                width: col.width; height: 44; radius: 16
                visible: Notes.items.length > 0
                onClicked: root.action("notes")
                Rectangle { anchors.fill: parent; radius: 16; color: Qt.rgba(1, 1, 1, 0.06) }
                Text { anchors.centerIn: parent; text: Notes.items.length + " 条通知 · 从左上角下拉查看"
                       color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
            }
        }
    }
}
