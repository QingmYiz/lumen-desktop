// Lumen ⇄ KWin 桥接（常驻 KWin 脚本）
// 1) 窗口增删、激活、标题变化时，把窗口列表经 D-Bus 推给 Lumen
// 2) 注册触屏边缘手势：底部上滑回到 Lumen，顶部右侧下滑打开控制中心
const SVC = "org.lumen.Shell", PATH = "/Shell", IFACE = "org.lumen.Shell";

// TABLET 由 Lumen 加载脚本时在文件头注入（平板模式：新窗口自动全屏、无标题栏）
if (typeof TABLET === "undefined") var TABLET = true;

function isLumen(w) { return w && (w.resourceClass === "lumen" || w.desktopFileName === "lumen"); }
function isHandle(w) { return w && (w.resourceClass === "lumen" || w.resourceClass === "lumen-test") && w.caption === "LumenHandle"; }
function isBar(w) { return w && (w.resourceClass === "lumen" || w.resourceClass === "lumen-test") && w.caption === "LumenSidebar"; }
function isAux(w) { return isHandle(w) || isBar(w); }

function listable(w) {
    return w && w.normalWindow && !w.skipTaskbar && !isLumen(w) && w.caption !== "LumenHandle" && w.caption !== "LumenSidebar";
}

function snapshot() {
    const out = [];
    const ws = workspace.windowList(), st = workspace.stackingOrder;
    for (let i = 0; i < ws.length; i++) {
        const w = ws[i];
        if (!listable(w)) continue;
        out.push({
            z: st.indexOf(w),
            here: onDesk(w),
            id: String(w.internalId),
            caption: w.caption || "",
            cls: w.resourceClass || "",
            desktop: w.desktopFileName || "",
            active: w === workspace.activeWindow,
            minimized: !!w.minimized,
            above: !!w.keepAbove,
            geo: [Math.round(w.frameGeometry.x), Math.round(w.frameGeometry.y), Math.round(w.frameGeometry.width), Math.round(w.frameGeometry.height)],
            pid: w.pid || 0
        });
    }
    return JSON.stringify(out);
}

function push() { callDBus(SVC, PATH, IFACE, "windowsChanged", snapshot()); }

function watch(w) {
    if (!w) return;
    w.captionChanged.connect(push);
    w.minimizedChanged.connect(push);
    if (w.keepAboveChanged) w.keepAboveChanged.connect(push);
    if (w.frameGeometryChanged) w.frameGeometryChanged.connect(function () { if (!w.move && !w.resize) push(); });
}

// ---------- 平板模式：新窗口自动全屏、无标题栏 ----------
function manage(w) {
    if (!TABLET || !listable(w) || w.transient || w.modal || !w.maximizable || w.dialog || w.utility) return;
    w.noBorder = true;
    w.setMaximize(true, true);
}

// ---------- 窗口手柄：浮在当前应用窗口顶部居中 ----------
function onDesk(w) { return w.onAllDesktops || w.desktops.indexOf(workspace.currentDesktop) >= 0; }
function target() {
    const s = workspace.stackingOrder;
    for (let i = s.length - 1; i >= 0; i--) {
        const w = s[i];
        if (isAux(w)) continue;
        if (isLumen(w)) { if (!w.minimized && onDesk(w)) return null; else continue; }   // Lumen 在最上面：不显示手柄
        if (listable(w) && !w.minimized && !w.fullScreen && onDesk(w)) return w;
    }
    return null;
}
function findHandle() {
    const ws = workspace.windowList();
    for (let i = 0; i < ws.length; i++) if (isHandle(ws[i])) return ws[i];
    return null;
}
function findBar() {
    const ws = workspace.windowList();
    for (let i = 0; i < ws.length; i++) if (isBar(ws[i])) return ws[i];
    return null;
}
// 侧滑应用栏：贴在屏幕右边缘、垂直居中（有应用在前台时才出现）
function placeBar(t) {
    const b = findBar();
    if (!b) return;
    b.keepAbove = true; b.skipTaskbar = true; b.skipSwitcher = true; b.skipPager = true; b.onAllDesktops = true;
    const bg = b.frameGeometry;
    let x = -4000, y = -4000;
    if (t) {
        const a = workspace.clientArea(KWin.FullScreenArea, t);
        x = Math.round(a.x + a.width - bg.width);
        y = Math.round(a.y + (a.height - bg.height) / 2);
    }
    if (Math.round(bg.x) !== x || Math.round(bg.y) !== y)
        b.frameGeometry = { x: x, y: y, width: bg.width, height: bg.height };
}
let placing = false;
function placeHandle() {
    if (placing) return;
    placing = true;
    try {
        placeBar(target());
        const h = findHandle();
        if (!h) return;
        h.keepAbove = true; h.skipTaskbar = true; h.skipSwitcher = true; h.skipPager = true; h.onAllDesktops = true;
        const t = target(), hg = h.frameGeometry;
        let x = -4000, y = -4000;                       // 没有目标：挪到屏幕外
        if (t) {
            const g = t.frameGeometry;
            x = Math.round(g.x + g.width / 2 - hg.width / 2);
            y = Math.round(t.noBorder ? g.y + 2 : g.y - hg.height - 2);
            if (y < 0) y = Math.round(g.y + 2);
        }
        if (Math.round(hg.x) !== x || Math.round(hg.y) !== y)
            h.frameGeometry = { x: x, y: y, width: hg.width, height: hg.height };
    } finally { placing = false; }
}

