import QtQuick

// 小数据卡：标题 + 大数字 + 副标题 + 波形（可选）
Pressable {
    id: root
    property string title
    property string value
    property string unit
    property string sub
    property var history: []
    property color tone: Theme.accent
    radius: Theme.r2
    pressScale: 0.97
    Glass { anchors.fill: parent; radius: Theme.r2; elevation: 0.8 }
    Sparkline {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 2 }
        height: parent.height * 0.48
        values: root.history
        color: root.tone
        visible: root.history.length > 1
        opacity: 0.85
    }
    Column {
        x: 16; y: 12
        spacing: 0
        Text { text: root.title; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 12; font.weight: Font.Medium }
        Row {
            spacing: 3
            Text { text: root.value; color: Theme.text; font.family: Theme.font; font.pixelSize: 30; font.weight: Font.Light; font.features: { "tnum": 1 } }
            Text { text: root.unit; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 14; anchors.baseline: parent.children[0].baseline }
        }
        Text { text: root.sub; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 11 }
    }
}
