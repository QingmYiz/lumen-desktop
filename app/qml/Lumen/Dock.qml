import QtQuick

// Dock：全部应用按钮 | 习惯预测 + 运行中的应用（运行指示点）| 搜索框
// 鼠标：悬停放大 + 提示、右键菜单；触屏：点按、长按菜单；从 Dock 上滑拉起应用抽屉
Item {
    id: root
    signal openSearch()
    signal openApps()
    signal drawer(real progress, bool released)
    signal launch(string appId)
    signal recents()
    height: 84
    width: row.width + 24

    property var predicted: Apps.predicted(7)
    function refresh() { predicted = Apps.predicted(7) }

    // 运行中、但不在预测里的应用也放进 Dock（按图标去重）
    readonly property var items: {
        const base = Apps.hasPins ? Apps.pinned : predicted
        const out = base.map(a => ({ id: a.id, name: a.name, icon: a.icon }))
        for (const w of WM.windows) {
            if (!out.some(a => a.icon === w.icon)) out.push({ id: "", name: w.appName, icon: w.icon })
        }
        // 屏幕放不下：先去掉没在运行的预测项，运行中的应用永远留着
        let extra = out.length - fit
        for (let i = out.length - 1; i >= 0 && extra > 0; i--) {
            if (!WM.windows.some(w => w.icon === out[i].icon)) { out.splice(i, 1); extra-- }
        }
        return out
    }
    readonly property bool compact: (parent ? parent.width : 1440) < 1100      // 窄屏：搜索框收成图标
    readonly property int fit: Math.max(3, Math.floor(((parent ? parent.width : 1440) - 64 * 2 - (compact ? 70 : 300) - 90) / 70))
    function windowsOf(icon) { return WM.windows.filter(w => w.icon === icon) }

    Glass { anchors.fill: parent; radius: 30; tint: Theme.glassTint; elevation: 1.4 }

    Row {
        id: row
        x: 12; anchors.verticalCenter: parent.verticalCenter
        spacing: 6

        // 全部应用
        Pressable {
            width: 64; height: 64; radius: 20
            tip: "全部应用（上滑 Dock 也可以）"
            onClicked: root.openApps()
            Grid {
                anchors.centerIn: parent; columns: 3; spacing: 5
                Repeater { model: 9; Rectangle { width: 7; height: 7; radius: 3.5; color: Theme.text; opacity: 0.85 } }
            }
        }
        Pressable {
            width: 64; height: 64; radius: 20
            tip: "多任务（Ctrl Tab · Dock 上滑停住）"
            onClicked: root.recents()
            Grid {
                anchors.centerIn: parent; columns: 2; spacing: 5
                Repeater { model: 4; Rectangle { width: 12; height: 16; radius: 4; color: "transparent"; border.color: Theme.text; border.width: 2; opacity: 0.85 } }
            }
        }
        Rectangle { width: 1; height: 40; anchors.verticalCenter: parent.verticalCenter; color: Theme.stroke }

        Repeater {
            model: root.items
            delegate: Pressable {
                id: cell
                required property var modelData
                readonly property var wins: root.windowsOf(modelData.icon)
                width: 64; height: 72; radius: 20
                hoverFx: false
                tip: modelData.name + (wins.length ? "（" + wins.length + " 个窗口）" : "")
                onClicked: {
                    if (wins.length) { WM.activate(wins[0].id) }
                    else if (modelData.id) root.launch(modelData.id)
                }
                onLongPressed: openMenu()
                onRightClicked: (x, y) => openMenu(x, y)
                function openMenu(x, y) {
                    const p = mapToItem(null, width / 2, 0)
                    const items = []
                    if (wins.length) items.push({ label: "切换到窗口", icon: "go-jump", act: "activate", payload: wins[0].id })
                    if (modelData.id) items.push({ label: wins.length ? "打开新窗口" : "打开", icon: "window-new", act: "launch", payload: modelData.id })
                    if (modelData.id) items.push(Apps.isPinned(modelData.id) || !Apps.hasPins
                        ? { label: "从 Dock 移除", icon: "list-remove", act: "unpin", payload: modelData.id }
                        : { label: "固定到 Dock", icon: "pin", act: "pin", payload: modelData.id })
                    if (wins.length) items.push({ label: "小窗", icon: "window-duplicate", act: "float", payload: wins[0].id })
                    for (const w of wins) items.push({ label: "关闭：" + w.caption.slice(0, 14), icon: "window-close", act: "closewin", payload: w.id, danger: true })
                    Theme.menu(x !== undefined ? x : p.x - 110, (y !== undefined ? y : p.y) - 12 - 44 * items.length, items)
                }
                AppIcon {
                    id: ic
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 8
                    size: 52; plate: true
                    name: cell.modelData.icon
                    // 悬停放大（macOS Dock 式），以底部为原点
                    transformOrigin: Item.Bottom
                    scale: cell.hovered ? 1.22 : 1
                    Behavior on scale { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }
                }
                // 运行指示点
                Rectangle {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 2 }
                    width: cell.wins.length > 1 ? 14 : 5; height: 5; radius: 2.5
                    color: Theme.text
                    opacity: cell.wins.length ? 0.9 : 0
                    Behavior on width { NumberAnimation { duration: Theme.med; easing.type: Easing.OutBack } }
                }
            }
        }

        Rectangle { width: 1; height: 40; anchors.verticalCenter: parent.verticalCenter; color: Theme.stroke }

        // 搜索 / 意图
        Pressable {
            id: search
            width: root.compact ? 56 : 290; height: 56; radius: 28
            clip: true
            anchors.verticalCenter: parent.verticalCenter
            tip: "应用、窗口、算式、云端指令…"
            onClicked: root.openSearch()
            Rectangle { anchors.fill: parent; radius: 28; color: Qt.rgba(1, 1, 1, 0.08); border.color: Theme.stroke }
            Rectangle {
                id: sOrb
                x: root.compact ? 18 : 18; anchors.verticalCenter: parent.verticalCenter
                width: 20; height: 20; radius: 10
                gradient: Gradient { orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Theme.p.c[0] } GradientStop { position: 1; color: Theme.p.c[2] } }
            }
            Text { anchors { left: sOrb.right; leftMargin: 12; verticalCenter: parent.verticalCenter }
                   visible: !root.compact
                   text: "想做什么？"; color: Theme.textDim; font.family: Theme.font; font.pixelSize: 16 }
            Rectangle {
                visible: !root.compact
                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                width: kbd.implicitWidth + 14; height: 26; radius: 8
                color: Qt.rgba(1, 1, 1, 0.08); border.color: Theme.stroke
                Text { id: kbd; anchors.centerIn: parent; text: "Ctrl K"; color: Theme.textFaint; font.family: Theme.font; font.pixelSize: 12 }
            }
        }
    }

    // 从 Dock 上滑：一口气滑上去 = 应用抽屉；上滑一小段后停住 = 多任务（平板手势习惯）
    property bool recentsArmed: false
    Timer {
        id: pause; interval: 260
        onTriggered: {
            const dy = -up.translation.y
            if (up.active && dy > 50 && dy < 280) { root.recentsArmed = true; root.drawer(0, false) }
        }
    }
    DragHandler {
        id: up
        target: null
        acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Stylus
        xAxis.enabled: false
        onTranslationChanged: {
            const dy = Math.max(0, -translation.y)
            if (root.recentsArmed && dy > 320) root.recentsArmed = false      // 停顿后又继续往上滑：改回抽屉
            if (!root.recentsArmed) root.drawer(dy / 500, false)
            pause.restart()
        }
        onActiveChanged: {
            if (active) { root.recentsArmed = false; return }
            pause.stop()
            if (root.recentsArmed) { root.recentsArmed = false; root.recents() }
            else root.drawer(0, true)
        }
    }
    // 停住时的提示：Dock 微微抬起
    transform: Translate { y: root.recentsArmed ? -10 : 0; Behavior on y { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } } }
}
