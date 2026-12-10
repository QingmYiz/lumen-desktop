import QtQuick
import QtQuick.Window
import Lumen

Window {
    id: win
    width: 1646; height: 1029
    visibility: windowed ? Window.Windowed : Window.FullScreen
    visible: true
    color: "#05070f"
    title: "Lumen"

    // ---------- 动作分发：所有入口（意图、径向菜单、控制中心、边缘手势）都走这里 ----------
    function exec(r) {
        switch (r.action) {
        case "launch":   if (Apps.launch(r.payload)) { toast.show("正在打开 " + (r.title || "")); ibar.refresh(); leave() } break
        case "activate": KWin.activate(r.payload); leave(); break
        case "closewin": KWin.close(r.payload); break
        case "copy":     clip.text = r.payload; clip.selectAll(); clip.copy(); toast.show("已复制 " + r.payload); break
        case "run":      Compute.runJob(r.payload); break
        case "boot":     Compute.boot(r.payload || "gpu"); toast.show(r.payload === "nogpu" ? "无卡开机中…" : "开卡中，约 30 秒…"); break
        case "off":      Compute.off(); break
        case "hold":     Compute.hold(r.payload); break
        case "volume":   Sys.setVolume(parseFloat(r.payload)); toast.show(r.title); break
        case "mute":     Sys.toggleMute(); break
        case "screenshot": leave(); Sys.screenshot(); break
        case "lock":     Sys.lock(); break
        case "control":  control.open(); break
        case "settings": Sys.run("systemsettings"); leave(); break
        case "cloudssh": Sys.run("konsole -e $HOME/.local/bin/autodl ssh"); leave(); break
        case "terminal": Sys.run("konsole"); leave(); break
        case "intent":   intent.open(); break
        case "apps":     drawer.open(); break
        case "island":   bar.island.expanded = true; break
        case "web":      Qt.openUrlExternally("https://www.bing.com/search?q=" + encodeURIComponent(r.payload)); leave(); break
        case "ask":      aiSheet.open(r.payload); break
        case "ai":       aiSheet.open(""); break
        case "bright":   Desk.setBrightness(parseFloat(r.payload)); toast.show(r.title); break
        case "tablet":   KWin.setTablet(!KWin.tablet); toast.show(KWin.tablet ? "平板模式：应用全屏，顶部手柄操作窗口" : "桌面模式：普通窗口"); break
        case "night":    Desk.toggleNight(); toast.show(Desk.nightLight ? "夜间模式已开" : "夜间模式已关"); break
        case "dnd":      Desk.toggleDnd(); toast.show(Desk.dnd ? "勿扰已开：通知不再弹出" : "勿扰已关"); break
        case "clipboard": closeAll(); clipSheet.open(); break
        case "newdesk":  Desk.addDesktop(); toast.show("已新建桌面"); break
        case "desk":     Desk.switchDesktop(r.payload); leave(); break
        case "openfile": Sys.open(r.payload); toast.show("正在打开 " + (r.title || "")); leave(); break
        case "showdir":  Sys.run("dolphin --select " + JSON.stringify(r.payload)); leave(); break
        case "notes":    closeAll(); shade.open(); break
        case "rmdesk":   Desk.removeDesktop(r.payload); break
        case "recents":  closeAll(); recents.open(); break
        case "split":    closeAll(); recents.open(); recents.splitFirst = r.payload; break
        case "float":    KWin.floating(r.payload); leave(); break
        case "maxwin":   KWin.maximize(r.payload); leave(); break
        case "minwin":   KWin.minimize(r.payload); break
        case "pin":      Apps.pin(r.payload); toast.show("已固定到 Dock"); break
        case "unpin":    Apps.unpin(r.payload); toast.show("已从 Dock 移除"); break
        case "clipcopy": Desk.copyClip(parseInt(r.payload)); break
        }
    }
    function act(name) { exec({ action: name, payload: "", title: "" }) }
    // 打开别的东西后，Lumen 自己让开（底部上滑随时回来）
    // Lumen 是桌面最底层：打开应用时应用盖在上面，Lumen 自己不再最小化
    function leave() { closeAll() }
    function closeAll() { aiSheet.close(); intent.close(); drawer.close(); control.close(); radial.close(); clipSheet.close(); recents.close(); shade.close(); bar.island.expanded = false }
    function show(view) {
        closeAll()
        if (view === "intent") intent.open()
        else if (view === "control") control.open()
        else if (view === "apps") drawer.open()
        else if (view === "ai") aiSheet.open("")
    }

    TextEdit { id: clip; visible: false }

    Connections {
        target: KWin
        function onEdgeTriggered(view) { win.show(view) }
    }
    Connections {
        target: Compute
        function onMessage(m) { toast.show(m) }
    }

    // 键盘焦点兜底：浮层关闭后焦点丢失（或落在隐藏控件上）时，交还给主场景，保证快捷键永远可用
    onActiveFocusItemChanged: focusFix.restart()
    Timer {
        id: focusFix; interval: 0
        onTriggered: { const f = win.activeFocusItem; if (!f || f === win.contentItem || !f.visible || f.opacity === 0) scene.forceActiveFocus() }
    }

    // ---------- 场景 ----------
    Item {
        id: scene
        anchors.fill: parent
        focus: true
        Keys.onPressed: (e) => {
            const ctrl = e.modifiers & Qt.ControlModifier
            if (e.key === Qt.Key_Escape) closeAll()
            else if (ctrl && (e.modifiers & Qt.ShiftModifier) && e.key === Qt.Key_V) { act("clipboard") }
            else if (ctrl && e.key === Qt.Key_Tab) { act("recents") }
            else if (ctrl && e.key === Qt.Key_K) { closeAll(); intent.open() }
            else if (ctrl && e.key === Qt.Key_Space) { closeAll(); aiSheet.open("") }
            else if ([Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Tab].indexOf(e.key) >= 0 && stream.list.count) {
                stream.list.forceActiveFocus(); if (stream.list.currentIndex < 0) stream.list.currentIndex = 0
            }
            else if (e.text && e.text.trim() !== "" && !(e.modifiers & Qt.ControlModifier) && !intent.isOpen && !aiSheet.isOpen) {
                // 首页直接打字 = 进入意图栏
                intent.open(e.text)
            }
        }

        Aurora {
            objectName: "aurora"
            running: win.active            // 被应用盖住时壁纸停住，不跟应用抢显卡
            anchors.fill: parent
            energy: Compute.status === "running" ? Math.min(1, 0.35 + Compute.gpuUtil / 100) : 0
        }

        // 长按空白处 → 径向菜单
        TapHandler {
            longPressThreshold: 0.5
            onLongPressed: radial.openAt(point.position.x, point.position.y)
        }

        Stream {
            id: stream
            enabled: aiSheet.progress < 0.01     // 助手面板打开时，下面的按钮不接收点击（按钮的点击手势是被动抓取，会穿透）
            anchors { left: parent.left; right: parent.right; top: bar.bottom; bottom: ibar.top; bottomMargin: 26 }
            onAskAI: (q) => aiSheet.open(q)
            onOpenControl: control.open()
            onOpenShade: shade.open()
            onOpenIsland: bar.island.expanded = true
            onCloud: (a, p) => win.exec({ action: a, payload: p, title: "" })
            onOpenFile: (path, name) => win.exec({ action: "openfile", payload: path, title: name })
            onLaunch: (id) => win.exec({ action: "launch", payload: id, title: Apps.all.find(a => a.id === id)?.name || "" })
            onToast: (m) => toast.show(m)
            onLongPress: (x, y) => radial.openAt(x, y)
            onOpenSearch: intent.open()
            onAct: (n) => win.act(n)
            onLaunchFrom: (id, icon, r) => zoom.go(id, icon, r)
        }

        Dock {
            id: ibar
            enabled: aiSheet.progress < 0.01     // 助手面板打开时，下面的按钮不接收点击（按钮的点击手势是被动抓取，会穿透）
            objectName: "dock"
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 22 }
            z: 5
            onOpenSearch: intent.open()
            onOpenApps: drawer.open()
            onRecents: { drawer.dragging = false; drawer.progress = 0; closeAll(); recents.open() }
            onLaunch: (id) => win.exec({ action: "launch", payload: id, title: Apps.all.find(a => a.id === id)?.name || "" })
            onDrawer: (p, released) => {
                // 松手时 DragHandler 的位移已清零，按抽屉当前拉开程度决定（超过 1/4 就打开）
                if (released) { drawer.dragging = false; drawer.progress = drawer.progress > 0.25 ? 1 : 0 }
                else { drawer.dragging = true; drawer.progress = Math.min(1, p) }
            }
        }

        StatusBar {
            id: bar
            enabled: aiSheet.progress < 0.01     // 助手面板打开时，下面的按钮不接收点击（按钮的点击手势是被动抓取，会穿透）
            anchors { left: parent.left; right: parent.right; top: parent.top }
            z: 20
            onOpenControl: control.progress > 0.5 ? control.close() : (closeAll(), control.open())
            onOpenShade: shade.isOpen ? shade.close() : (closeAll(), shade.open())
            onPull: (which, p, released) => {
                const t = which === "shade" ? shade : control
                if (released) { t.dragging = false; t.progress = t.progress > 0.3 ? 1 : 0 }
                else { if (!t.dragging) { closeAll() } t.dragging = true; t.progress = Math.min(1, p) }
            }
            island.onToast: (m) => toast.show(m)
        }
        // 岛展开时，垫一层透明接收层：点岛外任何地方都收起（不会误触下面的内容）
        Item {
            anchors.fill: parent
            z: 15
            visible: bar.island.expanded
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onClicked: bar.island.expanded = false }
        }

        AppDrawer { id: drawer; objectName: "drawer"; anchors.fill: parent; z: 30; onLaunch: (id) => win.exec({ action: "launch", payload: id, title: Apps.all.find(a => a.id === id)?.name || "" }) }
        IntentSheet { id: intent; objectName: "intent"; anchors.fill: parent; z: 40; onRun: (r) => win.exec(r) }
        ControlCenter { id: control; objectName: "control"; anchors.fill: parent; z: 45; onAction: (a) => { if (["mute", "night", "dnd", "tablet"].indexOf(a) < 0) control.close(); win.act(a) } }
        AgentSheet { id: aiSheet; objectName: "ai"; anchors.fill: parent; z: 42
                     onToast: (m) => toast.show(m) }
        // 打开应用：图标底板从原位放大到全屏，再交给应用（视觉连续，像平板系统）
        Item {
            id: zoom
            objectName: "launchZoom"
            anchors.fill: parent; z: 90
            visible: t > 0
            property real t: 0
            property rect from: Qt.rect(0, 0, 0, 0)
            property string appId: ""
            property string icon: ""
            function go(id, ic, r) { appId = id; icon = ic; from = r; anim.restart() }
            SequentialAnimation {
                id: anim
                NumberAnimation { target: zoom; property: "t"; from: 0; to: 1; duration: 320; easing.type: Easing.InOutCubic }
                ScriptAction { script: win.exec({ action: "launch", payload: zoom.appId, title: Apps.all.find(a => a.id === zoom.appId)?.name || "" }) }
                PauseAnimation { duration: 260 }
                NumberAnimation { target: zoom; property: "t"; to: 0; duration: 200 }
            }
            Rectangle {
                readonly property real k: zoom.t
                x: zoom.from.x * (1 - k); y: zoom.from.y * (1 - k)
                width: zoom.from.width + (zoom.width - zoom.from.width) * k
                height: zoom.from.height + (zoom.height - zoom.from.height) * k
                radius: zoom.from.width * 0.26 * (1 - k) + 28 * k
                readonly property color tone: zoom.icon ? Apps.iconColor(zoom.icon) : "#888"
                color: Qt.tint("#f6f7fb", Qt.rgba(tone.r, tone.g, tone.b, 0.18))
                opacity: Math.min(1, zoom.t * 4)
                AppIcon {
                    anchors.centerIn: parent
                    size: 96                                   // 固定尺寸，用 scale 放大，避免每帧重新加载图标
                    scale: (zoom.from.width * 0.64 / 96) * (1 + 0.8 * parent.k)
                    name: zoom.icon
                    opacity: 1 - Math.max(0, parent.k - 0.7) * 2
                }
            }
        }

        WindowHandle { id: handle; mainActive: win.active }
        SideBar { id: sidebar; mainActive: win.active }
        Connections { target: win; function onActiveChanged() { Desk.setActive(win.active) } }

        NotifyShade { id: shade; objectName: "shade"; anchors.fill: parent; z: 45 }
        Recents { id: recents; objectName: "recents"; anchors.fill: parent; z: 44
                  onToast: (m) => toast.show(m) }
        ClipboardSheet { id: clipSheet; objectName: "clip"; anchors.fill: parent; z: 43 }
        RadialMenu { id: radial; objectName: "radial"; z: 50; onAction: (a) => win.act(a) }
        Toast { id: toast; z: 60 }
        ContextMenu { id: ctxMenu; objectName: "ctxmenu"; z: 70; onTriggered: (it) => typeof it.act === "function" ? it.act() : win.exec({ action: it.act, payload: it.payload || "", title: it.label }) }
        Tooltip { objectName: "tooltip"; z: 80 }
    }

    // 启动预热：每个面板几乎透明地渲染一遍，第一次打开就不再卡（着色器编译 / 文字纹理只在第一次画时发生）
    Timer {
        id: warmup; interval: 1200; running: true
        property int step: 0
        readonly property var panels: [drawer, control, recents, shade, intent, clipSheet]
        onTriggered: {
            if (step < panels.length) {
                if (step > 0) panels[step - 1].warm = false
                panels[step].warm = true; step++; interval = 160; restart()
            } else if (step === panels.length) { panels[step - 1].warm = false; step++ }
        }
    }

    Component.onCompleted: {
        if (startView !== "home") show(startView)
        // 截图测试：LUMEN_DEMO="intent:开卡" / "control" / "apps" / "island" / "radial"
        if (demo !== "") demoTimer.start()
    }
    Timer {
        id: demoTimer; interval: 400
        onTriggered: {
            const [v, t] = demo.split(":")
            if (v === "intent") intent.open(t || "")
            else if (v === "island") bar.island.expanded = true
            else if (v === "ai") aiSheet.open(t || "")
            else if (v === "radial") radial.openAt(win.width / 2, win.height / 2)
            else if (v === "clip") act("clipboard")
            else if (v === "recents") act("recents")
            else if (v === "shade") shade.open()
            else show(v)
        }
    }
}
