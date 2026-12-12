import QtQuick

// 状态栏小图标（自己画，不依赖图标主题）：Wi-Fi 四格、蓝牙符文、VPN 钥匙点
Row {
    id: root
    spacing: 12
    property color ink: Theme.text
    property color dim: Qt.rgba(1, 1, 1, 0.28)

    Item {                                   // Wi-Fi：四格信号；关闭 / 未连接时画斜杠
        id: wifi
        width: 22; height: 16
        anchors.verticalCenter: parent.verticalCenter
        Repeater {
            model: 4
            delegate: Rectangle {
                required property int index
                width: 4; radius: 1.5
                height: 4 + index * 3
                x: index * 6; y: wifi.height - height
                color: Network.wifiOn && index < Network.bars ? root.ink : root.dim
            }
        }
        Rectangle {
            visible: !Network.wifiOn || (!Network.online && Network.bars === 0)
            width: 24; height: 1.6; radius: 1
            rotation: -38; anchors.centerIn: parent
            color: "#fb7185"
        }
    }

    Canvas {                                 // 蓝牙
        visible: Network.btOn
        width: 12; height: 18
        anchors.verticalCenter: parent.verticalCenter
        property bool linked: Network.btDevices.some(d => d.connected)
        onLinkedChanged: requestPaint()
        onPaint: {
            const c = getContext("2d"); c.reset()
            c.strokeStyle = linked ? Theme.accent : Theme.text; c.lineWidth = 1.7; c.lineJoin = "round"; c.lineCap = "round"
            c.beginPath()
            c.moveTo(1.5, 5.5); c.lineTo(10.5, 12.5); c.lineTo(6, 17); c.lineTo(6, 1); c.lineTo(10.5, 5.5); c.lineTo(1.5, 12.5)
            c.stroke()
        }
    }

    Rectangle {                              // VPN / 代理在线
        visible: Network.vpn
        width: 7; height: 7; radius: 3.5
        anchors.verticalCenter: parent.verticalCenter
        color: "#34d399"
    }

    AppIcon {                                // 音量
        size: 18
        anchors.verticalCenter: parent.verticalCenter
        name: Sys.muted || Sys.volume === 0 ? "audio-volume-muted" : Sys.volume < 0.4 ? "audio-volume-low" : "audio-volume-high"
        visible: Sys.volume >= 0
    }
}
