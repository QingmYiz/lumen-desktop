"""KWin 集成：D-Bus 服务 org.lumen.Shell（接收 KWin 脚本推送），以及向 KWin 发指令。"""
import json
import os
import tempfile
from pathlib import Path

from PySide6.QtCore import QObject, Signal, Slot, Property, ClassInfo
from PySide6.QtDBus import QDBusConnection, QDBusMessage, QDBusInterface

BRIDGE = Path(__file__).resolve().parent.parent / "kwin" / "bridge.js"
BRIDGE_GEN = Path.home() / ".cache/lumen/bridge.gen.js"
WIN_CFG = Path.home() / ".config/lumen/windows.json"
SVC = "org.lumen.Shell"


@ClassInfo({"D-Bus Interface": SVC})
class _Endpoint(QObject):
    """KWin 脚本通过 callDBus 调用这里的方法。"""
    def __init__(self, owner):
        super().__init__()
        self._owner = owner

    @Slot(str)
    def windowsChanged(self, payload):
        self._owner._on_windows(payload)

    @Slot(str)
    def edge(self, view):
        self._owner.edgeTriggered.emit(view)


class KWinBridge(QObject):
    windowsChanged = Signal()
    tabletChanged = Signal()
    edgeTriggered = Signal(str)          # home / control / intent

    def __init__(self, apps):
        super().__init__()
        self._apps = apps
        self._windows = []
        try:
            self._tablet = bool(json.loads(WIN_CFG.read_text()).get("tablet", True))
        except Exception:
            self._tablet = True
        self._bus = QDBusConnection.sessionBus()
        self._endpoint = _Endpoint(self)
        self.ok = (self._bus.registerService(SVC) and
                   self._bus.registerObject("/Shell", self._endpoint, QDBusConnection.ExportAllSlots))
        self._load_bridge()

    # ---------- KWin 脚本 ----------
    def _kwin(self, path, iface, method, *args):
        msg = QDBusMessage.createMethodCall("org.kde.KWin", path, iface, method)
        msg.setArguments(list(args))
        return self._bus.call(msg)

    def _load_bridge(self):
        name = "lumen-bridge"
        self._kwin("/Scripting", "org.kde.kwin.Scripting", "unloadScript", name)
        BRIDGE_GEN.parent.mkdir(parents=True, exist_ok=True)
        BRIDGE_GEN.write_text(f"var TABLET = {'true' if self._tablet else 'false'};\n" + BRIDGE.read_text())
        r = self._kwin("/Scripting", "org.kde.kwin.Scripting", "loadScript", str(BRIDGE_GEN), name)
        if r.type() == QDBusMessage.ReplyMessage:
            self._kwin("/Scripting", "org.kde.kwin.Scripting", "start")

    def _oneshot(self, js):
        """执行一段一次性 KWin 脚本。"""
        fd, path = tempfile.mkstemp(prefix="lumen-", suffix=".js")
        with os.fdopen(fd, "w") as f:
            f.write(js)
        name = Path(path).stem
        r = self._kwin("/Scripting", "org.kde.kwin.Scripting", "loadScript", path, name)
        if r.type() == QDBusMessage.ReplyMessage and r.arguments():
            sid = r.arguments()[0]
            self._kwin(f"/Scripting/Script{sid}", "org.kde.kwin.Script", "run")
        self._kwin("/Scripting", "org.kde.kwin.Scripting", "unloadScript", name)
        os.unlink(path)

    def _on_windows(self, payload):
        try:
            ws = json.loads(payload)
        except Exception:
            return
        for w in ws:
            app = self._match_app(w)
            w["icon"] = app["icon"] if app else (w["cls"] or "application-x-executable")
            w["appName"] = app["name"] if app else (w["cls"] or "窗口")
        old = {w["id"] for w in self._windows}
        self._windows = ws
        self.windowsChanged.emit()
        # 从侧滑应用栏“分屏打开”：新窗口出现后，和原来的前台窗口左右分屏
        import time
        if self._pend and time.monotonic() - self._pend[1] < 20:
            new = [w["id"] for w in ws if w["id"] not in old]
            if new:
                self._pend, keep = None, self._pend[0]
                ids = [i for i in keep if any(w["id"] == i for w in ws)] + [new[0]]
                self.layoutIds(ids, self._pend_kind if len(ids) > 2 else "2")

    def _match_app(self, w):
        for key in (w.get("desktop"), w.get("cls")):
            if not key:
                continue
            a = self._apps.by_id(key + ".desktop") or next(
                (x for x in self._apps._apps if x["id"].lower().removesuffix(".desktop").endswith(key.lower())), None)
            if a:
                return a
        return None

    _pend = None
    _pend_kind = "2"

    # ---------- 多分屏布局：2 / 3 / 4 / 6 ----------
    # 每个布局 = 若干格子 [x, y, w, h]（0~1 的比例），按窗口最近使用顺序填进去
    LAYOUTS = {
        "2":  [[0, 0, .5, 1], [.5, 0, .5, 1]],
        "3":  [[0, 0, .5, 1], [.5, 0, .5, .5], [.5, .5, .5, .5]],
        "3c": [[0, 0, 1/3, 1], [1/3, 0, 1/3, 1], [2/3, 0, 1/3, 1]],
        "4":  [[0, 0, .5, .5], [.5, 0, .5, .5], [0, .5, .5, .5], [.5, .5, .5, .5]],
        "6":  [[0, 0, 1/3, .5], [1/3, 0, 1/3, .5], [2/3, 0, 1/3, .5], [0, .5, 1/3, .5], [1/3, .5, 1/3, .5], [2/3, .5, 1/3, .5]],
    }

    def _visible_ids(self):
        """当前桌面上没最小化的应用窗口，最近使用的在前（_windows 按叠放顺序，从下到上）。"""
        ws = sorted((w for w in self._windows if w.get("here", True)), key=lambda w: -w.get("z", 0))
        return [w["id"] for w in ws if not w.get("minimized")]

    @Slot(str)
    def layout(self, kind):
        """把当前开着的窗口按布局铺开；窗口不够就从最小化里补，多出来的最小化。"""
        cells = self.LAYOUTS.get(kind)
        if not cells:
            return
        vis = self._visible_ids()
        rest = [w["id"] for w in sorted(self._windows, key=lambda w: -w.get("z", 0)) if w.get("minimized") and w.get("here", True)]
        ids = (vis + rest)[:len(cells)]
        self.layoutIds(ids, kind, minimize=[i for i in vis if i not in ids])

    @Slot("QVariantList", str)
    def layoutIds(self, ids, kind, minimize=()):
        cells = self.LAYOUTS.get(kind) or self.LAYOUTS["2"]
        ids = [str(i) for i in ids if str(i).replace("{", "").replace("}", "").replace("-", "").isalnum()][:len(cells)]
        if not ids:
            return
        if len(ids) < len(cells):            # 窗口不够：换成能放下的布局
            kind = {1: None, 2: "2", 3: "3", 4: "4", 5: "6"}.get(len(ids))
            if kind is None:
                return self.maximize(ids[0])
            cells = self.LAYOUTS[kind]
        G = 6
        js = [f"const cells = {json.dumps(cells[:len(ids)])}, ids = {json.dumps(ids)}, mins = {json.dumps(list(minimize))};",
              "const ws = workspace.windowList(); const by = {}; for (let i = 0; i < ws.length; i++) by[String(ws[i].internalId)] = ws[i];",
              "for (const m of mins) if (by[m]) by[m].minimized = true;",
              "for (let k = ids.length - 1; k >= 0; k--) { const w = by[ids[k]]; if (!w) continue;",
              "  const a = workspace.clientArea(KWin.MaximizeArea, w), c = cells[k];",
              f"  const x0 = a.x + c[0] * a.width, y0 = a.y + c[1] * a.height, x1 = a.x + (c[0] + c[2]) * a.width, y1 = a.y + (c[1] + c[3]) * a.height;",
              f"  const l = c[0] > 0 ? {G/2} : 0, r = c[0] + c[2] < 0.999 ? {G/2} : 0, t = c[1] > 0 ? {G/2} : 0, b = c[1] + c[3] < 0.999 ? {G/2} : 0;",
              f"  w.minimized = false; if (w.fullScreen) w.fullScreen = false; w.setMaximize(false, false); w.keepAbove = false; w.noBorder = {self._nb};",
              "  w.frameGeometry = {x: Math.round(x0 + l), y: Math.round(y0 + t), width: Math.round(x1 - x0 - l - r), height: Math.round(y1 - y0 - t - b)};",
              "  if (k === 0) workspace.activeWindow = w; }"]
        self._oneshot("\n".join(js))

    @Slot(str)
    def launchSplit(self, app_id):
        """侧滑应用栏：把应用和当前前台窗口一起分屏打开（前台已经分屏就加一格）。"""
        import time
        vis = self._visible_ids()
        n = len(vis)
        self._pend_kind = {0: "2", 1: "2", 2: "3", 3: "4"}.get(n, "6")
        self._pend = (vis[:5], time.monotonic())
        self._apps.launch(app_id)

    @Slot()
    def closeTop(self):
        self.targetOp("close")

    # ---------- 对 QML 暴露 ----------
    @Property("QVariantList", notify=windowsChanged)
    def windows(self):
        return self._windows

    @Slot(str)
    def activate(self, wid):
        self._oneshot(f"""
const ws = workspace.windowList();
for (let i = 0; i < ws.length; i++) if (String(ws[i].internalId) === "{wid}") {{
    ws[i].minimized = false; workspace.activeWindow = ws[i]; }}""")

    @Slot(str)
    def close(self, wid):
        self._oneshot(f"""
const ws = workspace.windowList();
for (let i = 0; i < ws.length; i++) if (String(ws[i].internalId) === "{wid}") ws[i].closeWindow();""")

    # ---------- 平板式窗口操作：分屏 / 小窗 / 最大化 / 最小化 ----------
    def _with_window(self, wid, body, focus=True):
        if not str(wid).replace("{", "").replace("}", "").replace("-", "").isalnum():
            return
        self._oneshot(f"""
const ws = workspace.windowList();
for (let i = 0; i < ws.length; i++) if (String(ws[i].internalId) === "{wid}") {{
    const w = ws[i];
    const a = workspace.clientArea(KWin.MaximizeArea, w);
    w.minimized = false;
    if (w.fullScreen) w.fullScreen = false;
    {body}
    {"workspace.activeWindow = w;" if focus else ""}
}}""")

    @Slot(str, str)
    def tile(self, wid, side):
        """side: left / right / top / bottom —— 占半屏（中间留 6px 分隔）。"""
        geo = {
            "left":   "Math.round(a.x), Math.round(a.y), Math.round(a.width / 2 - 3), Math.round(a.height)",
            "right":  "Math.round(a.x + a.width / 2 + 3), Math.round(a.y), Math.round(a.width / 2 - 3), Math.round(a.height)",
            "top":    "Math.round(a.x), Math.round(a.y), Math.round(a.width), Math.round(a.height / 2 - 3)",
            "bottom": "Math.round(a.x), Math.round(a.y + a.height / 2 + 3), Math.round(a.width), Math.round(a.height / 2 - 3)",
        }.get(side)
        if geo:
            self._with_window(wid, f"w.setMaximize(false, false); w.keepAbove = false; w.noBorder = {self._nb};"
                                   f" const g = [{geo}]; w.frameGeometry = {{x: g[0], y: g[1], width: g[2], height: g[3]}};")

    @Slot(str)
    def floating(self, wid):
        """小窗：约 40% 大小、置顶、放在右上角（像平板的悬浮小窗）。"""
        self._with_window(wid, "w.setMaximize(false, false); w.keepAbove = true; w.noBorder = false;"
                               " const W = Math.round(a.width * 0.42), H = Math.round(a.height * 0.6);"
                               " w.frameGeometry = {x: Math.round(a.x + a.width - W - 24), y: Math.round(a.y + 24), width: W, height: H};")

    @Slot(str)
    def maximize(self, wid):
        self._with_window(wid, f"w.keepAbove = false; w.noBorder = {self._nb}; if (w.maximizable) w.setMaximize(true, true);"
                               " else w.frameGeometry = {x: a.x, y: a.y, width: a.width, height: a.height};")

    @Slot(str)
    def minimize(self, wid):
        self._with_window(wid, "w.minimized = true;", focus=False)

    @Slot(str, str)
    def split(self, left, right):
        """左右分屏：两个窗口各占一半。"""
        self.tile(left, "left")
        self.tile(right, "right")

    # ---------- 平板模式 ----------
    @property
    def _nb(self):
        return "true" if self._tablet else "false"

    @Property(bool, notify=tabletChanged)
    def tablet(self):
        return self._tablet

    @Slot(bool)
    def setTablet(self, on):
        self._tablet = bool(on)
        WIN_CFG.parent.mkdir(parents=True, exist_ok=True)
        WIN_CFG.write_text(json.dumps({"tablet": self._tablet}))
        self._load_bridge()
        # 现有窗口：平板模式 → 最大化的去标题栏；桌面模式 → 全部恢复标题栏
        self._oneshot(f"""
const ws = workspace.windowList();
for (let i = 0; i < ws.length; i++) {{
    const w = ws[i];
    if (!w.normalWindow || w.skipTaskbar || w.resourceClass === "lumen" || w.transient) continue;
    {"if (w.maximizable && !w.keepAbove) { w.noBorder = true; w.setMaximize(true, true); }" if self._tablet else "w.noBorder = false;"}
}}""")
        self.tabletChanged.emit()

    # ---------- 手柄：对“当前应用窗口”（叠放最上面的普通窗口）操作 ----------
    @Slot(str)
    def targetOp(self, op):
        bodies = {
            "max":   f"w.keepAbove = false; w.noBorder = {self._nb}; if (w.maximizable) w.setMaximize(true, true); else w.frameGeometry = {{x: a.x, y: a.y, width: a.width, height: a.height}}; workspace.activeWindow = w;",
            "left":  f"w.setMaximize(false, false); w.keepAbove = false; w.noBorder = {self._nb}; w.frameGeometry = {{x: Math.round(a.x), y: Math.round(a.y), width: Math.round(a.width / 2 - 3), height: Math.round(a.height)}}; workspace.activeWindow = w;",
            "right": f"w.setMaximize(false, false); w.keepAbove = false; w.noBorder = {self._nb}; w.frameGeometry = {{x: Math.round(a.x + a.width / 2 + 3), y: Math.round(a.y), width: Math.round(a.width / 2 - 3), height: Math.round(a.height)}}; workspace.activeWindow = w;",
            "float": "w.setMaximize(false, false); w.keepAbove = true; w.noBorder = false; const W = Math.round(a.width * 0.42), H = Math.round(a.height * 0.6); w.frameGeometry = {x: Math.round(a.x + a.width - W - 24), y: Math.round(a.y + 56), width: W, height: H}; workspace.activeWindow = w;",
            "min":   "w.minimized = true;",
            "close": "w.closeWindow();",
        }
        body = bodies.get(op)
        if not body:
            return
        self._oneshot(f"""
function isLumen(w) {{ return w.resourceClass === "lumen" || w.desktopFileName === "lumen"; }}
const s = workspace.stackingOrder;
for (let i = s.length - 1; i >= 0; i--) {{
    const w = s[i];
    if (isLumen(w) || w.caption === "LumenHandle" || !w.normalWindow || w.skipTaskbar || w.minimized) continue;
    if (!(w.onAllDesktops || w.desktops.indexOf(workspace.currentDesktop) >= 0)) continue;
    const a = workspace.clientArea(KWin.MaximizeArea, w);
    if (w.fullScreen) w.fullScreen = false;
    {body}
    break;
}}""")

    @Slot()
    def home(self):
        """回到 Lumen 主页。"""
        self._oneshot("""
const ws = workspace.windowList();
for (let i = 0; i < ws.length; i++) {
    const w = ws[i];
    if ((w.resourceClass === "lumen" || w.desktopFileName === "lumen") && w.caption !== "LumenHandle" && w.caption !== "LumenSidebar") {
        w.minimized = false; workspace.activeWindow = w; break; }
}""")

    @Slot()
    def reload(self):
        self._load_bridge()
