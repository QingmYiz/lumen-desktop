import QtQuick

// Alt+Tab：按住 Alt，Tab 往后、Shift+Tab 往前，松开 Alt 切过去（Windows / GNOME 同款）。
// 顺序是最近使用；第一次按 Tab 就停在“上一个窗口”，所以快速 Alt+Tab 就是来回切两个窗口。
Item {
    id: root
    anchors.fill: parent
    property bool active: false
    property int sel: 0
    property var wins: []
    visible: active && wins.length > 0

    function handle(cmd) {
        if (cmd === "start") { wins = WM.windows.filter(w => w.mode !== "dialog").slice().sort((a, b) => b.z - a.z); sel = 0; active = wins.length > 0 }
        else if (!active) return
        else if (cmd === "next") sel = (sel + 1) % wins.length
        else if (cmd === "prev") sel = (sel - 1 + wins.length) % wins.length
        else if (cmd === "commit") { const w = wins[sel]; active = false; if (w) WM.activate(w.id) }
        else if (cmd === "cancel") active = false
    }

    Glass {
        id: panel
        anchors.centerIn: parent
        width: Math.min(parent.width - 80, row.width + 40); height: 196
        radius: 26; tint: Theme.glassTintStrong; elevation: 2
        clip: true
        Row {
            id: row
            anchors.verticalCenter: parent.verticalCenter
            // 太多就以选中项为中心滚动
            x: Math.min(20, Math.max(panel.width - width - 20, panel.width / 2 - (root.sel + 0.5) * 136))
            spacing: 8
            Repeater {
                model: root.wins
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: 128; height: 156; radius: 18
                    color: index === root.sel ? Qt.rgba(1, 1, 1, 0.16) : "transparent"
                    border.width: index === root.sel ? 2 : 0; border.color: Theme.accent
                    AppIcon { anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 18 } size: 72; plate: true; name: modelData.icon }
                    Text {
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 16; margins: 8 }
                        horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight; maximumLineCount: 2; wrapMode: Text.Wrap
                        text: modelData.caption || modelData.appName
                        color: Theme.text; font.family: Theme.font; font.pixelSize: 12
                        opacity: modelData.minimized ? 0.6 : 1
                    }
                    TapHandler { onTapped: { root.sel = index; root.handle("commit") } }
                }
            }
        }
    }
}
