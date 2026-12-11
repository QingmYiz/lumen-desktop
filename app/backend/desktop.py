"""桌面能力：亮度、夜间模式、勿扰、剪贴板、媒体控制、虚拟桌面、系统监视、最近文件、文件搜索。

全部走本机现成接口：sysfs、KWin / Klipper / MPRIS 的 D-Bus、/proc。
"""
import json
import os
import re
import shutil
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import unquote, urlparse

from PySide6.QtCore import QObject, QProcess, QTimer, Signal, Slot, Property
from PySide6.QtDBus import QDBusConnection, QDBusInterface

BACKLIGHT = next(iter(sorted(Path("/sys/class/backlight").glob("*"))), None)
HOME = Path.home()

# Plasma 的 PowerDevil：优先用它调亮度，避免直接写 sysfs 时的权限问题
KDE_POWER = "org.kde.Solid.PowerManagement"
KDE_BRIGHTNESS = "/org/kde/Solid/PowerManagement/Actions/BrightnessControl"
KDE_BRIGHTNESS_IFACE = "org.kde.Solid.PowerManagement.Actions.BrightnessControl"

# 疑似密钥 / 令牌：在剪贴板界面里只显示打码，不显示原文，也不会被送给 AI
_SECRET = [
    re.compile(r"eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"),     # JWT
    re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    re.compile(r"\b(sk|pk|rk|ghp|gho|xox[abp]|AKIA)[-_]?[A-Za-z0-9]{16,}"),
    re.compile(r"(?i)(password|passwd|token|secret|api[_-]?key)\s*[:=]\s*\S{6,}"),
]


def looks_secret(s):
    t = s.strip()
    if any(p.search(t) for p in _SECRET):
        return True
    # 一整段 32 位以上、无空格、字母数字混合的串
    return bool(re.fullmatch(r"[A-Za-z0-9+/=_.\-]{32,}", t)) and bool(re.search(r"\d", t)) and bool(re.search(r"[A-Za-z]", t))


def _busctl_get(dest, path, iface, prop):
    try:
        out = subprocess.run(["busctl", "--user", "get-property", dest, path, iface, prop, "--json=short"],
                             capture_output=True, text=True, timeout=2).stdout
        return json.loads(out)["data"] if out else None
    except Exception:
        return None


