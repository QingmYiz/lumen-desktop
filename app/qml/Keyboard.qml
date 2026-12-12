import QtQuick
import QtQuick.VirtualKeyboard
import QtQuick.VirtualKeyboard.Settings

// 屏幕键盘（中英文）。应用或桌面里的输入框获得焦点时从底部升起；接了实体键盘就不弹（和 GNOME 一样）。
Item {
    id: root
    property real takes: 0                 // 键盘占掉的高度：窗口区域据此让位
    readonly property bool up: panel.active && !Input.hasKeyboard
    onUpChanged: Qt.callLater(() => root.takes = root.up ? panel.height : 0)
    InputPanel {
        id: panel
        objectName: "osk"
        width: Math.min(parent.width, 1100)
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.up ? parent.height - height : parent.height
        visible: y < parent.height
        Behavior on y { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    }
    Component.onCompleted: VirtualKeyboardSettings.activeLocales = ["en_US", "zh_CN"]
}
