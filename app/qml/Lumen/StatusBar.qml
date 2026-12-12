import QtQuick

// 顶栏：左侧时间，中间算力岛，右侧电量/音量（点右侧打开控制中心）
Item {
    id: root
    height: 44
    signal openControl()
    signal openShade()
    signal openNetwork()
    signal appMenu(real x, real y)                        // 当前应用的窗口菜单（像 macOS 顶栏的应用名）
    signal pull(string which, real p, bool released)     // 顶部下拉（手指跟随）
    property alias island: island
    property date now: new Date()
    // 在每分钟开头刷新（不必每秒跑；也不会像固定 15 秒那样换分钟时慢半拍）
    Timer {
        id: clock
        running: true; repeat: false
        interval: 60050 - (root.now.getSeconds() * 1000 + root.now.getMilliseconds())
        onTriggered: { root.now = new Date(); clock.restart() }
    }

    // 顶部下拉区：左半边 → 通知栏，右半边 → 控制中心（中间留给算力岛）
    Repeater {
        model: ["shade", "control"]
        delegate: Item {
            required property string modelData
            required property int index
            x: index === 0 ? 0 : parent.width * 0.62
            width: parent.width * 0.38; height: parent.height
            DragHandler {
                target: null; xAxis.enabled: false
                acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Stylus | PointerDevice.Mouse
                onTranslationChanged: root.pull(modelData, Math.max(0, translation.y) / 360, false)
                onActiveChanged: if (!active) root.pull(modelData, 0, true)
            }
        }
    }

    // 当前应用：图标 + 名字 + ▾，点开是窗口菜单（全屏 / 窗口 / 半屏 / 最小化 / 关闭）
    readonly property var front: WM.windows.find(w => w.active && !w.minimized) || null
    Pressable {
        id: appChip
        objectName: "appChip"
        visible: root.front !== null
        anchors { left: parent.left; leftMargin: 98; verticalCenter: parent.verticalCenter }
        width: Math.min(260, chipRow.width + 24); height: 34; radius: 17
        tip: "窗口菜单"
        onClicked: root.appMenu(appChip.x, root.height)
        Row {
            id: chipRow
            anchors.centerIn: parent; spacing: 7
            AppIcon { size: 18; name: root.front ? root.front.icon : ""; anchors.verticalCenter: parent.verticalCenter }
            Text { text: root.front ? root.front.appName : ""; color: Theme.text; font.family: Theme.font; font.pixelSize: 14
                   font.weight: Font.DemiBold; elide: Text.ElideRight; width: Math.min(implicitWidth, 190)
                   anchors.verticalCenter: parent.verticalCenter }
            Text { text: "▾"; color: Theme.textDim; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    Pressable {
        anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
        width: 76; height: 36; radius: 18
        tip: "通知（左上角下拉）"
        onClicked: root.openShade()
        Rectangle { visible: Notes.items.length > 0; anchors { right: parent.right; rightMargin: 6; top: parent.top; topMargin: 6 }
                    width: 8; height: 8; radius: 4; color: Theme.accent }
    }
    Text {
        anchors { left: parent.left; leftMargin: 28; verticalCenter: parent.verticalCenter }
        text: Qt.formatTime(root.now, "HH:mm")
        color: Theme.text; font.family: Theme.font; font.pixelSize: 16; font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
    }

    ComputeIsland {
        id: island
        anchors.horizontalCenter: parent.horizontalCenter
        y: 6
        z: 10
    }

    Pressable {
        anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
        width: rightRow.width + 24; height: 36
        tip: "控制中心（右上角下拉）"
        onClicked: root.openControl()
        Row {
            id: rightRow
            anchors.centerIn: parent
            spacing: 14
            StatusGlyphs { id: glyphs; anchors.verticalCenter: parent.verticalCenter }
            // 电池：圆角胶囊 + 填充
            Row {
                spacing: 6
                anchors.verticalCenter: parent.verticalCenter
                visible: Sys.battery >= 0
                Item {
                    width: 26; height: 13
                    anchors.verticalCenter: parent.verticalCenter
                    Rectangle { anchors.fill: parent; radius: 4; color: "transparent"; border.color: Theme.textDim; border.width: 1.2 }
                    Rectangle {
                        x: 2; y: 2; height: parent.height - 4; radius: 2
                        width: (parent.width - 4) * Math.max(0.04, Sys.battery / 100)
                        color: Sys.charging ? "#34d399" : Sys.battery <= 20 ? "#fb7185" : Theme.text
                    }
                    Rectangle { x: parent.width + 1; y: 4; width: 2; height: 5; radius: 1; color: Theme.textDim }
                }
                Text {
                    text: Sys.battery + "%" + (Sys.charging ? " ⚡" : "")
                    color: Sys.battery <= 20 && !Sys.charging ? "#fda4af" : Theme.text
                    font.family: Theme.font; font.pixelSize: 13
                    font.features: { "tnum": 1 }
                }
            }
        }
        Pressable {                      // 图标区：点开网络 / 蓝牙面板（别处仍是控制中心）
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
            width: glyphs.width + 22
            tip: "网络与蓝牙"
            onClicked: root.openNetwork()
        }
    }
}
