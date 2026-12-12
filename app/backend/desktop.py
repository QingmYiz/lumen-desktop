"""桌面能力：亮度、夜间模式、勿扰、媒体控制、系统监视、最近文件、文件搜索。

全部走本机现成接口：sysfs、logind / MPRIS 的 D-Bus、/proc。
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

from backend.device import BACKLIGHT, set_backlight_async

HOME = Path.home()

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
    filesFound = Signal(str, "QVariantList")     # 查询词, 结果
    message = Signal(str)

    def __init__(self):
        super().__init__()
        self._dnd = False
        self._night = False
        self._bright = self._read_bright()
        self._media = {}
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

    @Slot(float)
    def setBrightness(self, v):
        if not BACKLIGHT:
            return
        v = max(0.08, min(1.0, v))            # 不允许调到全黑
        try:
            mx = int((BACKLIGHT / "max_brightness").read_text())
            raw = max(1, int(v ** 2.2 * mx))
            if not set_backlight_async(raw):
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
        self._night = not self._night          # 合成器自己叠一层暖色
        self.changed.emit()

    @Property(bool, notify=changed)
    def dnd(self): return self._dnd

    @Slot()
    def toggleDnd(self):
        self._dnd = not self._dnd
        self.changed.emit()

    # ================= 媒体（MPRIS）=================
    def _players(self):
        try:
            out = subprocess.run(["busctl", "--user", "list", "--acquired", "--no-legend"],
                                 capture_output=True, text=True, timeout=2).stdout
            return [line.split()[0] for line in out.splitlines() if line.startswith("org.mpris.MediaPlayer2.")]
        except Exception:
            return []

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
        if not self._media or cmd not in ("PlayPause", "Play", "Pause", "Next", "Previous", "Stop"):
            return
        QProcess.startDetached("busctl", ["--user", "call", self._media["player"],
                                          "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", cmd])
        QTimer.singleShot(400, self._tick_slow)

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
        if abs(b - self._bright) > 0.01:
            self._bright = b
            self.changed.emit()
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
