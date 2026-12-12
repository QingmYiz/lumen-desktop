"""界面这一侧的助手客户端：连 lumen-agent 后台服务（Unix 套接字），把事件变成 QML 能用的属性和模型。

时间线用 QAbstractListModel：流式文字只更新那一条（dataChanged），不重建整个列表，滚动不掉帧。
"""
import json
import os
import subprocess
from pathlib import Path

from PySide6.QtCore import (QAbstractListModel, QByteArray, QModelIndex, QObject, QProcess, QTimer, Qt, Property,
                            Signal, Slot)
from PySide6.QtNetwork import QLocalSocket

SOCK = Path(os.environ.get("LUMEN_AGENT_SOCK") or Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / "lumen-agent.sock")
ROOT = Path(__file__).resolve().parents[1]

ROLES = ["itemId", "kind", "text", "tool", "summary", "args", "state", "output", "diff", "preview", "secs", "live",
         "risk", "call", "t"]


class Timeline(QAbstractListModel):
    def __init__(self, parent=None):
        super().__init__(parent)
        self._items = []
        self._index = {}

    def roleNames(self):
        return {Qt.UserRole + i: QByteArray(r.encode()) for i, r in enumerate(ROLES)}

    def rowCount(self, parent=QModelIndex()):
        return 0 if parent.isValid() else len(self._items)

    def data(self, index, role=Qt.DisplayRole):
        if not index.isValid():
            return None
        key = ROLES[role - Qt.UserRole] if Qt.UserRole <= role < Qt.UserRole + len(ROLES) else None
        it = self._items[index.row()]
        if key == "itemId":
            return it.get("id")
        v = it.get(key)
        if v is None:
            return False if key == "live" else (0 if key in ("secs", "t") else "")
        return v

    def reset(self, items):
        self.beginResetModel()
        self._items = [dict(i) for i in items]
        self._reindex()
        self.endResetModel()

    def _reindex(self):
        self._index = {it["id"]: n for n, it in enumerate(self._items)}

    def append(self, item):
        n = len(self._items)
        self.beginInsertRows(QModelIndex(), n, n)
        self._items.append(dict(item))
        self._index[item["id"]] = n
        self.endInsertRows()

    def patch(self, iid, data):
        n = self._index.get(iid)
        if n is None:
            return
        self._items[n].update(data)
        ix = self.index(n)
        self.dataChanged.emit(ix, ix)

    def add_text(self, iid, field, text):
        n = self._index.get(iid)
        if n is None:
            return
        self._items[n][field] = self._items[n].get(field, "") + text
        ix = self.index(n)
        self.dataChanged.emit(ix, ix)

    def remove(self, iid):
        n = self._index.get(iid)
        if n is None:
            return
        self.beginRemoveRows(QModelIndex(), n, n)
        self._items.pop(n)
        self.endRemoveRows()
        self._reindex()


