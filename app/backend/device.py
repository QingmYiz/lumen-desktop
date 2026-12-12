"""独立会话里原本由桌面环境负责的设备事务：自动旋转、息屏、背光、电源。"""
import re
import subprocess
from pathlib import Path

from PySide6.QtCore import QEvent, QObject, QProcess, QTimer, Signal, Slot, Property

BACKLIGHT = next(iter(sorted(Path("/sys/class/backlight").glob("*"))), None)
# 传感器朝向 → 画面顺时针旋转角度（面板本身是竖屏：右边朝上 = 内容顺时针转 90°）
ANGLES = {"normal": 0, "right-up": 90, "bottom-up": 180, "left-up": 270}
IDLE_MS = 5 * 60 * 1000


def set_backlight(raw):
    """经 logind 写背光：当前会话的用户无需 root。"""
    if not BACKLIGHT:
        return False
    return subprocess.run(
        ["busctl", "call", "org.freedesktop.login1", "/org/freedesktop/login1/session/auto",
         "org.freedesktop.login1.Session", "SetBrightness", "ssu", "backlight", BACKLIGHT.name, str(int(raw))],
        capture_output=True, timeout=3).returncode == 0


_bl_procs = set()          # 运行中的 busctl，留引用防止被回收


def _write_sysfs_backlight(raw):
    try:
        (BACKLIGHT / "brightness").write_text(str(int(raw)))
    except OSError:
        pass


def set_backlight_async(raw):
    """异步写背光，避免拖滑块或息屏时阻塞合成器主线程。
    经 logind 写失败（busctl 起不来或返回非 0）时退回直接写 sysfs（有 udev 规则授权时可用）。"""
    if not BACKLIGHT:
        return False
    p = QProcess()
    _bl_procs.add(p)

    def done(code=0, status=None, failed=False):
        if p not in _bl_procs:
            return
        _bl_procs.discard(p)
        if failed or code != 0 or status == QProcess.ExitStatus.CrashExit:
            _write_sysfs_backlight(raw)
        p.deleteLater()

    p.finished.connect(lambda code, status: done(code, status))
    p.errorOccurred.connect(lambda err: done(failed=True) if err == QProcess.ProcessError.FailedToStart else None)
    p.start("busctl", ["call", "org.freedesktop.login1", "/org/freedesktop/login1/session/auto",
                       "org.freedesktop.login1.Session", "SetBrightness", "ssu", "backlight", BACKLIGHT.name,
                       str(int(raw))])
    return True


class Device(QObject):
    changed = Signal()

    def __init__(self, rotation=None, parent=None):
        super().__init__(parent)
        self._fixed = rotation is not None
        self._angle = rotation or 0
        self._portrait = False
        self._blank = False
        self._inhibit = False
        self._started = False
        self._saved = None
        self._buf = ""
        self._idle = QTimer(self, interval=IDLE_MS, singleShot=True, timeout=lambda: self.setBlank(True))
        self._sensor = QProcess(self)
        self._sensor.readyReadStandardOutput.connect(self._read)

    def start(self, panel_portrait):
        """只在直接驱动屏幕时调用：开自动旋转和闲置息屏。"""
        self._started = True
        self._portrait = panel_portrait
        if not self._fixed:
            self._angle = 90 if panel_portrait else 0
            self._sensor.start("monitor-sensor", ["--accel"])
        if not self._inhibit and not self._blank:
            self._idle.start()
        self.changed.emit()

    def stop(self):
        self._sensor.kill()
        self._sensor.waitForFinished(500)

    def _read(self):
        self._buf += bytes(self._sensor.readAllStandardOutput()).decode(errors="replace")
        *lines, self._buf = self._buf.split("\n")
        for line in lines:
            m = re.search(r"orientation(?: changed)?: ([a-z-]+)", line)
            if m and m.group(1) in ANGLES and not self._locked:
                angle = ANGLES[m.group(1)]
                if angle != self._angle:
                    self._angle = angle
                    self.changed.emit()

    _locked = False

    @Property(int, notify=changed)
    def rotation(self): return self._angle

    @Property(bool, notify=changed)
    def rotationLocked(self): return self._locked

    @Slot()
    def toggleRotationLock(self):
        self._locked = not self._locked
        self.changed.emit()

    @Property(bool, notify=changed)
    def idleInhibited(self): return self._inhibit

    @Slot(bool)
    def setInhibitIdle(self, on):
        """全屏视频或媒体播放中暂停闲置息屏，结束后恢复计时。"""
        on = bool(on)
        if on == self._inhibit:
            return
        self._inhibit = on
        if on:
            self._idle.stop()
        elif self._started and not self._blank:
            self._idle.start()
        self.changed.emit()

    @Property(bool, notify=changed)
    def blank(self): return self._blank

    @Slot(bool)
    def setBlank(self, on):
        if on == self._blank:
            return
        self._blank = on
        if on:
            self._idle.stop()
        try:
            if on:
                self._saved = int((BACKLIGHT / "brightness").read_text())
                set_backlight_async(0)
            elif self._saved:
                set_backlight_async(self._saved)
        except Exception:
            pass
        if not on and self._started and not self._inhibit and not self._idle.isActive():
            self._idle.start()
        self.changed.emit()

    @Slot()
    def toggleBlank(self):
        self.setBlank(not self._blank)

    def eventFilter(self, _obj, e):
        if self._idle.isActive() and e.type() in (QEvent.TouchBegin, QEvent.TouchUpdate, QEvent.MouseMove,
                                                  QEvent.MouseButtonPress, QEvent.KeyPress):
            self._idle.start()
        return False

    @Slot(str)
    def power(self, what):
        if what in ("poweroff", "reboot", "suspend"):
            QProcess.startDetached("systemctl", [what, "-i"] if what != "suspend" else [what])
