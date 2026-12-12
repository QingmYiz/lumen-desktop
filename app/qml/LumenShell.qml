import QtQuick
import QtQuick.Window
import Lumen

Item {
    id: win
    // 有应用盖在主页上或息屏：壁纸停住、停掉轮询
    readonly property bool covered: WM.covered
    readonly property bool pollActive: !covered && !Device.blank
    onCoveredChanged: { if (!covered) scene.forceActiveFocus() }
    onPollActiveChanged: Desk.setActive(pollActive)
    // 全屏应用或正在播放媒体时抑制闲置息屏
    // 媒体状态只在主页可见时才刷新（被应用盖住时轮询已停，状态可能过期），所以只在主页可见时参考它；
    // 盖住时靠应用自己的 idle-inhibit 请求（视频播放器、浏览器放视频）和全屏判断
    readonly property bool idleInhibit: WM.fullscreenActive || apps.idleInhibited
                                        || (!covered && Desk.media && Desk.media.status === "Playing")
    onIdleInhibitChanged: Device.setInhibitIdle(idleInhibit)
    // 屏幕键盘占掉的高度，工作区随之缩小
    property real keyboardHeight: 0
    // 桌面模式：任务栏常驻，窗口不盖住它（Windows / macOS）；平板模式：应用铺满，底边上滑回主页
    readonly property bool desktop: !WM.tablet
    readonly property real dockReserve: desktop ? ibar.height * 0.8 + 22 + 8 : 18
    readonly property rect workArea: Qt.rect(0, bar.height, width, height - bar.height - Math.max(keyboardHeight, dockReserve))
    onWorkAreaChanged: WM.setArea(workArea.x, workArea.y, workArea.width, workArea.height)
    onWidthChanged: WM.setScreen(width, height)
    onHeightChanged: WM.setScreen(width, height)

    // 接上实体键盘 → 桌面模式；拔掉 → 平板模式（控制中心里手动切过就不再自动）
    Connections {
        target: Input
        function onChanged() { WM.autoMode(Input.hasKeyboard) }
    }
    Connections {
        target: Input
        function onOverview() { win.act("overview") }
        function onSwitcher(cmd) { closeAll(); switcher.handle(cmd) }
    }
    // 窗口菜单：顶栏应用名、标题栏右键、Dock 右键共用
    function windowMenu(wid, x, y) {
        const w = WM.windows.find(v => v.id === wid)
        if (!w) return
        const full = w.mode === "max" || w.mode === "cell"
        ctxMenu.open(x, y, [
            { label: full ? "还原为窗口" : "最大化", icon: full ? "window-restore" : "window-maximize", act: () => WM.toggleMax(wid) },
            { label: "靠左半屏", icon: "view-split-left-right", act: () => WM.snap(wid, "left") },
            { label: "靠右半屏", icon: "view-split-left-right", act: () => WM.snap(wid, "right") },
            { label: "全屏", icon: "view-fullscreen", act: () => WM.fullscreen(wid) },
            { label: "和其他应用分屏…", icon: "view-grid", act: () => win.exec({ action: "split", payload: wid, title: "" }) },
            { label: "最小化", icon: "window-minimize", act: () => WM.minimize(wid) },
            { label: "关闭", icon: "window-close", act: () => WM.close(wid) }])
    }
    function addWindow(toplevel, xdgSurface) { apps.add(toplevel, xdgSurface) }
    function focusActive() { if (!apps.focusActive()) scene.forceActiveFocus() }

    // ---------- 动作分发：所有入口（意图、径向菜单、控制中心、边缘手势）都走这里 ----------
    function exec(r) {
        switch (r.action) {
        case "launch":   if (Apps.launch(r.payload)) { toast.show("正在打开 " + (r.title || "")); ibar.refresh(); leave() } break
        case "activate": WM.activate(r.payload); leave(); break
        case "closewin": WM.close(r.payload); break
        case "copy":     clip.text = r.payload; clip.selectAll(); clip.copy(); toast.show("已复制 " + r.payload); break
        case "run":      Compute.runJob(r.payload); break
        case "autodl-login": closeAll(); cred.ask(Compute.loginSpec()); break
        case "boot":     if (Compute.needLogin) { cred.ask(Compute.loginSpec()); break }
                         Compute.boot(r.payload || "gpu"); toast.show(r.payload === "nogpu" ? "无卡开机中…" : "开卡中，约 30 秒…"); break
        case "off":      Compute.off(); break
        case "hold":     Compute.hold(r.payload); break
        case "volume":   Sys.setVolume(parseFloat(r.payload)); toast.show(r.title); break
        case "mute":     Sys.toggleMute(); break
        case "screenshot": closeAll(); shot.start(); break
        case "wifi":     closeAll(); net.open("wifi"); break
        case "bt":       closeAll(); net.open("bt"); break
        case "bootlumen": Sys.setBootIntoLumen(!Sys.bootIntoLumen); toast.show(Sys.bootIntoLumen ? "开机将直接进入 Lumen（随时可在这里关掉）" : "开机将进入 GNOME"); break
        case "blank":    closeAll(); Device.setBlank(true); break
        case "rotlock":  Device.toggleRotationLock(); break
        case "arm":      break
        case "logout":   Qt.quit(); break
        case "reboot": case "poweroff": Device.power(r.action); break
        case "control":  control.open(); break
        case "settings": control.open(); break
        case "files":    Apps.openFiles(r.payload || ""); leave(); break
        case "cloudssh": Apps.openTerminal("$HOME/.local/bin/autodl ssh"); leave(); break
        case "terminal": Apps.openTerminal(r.payload || ""); leave(); break
        case "intent":   intent.open(); break
        case "apps":     drawer.open(); break
        case "island":   bar.island.expanded = true; break
        case "web":      Qt.openUrlExternally("https://www.bing.com/search?q=" + encodeURIComponent(r.payload)); leave(); break
        case "ask":      aiSheet.open(r.payload); break
        case "ai":       aiSheet.open(""); break
        case "bright":   Desk.setBrightness(parseFloat(r.payload)); toast.show(r.title); break
        case "tablet":   WM.setTablet(!WM.tablet); toast.show(WM.tablet ? "平板模式：应用全屏，顶部手柄操作窗口" : "桌面模式：普通窗口"); break
        case "night":    Desk.toggleNight(); toast.show(Desk.nightLight ? "夜间模式已开" : "夜间模式已关"); break
        case "dnd":      Desk.toggleDnd(); toast.show(Desk.dnd ? "勿扰已开：通知不再弹出" : "勿扰已关"); break
        case "openfile": Sys.open(r.payload); toast.show("正在打开 " + (r.title || "")); leave(); break
        case "showdir":  Apps.showInFolder(r.payload); leave(); break
        case "notes":    closeAll(); shade.open(); break
        case "recents":  closeAll(); desktop ? overview.open() : recents.open(); break
        case "overview": if (overview.isOpen) overview.close(); else { closeAll(); overview.open() } break
        case "split":    closeAll(); recents.open(); recents.splitFirst = r.payload; break
        case "float":    WM.floating(r.payload); leave(); break
        case "maxwin":   WM.maximize(r.payload); leave(); break
        case "minwin":   WM.minimize(r.payload); break
        case "pin":      Apps.pin(r.payload); toast.show("已固定到 Dock"); break
        case "unpin":    Apps.unpin(r.payload); toast.show("已从 Dock 移除"); break
        }
    }
    function act(name) { exec({ action: name, payload: "", title: "" }) }
    // 打开别的东西后，Lumen 自己让开（底部上滑随时回来）
    // Lumen 是桌面最底层：打开应用时应用盖在上面，Lumen 自己不再最小化
    function leave() { closeAll() }
    function closeAll() { overview.close(); net.close(); aiSheet.close(); intent.close(); drawer.close(); control.close(); radial.close(); recents.close(); shade.close(); bar.island.expanded = false }
    function show(view) {
        closeAll()
        if (view === "intent") intent.open()
        else if (view === "control") control.open()
        else if (view === "apps") drawer.open()
        else if (view === "ai") aiSheet.open("")
    }

    TextEdit { id: clip; visible: false }

    Connections {
        target: WM
        function onEdgeTriggered(view) { win.show(view) }
    }
    Connections {
        target: Compute
        function onMessage(m) { toast.show(m) }
    }

    // ---------- 场景 ----------
    Item {
        id: scene
        anchors.fill: parent
        focus: true
        Keys.onPressed: (e) => {
            const ctrl = e.modifiers & Qt.ControlModifier
            if (e.key === Qt.Key_Escape) closeAll()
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
            running: !win.covered && !Device.blank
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
            // 桌面模式开着窗口时，桌面小组件淡出，只留壁纸（窗口后面不再杂乱）
            opacity: (win.desktop && win.covered) || overview.isOpen ? 0 : 1
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 260 } }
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
            z: win.desktop || overview.isOpen ? 11 : 5          // 桌面模式浮在窗口上面（任务栏）；概览里也露出来
            scale: win.desktop ? 0.8 : 1     // 桌面模式：任务栏小一号，给窗口多留空间
            transformOrigin: Item.Bottom
            visible: !WM.fullscreenActive
            onOpenSearch: intent.open()
            onOpenApps: drawer.open()
            onRecents: { drawer.dragging = false; drawer.progress = 0; win.act("recents") }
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
            island.onLoginRequested: cred.ask(Compute.loginSpec())
            onOpenNetwork: { closeAll(); net.open("wifi") }
            onAppMenu: (x, y) => { const f = WM.windows.find(w => w.active && !w.minimized); if (f) win.windowMenu(f.id, x, y) }
            visible: !WM.fullscreenActive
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
            anchors { fill: parent; topMargin: bar.height }
            z: 24
            visible: t > 0
            property real t: 0
            property rect from: Qt.rect(0, 0, 0, 0)
            property string appId: ""
            property string icon: ""
            function go(id, ic, r) {
                appId = id; icon = ic; from = r; fadeOut.stop(); grow.restart(); giveUp.restart()
                if (Apps.launch(id)) return
                finish(); toast.show("打不开这个应用")
            }
            function finish() { if (t > 0) { giveUp.stop(); fadeOut.restart() } }
            NumberAnimation { id: grow; target: zoom; property: "t"; from: 0; to: 1; duration: 280; easing.type: Easing.InOutCubic }
            NumberAnimation { id: fadeOut; target: zoom; property: "t"; to: 0; duration: 180 }
            Timer { id: giveUp; interval: 8000; onTriggered: zoom.finish() }   // 单实例应用只唤起旧窗口时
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

        // 应用窗口层：盖住主页和 Dock，被顶栏和各个面板盖住
        AppLayer { id: apps; anchors.fill: parent; z: WM.fullscreenActive ? 90 : 10
                   opacity: 1 - overview.progress          // 概览里只看缩略图（窗口从原位飞进格子）
                   area: win.workArea
                   onWindowShown: zoom.finish()
                   onWindowMenu: (wid, at) => win.windowMenu(wid, at.x, at.y) }
        // 底边上滑 / 点一下指示条 → 回主页
        Item {
            objectName: "homeBar"
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom }
            width: parent.width * 0.5; height: 18; z: 25
            visible: win.covered && win.keyboardHeight === 0 && !win.desktop && !WM.fullscreenActive
            Rectangle { anchors.centerIn: parent; width: 140; height: 5; radius: 2.5; color: Qt.rgba(1, 1, 1, 0.7) }
            DragHandler { target: null; xAxis.enabled: false; onActiveChanged: if (!active && translation.y < -12) { closeAll(); WM.home() } }
            TapHandler { onTapped: { closeAll(); WM.home() } }
        }

        Overview {
            id: overview; objectName: "overview"
            anchors.fill: parent; z: 10.5
            itemOf: (wid) => apps.itemOf(wid)
            bottomReserve: ibar.height * ibar.scale + 40
            onSearch: (t) => intent.open(t)
        }
        Switcher { id: switcher; objectName: "switcher"; z: 88 }
        // 左上角热区（GNOME）：桌面模式下鼠标顶过去就打开概览
        Item {
            x: 0; y: 0; width: 2; height: 2; z: 96
            visible: win.desktop
            HoverHandler { onHoveredChanged: if (hovered && !hotCool.running) { hotCool.start(); win.act("overview") } }
            Timer { id: hotCool; interval: 700 }
        }
        NotifyShade { id: shade; objectName: "shade"; anchors.fill: parent; z: 45 }
        Recents { id: recents; objectName: "recents"; anchors.fill: parent; z: 44
                  itemOf: (wid) => apps.itemOf(wid)
                  onToast: (m) => toast.show(m) }
        NetworkSheet { id: net; z: 46 }
        CredentialSheet {
            id: cred; z: 85
            onSaved: (kind, v) => kind === "autodl" ? Compute.saveLogin(v) : AI.saveKey(v)
        }
        Connections { target: AI; function onKeyRequested() { cred.ask(AI.keySpec()) } }
        Connections { target: Network; function onMessage(m) { toast.show(m) } }
        RadialMenu { id: radial; objectName: "radial"; z: 50; onAction: (a) => win.act(a) }
        Toast { id: toast; z: 60 }
        ContextMenu { id: ctxMenu; objectName: "ctxmenu"; z: 70; onTriggered: (it) => typeof it.act === "function" ? it.act() : win.exec({ action: it.act, payload: it.payload || "", title: it.label }) }
        Tooltip { objectName: "tooltip"; z: 80 }
        Rectangle { anchors.fill: parent; z: 95; color: "#ff8a1f"; opacity: 0.14; visible: Desk.nightLight }
    }

    Timer {
        id: shot; interval: 450
        onTriggered: win.grabToImage(r => { const p = Sys.screenshotPath(); toast.show(r.saveToFile(p) ? "截图已存到 " + p : "截图失败") })
    }

    // 启动预热：每个面板几乎透明地渲染一遍，第一次打开就不再卡（着色器编译 / 文字纹理只在第一次画时发生）
    Timer {
        id: warmup; interval: 1200; running: true
        property int step: 0
        readonly property var panels: [drawer, control, recents, shade, intent]
        onTriggered: {
            if (step < panels.length) {
                if (step > 0) panels[step - 1].warm = false
                panels[step].warm = true; step++; interval = 160; restart()
            } else if (step === panels.length) { panels[step - 1].warm = false; step++ }
        }
    }

    Component.onCompleted: {
        WM.autoMode(Input.hasKeyboard)          // 开机时已经接着键盘：直接桌面模式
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
            else if (v === "recents") act("recents")
            else if (v === "shade") shade.open()
            else show(v)
        }
    }
}
