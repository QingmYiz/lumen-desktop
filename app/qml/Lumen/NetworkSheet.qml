import QtQuick

// 网络与蓝牙面板：Wi-Fi 列表（点一下连接，加密网络弹密码框）、蓝牙已配对设备
Item {
    id: root
    objectName: "network"
    anchors.fill: parent
    property real progress: 0
    visible: progress > 0.001
    property bool isOpen: progress > 0.5
    property string tab: "wifi"
    property string pick: ""            // 正在输入密码的网络
    Behavior on progress { NumberAnimation { duration: Theme.med; easing.type: Easing.OutCubic } }
    property bool warm: false

    function open(t) { tab = t || "wifi"; pick = ""; progress = 1; Network.refresh(); Network.scan(); root.forceActiveFocus() }
    function close() { progress = 0; pick = ""; root.forceActiveFocus() }
    Keys.onEscapePressed: close()

    Rectangle { anchors.fill: parent; color: Theme.scrim; opacity: root.progress
                MouseArea { anchors.fill: parent; onClicked: root.close() } }

    Glass {
        id: card
        width: Math.min(parent.width - 40, 560)
        height: Math.min(parent.height - 140, 720)
        x: parent.width - width - 20
        y: 54 + (1 - root.progress) * -30
        opacity: root.progress
        radius: Theme.r3; tint: Theme.glassTintStrong; elevation: 2
        MouseArea { anchors.fill: parent }

        Row {
            id: tabs
            x: 22; y: 20; spacing: 8
            Repeater {
                model: [["wifi", "Wi-Fi"], ["bt", "蓝牙"]]
                delegate: Pressable {
                    required property var modelData
                    width: 96; height: 40; radius: 20
                    onClicked: { root.tab = modelData[0]; root.pick = "" }
                    Rectangle { anchors.fill: parent; radius: 20; color: root.tab === modelData[0] ? Theme.accent : Qt.rgba(1, 1, 1, 0.08) }
                    Text { anchors.centerIn: parent; text: modelData[1]; font.family: Theme.font; font.pixelSize: 15
                           color: root.tab === modelData[0] ? "#0b0f19" : Theme.text; font.weight: Font.DemiBold }
                }
            }
        }
        // 开关
        Pressable {
            anchors { right: parent.right; rightMargin: 22; verticalCenter: tabs.verticalCenter }
            width: 62; height: 34; radius: 17
            readonly property bool on: root.tab === "wifi" ? Network.wifiOn : Network.btOn
            onClicked: root.tab === "wifi" ? Network.setWifi(!on) : Network.setBluetooth(!on)
            Rectangle { anchors.fill: parent; radius: 17; color: parent.on ? Theme.accent : Qt.rgba(1, 1, 1, 0.16) }
            Rectangle { width: 26; height: 26; radius: 13; y: 4; x: parent.on ? 32 : 4; color: parent.on ? "#0b0f19" : "white"
                        Behavior on x { NumberAnimation { duration: Theme.fast } } }
        }
        Text {
            x: 24; y: 70; width: parent.width - 48; elide: Text.ElideRight
            text: Network.busy !== "" ? Network.busy
                : root.tab === "wifi" ? (Network.wifiOn ? (Network.ssid ? "已连接 " + Network.ssid : "未连接") : "Wi-Fi 已关闭")
                : (Network.btOn ? "蓝牙已开启" : "蓝牙已关闭")
            color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13
        }

        ListView {
            id: list
            anchors { left: parent.left; right: parent.right; top: parent.top; bottom: parent.bottom; topMargin: 98; bottomMargin: 16 }
            clip: true; spacing: 6; leftMargin: 18; rightMargin: 18
            model: root.tab === "wifi" ? (Network.wifiOn ? Network.networks : []) : (Network.btOn ? Network.btDevices : [])
            delegate: Item {
                id: row
                required property var modelData
                readonly property bool wifi: root.tab === "wifi"
                readonly property bool asking: wifi && root.pick === modelData.ssid
                width: list.width - 36
                height: asking ? 118 : 56
                Behavior on height { NumberAnimation { duration: Theme.fast } }
                Rectangle { anchors.fill: parent; radius: 18
                            color: (wifi ? modelData.active : modelData.connected) ? Qt.rgba(1, 1, 1, 0.13) : Qt.rgba(1, 1, 1, 0.06) }
                Pressable {
                    width: parent.width; height: 56; radius: 18
                    onClicked: {
                        if (!row.wifi) { Network.btToggle(row.modelData.mac, !row.modelData.connected); return }
                        if (row.modelData.active) return
                        if (row.modelData.secured && !row.modelData.known) { root.pick = row.modelData.ssid; pw.text = ""; pw.forceActiveFocus() }
                        else Network.connectWifi(row.modelData.ssid, "")
                    }
                    Item {                                       // 信号格 / 蓝牙点
                        x: 18; width: 22; height: 16; anchors.verticalCenter: parent.verticalCenter
                        Repeater {
                            model: row.wifi ? 4 : 0
                            delegate: Rectangle { required property int index
                                width: 4; radius: 1.5; height: 4 + index * 3; x: index * 6; y: 16 - height
                                color: row.modelData.signal >= index * 25 + 10 ? Theme.text : Qt.rgba(1, 1, 1, 0.25) }
                        }
                        Rectangle { visible: !row.wifi; width: 10; height: 10; radius: 5; anchors.centerIn: parent
                                    color: row.modelData.connected ? "#34d399" : Qt.rgba(1, 1, 1, 0.3) }
                    }
                    Text { x: 56; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 150; elide: Text.ElideRight
                           text: row.wifi ? row.modelData.ssid : row.modelData.name
                           color: Theme.text; font.family: Theme.font; font.pixelSize: 16 }
                    Text { anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
                           text: row.wifi ? (row.modelData.active ? "已连接" : row.modelData.secured ? (row.modelData.known ? "已保存" : "🔒") : "开放")
                                          : (row.modelData.connected ? "已连接" : "点按连接")
                           color: (row.wifi ? row.modelData.active : row.modelData.connected) ? Theme.accent : Theme.textFaint
                           font.family: Theme.font; font.pixelSize: 13 }
                }
                Row {                                            // 输入密码
                    visible: row.asking
                    x: 18; y: 62; width: parent.width - 36; spacing: 8
                    Rectangle {
                        width: parent.width - 96; height: 42; radius: 21
                        color: Qt.rgba(0, 0, 0, 0.25); border.width: 1; border.color: pw.activeFocus ? Theme.accent : Theme.stroke
                        TextInput {
                            id: pw
                            anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
                            verticalAlignment: TextInput.AlignVCenter; echoMode: TextInput.Password; clip: true
                            color: Theme.text; font.family: Theme.font; font.pixelSize: 15
                            inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhSensitiveData | Qt.ImhNoAutoUppercase
                            onAccepted: { Network.connectWifi(root.pick, text); root.pick = ""; text = "" }
                            Text { visible: !pw.text; anchors.verticalCenter: parent.verticalCenter; text: "Wi-Fi 密码"; color: Theme.textFaint; font: pw.font }
                        }
                    }
                    Pressable { width: 80; height: 42; radius: 21; onClicked: { Network.connectWifi(root.pick, pw.text); root.pick = ""; pw.text = "" }
                        Rectangle { anchors.fill: parent; radius: 21; color: Theme.accent }
                        Text { anchors.centerIn: parent; text: "连接"; color: "#0b0f19"; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold } }
                }
            }
            footer: Item {
                width: list.width - 36; height: 64
                Row {
                    anchors.centerIn: parent; spacing: 10
                    Pressable { visible: root.tab === "wifi"; width: 110; height: 40; radius: 20; onClicked: Network.scan()
                        Rectangle { anchors.fill: parent; radius: 20; color: Qt.rgba(1, 1, 1, 0.08) }
                        Text { anchors.centerIn: parent; text: "重新搜索"; color: Theme.text; font.family: Theme.font; font.pixelSize: 14 } }
                    Pressable { visible: root.tab === "wifi" && Network.ssid !== ""; width: 90; height: 40; radius: 20; onClicked: Network.disconnectWifi()
                        Rectangle { anchors.fill: parent; radius: 20; color: Qt.rgba(1, 1, 1, 0.08) }
                        Text { anchors.centerIn: parent; text: "断开"; color: Theme.text; font.family: Theme.font; font.pixelSize: 14 } }
                    Pressable { visible: root.tab === "wifi" && Network.ssid !== ""; width: 120; height: 40; radius: 20; onClicked: Network.forget(Network.ssid)
                        Rectangle { anchors.fill: parent; radius: 20; color: Qt.rgba(0.98, 0.44, 0.52, 0.2) }
                        Text { anchors.centerIn: parent; text: "忘记此网络"; color: "#fda4af"; font.family: Theme.font; font.pixelSize: 14 } }
                }
            }
        }
    }
}
