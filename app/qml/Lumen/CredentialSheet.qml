import QtQuick

// 填密钥 / 登录凭证的面板：替代原来的 KDE 系统对话框。
// 用法：ask({title, hint, label, steps, check, onSave}) ；输入框弹出屏幕键盘，也可以点“粘贴”。
Item {
    id: root
    objectName: "cred"
    anchors.fill: parent
    visible: opacity > 0.01
    opacity: 0
    Behavior on opacity { NumberAnimation { duration: Theme.med; easing.type: Easing.OutCubic } }

    property var spec: ({})
    property string error: ""
    property string consoleUrl: ""
    signal saved(string kind, string value)

    function ask(s) { spec = s; error = ""; field.text = ""; opacity = 1; field.forceActiveFocus() }
    function close() { opacity = 0; field.focus = false; field.text = "" }
    function submit() {
        const v = field.text.replace(/\s+/g, "")
        if (!v) { error = "还没有输入内容"; return }
        if (spec.pattern && !new RegExp(spec.pattern).test(v)) { error = spec.patternError || "格式不对，请检查是否复制完整"; return }
        saved(spec.kind, v)
        close()
    }

    MouseArea { anchors.fill: parent; onClicked: root.close() }
    Rectangle { anchors.fill: parent; color: Theme.scrim }

    Glass {
        id: card
        width: Math.min(parent.width - 60, 640)
        height: col.height + 48
        anchors.horizontalCenter: parent.horizontalCenter
        y: 70
        radius: Theme.r3; tint: Theme.glassTintStrong; elevation: 2
        MouseArea { anchors.fill: parent }        // 点卡片本身不关闭
        Column {
            id: col
            x: 24; y: 24; width: parent.width - 48; spacing: 14
            Text { text: root.spec.title || ""; color: Theme.text; font.family: Theme.font; font.pixelSize: 22; font.weight: Font.DemiBold }
            Text { width: parent.width; wrapMode: Text.Wrap; visible: text !== ""; text: root.spec.hint || ""
                   color: Theme.textDim; font.family: Theme.font; font.pixelSize: 14; lineHeight: 1.25 }
            Column {
                spacing: 4; visible: (root.spec.steps || []).length > 0
                Repeater {
                    model: root.spec.steps || []
                    delegate: Text { required property string modelData; required property int index
                                     text: (index + 1) + ".  " + modelData; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 13 }
                }
            }
            Rectangle {
                width: parent.width; height: 52; radius: 26
                color: Qt.rgba(1, 1, 1, 0.08); border.width: 1; border.color: field.activeFocus ? Theme.accent : Theme.stroke
                TextInput {
                    id: field
                    anchors { fill: parent; leftMargin: 20; rightMargin: 96 }
                    verticalAlignment: TextInput.AlignVCenter
                    echoMode: reveal.checked ? TextInput.Normal : TextInput.Password
                    color: Theme.text; font.family: Theme.font; font.pixelSize: 16; clip: true
                    selectByMouse: true; inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhSensitiveData | Qt.ImhNoAutoUppercase
                    onAccepted: root.submit()
                    Keys.onEscapePressed: root.close()
                    Text { visible: !field.text && !field.activeFocus; anchors.verticalCenter: parent.verticalCenter
                           text: root.spec.label || "粘贴到这里"; color: Theme.textFaint; font: field.font }
                }
                Row {
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 6
                    Pressable { width: 40; height: 34; radius: 17; tip: "粘贴"; onClicked: { field.forceActiveFocus(); field.paste() }
                        Text { anchors.centerIn: parent; text: "粘贴"; color: Theme.accent; font.family: Theme.font; font.pixelSize: 13 } }
                    Pressable { id: reveal; property bool checked: false; width: 34; height: 34; radius: 17; tip: "显示 / 隐藏"; onClicked: checked = !checked
                        Text { anchors.centerIn: parent; text: reveal.checked ? "隐" : "显"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 13 } }
                }
            }
            Text { visible: root.error !== ""; width: parent.width; wrapMode: Text.Wrap; text: root.error
                   color: "#fda4af"; font.family: Theme.font; font.pixelSize: 13 }
            Row {
                spacing: 10; anchors.right: parent.right
                Pressable { visible: !!root.spec.url; width: 150; height: 46; radius: 23; onClicked: Sys.open(root.spec.url)
                    Rectangle { anchors.fill: parent; radius: 23; color: Qt.rgba(1, 1, 1, 0.08) }
                    Text { anchors.centerIn: parent; text: root.spec.urlLabel || "打开网页"; color: Theme.text; font.family: Theme.font; font.pixelSize: 14 } }
                Pressable { width: 90; height: 46; radius: 23; onClicked: root.close()
                    Rectangle { anchors.fill: parent; radius: 23; color: Qt.rgba(1, 1, 1, 0.08) }
                    Text { anchors.centerIn: parent; text: "取消"; color: Theme.text; font.family: Theme.font; font.pixelSize: 14 } }
                Pressable { width: 110; height: 46; radius: 23; onClicked: root.submit()
                    Rectangle { anchors.fill: parent; radius: 23; color: Theme.accent }
                    Text { anchors.centerIn: parent; text: "保存"; color: "#0b0f19"; font.family: Theme.font; font.pixelSize: 15; font.weight: Font.DemiBold } }
            }
        }
    }
}
