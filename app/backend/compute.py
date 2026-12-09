"""算力岛后端：实例状态、实时花费、看门狗倒计时、开关机。

全部通过本机的 autodl 命令完成（网页接口 + SSH），异步执行不卡界面。
"""
import json
import time
from datetime import datetime
from pathlib import Path

from PySide6.QtCore import QObject, QProcess, QTimer, Signal, Slot, Property

AUTODL = str(Path.home() / ".local/bin/autodl")
NOGPU_PRICE = 0.10


class Compute(QObject):
    changed = Signal()
    busyChanged = Signal()
    message = Signal(str)          # 给界面弹提示

    def __init__(self):
        super().__init__()
        self._status = "unknown"     # shutdown / running / starting / stopping / unknown
        self._mode = "gpu"           # gpu / non_gpu
        self._gpu = ""
        self._region = ""
        self._price = 0.0
        self._started = 0.0
        self._guard = {}
        self._busy = ""              # 正在执行的操作说明
        self._history = []           # GPU 利用率，画波形
        self._procs = set()
        self._instances = []
        self._prefer = ""

        self._poll = QTimer(self, interval=4000, timeout=self.refresh)
        self._poll.start()
        self._guard_timer = QTimer(self, interval=3000, timeout=self._poll_guard)
        self._tick = QTimer(self, interval=1000, timeout=self.changed.emit)   # 花费每秒跳动
        self.refresh()

    # ---------- 异步执行 autodl ----------
    def _run(self, args, done=None, timeout_ms=180000):
        p = QProcess(self)
        self._procs.add(p)

        def finished(code, _status):
            try:
                out = bytes(p.readAllStandardOutput()).decode(errors="replace")
                err = bytes(p.readAllStandardError()).decode(errors="replace")
            except RuntimeError:      # 程序退出时对象已销毁
                return
            self._procs.discard(p)
            p.deleteLater()
            if done:
                done(code, out, err)

        p.finished.connect(finished)
        p.start(AUTODL, args)
        def kill_if_stuck():
            try:
                if p in self._procs and p.state() != QProcess.NotRunning:
                    p.kill()
            except RuntimeError:      # 已经结束并释放
                pass
        QTimer.singleShot(timeout_ms, kill_if_stuck)

    @Slot()
    def refresh(self):
        def done(code, out, err):
            if code != 0:
                self._status = "unknown"
                self.message.emit("算力岛：" + (err.strip().splitlines() or ["无法获取状态"])[-1].replace("autodl: ", ""))
                self._poll.setInterval(30000)
                self.changed.emit()
                return
            try:
                inst = json.loads(out)[0]
            except Exception:
                return
            self._status = inst.get("status", "unknown")
            self._mode = inst.get("start_mode") or "gpu"
            self._gpu = inst.get("gpu") or ""
            self._region = inst.get("region_name") or ""
            self._price = NOGPU_PRICE if self._mode == "non_gpu" else (inst.get("payg_price") or 0) / 1000
            try:
                self._started = datetime.fromisoformat(inst["started_at"]).timestamp()
            except Exception:
                self._started = 0
            running = self._status == "running"
            # 这是 AutoDL 网页内部接口：低频轮询。运行中 15 秒（看门狗走 SSH，另有 3 秒刷新），关机时 2 分钟
            self._poll.setInterval(5000 if self._busy else 15000 if running else 120000)
            if running:
                self._guard_timer.start(); self._tick.start()
            else:
                self._guard_timer.stop(); self._tick.stop(); self._guard = {}
                self._history = []
            self.changed.emit()
        self._run(["json"], done, timeout_ms=30000)
        self._run(["json-all"], self._on_all, timeout_ms=30000)
        if not self._prefer:
            self._run(["gpu-prefer"], lambda c, o, e: self._set_prefer(o), timeout_ms=5000)

    def _on_all(self, code, out, err):
        if code == 0:
            try:
                self._instances = json.loads(out); self.changed.emit()
            except Exception:
                pass

    def _set_prefer(self, out):
        self._prefer = out.split("：", 1)[-1].split("（")[0].strip()
        self.changed.emit()

    @Property("QVariantList", notify=changed)
    def instances(self):
        cur = None
        try:
            cur = (Path.home() / ".config/autodl/instance").read_text().strip()
        except Exception:
            pass
        return [{"uuid": i["uuid"], "status": i["status"], "gpu": i.get("gpu") or "", "region": i.get("region_name") or "",
                 "price": (i.get("payg_price") or 0) / 1000, "current": i["uuid"] == cur} for i in self._instances]

    @Property(str, notify=changed)
    def prefer(self): return self._prefer

    @Slot(str)
    def use(self, uuid):
        self._run(["use", uuid], lambda c, o, e: (self.message.emit("默认实例已切换" if c == 0 else "切换失败"), self.refresh()), 10000)

    @Slot(str, str)
    def sync(self, direction, path):
        """push / pull 文件，终端里显示进度。"""
        QProcess.startDetached("konsole", ["--hold", "-e", AUTODL, direction, path])

    def _poll_guard(self):
        if self._status != "running":
            return

        def done(code, out, err):
            if code != 0:
                return
            g = {}
            for kv in out.split():
                if "=" in kv:
                    k, v = kv.split("=", 1)
                    g[k] = v
            self._guard = g
            try:
                u = int(g.get("util", "0"))
                self._history = (self._history + [u])[-40:]
            except ValueError:
                pass
            self.changed.emit()
        self._run(["ssh", "cat /root/.lumen/state"], done, timeout_ms=10000)

    # ---------- 对 QML 暴露 ----------
    @Property(str, notify=changed)
    def status(self): return self._status

    @Property(str, notify=changed)
    def mode(self): return self._mode

    @Property(str, notify=changed)
    def gpu(self): return self._gpu

    @Property(str, notify=changed)
    def region(self): return self._region

    @Property(float, notify=changed)
    def price(self): return self._price

    @Property(float, notify=changed)
    def cost(self):
        """本次开机已花费（元），按秒计。"""
        if self._status != "running" or not self._started:
            return 0.0
        return max(0.0, time.time() - self._started) / 3600 * self._price

    @Property(int, notify=changed)
    def uptime(self):
        return int(time.time() - self._started) if self._status == "running" and self._started else 0

    @Property(int, notify=changed)
    def idleLeft(self):
        """距离看门狗自动关机还有多少秒；-1 表示忙或未知。"""
        g = self._guard
        if g.get("state") == "idle":
            try:
                return max(0, int(g.get("left", "-1")))
            except ValueError:
                return -1
        return -1

    @Property(str, notify=changed)
    def guardState(self): return self._guard.get("state", "")

    @Property(float, notify=changed)
    def gpuUtil(self):
        return float(self._history[-1]) if self._history else 0.0

    @Property("QVariantList", notify=changed)
    def history(self): return self._history

    @Property(str, notify=busyChanged)
    def busy(self): return self._busy

    def _set_busy(self, s):
        self._busy = s
        self.busyChanged.emit()

    @Slot(str)
    def boot(self, mode):
        """mode: gpu / nogpu"""
        if self._busy:
            return
        self._set_busy("无卡开机中…" if mode == "nogpu" else "开卡中…")
        self._status = "starting"; self.changed.emit()

        def done(code, out, err):
            self._set_busy("")
            swapped = "换下一台" in err
            if code == 0:
                self.message.emit(("首选显卡没货，已自动换卡开机" if swapped else "已开机") + "，看门狗就位")
            else:
                self.message.emit("开机失败：" + (err.strip().splitlines() or ["未知错误"])[-1].replace("autodl: ", ""))
            self.refresh()
        self._run(["boot", "-n"] if mode == "nogpu" else ["boot"], done)

    @Slot()
    def off(self):
        if self._busy:
            return
        self._set_busy("关机中…")
        self._status = "stopping"; self.changed.emit()

        def done(code, out, err):
            self._set_busy("")
            self.message.emit("已关机，停止计费")
            QTimer.singleShot(3000, self.refresh)
        self._run(["off", "-y"], done, timeout_ms=60000)

    @Slot(str)
    def hold(self, dur):
        def done(code, out, err):
            self.message.emit(out.strip() if code == 0 else "暂停失败")
            self._poll_guard()
        self._run(["hold", dur], done, timeout_ms=20000)

    @Slot(str)
    def runJob(self, cmd):
        """把一条命令交给 autodl run（自动选模式），在终端里显示进度。"""
        QProcess.startDetached("konsole", ["--hold", "-e", AUTODL, "run", cmd])
        self.message.emit("已交给云端执行：" + cmd)
