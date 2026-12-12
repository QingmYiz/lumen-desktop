import QtQuick
import QtWayland.Compositor
import QtWayland.Compositor.XdgShell

// 应用窗口层：每个 xdg_toplevel 一个项。位置大小由 WM 决定，这里负责画、标题栏、和客户端协商。
//
// 窗口规则（Windows / macOS / GNOME 的共同习惯）：
// - 自己不画标题栏的应用（Qt、KDE…）在窗口模式下由 Lumen 画标题栏：图标 + 标题 + 最小化 / 最大化 / 关闭。
//   自己画标题栏的应用（GTK、Firefox、Electron）不再叠一条。
// - 拖标题栏移动；拖到左右边缘 = 半屏，拖到顶边 = 最大化（先显示预览框）；拖最大化的窗口 = 还原。
// - 双击标题栏 = 最大化 / 还原；应用自己的最大化、全屏、移动、调整大小请求都照做。
// - 窗口四边和四角都能拖动调整大小。
Item {
    id: appLayer
    signal windowShown()
    property var surfaces: ({})          // wid → {toplevel, xdgSurface}
    property rect area: Qt.rect(0, 0, width, height)    // 工作区（贴边预览用）
    // 有应用通过 idle-inhibit 协议要求别息屏（播放视频、演示…）
    property bool idleInhibited: false
    function updateInhibit() {
        let on = false
        for (let i = 0; i < reps.count; i++) { const it = reps.itemAt(i); if (it && it.inhibits) { on = true; break } }
        idleInhibited = on
    }
    ListModel { id: model }

    function add(toplevel, xdgSurface) {
        const parentItem = itemFor(toplevel.parentToplevel)
        const win = WM.add(toplevel.appId, toplevel.title, 0, parentItem ? parentItem.wid : "")
        surfaces[win.wid] = { toplevel: toplevel, xdgSurface: xdgSurface, win: win }
        model.append({ key: win.wid })
    }
    function itemFor(toplevel) {
        if (!toplevel) return null
        for (let i = 0; i < reps.count; i++) { const it = reps.itemAt(i); if (it && it.toplevel === toplevel) return it }
        return null
    }
    function drop(wid) {
        for (let i = 0; i < model.count; i++) if (model.get(i).key === wid) { model.remove(i); break }
        delete surfaces[wid]
        WM.remove(wid)
    }
    function itemOf(wid) { for (let i = 0; i < reps.count; i++) { const it = reps.itemAt(i); if (it && it.wid === wid) return it } return null }
    function surfaceOf(wid) { const e = surfaces[wid]; return e && e.xdgSurface ? e.xdgSurface.surface : null }
    function focusActive() {
        for (let i = 0; i < reps.count; i++) { const it = reps.itemAt(i); if (it && it.win.active) { it.focusSurface(); return true } }
        return false
    }

    // 贴边预览：拖窗口到边缘时显示松手后的位置
    Rectangle {
        id: snapPreview
        property string side: ""
        visible: side !== ""
        z: 100000
        radius: 14
        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
        border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.7); border.width: 2
        readonly property rect r: side === "left" ? Qt.rect(area.x, area.y, area.width / 2, area.height)
                                 : side === "right" ? Qt.rect(area.x + area.width / 2, area.y, area.width / 2, area.height)
                                 : area
        x: r.x + 6; y: r.y + 6; width: r.width - 12; height: r.height - 12
    }
    function edgeAt(p) {
        if (p.y <= area.y + 4) return "up"
        if (p.x <= area.x + 6) return "left"
        if (p.x >= area.x + area.width - 6) return "right"
        return ""
    }

    Repeater {
        id: reps
        model: model
        delegate: Item {
            id: item
            required property string key
            readonly property string wid: key
            readonly property var entry: appLayer.surfaces[key]
            readonly property var win: entry.win
            readonly property var toplevel: entry.toplevel
            readonly property var xdg: entry.xdgSurface
            readonly property string mode: win.layoutMode
            readonly property bool inhibits: !win.minimized && !!surface.surface && surface.surface.inhibitsIdle
            onInhibitsChanged: appLayer.updateInhibit()
            Component.onDestruction: Qt.callLater(appLayer.updateInhibit)
            readonly property bool floating: mode === "float"
            readonly property bool dialog: mode === "dialog"
            // 客户端同意由服务器画标题栏（xdg-decoration）
            readonly property bool ssd: toplevel && toplevel.decorationMode === XdgToplevel.ServerSideDecoration
            readonly property int titleHeight: floating && ssd ? 36 : 0
            readonly property rect geo: xdg ? xdg.windowGeometry : Qt.rect(0, 0, 0, 0)
            // 铺满 / 分屏时应用不肯变大（有最大尺寸，或还没跟上）：放在格子正中，而不是缩在左上角
            readonly property real padX: floating || dialog || geo.width <= 0 ? 0 : Math.max(0, Math.round((width - geo.width) / 2))
            readonly property real padY: floating || dialog || geo.height <= 0 ? 0 : Math.max(0, Math.round((height - titleHeight - geo.height) / 2))
            property bool shown: false

            x: win.px; y: win.py; width: win.pw; height: win.ph
            z: win.stack
            visible: !win.minimized
            opacity: shown ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 140 } }

            function focusSurface() { surface.takeFocus() }
            property string sent: ""
            function configure() {
                if (!toplevel || dialog) return
                const w = win.pw, h = win.ph - titleHeight
                const states = []
                if (mode === "max" || mode === "cell") states.push(XdgToplevel.MaximizedState)
                if (mode === "full") states.push(XdgToplevel.FullscreenState)
                if (win.active) states.push(XdgToplevel.ActivatedState)
                if (toplevel.resizing) return                       // 客户端正在自己拖边框：别打断
                const sig = w + "x" + h + ":" + states.join()
                if (sig === sent || w <= 0 || h <= 0) return
                sent = sig
                toplevel.sendConfigure(Qt.size(w, h), states)
            }
            function checkFixed() {
                if (!toplevel || dialog) return
                const mn = toplevel.minSize, mx = toplevel.maxSize
                if (mx.width > 0 && mx.height > 0 && mx.width === mn.width && mx.height === mn.height)
                    WM.fixedSize(wid, mx.width, mx.height)
            }
            function reveal() { if (!shown) { shown = true; WM.ready(wid); appLayer.windowShown() } }

            Component.onCompleted: { configure(); if (dialog) toplevel.sendConfigure(Qt.size(0, 0), [XdgToplevel.ActivatedState]); if (win.active) focusSurface() }
            onTitleHeightChanged: configure()
            Connections {
                target: item.win
                function onChanged() { item.configure(); if (item.win.active && !item.win.minimized) item.focusSurface() }
                function onCloseRequested() { if (item.toplevel) item.toplevel.sendClose() }
            }
            Connections {
                target: item.toplevel
                function onTitleChanged() { WM.describe(item.wid, item.toplevel.appId, item.toplevel.title) }
                function onAppIdChanged() { WM.describe(item.wid, item.toplevel.appId, item.toplevel.title) }
                function onSetMaximized() { WM.maximize(item.wid) }
                function onUnsetMaximized() { if (!WM.tablet) WM.floating(item.wid) }
                function onSetFullscreen() { WM.fullscreen(item.wid) }
                function onUnsetFullscreen() { WM.unfullscreen(item.wid) }
                function onSetMinimized() { WM.minimize(item.wid) }
                function onStartMove() { if (!item.floating && !item.dialog) WM.unsnapAt(item.wid, item.x + item.width / 2, item.y + 10) }
                function onResizingChanged() { if (!item.toplevel.resizing) { item.sent = ""; item.configure() } }
                // 最小 = 最大：固定大小的小窗（钥匙环密码框等），按它自己的大小居中，别塞进大窗口框里
                function onMaxSizeChanged() { item.checkFixed() }
                function onMinSizeChanged() { item.checkFixed() }
            }
            // 客户端按要求的尺寸画好了才显示：没有“先小后大”的跳动。太慢或固定尺寸的客户端到点也显示。
            Timer { id: late; interval: 900; running: !item.shown; onTriggered: item.reveal() }

            // 窗口阴影和底色（只给 Lumen 画框的窗口；自带标题栏的应用自己画阴影）
            Rectangle {
                visible: item.floating && item.ssd
                anchors { fill: parent; margins: -1 }
                radius: 11; color: "transparent"; border.color: Qt.rgba(0, 0, 0, 0.45); border.width: 1
                Rectangle { anchors { fill: parent; margins: -6 } z: -1; radius: 16; color: Qt.rgba(0, 0, 0, 0.16) }
            }
            Rectangle { anchors.fill: parent; visible: !item.dialog && (item.ssd || !item.floating); color: "#10121c"
                        radius: item.floating ? 10 : 0 }

            // ---------- Lumen 画的标题栏 ----------
            Rectangle {
                id: titleBar
                visible: item.titleHeight > 0
                width: parent.width; height: item.titleHeight
                radius: 10
                color: item.win.active ? "#252a3d" : "#1b1e2c"
                Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 10; color: parent.color }
                AppIcon { id: tIcon; anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                          size: 18; name: (WM.windows.find(w => w.id === item.wid) || {}).icon || "" }
                Text { anchors { left: tIcon.right; leftMargin: 8; right: buttons.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                       text: item.win.title; elide: Text.ElideRight; color: item.win.active ? Theme.text : Theme.textDim
                       font.family: Theme.font; font.pixelSize: 13; horizontalAlignment: Text.AlignHCenter }
                TapHandler {
                    acceptedButtons: Qt.LeftButton
                    onTapped: (pt, button) => { WM.activate(item.wid) }
                    onDoubleTapped: WM.toggleMax(item.wid)
                }
                TapHandler { acceptedButtons: Qt.RightButton; onTapped: appLayer.windowMenu(item.wid, item.mapToItem(appLayer, point.position.x, point.position.y)) }
                DragHandler {
                    id: titleDrag
                    target: null; grabPermissions: PointerHandler.CanTakeOverFromAnything
                    property point last
                    onActiveChanged: {
                        last = Qt.point(0, 0)
                        if (active) WM.activate(item.wid)
                        else if (snapPreview.side) { WM.snap(item.wid, snapPreview.side === "up" ? "up" : snapPreview.side); snapPreview.side = "" }
                    }
                    onActiveTranslationChanged: if (active) {
                        WM.moveBy(item.wid, activeTranslation.x - last.x, activeTranslation.y - last.y)
                        last = Qt.point(activeTranslation.x, activeTranslation.y)
                        snapPreview.side = appLayer.edgeAt(centroid.scenePosition)
                    }
                }
                Row {
                    id: buttons
                    anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                    spacing: 2
                    Repeater {
                        model: [["window-minimize", "min"], [item.mode === "float" ? "window-maximize" : "window-restore", "max"], ["window-close", "close"]]
                        delegate: Rectangle {
                            required property var modelData
                            width: 40; height: 28; radius: 7
                            color: hb.pressed ? (modelData[1] === "close" ? "#be123c" : Qt.rgba(1, 1, 1, 0.22))
                                 : hb.containsMouse ? (modelData[1] === "close" ? "#e11d48" : Qt.rgba(1, 1, 1, 0.12)) : "transparent"
                            Text {
                                anchors.centerIn: parent; color: "white"; font.pixelSize: 14
                                text: modelData[1] === "min" ? "—" : modelData[1] === "close" ? "✕" : (item.mode === "float" ? "▢" : "❐")
                            }
                            MouseArea {
                                id: hb; anchors.fill: parent; hoverEnabled: true
                                onClicked: modelData[1] === "min" ? WM.minimize(item.wid) : modelData[1] === "close" ? WM.close(item.wid) : WM.toggleMax(item.wid)
                            }
                        }
                    }
                }
            }

            // ---------- 应用画面 ----------
            ShellSurfaceItem {
                id: surface
                // 自带阴影的应用：画面比窗口大，按 windowGeometry 偏移，让“窗口本身”对齐 WM 给的矩形
                x: -item.geo.x + item.padX
                y: item.titleHeight - item.geo.y + item.padY
                shellSurface: item.xdg
                moveItem: Item {                  // 应用自己发起的拖动（GTK 标题栏）：把位移交给 WM
                    property real lx: 0; property real ly: 0
                    onXChanged: { WM.moveBy(item.wid, Math.round(x - lx), 0); lx = x }
                    onYChanged: { WM.moveBy(item.wid, 0, Math.round(y - ly)); ly = y }
                }
                autoCreatePopupItems: true
                focusOnClick: true
                onSurfaceDestroyed: appLayer.drop(item.wid)
                // QtWayland 6.10 的毛病：Chromium/Electron（Claude、VS Code…）先用大一号的缓冲池、再换成正好大小的缓冲，
                // 裁剪框的像素值不变时 Qt 不更新贴图坐标，画面就被放大，只看到左上角（一片白，像卡死）。
                // 缓冲大小变了而裁剪框没变：让 Qt 重建这块画面（只闪一帧，一般只在窗口刚出来时发生一次）。
                property bool bufMoved: false
                property bool srcMoved: false
                Timer { id: repaint; interval: 34; onTriggered: surface.paintEnabled = true }
                function checkSource() {
                    if (surface.bufMoved && !surface.srcMoved && surface.paintEnabled) {
                        surface.paintEnabled = false
                        repaint.restart()
                    }
                    surface.bufMoved = surface.srcMoved = false
                }
                Connections {
                    target: surface.surface
                    function onBufferSizeChanged() { surface.bufMoved = true; Qt.callLater(surface.checkSource) }
                    // GTK4 等应用在第一帧之前收到的尺寸会被忽略（计算器停在小尺寸、缩在左上角）：第一帧出来后再发一次
                    function onHasContentChanged() { if (surface.surface.hasContent) { item.sent = ""; item.configure() } }
                    function onSourceGeometryChanged() { surface.srcMoved = true; Qt.callLater(surface.checkSource) }
                    function onDestinationSizeChanged() {
                        const s = surface.surface.destinationSize
                        const g = item.xdg.windowGeometry
                        const gw = g.width || s.width, gh = g.height || s.height
                        if (item.dialog) { WM.naturalSize(item.wid, gw, gh); item.reveal(); return }
                        if (item.toplevel && item.toplevel.resizing) WM.resizeTo(item.wid, gw, gh + item.titleHeight)
                        else if (item.floating) WM.clientSize(item.wid, gw, gh + item.titleHeight)
                        if (Math.abs(gw - item.width) < 80) item.reveal()
                    }
                }
            }
            // 点到哪个窗口，哪个就是当前窗口（事件照样传给客户端）
            TapHandler {
                grabPermissions: PointerHandler.ApprovesTakeOverByAnything
                gesturePolicy: TapHandler.DragThreshold
                onPressedChanged: if (pressed && !item.win.active) WM.activate(item.wid)
            }

            // ---------- 边框调整大小（Lumen 画框的小窗；四边 + 四角）----------
            Repeater {
                model: item.floating && item.ssd ? [[-1,-1],[0,-1],[1,-1],[-1,0],[1,0],[-1,1],[0,1],[1,1]] : []
                delegate: Item {
                    required property var modelData
                    readonly property int ex: modelData[0]
                    readonly property int ey: modelData[1]
                    readonly property int t: 8
                    x: ex < 0 ? -t : ex > 0 ? item.width - t : t
                    y: ey < 0 ? -t : ey > 0 ? item.height - t : t
                    width: ex === 0 ? item.width - 2 * t : 2 * t
                    height: ey === 0 ? item.height - 2 * t : 2 * t
                    z: 5
                    HoverHandler { cursorShape: (ex === 0) ? Qt.SizeVerCursor : (ey === 0) ? Qt.SizeHorCursor
                                               : (ex === ey) ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor }
                    DragHandler {
                        target: null; grabPermissions: PointerHandler.CanTakeOverFromAnything
                        property point last
                        onActiveChanged: { last = Qt.point(0, 0); if (active) WM.activate(item.wid) }
                        onActiveTranslationChanged: if (active) {
                            const dx = activeTranslation.x - last.x, dy = activeTranslation.y - last.y
                            last = Qt.point(activeTranslation.x, activeTranslation.y)
                            WM.resizeEdge(item.wid, ex < 0 ? dx : 0, ey < 0 ? dy : 0, ex > 0 ? dx : ex < 0 ? -dx : 0, ey > 0 ? dy : ey < 0 ? -dy : 0)
                        }
                    }
                }
            }
        }
    }

    // 标题栏右键菜单
    signal windowMenu(string wid, point at)
}
