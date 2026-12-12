"""窗口管理器：Lumen 合成器里所有应用窗口的状态和布局（不依赖任何外部合成器）。

QML 负责画面和 Wayland 协议；这里只算“每个窗口该在哪、多大、谁在最上面”。
每个窗口的位置由它的模式推出来，所以工作区一变（旋转、屏幕键盘弹出）自动重排。
"""
import json
import time
from pathlib import Path

from PySide6.QtCore import QObject, Signal, Slot, Property

WIN_CFG = Path.home() / ".config/lumen/windows.json"
GAP = 6

# 多分屏布局：格子 [x, y, w, h]（0~1 的比例），按窗口最近使用顺序填进去
LAYOUTS = {
    "2":  [[0, 0, .5, 1], [.5, 0, .5, 1]],
    "3":  [[0, 0, .5, 1], [.5, 0, .5, .5], [.5, .5, .5, .5]],
    "3c": [[0, 0, 1/3, 1], [1/3, 0, 1/3, 1], [2/3, 0, 1/3, 1]],
    "4":  [[0, 0, .5, .5], [.5, 0, .5, .5], [0, .5, .5, .5], [.5, .5, .5, .5]],
    "6":  [[0, 0, 1/3, .5], [1/3, 0, 1/3, .5], [2/3, 0, 1/3, .5], [0, .5, 1/3, .5], [1/3, .5, 1/3, .5], [2/3, .5, 1/3, .5]],
}
TILES = {"left": [0, 0, .5, 1], "right": [.5, 0, .5, 1], "top": [0, 0, 1, .5], "bottom": [0, .5, 1, .5]}


def cell_rect(area, cell):
    """比例格子 → 像素矩形，相邻格子之间留 GAP。"""
    ax, ay, aw, ah = area
    cx, cy, cw, ch = cell
    x0, y0 = ax + cx * aw, ay + cy * ah
    x1, y1 = ax + (cx + cw) * aw, ay + (cy + ch) * ah
    x0 += GAP / 2 if cx > 0 else 0
    y0 += GAP / 2 if cy > 0 else 0
    x1 -= GAP / 2 if cx + cw < 0.999 else 0
    y1 -= GAP / 2 if cy + ch < 0.999 else 0
    return round(x0), round(y0), round(x1 - x0), round(y1 - y0)


class Window(QObject):
    changed = Signal()
    closeRequested = Signal()

    def __init__(self, wid, app_id, caption, pid=0, parent=None):
        super().__init__(parent)
        self._wid, self.app_id, self.caption, self.pid = wid, app_id, caption, pid
        self.mode = "max"            # max / cell / float / dialog
        self.cell = [0, 0, 1, 1]
        self.float_rect = None
        self.rect = (0, 0, 0, 0)
        self._z = 0
        self._minimized = False
        self._active = False
        self.parent_wid = ""

    @Property(str, constant=True)
    def wid(self): return self._wid

    @Property(int, notify=changed)
    def px(self): return self.rect[0]

    @Property(int, notify=changed)
    def py(self): return self.rect[1]

    @Property(int, notify=changed)
    def pw(self): return self.rect[2]

    @Property(int, notify=changed)
    def ph(self): return self.rect[3]

    @Property(int, notify=changed)
    def stack(self): return self._z

    @Property(bool, notify=changed)
    def minimized(self): return self._minimized

    @Property(bool, notify=changed)
    def active(self): return self._active

    @Property(str, notify=changed)
    def layoutMode(self): return self.mode

    @Property(str, notify=changed)
    def title(self): return self.caption


