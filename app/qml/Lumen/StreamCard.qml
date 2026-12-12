import QtQuick

// 窗口卡片 v2：图标主色的渐变磨砂卡（Material You 式取色）
// 触屏：点按切换、上滑关闭（手指跟随 + 弹簧回位）
// 鼠标：悬停上浮 + 右上角关闭按钮、右键菜单；键盘：被选中时显示焦点环
Item {
    id: root
    objectName: "streamCard"
    property var win
    property bool current: false
    property Item preview: null           // 窗口的实时画面（AppLayer 里的窗口项）；没有时显示大图标
    readonly property bool hasPreview: preview !== null && win && !win.minimized
    signal activate()
    signal close()
    width: 270; height: 380

    readonly property color tone: win ? Apps.iconColor(win.icon) : "#6b7280"
    property real dragY: 0
    readonly property real lift: Math.min(0, dragY)
    Behavior on dragY { enabled: !drag.active; NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    transform: Translate { y: root.lift - (press.hovered ? 6 : 0); Behavior on y { enabled: !drag.active; NumberAnimation { duration: 420; easing.type: Easing.OutQuint } } }
    opacity: 1 + root.lift / 380

    // 焦点环（键盘导航）
    Rectangle {
        anchors.fill: card; anchors.margins: -5
        radius: Theme.r3 + 5
        color: "transparent"
        border.width: 2; border.color: Theme.accent
        opacity: root.current ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
    }

    Glass {
        id: card
        anchors.fill: parent
        radius: Theme.r3
        tint: Qt.rgba(root.tone.r * 0.35, root.tone.g * 0.35, root.tone.b * 0.35, 0.42)
        elevation: 1 + Math.min(1, -root.lift / 120) + (press.hovered ? 0.5 : 0)

        // 主色光晕：从上方洒下
        Rectangle {
            anchors.fill: parent
            radius: Theme.r3
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(root.tone.r, root.tone.g, root.tone.b, 0.55) }
                GradientStop { position: 0.55; color: Qt.rgba(root.tone.r, root.tone.g, root.tone.b, 0.10) }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }
        // 实时缩略图：按窗口比例放进卡片上部
        Item {
            id: shotBox
            visible: root.hasPreview
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16; topMargin: 52 }
            height: parent.height - 52 - 92
            readonly property real pw: root.preview ? Math.max(1, root.preview.width) : 1
            readonly property real ph: root.preview ? Math.max(1, root.preview.height) : 1
            readonly property real k: Math.min(width / pw, height / ph)
            Rectangle {
                anchors.centerIn: parent
                width: shotBox.pw * shotBox.k; height: shotBox.ph * shotBox.k
                radius: 10; color: "#10121c"; clip: true
                border.color: Qt.rgba(1, 1, 1, 0.10)
                ShaderEffectSource {
                    anchors.fill: parent
                    sourceItem: root.hasPreview ? root.preview : null
                    live: true; hideSource: false; smooth: true
                }
            }
        }
        AppIcon {
            visible: !root.hasPreview
            anchors.horizontalCenter: parent.horizontalCenter
            y: 76
            size: 96
            name: root.win ? root.win.icon : ""
            glow: true; glowOpacity: 0.55
        }
        Column {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 24 }
            spacing: 6
            Row {
                width: parent.width; spacing: 10
                AppIcon { visible: root.hasPreview; size: 26; name: root.win ? root.win.icon : ""; anchors.verticalCenter: parent.verticalCenter }
                Text { width: parent.width - (root.hasPreview ? 36 : 0); text: root.win ? root.win.appName : ""; elide: Text.ElideRight
                       anchors.verticalCenter: parent.verticalCenter
                       color: Theme.text; font.family: Theme.font; font.pixelSize: 20; font.weight: Font.DemiBold }
            }
            Text { width: parent.width; text: root.win ? root.win.caption : ""; elide: Text.ElideRight; maximumLineCount: root.hasPreview ? 1 : 2; wrapMode: Text.Wrap
                   color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13; lineHeight: 1.15 }
        }
        // 当前活动窗口标记
        Rectangle {
            visible: root.win && root.win.active
            anchors { left: parent.left; top: parent.top; margins: 20 }
            width: activeLbl.implicitWidth + 18; height: 24; radius: 12
            color: Qt.rgba(1, 1, 1, 0.16)
            Text { id: activeLbl; anchors.centerIn: parent; text: "当前"; color: Theme.text; font.family: Theme.font; font.pixelSize: 11 }
        }
    }

    // 上滑提示
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height + 12 - root.lift * 0.2
        text: root.lift < -110 ? "松手关闭" : "上滑关闭"
        opacity: Math.min(1, -root.lift / 80)
        color: root.lift < -110 ? "#fda4af" : Theme.textFaint
        font.family: Theme.font; font.pixelSize: 13
    }

    Pressable {
        id: press
        anchors.fill: parent
        radius: Theme.r3
        pressScale: 0.97
        tip: root.win ? root.win.caption : ""
        onClicked: root.activate()
        onLongPressed: openMenu(width / 2, height / 3)
        onRightClicked: (x, y) => root.openMenuAt(x, y)
        function openMenu(x, y) { const p = mapToItem(null, x, y); root.openMenuAt(p.x, p.y) }
    }
    function openMenuAt(x, y) {
        Theme.menu(x, y, [
            { label: "切换到此窗口", icon: "go-jump", act: "activate", payload: win.id, key: "Enter" },
            { label: "分屏（放左边）", icon: "view-split-left-right", act: "split", payload: win.id },
            { label: "小窗", icon: "window-duplicate", act: "float", payload: win.id },
            { label: "全屏", icon: "view-fullscreen", act: "maxwin", payload: win.id },
            { label: "最小化", icon: "window-minimize", act: "minwin", payload: win.id },
            { label: "关闭窗口", icon: "window-close", act: "closewin", payload: win.id, danger: true, key: "Del" }
        ])
    }

    // 鼠标悬停时出现的关闭按钮
    Pressable {
        anchors { right: parent.right; top: parent.top; margins: 14 }
        width: 34; height: 34; radius: 17
        opacity: press.hovered || hovered ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
        tip: "关闭"
        onClicked: flyAway.start()
        Rectangle { anchors.fill: parent; radius: 17; color: Qt.rgba(0, 0, 0, 0.35); border.color: Theme.stroke }
        Text { anchors.centerIn: parent; text: "✕"; color: Theme.text; font.pixelSize: 14 }
    }

    DragHandler {
        id: drag
        target: null
        acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Stylus | PointerDevice.Mouse
        yAxis.enabled: true; xAxis.enabled: false
        onTranslationChanged: root.dragY = Math.min(40, translation.y)
        onActiveChanged: if (!active) { if (root.dragY < -110) flyAway.start(); else root.dragY = 0 }
    }
    SequentialAnimation {
        id: flyAway
        NumberAnimation { target: root; property: "dragY"; to: -720; duration: 260; easing.type: Easing.InCubic }
        ScriptAction { script: root.close() }
    }
}