// ---------- Lumen 是桌面：应用全关 / 全最小化后自动回到 Lumen ----------
function maybeHome(gone) {
    const ws = workspace.windowList();
    let lumen = null;
    for (let i = 0; i < ws.length; i++) {
        const w = ws[i];
        if (w === gone) continue;
        if (isLumen(w) && !isAux(w)) { lumen = w; continue; }
        if (listable(w) && !w.minimized && onDesk(w)) return;     // 还有应用开着
    }
    if (lumen) { lumen.minimized = false; workspace.activeWindow = lumen; }
}

function watchAll(w) {
    watch(w);
    w.minimizedChanged.connect(placeHandle);
    if (!isLumen(w)) w.minimizedChanged.connect(function () { if (w.minimized) maybeHome(null); });
    if (w.frameGeometryChanged) w.frameGeometryChanged.connect(placeHandle);
}
workspace.windowList().forEach(watchAll);
workspace.windowList().forEach(setupLumen);
workspace.windowAdded.connect(function (w) { watchAll(w); setupLumen(w); manage(w); push(); placeHandle(); });
workspace.windowRemoved.connect(function (w) { push(); placeHandle(); if (listable(w)) maybeHome(w); });
workspace.windowActivated.connect(function () { push(); placeHandle(); });
if (workspace.stackingOrderChanged) workspace.stackingOrderChanged.connect(placeHandle);
if (workspace.currentDesktopChanged) workspace.currentDesktopChanged.connect(placeHandle);

// ---------- Lumen 是桌面本身：永远在最底层、不最小化、所有虚拟桌面都在 ----------
function setupLumen(w) {
    if (!isLumen(w) || isAux(w)) return;
    w.keepBelow = true; w.keepAbove = false;
    w.onAllDesktops = true; w.skipTaskbar = true; w.skipSwitcher = true; w.skipPager = true;
    if (w.minimized) w.minimized = false;
    w.minimizedChanged.connect(function () { if (w.minimized) w.minimized = false; });   // 桌面不能被最小化
}

// 回主页 = 把当前桌面上的应用收起来，露出 Lumen
function showLumen(view) {
    const ws = workspace.windowList();
    let lumen = null;
    for (let i = 0; i < ws.length; i++) {
        const w = ws[i];
        if (isLumen(w) && !isAux(w)) lumen = w;
        else if (listable(w) && !w.minimized && onDesk(w)) w.minimized = true;
    }
    if (lumen) { lumen.minimized = false; workspace.activeWindow = lumen; }
    callDBus(SVC, PATH, IFACE, "edge", view);
}

registerTouchScreenEdge(KWin.ElectricBottom, function () { showLumen("home"); });
registerTouchScreenEdge(KWin.ElectricTop, function () { showLumen("control"); });
// 键盘：Meta+Space 呼出意图栏
registerShortcut("LumenIntent", "Lumen：意图栏", "Meta+Space", function () { showLumen("intent"); });
registerShortcut("LumenHome", "Lumen：回到流", "Meta+Esc", function () { showLumen("home"); });

push();
placeHandle();