class Desktop(QObject):
    changed = Signal()
    statsChanged = Signal()
    mediaChanged = Signal()
    clipChanged = Signal()
    filesFound = Signal(str, "QVariantList")     # 查询词, 结果
    message = Signal(str)

    def __init__(self):
        super().__init__()
        self._bus = QDBusConnection.sessionBus()
        self._dnd = False
        self._night = False
        self._bright = self._read_bright()
        self._desktops, self._curDesk = [], ""
        self._media = {}
        self._clip = []
        self._cpu_prev = None
        self._cpu_hist, self._mem_hist = [], []
        self._stats = {}
        self._search = None

        self._fast = QTimer(self, interval=2000, timeout=self._tick_stats); self._fast.start()
        self._slow = QTimer(self, interval=5000, timeout=self._tick_slow); self._slow.start()
        self._active = True
        self._tick_stats(); self._tick_slow()

    # ================= 亮度 =================
    def _read_bright(self):
        try:
            raw = int((BACKLIGHT / "brightness").read_text()) / int((BACKLIGHT / "max_brightness").read_text())
            return raw ** (1 / 2.2)
        except Exception:
            return -1.0

    @Slot(bool)
    def setActive(self, on):
        """Lumen 被应用盖住时停掉轮询（省 CPU，不拖慢前台应用）；回到前台立即刷新一次。"""
        if on == self._active:
            return
        self._active = on
        if on:
            self._tick_stats(); self._tick_slow(); self._fast.start(); self._slow.start()
        else:
            self._fast.stop(); self._slow.stop()

    @Property(float, notify=changed)
    def brightness(self): return self._bright

    def _set_brightness_kde(self, raw):
        """Plasma 下走 PowerDevil；返回 False 表示服务不可用，由调用方回退 sysfs。"""
        try:
            r = subprocess.run(
                ["busctl", "--user", "call", KDE_POWER, KDE_BRIGHTNESS,
                 KDE_BRIGHTNESS_IFACE, "setBrightness", "i", str(raw)],
                capture_output=True, text=True, timeout=2)
            return r.returncode == 0
        except Exception:
            return False

    @Slot(float)
    def setBrightness(self, v):
        if not BACKLIGHT:
            return
        v = max(0.08, min(1.0, v))            # 不允许调到全黑
        try:
            mx = int((BACKLIGHT / "max_brightness").read_text())
            raw = max(1, int(v ** 2.2 * mx))
            if self._set_brightness_kde(raw):
                self._bright = v
                self.changed.emit()
                return
            (BACKLIGHT / "brightness").write_text(str(raw))
            self._bright = v
            self.changed.emit()
        except Exception as e:
            self.message.emit(f"调亮度失败：{e}")

    # ================= 夜间模式 / 勿扰 =================
    @Property(bool, notify=changed)
    def nightLight(self): return self._night

    @Slot()
    def toggleNight(self):
        on = not self._night
        subprocess.run(["kwriteconfig6", "--file", "kwinrc", "--group", "NightColor", "--key", "Active", "true" if on else "false"])
        if on:   # 常亮模式（不依赖定位/时间表），色温 4200K
            subprocess.run(["kwriteconfig6", "--file", "kwinrc", "--group", "NightColor", "--key", "Mode", "Constant"])
            subprocess.run(["kwriteconfig6", "--file", "kwinrc", "--group", "NightColor", "--key", "NightTemperature", "4200"])
        QDBusInterface("org.kde.KWin", "/KWin", "org.kde.KWin", self._bus).call("reconfigure")
        self._night = on
        self.changed.emit()

    @Property(bool, notify=changed)
    def dnd(self): return self._dnd

    @Slot()
    def toggleDnd(self):
        self._dnd = not self._dnd
        self.changed.emit()

    # ================= 虚拟桌面 =================
    @Property("QVariantList", notify=changed)
    def desktops(self):
        return [{"id": d[1], "name": d[2], "index": d[0], "current": d[1] == self._curDesk} for d in self._desktops]

    @Slot(str)
    def switchDesktop(self, did):
        subprocess.Popen(["busctl", "--user", "set-property", "org.kde.KWin", "/VirtualDesktopManager",
                          "org.kde.KWin.VirtualDesktopManager", "current", "s", did])
        self._curDesk = did
        self.changed.emit()

    @Slot()
    def addDesktop(self):
        n = len(self._desktops)
        QDBusInterface("org.kde.KWin", "/VirtualDesktopManager", "org.kde.KWin.VirtualDesktopManager",
                       self._bus).call("createDesktop", n, f"桌面 {n + 1}")
        QTimer.singleShot(300, self._read_desktops)

    @Slot(str)
    def removeDesktop(self, did):
        if len(self._desktops) <= 1:
            return
        QDBusInterface("org.kde.KWin", "/VirtualDesktopManager", "org.kde.KWin.VirtualDesktopManager",
                       self._bus).call("removeDesktop", did)
        QTimer.singleShot(300, self._read_desktops)

    def _read_desktops(self):
        d = _busctl_get("org.kde.KWin", "/VirtualDesktopManager", "org.kde.KWin.VirtualDesktopManager", "desktops")
        c = _busctl_get("org.kde.KWin", "/VirtualDesktopManager", "org.kde.KWin.VirtualDesktopManager", "current")
        if d is not None and (d != self._desktops or c != self._curDesk):
            self._desktops, self._curDesk = d, c or ""
            self.changed.emit()

    # ================= 媒体（MPRIS）=================
    def _players(self):
        names = self._bus.interface().registeredServiceNames().value() or []
        return [n for n in names if n.startswith("org.mpris.MediaPlayer2.")]

    def _read_media(self):
        ps = self._players()
        m = {}
        # 优先正在播放的
        for p in ps:
            st = _busctl_get(p, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "PlaybackStatus")
            meta = _busctl_get(p, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "Metadata") or {}
            def mv(k):
                v = meta.get(k, {}).get("data") if isinstance(meta.get(k), dict) else None
                return ", ".join(v) if isinstance(v, list) else (v or "")
            cand = {"player": p, "app": p.split(".")[-1].split("-")[0].capitalize(), "status": st or "",
                    "title": mv("xesam:title"), "artist": mv("xesam:artist"), "art": mv("mpris:artUrl")}
            if not m or st == "Playing":
                m = cand
            if st == "Playing":
                break
        if m != self._media:
            self._media = m
            self.mediaChanged.emit()

    @Property("QVariantMap", notify=mediaChanged)
    def media(self): return self._media

    @Slot(str)
    def mediaCmd(self, cmd):          # PlayPause / Next / Previous
        if not self._media:
            return
        QDBusInterface(self._media["player"], "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", self._bus).call(cmd)
        QTimer.singleShot(400, self._read_media)

    # ================= 剪贴板（Klipper）=================
    def _klipper(self):
        return QDBusInterface("org.kde.klipper", "/klipper", "org.kde.klipper.klipper", self._bus)

    @Slot()
    def refreshClip(self):
        r = self._klipper().call("getClipboardHistoryMenu")
        items = r.arguments()[0] if r.arguments() else []
        out = []
        for i, s in enumerate(list(items)[:30]):
            sec = looks_secret(s)
            one = " ".join(s.split())
            out.append({"index": i, "secret": sec,
                        "text": "•••••• 疑似密钥 / 令牌（已隐藏，可照常复制）" if sec else one[:240],
                        "kind": "link" if re.match(r"https?://", s.strip()) and not sec else
                                "cmd" if re.match(r"^(sudo |ssh |cd |ls |git |pip |python|bash |autodl )", s.strip()) and not sec else "text"})
        if out != self._clip:
            self._clip = out
            self.clipChanged.emit()

    @Property("QVariantList", notify=clipChanged)
    def clipboard(self): return self._clip

    @Slot(int)
    def copyClip(self, index):
        k = self._klipper()
        r = k.call("getClipboardHistoryItem", index)
        if r.arguments():
            k.call("setClipboardContents", r.arguments()[0])
            self.message.emit("已复制")
            QTimer.singleShot(200, self.refreshClip)

    @Slot()
    def clearClip(self):
        self._klipper().call("clearClipboardHistory")
        self.message.emit("剪贴板历史已清空")
        QTimer.singleShot(200, self.refreshClip)

    # ================= 系统监视 =================
    def _tick_stats(self):
        try:
            f = [int(x) for x in Path("/proc/stat").read_text().split("\n", 1)[0].split()[1:]]
            idle, total = f[3] + f[4], sum(f)
            if self._cpu_prev:
                di, dt = idle - self._cpu_prev[0], total - self._cpu_prev[1]
                cpu = 100 * (1 - di / dt) if dt else 0
                self._cpu_hist = (self._cpu_hist + [round(cpu)])[-40:]
            self._cpu_prev = (idle, total)
            mi = {l.split(":")[0]: int(l.split()[1]) for l in Path("/proc/meminfo").read_text().splitlines() if l.split()[1:]}
            used = (mi["MemTotal"] - mi["MemAvailable"]) / mi["MemTotal"] * 100
            self._mem_hist = (self._mem_hist + [round(used)])[-40:]
            du = shutil.disk_usage(HOME)
            self._stats = {
                "cpu": self._cpu_hist[-1] if self._cpu_hist else 0, "cores": os.cpu_count(),
                "mem": round(used), "memTotal": round(mi["MemTotal"] / 1048576, 1),
                "memUsed": round((mi["MemTotal"] - mi["MemAvailable"]) / 1048576, 1),
                "disk": round(du.used / du.total * 100), "diskFree": round(du.free / 1e9),
                "uptime": int(float(Path("/proc/uptime").read_text().split()[0])),
            }
            self.statsChanged.emit()
        except Exception:
            pass

    @Property("QVariantMap", notify=statsChanged)
    def stats(self): return self._stats

    @Property("QVariantList", notify=statsChanged)
    def cpuHistory(self): return self._cpu_hist

    @Property("QVariantList", notify=statsChanged)
    def memHistory(self): return self._mem_hist

    def _tick_slow(self):
        """外部命令要几十毫秒：放到后台线程，不卡界面（信号会自动排队回主线程）。"""
        if getattr(self, "_slow_busy", False):
            return
        self._slow_busy = True
        import threading
        threading.Thread(target=self._tick_slow_bg, daemon=True).start()

    def _tick_slow_bg(self):
        try:
            self._tick_slow_body()
        finally:
            self._slow_busy = False

    def _tick_slow_body(self):
        b = self._read_bright()
        night = subprocess.run(["kreadconfig6", "--file", "kwinrc", "--group", "NightColor", "--key", "Active"],
                               capture_output=True, text=True).stdout.strip() == "true"
        if abs(b - self._bright) > 0.01 or night != self._night:
            self._bright, self._night = b, night
            self.changed.emit()
        self._read_desktops()
        self._read_media()

    # ================= 最近文件 / 文件搜索 =================
    @Slot(int, result="QVariantList")
    def recentFiles(self, n):
        out = []
        try:
            root = ET.parse(HOME / ".local/share/recently-used.xbel").getroot()
            for b in root.iter("bookmark"):
                u = urlparse(b.get("href", ""))
                if u.scheme != "file":
                    continue
                p = Path(unquote(u.path))
                if not p.exists():
                    continue
                mime = b.find(".//{http://www.freedesktop.org/standards/shared-mime-info}mime-type")
                out.append({"path": str(p), "name": p.name, "dir": str(p.parent).replace(str(HOME), "~"),
                            "mime": mime.get("type") if mime is not None else "", "t": b.get("modified", "")})
        except Exception:
            pass
        if len(out) < n:   # 补充：常用目录里最近改过的文件
            seen = {o["path"] for o in out}
            cand = []
            for d in ["Desktop", "Documents", "Downloads", "Pictures", "桌面", "文档", "下载", "图片", ""]:
                base = HOME / d if d else HOME
                if not base.is_dir():
                    continue
                try:
                    for e in os.scandir(base):
                        if e.is_file() and not e.name.startswith(".") and e.path not in seen:
                            cand.append((e.stat().st_mtime, e.path))
                except Exception:
                    pass
            for mt, path in sorted(cand, reverse=True)[: n - len(out)]:
                pp = Path(path)
                out.append({"path": path, "name": pp.name, "dir": str(pp.parent).replace(str(HOME), "~"), "mime": "",
                            "t": time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(mt))})
        out.sort(key=lambda x: x["t"], reverse=True)
        return out[:n]

    @Slot(str)
    def searchFiles(self, q):
        """异步按文件名搜索家目录（跳过隐藏目录），结果通过 filesFound 回来。"""
        q = q.strip()
        if len(q) < 2:
            return
        old = self._search
        self._search = None
        if old is not None:
            try:
                if old.state() != QProcess.NotRunning:
                    old.kill()
            except RuntimeError:
                pass
        p = QProcess(self)
        self._search = p
        pat = "*" + q.replace("*", "") + "*"

        def done(_c, _s):
            try:
                lines = bytes(p.readAllStandardOutput()).decode(errors="replace").splitlines()
            except RuntimeError:
                return
            res = [{"path": l, "name": os.path.basename(l), "dir": os.path.dirname(l).replace(str(HOME), "~")} for l in lines[:12]]
            if self._search is p:
                self._search = None
            self.filesFound.emit(q, res)
            p.deleteLater()
        p.finished.connect(done)
        p.start("bash", ["-c", 'find "$HOME" -maxdepth 6 \\( -name ".*" -o -name node_modules -o -name venv -o -name __pycache__ \\) -prune -o -iname "$1" -print 2>/dev/null | head -12', "_", pat])