class Agent(QObject):
    changed = Signal()            # 连接 / 当前会话状态
    sessionsChanged = Signal()
    schedulesChanged = Signal()
    todosChanged = Signal()
    approvalRequested = Signal(str, str)   # 工具名，摘要（界面可以弹提示）
    history = Signal(str, "QVariantList")  # 定时任务 id，运行记录
    memoryLoaded = Signal(str)
    error = Signal(str)
    streamed = Signal()           # 有新文字（用于自动滚动）

    def __init__(self, kwin=None, apps=None, desk=None):
        super().__init__()
        self.kwin, self.apps, self.desk = kwin, apps, desk
        self._sock = QLocalSocket(self)
        self._sock.readyRead.connect(self._read)
        self._sock.connected.connect(self._on_connected)
        self._sock.disconnected.connect(self._on_lost)
        self._sock.errorOccurred.connect(lambda _e: self._on_lost())
        self._buf = b""
        self._rid = 0
        self._cb = {}
        self._connected = False
        self._sessions, self._schedules, self._models, self._tools = [], [], [], []
        self._has_key = False
        self._cur = None          # 当前会话 meta
        self._todos = []
        self._draft = {"mode": "ask", "model": "deepseek-flash", "effort": "high"}
        self._timeline = Timeline(self)
        self._pending = {}        # 文字增量先攒着，每 33ms 刷一次（≤30 次/秒）
        self._flush = QTimer(self, interval=33, singleShot=True)
        self._flush.timeout.connect(self._flush_deltas)
        self._retry = QTimer(self, interval=1500, singleShot=True)
        self._retry.timeout.connect(self._connect)
        self._spawned = False
        self._connect()

    # ---------- 连接 ----------
    def _connect(self):
        if self._sock.state() != QLocalSocket.UnconnectedState:
            return
        self._sock.connectToServer(str(SOCK))

    def _on_connected(self):
        self._connected = True
        self._req({"op": "hello", "desktop": True}, self._on_hello)
        self.changed.emit()

    def _on_lost(self):
        was = self._connected
        self._connected = False
        self._buf = b""
        self._cb.clear()
        if was:
            self.changed.emit()
        if not self._spawned and not SOCK.exists():
            self._start_daemon()
        self._retry.start()

    def _start_daemon(self):
        """优先用 systemd 用户服务；没有就直接拉起进程（异步不阻塞 UI 线程）。"""
        self._spawned = True
        p = QProcess(self)
        def done(code, _status):
            p.deleteLater()
            if code != 0:
                py = ROOT.parent / "venv/bin/python"
                QProcess.startDetached(str(py if py.exists() else "python3"), ["-m", "agentd.server"], str(ROOT))
        p.finished.connect(done)
        p.start("systemctl", ["--user", "start", "lumen-agent.service"])

    def _on_hello(self, r):
        self._sessions = r.get("sessions", [])
        self._schedules = r.get("schedules", [])
        self._models = r.get("models", [])
        self._tools = r.get("tools", [])
        self._has_key = r.get("hasKey", False)
        self.sessionsChanged.emit()
        self.schedulesChanged.emit()
        if self._cur:
            self.open(self._cur["id"])
        elif os.environ.get("LUMEN_AGENT_OPEN") and self._sessions:      # 测试：直接打开某个会话
            want = os.environ["LUMEN_AGENT_OPEN"]
            self.open(next((s["id"] for s in self._sessions if s["title"].startswith(want)), self._sessions[0]["id"]))
        self.changed.emit()

    def _req(self, obj, cb=None):
        if not self._connected:
            self.error.emit("助手服务未连接")
            return
        self._rid += 1
        obj["rid"] = str(self._rid)
        if cb:
            self._cb[obj["rid"]] = cb
        self._sock.write((json.dumps(obj, ensure_ascii=False) + "\n").encode())

    def _read(self):
        self._buf += bytes(self._sock.readAll())
        while b"\n" in self._buf:
            line, self._buf = self._buf.split(b"\n", 1)
            try:
                m = json.loads(line)
            except Exception:
                continue
            if "rid" in m:
                cb = self._cb.pop(m["rid"], None)
                if not m.get("ok"):
                    self.error.emit(m.get("error", "出错了"))
                elif cb:
                    cb(m)
            else:
                self._event(m)

    # ---------- 事件 ----------
    def _mine(self, m):
        return self._cur is not None and m.get("sid") == self._cur["id"]

    def _event(self, m):
        ev = m.get("ev")
        if ev == "delta" and self._mine(m):
            k = (m["id"], m["field"])
            self._pending[k] = self._pending.get(k, "") + m["text"]
            if not self._flush.isActive():
                self._flush.start()
            return
        self._flush_deltas()
        if ev == "item" and self._mine(m):
            self._timeline.append(m["item"])
            self.streamed.emit()
        elif ev == "patch" and self._mine(m):
            self._timeline.patch(m["id"], m["data"])
            self.streamed.emit()
        elif ev == "remove" and self._mine(m):
            self._timeline.remove(m["id"])
        elif ev == "tool_progress" and self._mine(m):
            self._timeline.patch(m["id"], {"output": m["text"]})
        elif ev == "todos" and self._mine(m):
            self._todos = m.get("items", [])
            self.todosChanged.emit()
        elif ev in ("state", "done") and self._mine(m):
            self._cur.update(m["meta"])
            self.changed.emit()
        elif ev == "sessions":
            self._sessions = m["items"]
            self.sessionsChanged.emit()
        elif ev == "schedules":
            self._schedules = m["items"]
            self.schedulesChanged.emit()
        elif ev == "approval":
            self.approvalRequested.emit(m.get("tool", ""), m.get("summary", ""))
        elif ev == "desktop_req":
            self._desktop(m)

    def _flush_deltas(self):
        if not self._pending:
            return
        p, self._pending = self._pending, {}
        for (iid, field), text in p.items():
            self._timeline.add_text(iid, field, text)
        self.streamed.emit()

    def _desktop(self, m):
        op, a = m.get("op"), m.get("args") or {}
        try:
            if op == "windows":
                res = [{"id": w.get("id"), "appName": w.get("appName"), "caption": w.get("caption", ""),
                        "minimized": w.get("minimized", False)} for w in (self.kwin.windows if self.kwin else [])]
            elif op == "apps":
                res = [{"id": x["id"], "name": x["name"]} for x in (self.apps.filter(a.get("query", "")) if self.apps else [])]
            elif op == "launch":
                q = a.get("app", "")
                hit = self.apps.filter(q) if self.apps else []
                aid = q if any(x["id"] == q for x in (self.apps.all if self.apps else [])) else (hit[0]["id"] if hit else "")
                if not aid:
                    res = {"error": f"没找到应用：{q}"}
                else:
                    self.apps.launch(aid)
                    res = f"已启动 {next((x['name'] for x in self.apps.all if x['id'] == aid), aid)}"
            elif op == "layout":
                k = a.get("kind")
                if k == "max":
                    vis = self.kwin._visible_ids()
                    if not vis:
                        raise RuntimeError("没有可见窗口")
                    self.kwin.maximize(vis[0])
                else:
                    self.kwin.layout(k)
                res = "ok"
            elif op == "brightness":
                self.desk.setBrightness(a.get("percent", 50) / 100)
                res = "ok"
            else:
                res = {"error": f"不支持的桌面操作 {op}"}
        except Exception as e:
            res = {"error": f"{type(e).__name__}: {e}"}
        self._req({"op": "desktop_resp", "for": m["qid"], "res": res})

    # ---------- QML 属性 ----------
    @Property(bool, notify=changed)
    def connected(self): return self._connected

    @Property(bool, notify=changed)
    def hasKey(self): return self._has_key

    @Property("QVariantList", notify=sessionsChanged)
    def sessions(self): return self._sessions

    @Property("QVariantList", notify=schedulesChanged)
    def schedules(self): return self._schedules

    @Property("QVariantList", notify=changed)
    def models(self): return self._models

    @Property("QVariantList", notify=changed)
    def tools(self): return self._tools

    @Property(QObject, constant=True)
    def timeline(self): return self._timeline

    @Property("QVariantList", notify=todosChanged)
    def todos(self): return self._todos

    @Property(str, notify=changed)
    def currentId(self): return self._cur["id"] if self._cur else ""

    def _g(self, k, d=""):
        return (self._cur or {}).get(k, d)

    @Property(str, notify=changed)
    def title(self): return self._g("title", "新对话")

    @Property(str, notify=changed)
    def state(self): return self._g("state", "idle")

    @Property(str, notify=changed)
    def status(self): return self._g("status")

    @Property(str, notify=changed)
    def mode(self): return self._g("mode", self._draft["mode"])

    @Property(str, notify=changed)
    def model(self): return self._g("model", self._draft["model"])

    @Property(str, notify=changed)
    def effort(self): return self._g("effort", self._draft["effort"])

    @Property(float, notify=changed)
    def cost(self): return float(self._g("cost", 0.0) or 0.0)

    @Property(int, notify=changed)
    def tokens(self): return int(self._g("tokens", 0) or 0)

    @Property(bool, notify=changed)
    def busy(self): return self._g("state") in ("running", "waiting")

    # ---------- QML 操作 ----------
    @Slot()
    def newSession(self):
        self._cur = None
        self._todos = []
        self._timeline.reset([])
        self.todosChanged.emit()
        self.changed.emit()

    @Slot(str)
    def open(self, sid):
        def done(r):
            s = r["session"]
            self._cur = {k: v for k, v in s.items() if k not in ("timeline", "todos")}
            self._timeline.reset(s.get("timeline", []))
            self._todos = s.get("todos", [])
            self.todosChanged.emit()
            self.changed.emit()
            self.streamed.emit()
        self._req({"op": "open", "sid": sid}, done)

    @Slot(str)
    def send(self, text):
        text = text.strip()
        if not text:
            return
        if not self._cur:
            # 新会话：先建会话再发，保证首条消息的事件也能收到
            def made(r):
                s = r["session"]
                self._cur = {k: v for k, v in s.items() if k not in ("timeline", "todos")}
                self._timeline.reset([])
                self.changed.emit()
                self._req({"op": "send", "sid": s["id"], "text": text})
            self._req({"op": "new", **self._draft}, made)
        else:
            self._req({"op": "send", "sid": self._cur["id"], "text": text})

    @Slot()
    def stop(self):
        if self._cur:
            self._req({"op": "stop", "sid": self._cur["id"]})

    @Slot(str, str)
    def answer(self, call, decision):
        if self._cur:
            self._req({"op": "answer", "sid": self._cur["id"], "call": call, "decision": decision})

    def _set(self, key, val):
        if self._cur:
            self._req({"op": "set", "sid": self._cur["id"], key: val},
                      lambda r: (self._cur.update(r["meta"]), self.changed.emit()))
        self._draft[key] = val
        self.changed.emit()

    @Slot(str)
    def setMode(self, v): self._set("mode", v)

    @Slot(str)
    def setModel(self, v): self._set("model", v)

    @Slot(str)
    def setEffort(self, v): self._set("effort", v)

    @Slot(str)
    def deleteSession(self, sid):
        if self._cur and self._cur["id"] == sid:
            self.newSession()
        self._req({"op": "delete", "sid": sid})

    @Slot("QVariantMap")
    def saveSchedule(self, task):
        self._req({"op": "sched_save", "task": dict(task)})

    @Slot(str)
    def deleteSchedule(self, tid): self._req({"op": "sched_delete", "id": tid})

    @Slot(str, bool)
    def toggleSchedule(self, tid, on): self._req({"op": "sched_toggle", "id": tid, "on": on})

    @Slot(str)
    def runSchedule(self, tid): self._req({"op": "sched_run", "id": tid})

    @Slot(str)
    def loadHistory(self, tid):
        self._req({"op": "sched_history", "id": tid}, lambda r: self.history.emit(tid, r["items"]))

    @Slot()
    def loadMemory(self):
        self._req({"op": "memory_get"}, lambda r: self.memoryLoaded.emit(r["text"]))

    @Slot(str)
    def saveMemory(self, text):
        self._req({"op": "memory_set", "text": text})

    @Slot()
    def refreshKey(self):
        self._req({"op": "hello", "desktop": True}, self._on_hello)
