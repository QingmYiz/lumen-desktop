import QtQuick

// 多任务：底部上滑停顿 / Ctrl Tab 进入
// 大卡片横向排列：点按切换、上滑关闭、卡片下方「分屏 · 小窗 · 全屏」
// 分屏流程：在 A 上点「分屏」→ A 去左半边，提示选右边的窗口 → 点 B → 左右分屏完成
Item {
    id: root
    property real progress: 0
    readonly property bool isOpen: progress > 0.5
    property string splitFirst: ""          // 正在分屏：已选的左侧窗口
    property bool confirmClear: false
    property var itemOf: function (wid) { return null }     // wid → 窗口项（AppLayer 提供），卡片上显示实时画面
    // 横屏时卡片做宽一些，窗口缩略图才看得清；竖屏保持瘦高
    readonly property real cardW: width > height ? Math.min(600, Math.max(340, width * 0.38)) : 340
    signal done()
    signal toast(string msg)
    // 关着时不销毁渲染节点（透明 + 不接收输入），打开时不再卡第一帧
    property bool warm: false            // 启动预热：几乎透明地画几帧，提前编译着色器、上传文字纹理
    opacity: progress > 0.005 ? 1 : (warm ? 0.004 : 0)
    enabled: progress > 0.005
    Behavior on progress { NumberAnimation { duration: 420; easing.type: Easing.OutQuint } }

    function open() {
        splitFirst = ""; confirmClear = false
        progress = 1
        list.currentIndex = Math.max(0, WM.windows.findIndex(w => w.active))
        list.positionViewAtIndex(list.currentIndex, ListView.Center)
        root.forceActiveFocus()
    }
    function close() { progress = 0; splitFirst = ""; root.focus = false }
    function pick(w) {
        if (splitFirst !== "") {
            if (w.id === splitFirst) { splitFirst = ""; return }
            WM.split(splitFirst, w.id)
            toast("左右分屏")
            close(); done()
        } else {
            WM.activate(w.id); close(); done()
        }
    }

    Keys.onEscapePressed: splitFirst !== "" ? splitFirst = "" : close()
    Keys.onLeftPressed: list.decrementCurrentIndex()
    Keys.onRightPressed: list.incrementCurrentIndex()
    Keys.onReturnPressed: if (WM.windows[list.currentIndex]) pick(WM.windows[list.currentIndex])
    Keys.onDeletePressed: if (WM.windows[list.currentIndex]) WM.close(WM.windows[list.currentIndex].id)

    // 背景：比首页更暗，聚焦在任务上
    Glass {
        anchors.fill: parent
        radius: 0; shadow: false; edge: 0
        tint: Qt.rgba(0.03, 0.03, 0.08, 0.5)
        opacity: root.progress
        solid: root.progress > 0.999     // 完全打开后不透明：主页不用再画
        frosted: root.progress > 0.995   // 开合动画中用纯色底，停稳后磨砂淡入
    }
    Item {
        anchors.fill: parent
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: root.close(); onWheel: (w) => w.accepted = true }
    }

    Item {
        anchors.fill: parent
        opacity: root.progress
        scale: 0.94 + 0.06 * root.progress

        // ---------- 标题 ----------
        Column {
            x: 56; y: 64
            spacing: 6
            Text {
                text: root.splitFirst !== "" ? "选择放在右边的窗口" : "最近任务"
                color: Theme.text; font.family: Theme.font; font.pixelSize: 30; font.weight: Font.Medium
            }
            Text {
                text: root.splitFirst !== "" ? "点另一个窗口完成左右分屏 · Esc 取消"
                                             : WM.windows.length + " 个窗口 · 上滑卡片关闭 · ← → 选择，Enter 切换"
                color: Theme.textDim; font.family: Theme.font; font.pixelSize: 14
            }
        }

        // ---------- 卡片 ----------
        ListView {
            id: list
            objectName: "recentsList"
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; verticalCenterOffset: 30 }
            height: 580
            orientation: ListView.Horizontal
            spacing: 28
            leftMargin: Math.max(56, (width - contentWidth) / 2); rightMargin: 56
            model: WM.windows
            highlightMoveDuration: 240
            cacheBuffer: 2000
            boundsBehavior: Flickable.DragOverBounds
            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: (e) => list.flick((e.angleDelta.y || e.angleDelta.x) * 8, 0)
            }
            delegate: Item {
                id: slot
                required property var modelData
                required property int index
                width: root.cardW; height: list.height
                readonly property bool chosen: root.splitFirst === modelData.id

                StreamCard {
                    id: card
                    width: root.cardW; height: 470
                    win: slot.modelData
                    preview: root.enabled ? root.itemOf(slot.modelData.id) : null
                    current: list.currentIndex === slot.index && root.activeFocus
                    onActivate: root.pick(slot.modelData)
                    onClose: WM.close(slot.modelData.id)
                    opacity: root.splitFirst !== "" && !slot.chosen ? 0.92 : 1
                }
                // 分屏中：被选作左侧的窗口加高亮框
                Rectangle {
                    anchors.fill: card; anchors.margins: -6
                    radius: Theme.r3 + 6; color: "transparent"
                    border.width: 3; border.color: Theme.accent
                    visible: slot.chosen
                    Text { anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: -30 }
                           text: "左侧"; color: Theme.accent; font.family: Theme.font; font.pixelSize: 14; font.weight: Font.DemiBold }
                }
                // 操作条
                Row {
                    anchors { horizontalCenter: parent.horizontalCenter; top: card.bottom; topMargin: 18 }
                    spacing: 10
                    visible: root.splitFirst === ""
                    Repeater {
                        model: [["分屏", "view-split-left-right", "split"], ["小窗", "window-duplicate", "float"], ["全屏", "view-fullscreen", "max"]]
                        delegate: Pressable {
                            required property var modelData
                            width: 96; height: 44; radius: 22
                            tip: ({ split: "放到左半边，再选右边的窗口", float: "缩小成置顶的悬浮小窗", max: "铺满屏幕" })[modelData[2]]
                            onClicked: {
                                const id = slot.modelData.id
                                if (modelData[2] === "split") {
                                    if (WM.windows.length < 2) { WM.tile(id, "left"); root.close(); root.done(); return }
                                    root.splitFirst = id
                                } else {
                                    if (modelData[2] === "float") WM.floating(id); else WM.maximize(id)
                                    root.close(); root.done()
                                }
                            }
                            Glass { anchors.fill: parent; radius: 22; tint: Theme.glassTintStrong; elevation: 0.3 }
                            Row {
                                anchors.centerIn: parent; spacing: 6
                                AppIcon { size: 18; name: modelData[1]; anchors.verticalCenter: parent.verticalCenter }
                                Text { text: modelData[0]; color: Theme.text; font.family: Theme.font; font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
                            }
                        }
                    }
                }
            }
            add: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 240 } }
            displaced: Transition { NumberAnimation { properties: "x"; duration: 360; easing.type: Easing.OutCubic } }
        }

        Text {
            anchors.centerIn: parent
            visible: WM.windows.length === 0
            text: "没有打开的窗口"
            color: Theme.textDim; font.family: Theme.font; font.pixelSize: 20
        }

        // ---------- 一键分屏布局：把开着的窗口铺成 2 / 3 / 4 / 6 格 ----------
        Row {
            objectName: "layouts"
            // 放在底部居中：顶部左边是标题，放那里会压住标题
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 36 }
            spacing: 10
            visible: WM.windows.length > 1 && root.splitFirst === ""
            Repeater {
                model: [["2", "二分"], ["3", "主次"], ["3c", "三列"], ["4", "四宫"], ["6", "六宫"]]
                delegate: Pressable {
                    required property var modelData
                    width: 84; height: 56; radius: 20
                    tip: "把最近的窗口铺成「" + modelData[1] + "」"
                    onClicked: { WM.layout(modelData[0]); root.close(); root.done() }
                    Glass { anchors.fill: parent; radius: 20; elevation: 0.4 }
                    Row {
                        anchors.centerIn: parent; spacing: 7
                        LayoutGlyph { kind: modelData[0]; width: 26; height: 17; anchors.verticalCenter: parent.verticalCenter }
                        Text { text: modelData[1]; color: Theme.text; font.family: Theme.font; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter }
                    }
                }
            }
        }

        // ---------- 清除全部（两次确认）----------
        Pressable {
            objectName: "clearAll"
            anchors { right: parent.right; rightMargin: 56; top: parent.top; topMargin: 72 }
            visible: WM.windows.length > 0 && root.splitFirst === ""
            width: clr.implicitWidth + 56; height: 56; radius: 28
            onClicked: {
                if (!root.confirmClear) { root.confirmClear = true; confirmTimer.restart(); return }
                const n = WM.windows.length
                for (const w of WM.windows) WM.close(w.id)
                root.toast("已关闭 " + n + " 个窗口"); root.close()
            }
            Timer { id: confirmTimer; interval: 3000; onTriggered: root.confirmClear = false }
            Glass { anchors.fill: parent; radius: 28; tint: root.confirmClear ? Qt.rgba(0.6, 0.1, 0.2, 0.6) : Theme.glassTintStrong; elevation: 1 }
            Text { id: clr; anchors.centerIn: parent
                   text: root.confirmClear ? "再点一次，关闭全部 " + WM.windows.length + " 个窗口" : "✕  清除全部"
                   color: root.confirmClear ? "#fecdd3" : Theme.text; font.family: Theme.font; font.pixelSize: 16 }
        }
    }
}
