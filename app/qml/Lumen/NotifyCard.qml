import QtQuick

// 通知卡片：右滑清除（手指跟随 + 弹簧回位），点按展开正文
Item {
    id: root
    objectName: "notifyCard"
    property var n
    signal dismiss()
    width: 520
    height: expanded ? Math.max(84, col.implicitHeight + 30) : 84
    property bool expanded: false
    Behavior on height { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    property real dx: 0
    Behavior on dx { enabled: !drag.active; NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
    transform: Translate { x: root.dx }
    opacity: 1 - Math.max(0, root.dx) / 420

    Glass {
        anchors.fill: parent
        radius: Theme.r2
        tint: Qt.rgba(1, 1, 1, 0.08)
        elevation: 0.5
        AppIcon { x: 18; y: 20; size: 40; name: root.n ? root.n.icon : "" }
        Column {
            id: col
            anchors { left: parent.left; leftMargin: 72; right: parent.right; rightMargin: 18; top: parent.top; topMargin: 15 }
            spacing: 3
            Row {
                spacing: 8
                Text { text: root.n ? root.n.app : ""; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
                Text { text: root.n ? root.n.time : ""; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            }
            Text { width: parent.width; text: root.n ? root.n.summary : ""; elide: Text.ElideRight
                   color: Theme.text; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.Medium }
            Text { width: parent.width; visible: text !== ""; text: root.n ? root.n.body : ""
                   textFormat: Text.StyledText
                   wrapMode: Text.Wrap; maximumLineCount: root.expanded ? 12 : 1; elide: Text.ElideRight
                   color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 }
        }
    }

    Pressable { anchors.fill: parent; pressScale: 0.98; onClicked: root.expanded = !root.expanded }

    DragHandler {
        id: drag
        target: null; yAxis.enabled: false
        onTranslationChanged: root.dx = Math.max(-30, translation.x)
        onActiveChanged: if (!active) { if (root.dx > 140) away.start(); else root.dx = 0 }
    }
    SequentialAnimation {
        id: away
        NumberAnimation { target: root; property: "dx"; to: 640; duration: 220; easing.type: Easing.InCubic }
        ScriptAction { script: root.dismiss() }
    }
}
