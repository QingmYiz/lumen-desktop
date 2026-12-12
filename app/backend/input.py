"""输入路由：直接驱动屏幕（eglfs + libinput）时，桌面自己负责的那部分输入体验。

- 鼠标跟着画面转：面板是竖屏、横着用时，libinput 给的位移是面板方向的，要转成用户看到的方向。
  做法：自己维护一个“虚拟指针”，原始事件吞掉、按旋转后的位置重发；原始指针靠近边缘时拉回中心，
  这样往哪个方向都能一直移动。
- 光标显示：用鼠标 / 触控板时显示，手指一碰就隐藏（和 GNOME、Windows 一样）。
- 外接键盘 / 鼠标检测：接了键盘就不弹屏幕键盘；接了鼠标可切桌面模式。
- 屏幕键盘：应用里的输入框拿到焦点（Wayland text-input 打开）时弹出，失焦收起。
- 逃生键：Ctrl+Alt+Backspace 立即退出 Lumen，回到登录界面。
"""
import math
from pathlib import Path

from PySide6.QtCore import QEvent, QObject, QPoint, QPointF, QTimer, Qt, Signal, Slot, Property
from PySide6.QtGui import (QCursor, QGuiApplication, QInputDevice, QInputMethodQueryEvent, QMouseEvent,
                           QPointingDevice, QWheelEvent)

MOUSE_EVENTS = (QEvent.MouseMove, QEvent.MouseButtonPress, QEvent.MouseButtonRelease, QEvent.MouseButtonDblClick)
POINTER_TYPES = (QInputDevice.DeviceType.Mouse, QInputDevice.DeviceType.TouchPad)


def rotate(dx, dy, angle):
    """把用户看到的方向上的位移，换成窗口（面板）坐标里的位移。画面顺时针转了 angle 度。"""
    a = math.radians(angle)
    c, s = round(math.cos(a)), round(math.sin(a))
    return dx * c - dy * s, dx * s + dy * c


def _bits(words):
    """/proc/bus/input/devices 里的位图（高位字在前，每字 64 位）→ 整数。"""
    v = 0
    for w in words.split():
        v = (v << 64) | int(w, 16)
    return v


def scan_input_devices(text=None):
    """读内核的输入设备表，分出实体键盘、鼠标 / 触控板、触摸屏。
    libinput 不会把键盘登记成 QInputDevice，所以不能靠 Qt 的设备列表判断“接没接键盘”。"""
    if text is None:
        try:
            text = Path("/proc/bus/input/devices").read_text()
        except OSError:
            return [], [], []
    kbd, ptr, touch = [], [], []
    for block in text.split("\n\n"):
        name, b = "", {}
        for line in block.splitlines():
            if line.startswith("N: Name="):
                name = line[8:].strip().strip('"')
            elif line.startswith("B: "):
                k, _, v = line[3:].partition("=")
                b[k] = _bits(v)
        if not name:
            continue
        ev, key, rel, prop = b.get("EV", 0), b.get("KEY", 0), b.get("REL", 0), b.get("PROP", 0)
        letters = all(key >> c & 1 for c in (16, 17, 18, 30, 31, 32, 44, 45, 46, 57))   # QWE ASD ZXC 空格
        if ev >> 1 & 1 and letters:
            kbd.append(name)
        if prop >> 1 & 1:                                   # INPUT_PROP_DIRECT：触摸屏 / 手写笔
            touch.append(name)
        elif (ev >> 2 & 1 and rel & 3 == 3 and key >> 0x110 & 1) or (prop & 1 and ev >> 3 & 1):
            ptr.append(name)                                # 相对位移 + 左键，或 INPUT_PROP_POINTER 触控板
    return kbd, ptr, touch


