"""系统状态与控制：电池、音量、配色、截图、锁屏。"""
import re
import subprocess
from pathlib import Path

from PySide6.QtCore import QObject, QProcess, QTimer, Signal, Slot, Property

def _find_battery():
    """找电池节点：标准名是 battery，手机/平板移植内核常见 qcom-battmgr-bat。"""
    base = Path("/sys/class/power_supply")
    preferred = base / "battery"
    if (preferred / "capacity").exists():
        return preferred
    for p in sorted(base.glob("*")):
        try:
            if (p / "capacity").exists() and (p / "type").read_text().strip() == "Battery":
                return p
        except Exception:
            continue
    return preferred


BAT = _find_battery()


def _read(p, default=""):
    try:
        return Path(p).read_text().strip()
    except Exception:
        return default


class System(QObject):
    changed = Signal()

    def __init__(self):
        super().__init__()
        self._battery = -1
        self._charging = False
        self._volume = -1.0
        self._muted = False
        self._timer = QTimer(self, interval=15000, timeout=self.refresh)
        self._timer.start()
        self.refresh()

    @Slot()
    def refresh(self):
        """wpctl 要 40ms 左右：放到后台线程，不卡界面。"""
        if getattr(self, "_busy", False):
            return
        self._busy = True
        import threading
        threading.Thread(target=self._refresh_bg, daemon=True).start()

    def _refresh_bg(self):
        try:
            self._refresh_body()
        finally:
            self._busy = False

    def _refresh_body(self):
        cap = _read(BAT / "capacity")
        self._battery = int(cap) if cap.isdigit() else -1
        self._charging = _read(BAT / "status") in ("Charging", "Full")
        try:
            out = subprocess.run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], capture_output=True,
                                 text=True, timeout=2).stdout
            m = re.search(r"Volume:\s*([\d.]+)", out)
            if m:
                self._volume = float(m.group(1))
                self._muted = "MUTED" in out
        except Exception:
            pass
        self.changed.emit()

    @Property(int, notify=changed)
    def battery(self): return self._battery

    @Property(bool, notify=changed)
    def charging(self): return self._charging

    @Property(float, notify=changed)
    def volume(self): return self._volume

    @Property(bool, notify=changed)
    def muted(self): return self._muted

    @Slot(float)
    def setVolume(self, v):
        v = max(0.0, min(1.0, v))
        QProcess.startDetached("wpctl", ["set-volume", "@DEFAULT_AUDIO_SINK@", f"{v:.2f}"])
        self._volume = v
        self.changed.emit()

    @Slot()
    def toggleMute(self):
        QProcess.startDetached("wpctl", ["set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
        self._muted = not self._muted
        self.changed.emit()

    @Slot()
    def screenshot(self):
        QProcess.startDetached("spectacle", ["-r"])

    @Slot()
    def lock(self):
        QProcess.startDetached("loginctl", ["lock-session"])

    @Slot(str)
    def run(self, cmd):
        QProcess.startDetached("bash", ["-lc", cmd])

    @Slot(str)
    def open(self, target):
        QProcess.startDetached("xdg-open", [target])
