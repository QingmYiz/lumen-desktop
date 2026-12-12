import QtQuick
import QtWayland.Compositor

// 窗口概览（GNOME 的“活动”、macOS 的调度中心）：所有窗口的实时缩略图铺开，点一个就切过去。
// 打开：单按 Super、鼠标碰左上角、Super+Tab、Dock 的多任务按钮。直接打字 = 搜索。
// 缩略图：点按切换，中键或右上角 ✕ 关闭；最小化的窗口半透明显示，点了会恢复。
Item {
    id: root
    property real progress: 0
    readonly property bool isOpen: progress > 0.5
    property var itemOf: function (wid) { return null }      // wid → 窗口项（AppLayer 提供），缩略图直接取它的画面
    property real bottomReserve: 120
    signal search(string text)
    signal showApps()
    visible: progress > 0.005
    enabled: progress > 0.5
    Behavior on progress { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

    function open() { sel = Math.min(1, wins.length - 1); progress = 1; forceActiveFocus() }
    function close() { progress = 0; focus = false }
    function toggle() { isOpen ? close() : open() }
    function pick(w) { WM.activate(w.id); close() }

    // 最近用过的在前（和 Alt+Tab 同序）
    readonly property var wins: WM.windows.filter(w => w.mode !== "dialog").slice().sort((a, b) => b.z - a.z)
    property int sel: 0

    Keys.onEscapePressed: close()
    Keys.onLeftPressed: sel = Math.max(0, sel - 1)
    Keys.onRightPressed: sel = Math.min(wins.length - 1, sel + 1)
    Keys.onReturnPressed: if (wins[sel]) pick(wins[sel])
    Keys.onDeletePressed: if (wins[sel]) WM.close(wins[sel].id)
    Keys.onPressed: (e) => {
        if (e.text && e.text.trim() !== "" && !(e.modifiers & Qt.ControlModifier)) { const t = e.text; close(); root.search(t); e.accepted = true }
    }

    // 背景：压暗，聚焦在窗口上
    Rectangle { anchors.fill: parent; color: "#0b0e1a"; opacity: 0.55 * root.progress }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true }

    // 顶部搜索
    Pressable {
        id: searchPill
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 64 }
        width: 420; height: 46; radius: 23
        opacity: root.progress
        tip: "应用、文件、算式、AI…（直接打字也行）"
        onClicked: { root.close(); root.search("") }
        Rectangle { anchors.fill: parent; radius: 23; color: Qt.rgba(1, 1, 1, 0.10); border.color: Theme.stroke }
        Text { anchors.centerIn: parent; text: "输入以搜索"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 15 }
    }

    // 缩略图网格：选一个列数，使缩略图最大
    Item {
        id: field
        anchors { left: parent.left; right: parent.right; top: searchPill.bottom; topMargin: 28; bottom: parent.bottom; bottomMargin: root.bottomReserve }
        anchors.leftMargin: 48; anchors.rightMargin: 48
        readonly property int n: root.wins.length
        readonly property int cols: {
            let best = 1, bestS = 0
            for (let c = 1; c <= Math.max(1, n); c++) {
                const r = Math.ceil(n / c), cw = width / c, ch = height / r
                const s = Math.min(cw / 16, ch / 10)
                if (s > bestS) { bestS = s; best = c }
            }
            return best
        }
        readonly property int rows: Math.max(1, Math.ceil(n / cols))
        readonly property real cw: width / cols
        readonly property real ch: height / rows

        Text {
            visible: field.n === 0
            anchors.centerIn: parent
            text: "没有打开的窗口"
            color: Theme.textDim; font.family: Theme.font; font.pixelSize: 18
            opacity: root.progress
        }

        Repeater {
            model: root.wins
            delegate: Item {
                id: cell
                required property var modelData
                required property int index
                readonly property int row: Math.floor(index / field.cols)
                // 最后一行居中
                readonly property int inRow: row === field.rows - 1 ? field.n - row * field.cols : field.cols
                readonly property real rowOffset: (field.cols - inRow) * field.cw / 2
                readonly property var g: modelData.geo
                readonly property real gw: Math.max(1, g[2])
                readonly property real gh: Math.max(1, g[3])
                readonly property real k: Math.min((field.cw - 36) / gw, (field.ch - 56) / gh, 1)
                width: gw * k; height: gh * k
                // 从窗口原来的位置飞到格子里
                readonly property real tx: rowOffset + (index % field.cols) * field.cw + (field.cw - width) / 2
                readonly property real ty: row * field.ch + (field.ch - 30 - height) / 2
                readonly property point from: field.mapFromItem(root, g[0], g[1])
                x: from.x + (tx - from.x) * root.progress
                y: from.y + (ty - from.y) * root.progress
                scale: 1 + (1 / k - 1) * (1 - root.progress) * (modelData.minimized ? 0 : 1)
                transformOrigin: Item.TopLeft
                opacity: modelData.minimized ? 0.55 * root.progress : 1
                readonly property bool hot: hov.hovered || (root.sel === index && root.activeFocus)

                Rectangle {
                    anchors { fill: parent; margins: -5 }
                    radius: 12; color: "transparent"
                    border.width: 3; border.color: Theme.accent
                    visible: cell.hot && root.progress > 0.9
                }
                Rectangle { anchors.fill: parent; radius: 8; color: "#10121c"; clip: true
                    // 实时画面：连同子表面、标题栏一起（Firefox 等多表面应用也完整）
                    ShaderEffectSource {
                        anchors.fill: parent
                        visible: !cell.modelData.minimized
                        sourceItem: root.visible ? root.itemOf(cell.modelData.id) : null
                        live: true; hideSource: false; smooth: true
                    }
                    AppIcon { anchors.centerIn: parent; visible: cell.modelData.minimized; size: Math.min(96, parent.height * 0.5); plate: true; name: cell.modelData.icon }
                }
                Row {
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.bottom; topMargin: 10 }
                    spacing: 7; opacity: root.progress
                    AppIcon { size: 20; name: cell.modelData.icon; anchors.verticalCenter: parent.verticalCenter }
                    Text { text: cell.modelData.caption || cell.modelData.appName; color: Theme.text; elide: Text.ElideRight
                           width: Math.min(implicitWidth, Math.max(60, cell.width - 30)); font.family: Theme.font; font.pixelSize: 13
                           anchors.verticalCenter: parent.verticalCenter }
                }
                HoverHandler { id: hov; onHoveredChanged: if (hovered) root.sel = cell.index }
                TapHandler { acceptedButtons: Qt.LeftButton; onTapped: root.pick(cell.modelData) }
                TapHandler { acceptedButtons: Qt.MiddleButton; onTapped: WM.close(cell.modelData.id) }
                Rectangle {                     // 关闭
                    visible: (cell.hot || !Input.hasPointer) && root.progress > 0.9
                    anchors { right: parent.right; top: parent.top; margins: -14 }
                    width: 30; height: 30; radius: 15
                    color: xm.containsMouse ? "#e11d48" : "#2a2f45"; border.color: Qt.rgba(1, 1, 1, 0.3)
                    Text { anchors.centerIn: parent; text: "✕"; color: "white"; font.pixelSize: 13 }
                    MouseArea { id: xm; anchors { fill: parent; margins: -6 } hoverEnabled: true; onClicked: WM.close(cell.modelData.id) }
                }
            }
        }
    }
}
