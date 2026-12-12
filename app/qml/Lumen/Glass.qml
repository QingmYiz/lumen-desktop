import QtQuick

// 磨砂玻璃面板 v2：真实背景模糊（采样全局磨砂源）+ 抗锯齿圆角 + 边缘高光 + 柔和投影
Item {
    id: root
    property real radius: Theme.r2
    property color tint: Theme.glassTint
    property real saturation: 1.35
    property real edge: 0.16
    property bool shadow: true
    property real elevation: 1
    // 不透明：完全盖住下面的内容时设为 true，渲染器会跳过被挡住的部分（整屏背景时能省一半 GPU）
    property bool solid: false
    // 磨砂程度：1 = 真磨砂；0 = 纯色深色底（动画过程中用，GPU 便宜很多）。切换时 180ms 淡入
    property bool frosted: true
    property real frostK: frosted ? 1 : 0
    Behavior on frostK { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    readonly property color liteColor: Qt.rgba(0.11 * (1 - tint.a) + tint.r * tint.a, 0.12 * (1 - tint.a) + tint.g * tint.a,
                                               0.19 * (1 - tint.a) + tint.b * tint.a, 1)
    default property alias content: inner.data

    // 投影：预烘焙的九宫格图（几乎零开销；以前每块玻璃每帧做一次全尺寸高斯模糊）
    BorderImage {
        visible: root.shadow && root.width > 0
        source: "shadow.png"
        border { left: 96; right: 96; top: 96; bottom: 96 }
        x: -56; width: root.width + 112
        y: -56 + 6 + 8 * root.elevation; height: root.height + 112
        opacity: 0.30 + 0.16 * root.elevation
        smooth: true
    }

    Rectangle {          // 纯色底（动画中代替磨砂）
        anchors.fill: parent
        visible: root.frostK < 0.999 || Theme.frost === null
        radius: root.radius
        color: root.liteColor
        border.width: root.edge > 0 ? 1 : 0
        border.color: Qt.rgba(1, 1, 1, root.edge * 0.6)
    }
    ShaderEffect {
        anchors.fill: parent
        visible: Theme.frost !== null && root.frostK > 0.001
        opacity: root.frostK
        blending: !root.solid
        property var frost: Theme.frost
        property size viewport: Qt.size(Theme.stage.width * Screen.devicePixelRatio, Theme.stage.height * Screen.devicePixelRatio)
        property size itemSize: Qt.size(width, height)
        property real radius: root.radius
        property real flipY: Theme.flipY
        property color tint: root.tint
        property real sat: root.saturation
        property real edge: root.edge
        property real dpr: Screen.devicePixelRatio
        fragmentShader: "shaders/glass.frag.qsb"
    }

    Item { id: inner; anchors.fill: parent }
}