class WindowManager(QObject):
    windowsChanged = Signal()
    tabletChanged = Signal()
    areaChanged = Signal()
    edgeTriggered = Signal(str)          # home / control / intent
    windowReady = Signal(str)            # 新窗口已经画出第一帧

    def __init__(self, apps=None, config=WIN_CFG):
        super().__init__()
        self._apps, self._config = apps, config
        self._wins = {}
        self._seq = self._ztop = 0
        self._area = (0, 44, 1440, 838)
        self._screen = (0, 0, 1440, 900)
        self._auto = True                 # 按有没有实体键盘自动切平板 / 桌面；用户手动切过就不再自动
        self._pend, self._pend_kind = None, "2"
        try:
            self._tablet = bool(json.loads(config.read_text()).get("tablet", True))
        except Exception:
            self._tablet = True

    # ---------- 合成器侧 ----------
    @Slot(str, str, int, str, result=QObject)
    def add(self, app_id, caption, pid, parent_wid):
        self._seq += 1
        w = Window(f"w{self._seq}", app_id, caption, pid, self)
        before = self._visible_ids()
        self._wins[w.wid] = w
        if parent_wid in self._wins:
            w.mode, w.parent_wid = "dialog", parent_wid
        elif not self._tablet:
            w.mode = "float"
        self._raise(w)
        if self._pend and time.monotonic() - self._pend[1] < 20 and w.mode != "dialog":
            keep, self._pend = self._pend[0], None
            ids = [i for i in keep if i in self._wins] + [w.wid]
            if len(ids) > 1:
                self.layoutIds(ids, self._pend_kind)
        elif w.mode == "max":
            pass
        self._apply(before)
        return w

    @Slot(str)
    def remove(self, wid):
        w = self._wins.pop(wid, None)
        if not w:
            return
        # 对话框跟着父窗口走；焦点交给下面那个
        for d in self._wins.values():
            if d.parent_wid == wid:
                d.parent_wid = ""
        if w._active:
            self._focus_top()
        w.deleteLater()
        self._apply()

    @Slot(str, str, str)
    def describe(self, wid, app_id, caption):
        w = self._wins.get(wid)
        if w and (w.app_id, w.caption) != (app_id, caption):
            w.app_id, w.caption = app_id, caption
            w.changed.emit()
            self.windowsChanged.emit()

    @Slot(str, int, int)
    def naturalSize(self, wid, width, height):
        """对话框 / 小窗：按客户端自己给的大小居中。"""
        w = self._wins.get(wid)
        if w and w.mode == "dialog" and width > 0 and height > 0 and (width, height) != w.rect[2:]:
            ax, ay, aw, ah = self._area
            width, height = min(width, aw), min(height, ah)
            w.rect = (ax + (aw - width) // 2, ay + (ah - height) // 2, width, height)
            w.changed.emit()

    @Slot(str, int, int)
    def fixedSize(self, wid, width, height):
        """固定大小的小窗（钥匙环密码框、关于框…）：不铺满、不拉伸，按它自己的大小居中，当对话框对待。"""
        w = self._wins.get(wid)
        if not w or w.mode == "dialog":
            return
        w.mode = "dialog"
        self._raise(w)
        w.rect = (0, 0, 0, 0)
        self.naturalSize(wid, width, height)
        self._apply()
        self.windowsChanged.emit()

    @Slot(str)
    def ready(self, wid):
        self.windowReady.emit(wid)

    @Slot(int, int, int, int)
    def setArea(self, x, y, width, height):
        if width > 0 and height > 0 and (x, y, width, height) != self._area:
            self._area = (x, y, width, height)
            self.areaChanged.emit()
            self._apply()

    @Slot(int, int)
    def setScreen(self, width, height):
        self._screen = (0, 0, width, height)
        self._apply()

    @Slot(str, float, float)
    def unsnapAt(self, wid, px, py):
        """拖动最大化 / 贴边的窗口：先还原成普通窗口，标题栏仍在手指（指针）下面。"""
        w = self._wins.get(wid)
        if not w or w.mode not in ("max", "cell"):
            return
        ax, ay, aw, ah = self._area
        width, height = (w.float_rect or (0, 0, round(aw * .55), round(ah * .7)))[2:]
        rel = (px - w.rect[0]) / max(1, w.rect[2])
        w.float_rect = (round(px - width * rel), max(ay, round(py - 17)), width, height)
        w.mode = "float"
        self._raise(w)
        self._apply()

    @Slot(str)
    def toggleMax(self, wid):
        w = self._wins.get(wid)
        if w:
            self.floating(wid) if w.mode in ("max", "cell", "full") else self.maximize(wid)

    @Slot(str)
    def fullscreen(self, wid):
        w = self._wins.get(wid)
        if w:
            w.prev_mode = w.mode
            self._set(wid, "full")

    @Slot(str)
    def unfullscreen(self, wid):
        w = self._wins.get(wid)
        if w and w.mode == "full":
            self._set(wid, getattr(w, "prev_mode", "max"))

    @Slot(str, str)
    def snap(self, wid, side):
        """Super+方向键 / 拖到屏幕边缘：左右半屏、上=最大化、下=还原或最小化。"""
        w = self._wins.get(wid)
        if not w:
            return
        if side == "up":
            self.maximize(wid)
        elif side == "down":
            self.floating(wid) if w.mode in ("max", "cell") else self.minimize(wid)
        elif side in ("left", "right"):
            if w.mode == "cell" and w.cell == TILES["right" if side == "left" else "left"]:
                self.floating(wid)                     # 从右半屏往左 = 回到中间（Windows 的习惯）
            else:
                self.tile(wid, side)

    @Slot(str, int, int)
    def resizeTo(self, wid, width, height):
        """客户端自己拖边框改了大小（GTK 等自带标题栏的应用）。"""
        w = self._wins.get(wid)
        if w and w.mode == "float" and width > 100 and height > 80:
            x, y = w.rect[:2]
            if (width, height) != tuple(w.rect[2:]):
                w.float_rect = (x, y, width, height)
                self._apply()

    @Slot(str, int, int)
    def clientSize(self, wid, width, height):
        """小窗画出来比要求的大（应用有最小尺寸，比如计算器）：按实际大小记下，并挪回工作区里，别压住 Dock / 状态栏。"""
        w = self._wins.get(wid)
        if not w or w.mode != "float" or width <= 0 or height <= 0:
            return
        x, y, rw, rh = w.rect
        if width <= rw + 2 and height <= rh + 2:
            return
        ax, ay, aw, ah = self._area
        width, height = max(width, rw), max(height, rh)
        x = min(max(ax, x), max(ax, ax + aw - width))
        y = min(max(ay, y), max(ay, ay + ah - height))
        w.float_rect = (x, y, width, height)
        self._apply()

    @Slot(bool)
    def autoMode(self, has_keyboard):
        """接上键盘 → 桌面模式（窗口、任务栏常驻）；拔掉 → 平板模式。用户手动切过就听用户的。"""
        if self._auto and self._tablet == bool(has_keyboard):
            self._set_tablet(not has_keyboard)

    @Slot(str, int, int)
    def moveBy(self, wid, dx, dy):
        w = self._wins.get(wid)
        if w and w.mode == "float":
            x, y, width, height = w.rect
            ax, ay, aw, ah = self._area
            x = max(ax - width + 80, min(ax + aw - 80, x + dx))
            y = max(ay, min(ay + ah - 48, y + dy))
            w.float_rect = (x, y, width, height)
            self._apply()

    @Slot(str, int, int, int, int)
    def resizeEdge(self, wid, dx, dy, dw, dh):
        """拖边框：左 / 上边会同时移动窗口。"""
        w = self._wins.get(wid)
        if w and w.mode == "float":
            x, y, width, height = w.rect
            nw, nh = max(320, width + dw), max(220, height + dh)
            if dx:
                x += width - nw
            if dy:
                y += height - nh
            w.float_rect = (x, y, nw, nh)
            self._apply()

    @Slot(str, int, int)
    def resizeBy(self, wid, dw, dh):
        w = self._wins.get(wid)
        if w and w.mode == "float":
            x, y, width, height = w.rect
            w.float_rect = (x, y, max(320, width + dw), max(240, height + dh))
            self._apply()

    # ---------- 内部 ----------
    def _raise(self, w):
        self._ztop += 1
        w._z = self._ztop
        w._minimized = False
        for o in self._wins.values():
            if o._active != (o is w):
                o._active = o is w
                o.changed.emit()

    def _stack(self):
        return sorted(self._wins.values(), key=lambda w: -w._z)

    def _focus_top(self):
        top = next((w for w in self._stack() if not w._minimized), None)
        for o in self._wins.values():
            if o._active != (o is top):
                o._active = o is top
                o.changed.emit()

    def _geometry(self, w):
        ax, ay, aw, ah = self._area
        if w.mode == "max":
            return self._area
        if w.mode == "full":
            return self._screen
        if w.mode == "cell":
            return cell_rect(self._area, w.cell)
        if w.mode == "float":
            if not w.float_rect:
                width, height = round(aw * .62), round(ah * .78)
                n = (int(w.wid[1:]) % 5 - 2) * 30
                w.float_rect = (ax + (aw - width) // 2 + n, ay + (ah - height) // 2 + n, width, height)
            x, y, width, height = w.float_rect
            width, height = min(width, aw), min(height, ah)
            return (max(ax - width + 80, min(x, ax + aw - 80)), max(ay, min(y, ay + ah - 48)), width, height)
        return w.rect                 # dialog

    def _apply(self, _before=None):
        for w in self._wins.values():
            g = self._geometry(w)
            if g != w.rect:
                w.rect = g
            sig = (w.rect, w.mode, w._z, w._active, w._minimized)
            if getattr(w, "_last_sig", None) != sig:
                w._last_sig = sig
                w.changed.emit()
        self.windowsChanged.emit()

    def _visible_ids(self):
        """没最小化的应用窗口，最近使用的在前。"""
        return [w.wid for w in self._stack() if not w._minimized and w.mode != "dialog"]

    def _set(self, wid, mode, cell=None, focus=True):
        w = self._wins.get(wid)
        if not w:
            return
        w.mode = mode
        if cell:
            w.cell = list(cell)
        if focus:
            self._raise(w)
        self._apply()

    # ---------- 对 QML / 意图栏 / 助手 ----------
    @Property("QVariantList", notify=windowsChanged)
    def windows(self):
        out = []
        for w in sorted(self._wins.values(), key=lambda w: w._z):
            a = self._match_app(w.app_id)
            out.append({"id": w.wid, "z": w._z, "here": True, "caption": w.caption, "cls": w.app_id,
                        "desktop": w.app_id, "active": w._active, "minimized": w._minimized,
                        "above": w.mode == "float", "mode": w.mode, "geo": list(w.rect), "pid": w.pid,
                        "icon": a["icon"] if a else (w.app_id or "application-x-executable"),
                        "appName": a["name"] if a else (w.app_id or "窗口")})
        return out

    def _match_app(self, key):
        if not key or not self._apps:
            return None
        return self._apps.by_id(key + ".desktop") or next(
            (x for x in self._apps._apps if x["id"].lower().removesuffix(".desktop").endswith(key.lower())), None)

    @Property(bool, notify=windowsChanged)
    def covered(self):
        """有应用盖在主页上（壁纸可以停、手柄和侧栏要出现）。"""
        return any(not w._minimized for w in self._wins.values())

    @Property(bool, notify=windowsChanged)
    def fullscreenActive(self):
        """最上面的窗口是全屏（看视频、演示）：顶栏和任务栏让开。"""
        top = next((w for w in self._stack() if not w._minimized), None)
        return bool(top) and top.mode == "full"

    @Property(str, notify=windowsChanged)
    def target(self):
        """手柄操作的“当前窗口”。"""
        return next(iter(self._visible_ids()), "")

    @Property(bool, notify=windowsChanged)
    def targetFloating(self):
        t = self._wins.get(self.target)
        return bool(t) and t.mode == "float"           # 小窗自带标题栏，不需要手柄

    @Property("QVariantList", notify=windowsChanged)
    def targetRect(self):
        t = self._wins.get(self.target)
        return list(t.rect) if t else []

    @Slot(str)
    def activate(self, wid):
        w = self._wins.get(wid)
        if w:
            self._raise(w)
            for d in self._wins.values():            # 它的对话框要盖在它上面
                if d.parent_wid == wid:
                    self._raise(d)
            self._apply()

    @Slot(str)
    def close(self, wid):
        w = self._wins.get(wid)
        if w:
            w.closeRequested.emit()

    @Slot()
    def closeTop(self):
        self.targetOp("close")

    @Slot(str)
    def minimize(self, wid):
        w = self._wins.get(wid)
        if w:
            w._minimized, w._active = True, False
            self._focus_top()
            self._apply()

    @Slot()
    def home(self):
        for w in self._wins.values():
            w._minimized, w._active = True, False
        self._apply()

    @Slot(str, str)
    def tile(self, wid, side):
        if side in TILES:
            self._set(wid, "cell", TILES[side])

    @Slot(str, str)
    def split(self, left, right):
        self.tile(left, "left")
        self.tile(right, "right")

    @Slot(str)
    def floating(self, wid):
        w = self._wins.get(wid)
        if w:
            w.float_rect = None
            self._set(wid, "float")

    @Slot(str)
    def maximize(self, wid):
        self._set(wid, "max")

    @Slot(str)
    def layout(self, kind):
        """把开着的窗口按布局铺开；不够就从最小化里补，多出来的最小化。"""
        cells = LAYOUTS.get(kind)
        if not cells:
            return
        vis = self._visible_ids()
        rest = [w.wid for w in self._stack() if w._minimized and w.mode != "dialog"]
        ids = (vis + rest)[:len(cells)]
        for i in vis:
            if i not in ids:
                self._wins[i]._minimized = True
        self.layoutIds(ids, kind)

    @Slot("QVariantList", str)
    def layoutIds(self, ids, kind):
        ids = [str(i) for i in ids if str(i) in self._wins]
        cells = LAYOUTS.get(kind) or LAYOUTS["2"]
        ids = ids[:len(cells)]
        if not ids:
            return
        if len(ids) < len(cells):            # 窗口不够：换成能放下的布局
            if len(ids) == 1:
                return self.maximize(ids[0])
            cells = LAYOUTS[{2: "2", 3: "3", 4: "4", 5: "6"}[len(ids)]]
        for wid, cell in reversed(list(zip(ids, cells))):
            w = self._wins[wid]
            w.mode, w.cell = "cell", list(cell)
            self._raise(w)
        self._apply()

    @Slot(str)
    def launchSplit(self, app_id):
        vis = self._visible_ids()
        self._pend_kind = {0: "2", 1: "2", 2: "3", 3: "4"}.get(len(vis), "6")
        self._pend = (vis[:5], time.monotonic())
        self._apps.launch(app_id)

    @Slot(str)
    def targetOp(self, op):
        t = self.target
        if not t:
            return
        if op == "max":
            self.maximize(t)
        elif op in TILES:
            self.tile(t, op)
        elif op == "float":
            self.floating(t)
        elif op == "min":
            self.minimize(t)
        elif op == "close":
            self.close(t)

    # ---------- 平板 / 桌面模式 ----------
    @Property(bool, notify=tabletChanged)
    def tablet(self):
        return self._tablet

    @Slot(bool)
    def setTablet(self, on):
        self._auto = False
        self._set_tablet(on)

    def _set_tablet(self, on):
        self._tablet = bool(on)
        self._config.parent.mkdir(parents=True, exist_ok=True)
        self._config.write_text(json.dumps({"tablet": self._tablet}))
        for w in self._wins.values():
            if w.mode not in ("dialog", "full"):
                w.mode = "max" if self._tablet else "float"
        self._apply()
        self.tabletChanged.emit()
