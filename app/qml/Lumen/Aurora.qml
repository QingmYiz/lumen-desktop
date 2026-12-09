import QtQuick
import QtQuick.Effects

// 壁纸层 + 磨砂源
// 壁纸着色器以 1/3 分辨率渲染进缓存纹理，每秒更新 15 次；
// 同一张小纹理再做一次高斯模糊，作为全局“磨砂源”供所有玻璃面板采样（一次模糊，处处复用）。
Item {
    id: root
    property real energy: 0
    property bool running: true
    property real time: 0
    readonly property alias frost: frostSrc
    readonly property bool noFrost: perfOff.indexOf("frost") >= 0     // 测试开关
    Component.onCompleted: if (!noFrost) Theme.frost = frostSrc

    Behavior on energy { NumberAnimation { duration: 1800; easing.type: Easing.InOutSine } }

    property real _t0: Date.now()
    Timer {
        interval: 66; repeat: true; running: root.running
        onTriggered: root.time = (Date.now() - root._t0) / 1000
    }

    Item {
        id: cache
        anchors.fill: parent
        layer.enabled: true
        layer.smooth: true
        // 低分辨率纹理（约 1/3），平滑放大；壁纸是低频的，看不出差别
        layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio / 3), Math.ceil(height * Screen.devicePixelRatio / 3))
        ShaderEffect {
            id: fx
            anchors.fill: parent
            property real time: root.time
            property real aspect: root.width / Math.max(1, root.height)
            property real energy: root.energy
            property color base: Theme.p.base
            property color c0: Theme.p.c[0]
            property color c1: Theme.p.c[1]
            property color c2: Theme.p.c[2]
            property color c3: Theme.p.c[3]
            property color c4: Theme.p.c[4]
            Behavior on base { ColorAnimation { duration: 4000 } }
            Behavior on c0 { ColorAnimation { duration: 4000 } }
            Behavior on c1 { ColorAnimation { duration: 4000 } }
            Behavior on c2 { ColorAnimation { duration: 4000 } }
            Behavior on c3 { ColorAnimation { duration: 4000 } }
            Behavior on c4 { ColorAnimation { duration: 4000 } }
            fragmentShader: "shaders/wallpaper.frag.qsb"
        }
    }

    // 磨砂源：模糊后的壁纸（不显示，只作为纹理）
    MultiEffect {
        id: blurred
        anchors.fill: parent
        source: cache
        visible: false
        enabled: !root.noFrost
        blurEnabled: true
        blur: 1.0
        blurMax: 40
        autoPaddingEnabled: false
        saturation: 0.25
        layer.enabled: true
        layer.textureSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio / 4), Math.ceil(height * Screen.devicePixelRatio / 4))
    }
    ShaderEffectSource {
        id: frostSrc
        sourceItem: root.noFrost ? null : blurred
        visible: false
        smooth: true
    }

    // （细颗粒层已去掉：3.5% 透明度几乎看不见，却每帧多一次全屏混合）
}