class InputRouter(QObject):
    changed = Signal()
    cursorMoved = Signal()
    emergency = Signal()
    overview = Signal()                  # 单按 Super（GNOME 的“活动”）
    switcher = Signal(str)               # Alt+Tab：start / next / prev / commit / cancel

    def __init__(self, device, parent=None):
        super().__init__(parent)
        self._device = device              # 提供 rotation
        self._window = None
        self._active = False               # 只在 eglfs 下改写鼠标事件
        self._pos = QPointF(-100, -100)    # 虚拟指针，窗口坐标
        self._raw = None                   # 上一次原始位置
        self._echo = None                  # 我们自己 setPos 产生的那一次移动
        self._sending = False
        self._visible = False
        self._has_kbd = False
        self._has_ptr = False
        self._osk_wanted = False
        self._names = ([], [], [])
        self._super_alone = False
        self._switching = False
        self._osk_check = QTimer(self, interval=150, singleShot=True, timeout=self._update_osk)
        self._poll = QTimer(self, interval=400, timeout=self._update_osk)
        self._scan_devices()
        app = QGuiApplication.instance()
        app.focusObjectChanged.connect(lambda *_: self._osk_check.start())
        im = QGuiApplication.inputMethod()
        im.cursorRectangleChanged.connect(self._osk_check.start)
        im.inputItemClipRectangleChanged.connect(self._osk_check.start)
        self._devscan = QTimer(self, interval=2000, timeout=self._scan_devices)
        self._devscan.start()
        self._polling = True

    @Slot(bool)
    def setActive(self, on):
        """息屏时停掉周期性输入设备与 OSK 轮询，唤醒时恢复。"""
        on = bool(on)
        if on == self._polling:
            return
        self._polling = on
        if on:
            self._scan_devices()
            self._devscan.start()
            if self._window is not None:
                self._poll.start()
        else:
            self._devscan.stop()
            self._poll.stop()

    # ---------- 设置 ----------
    def attach(self, window, active):
        self._window = window
        self._active = active
        if active:
            # 硬件光标交给我们画：系统光标设成空白（保留它，才能用 setPos 把原始指针拉回中心）
            QGuiApplication.setOverrideCursor(QCursor(Qt.BlankCursor))
            g = window.geometry()
            self._pos = QPointF(g.width() / 2, g.height() / 2)
        self._poll.start()

    # ---------- 设备 ----------
    def _scan_devices(self):
        kbd, ptr, touch = scan_input_devices()
        self._names = (kbd, ptr, touch)
        k, p = bool(kbd), bool(ptr)
        if (k, p) != (self._has_kbd, self._has_ptr):
            self._has_kbd, self._has_ptr = k, p
            if not p:
                self._visible = False
            self.changed.emit()
            self._osk_check.start()

    @Property(bool, notify=changed)
    def hasKeyboard(self): return self._has_kbd

    @Property(bool, notify=changed)
    def hasPointer(self): return self._has_ptr

    @Property(bool, notify=changed)
    def cursorVisible(self): return self._visible

    @Property(float, notify=cursorMoved)
    def x(self): return self._pos.x()

    @Property(float, notify=cursorMoved)
    def y(self): return self._pos.y()

    @Property(str, notify=changed)
    def devices(self):
        k, p, t = self._names
        return f"键盘 {k or '无'}；鼠标/触控板 {p or '无'}；触摸 {t or '无'}"

    def _show_cursor(self, on):
        if on != self._visible:
            self._visible = on
            self.changed.emit()

    # ---------- 屏幕键盘 ----------
    def _update_osk(self):
        obj = QGuiApplication.focusObject()
        want = False
        if obj is not None and "WaylandQuick" in obj.metaObject().className():
            q = QInputMethodQueryEvent(Qt.ImEnabled)
            QGuiApplication.sendEvent(obj, q)
            want = bool(q.value(Qt.ImEnabled))
        if want == self._osk_wanted:
            return
        self._osk_wanted = want
        im = QGuiApplication.inputMethod()
        if want and not self._has_kbd:
            im.show()
        elif not want:
            im.hide()

    @Slot()
    def showKeyboard(self):
        QGuiApplication.inputMethod().show()

    # ---------- 事件 ----------
    def eventFilter(self, obj, ev):
        t = ev.type()
        if t in (QEvent.KeyPress, QEvent.KeyRelease) and obj is self._window:
            return self._key(t, ev)
        if t == QEvent.KeyPress:
            if ev.key() == Qt.Key_Backspace and ev.modifiers() & Qt.ControlModifier and ev.modifiers() & Qt.AltModifier:
                self.emergency.emit()
                return True
            return False
        if t == QEvent.TouchBegin:
            self._show_cursor(False)
            return False
        if self._sending or obj is not self._window:
            return False
        if t in MOUSE_EVENTS or t == QEvent.Wheel:
            dev = ev.pointingDevice()
            if dev is None or dev.type() not in POINTER_TYPES:
                return False                 # 触摸合成的鼠标事件：照常走
            if t != QEvent.Wheel and ev.source() != Qt.MouseEventNotSynthesized:
                return False
            if not self._active:
                self._pos = ev.position()
                self._show_cursor(True)
                self.cursorMoved.emit()
                return False
            return self._route(t, ev)
        return False

    SUPER = (Qt.Key_Meta, Qt.Key_Super_L, Qt.Key_Super_R)

    def _key(self, t, ev):
        """合成器级按键：Ctrl+Alt+Backspace 逃生、单按 Super 打开概览、按住 Alt 连按 Tab 切换窗口。"""
        k, mods = ev.key(), ev.modifiers()
        if t == QEvent.KeyPress:
            if k == Qt.Key_Backspace and mods & Qt.ControlModifier and mods & Qt.AltModifier:
                self.emergency.emit()
                return True
            self._super_alone = k in self.SUPER and not ev.isAutoRepeat() if k in self.SUPER else False
            if k in (Qt.Key_Tab, Qt.Key_Backtab) and mods & Qt.AltModifier and not mods & Qt.ControlModifier:
                back = k == Qt.Key_Backtab or bool(mods & Qt.ShiftModifier)
                if not self._switching:
                    self._switching = True
                    self.switcher.emit("start")
                self.switcher.emit("prev" if back else "next")
                return True
            if self._switching:
                if k == Qt.Key_Escape:
                    self._switching = False
                    self.switcher.emit("cancel")
                elif k in (Qt.Key_Left, Qt.Key_Right):
                    self.switcher.emit("prev" if k == Qt.Key_Left else "next")
                return True                   # 切换中其他键都不给应用
            return False
        # KeyRelease
        if self._switching and k == Qt.Key_Alt:
            self._switching = False
            self.switcher.emit("commit")
            return True
        if k in self.SUPER and self._super_alone and not ev.isAutoRepeat():
            self._super_alone = False
            self.overview.emit()
            return True
        return False

    def _route(self, t, ev):
        raw = ev.position()
        if t == QEvent.MouseMove:
            if self._echo is not None and (raw - self._echo).manhattanLength() < 1.5:
                self._echo = None
                self._raw = raw
                return True
            if self._raw is not None:
                dx, dy = raw.x() - self._raw.x(), raw.y() - self._raw.y()
                rx, ry = rotate(dx, dy, self._device.rotation)
                g = self._window.geometry()
                self._pos = QPointF(min(max(self._pos.x() + rx, 0), g.width() - 1),
                                    min(max(self._pos.y() + ry, 0), g.height() - 1))
            self._raw = raw
            self._recenter(raw)
            self._show_cursor(True)
            self.cursorMoved.emit()
            self._resend_mouse(t, ev)
            return True
        if t == QEvent.Wheel:
            self._sending = True
            try:
                w = QWheelEvent(self._pos, self._window.mapToGlobal(self._pos), ev.pixelDelta(), ev.angleDelta(),
                                ev.buttons(), ev.modifiers(), ev.phase(), ev.inverted(), Qt.MouseEventNotSynthesized,
                                ev.pointingDevice())
                QGuiApplication.sendEvent(self._window, w)
            finally:
                self._sending = False
            return True
        self._show_cursor(True)
        self._resend_mouse(t, ev)
        return True

    def _recenter(self, raw):
        """原始指针离边缘太近就拉回中心，下一次移动才不会被边缘挡住。"""
        g = self._window.geometry()
        m = 120
        if raw.x() < m or raw.y() < m or raw.x() > g.width() - m or raw.y() > g.height() - m:
            c = QPoint(g.width() // 2, g.height() // 2)
            self._echo = QPointF(c)
            QCursor.setPos(self._window.screen(), self._window.mapToGlobal(c))

    def _resend_mouse(self, t, ev):
        self._sending = True
        try:
            e = QMouseEvent(t, self._pos, self._pos, self._window.mapToGlobal(self._pos), ev.button(), ev.buttons(),
                            ev.modifiers(), ev.pointingDevice())
            QGuiApplication.sendEvent(self._window, e)
        finally:
            self._sending = False
