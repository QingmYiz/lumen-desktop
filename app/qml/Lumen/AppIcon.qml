import QtQuick
import QtQuick.Effects

// 应用图标
// plate: true → 统一的圆角方形底板（平板系统那种整齐的图标形状），图标本体缩到 64% 居中
//   底板颜色取图标主色的浅色调，上亮下略深，带顶部高光和柔和投影
// glow: true  → 图标高度模糊后垫在下面当环境光
Item {
    id: root
    property string name: "application-x-executable"
    property int size: 48
    property bool glow: false
    property bool plate: false
    readonly property bool _glow: glow && perfOff.indexOf("glow") < 0
    property real glowOpacity: 0.55
    implicitWidth: size; implicitHeight: size

    readonly property color tone: plate ? Apps.iconColor(name) : "#888"
    // 浅色底：主色只留一点点，接近白，但每个应用略有色差
    readonly property color plateTop: Qt.tint("#ffffff", Qt.rgba(tone.r, tone.g, tone.b, 0.10))
    readonly property color plateBottom: Qt.tint("#eef0f6", Qt.rgba(tone.r, tone.g, tone.b, 0.22))

    // 投影：两层，近处实、远处虚
    Rectangle {
        visible: root.plate
        x: root.size * 0.04; y: root.size * 0.07
        width: root.size * 0.92; height: root.size * 0.92
        radius: root.size * 0.26
        color: Qt.rgba(0, 0, 0, 0.18)
    }
    Rectangle {
        visible: root.plate
        x: -root.size * 0.02; y: root.size * 0.08
        width: root.size * 1.04; height: root.size * 1.0
        radius: root.size * 0.3
        color: Qt.rgba(0, 0, 0, 0.08)
    }
    Rectangle {
        id: plateRect
        visible: root.plate
        anchors.fill: parent
        radius: root.size * 0.26
        gradient: Gradient {
            GradientStop { position: 0; color: root.plateTop }
            GradientStop { position: 1; color: root.plateBottom }
        }
        // 顶部内高光
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 1 }
            height: parent.height * 0.5; radius: parent.radius
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.rgba(1, 1, 1, 0.7) }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, 0) }
            }
        }
        border.width: 0.6; border.color: Qt.rgba(0, 0, 0, 0.06)
    }

    Image {
        id: halo
        visible: root._glow
        anchors.centerIn: parent
        width: root.size * 1.6; height: width
        source: img.source
        sourceSize: Qt.size(64, 64)
        opacity: root.glowOpacity
        layer.enabled: root._glow
        layer.effect: MultiEffect { blurEnabled: true; blur: 1.0; blurMax: 48; saturation: 0.4 }
    }
    Image {
        id: img
        anchors.centerIn: parent
        width: root.plate ? root.size * 0.64 : root.size
        height: width
        source: "image://icon/" + root.name
        sourceSize: Qt.size(root.size * 2, root.size * 2)
        asynchronous: true
        smooth: true; mipmap: true
    }
}
