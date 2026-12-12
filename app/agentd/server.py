"""lumen-agent 后台服务：Unix 套接字，JSON 行协议。界面关了，对话和定时任务照常运行。

请求：{"op": ..., "rid": 可选, ...}；回复：{"rid": ..., "ok": true/false, ...}；推送：{"ev": ...}
"""
import json
import os
import select
import socket
import struct
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path

from . import llm, policy, tools
from .agent import SESS_DIR, Session
from .scheduler import Scheduler, ScheduleError

SOCK = Path(os.environ.get("LUMEN_AGENT_SOCK") or Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / "lumen-agent.sock")


class Client:
    def __init__(self, conn):
        self.conn = conn
        self.wlock = threading.Lock()
        self.desktop = False
        self.wants_desktop = False

    def alive(self):
        """连接是否还活着（对端关闭 / 出错 = 死）。测试用的假连接没有 fileno，算活着。"""
        try:
            fd = self.conn.fileno()
        except (AttributeError, OSError):
            return True
        if fd < 0:
            return False
        try:
            pl = select.poll()
            pl.register(fd, select.POLLIN | select.POLLHUP | select.POLLERR)
            for _fd, evs in pl.poll(0):
                if evs & (select.POLLHUP | select.POLLERR | select.POLLNVAL):
                    return False
                if evs & select.POLLIN:
                    return self.conn.recv(1, socket.MSG_PEEK | socket.MSG_DONTWAIT) != b""
        except BlockingIOError:
            return True
        except OSError:
            return False
        return True

    def send(self, obj):
        data = (json.dumps(obj, ensure_ascii=False) + "\n").encode()
        with self.wlock:
            try:
                self.conn.sendall(data)
                return True
            except OSError:
                return False


class Server:
    def __init__(self, sock_path=SOCK):
        self.sock_path = Path(sock_path)
        self.clients = []
        self.clock = threading.Lock()
        self.slock = threading.RLock()
        self.sessions = {}
        self.desk_wait = {}
        self._load_sessions()
        self.scheduler = Scheduler(self)

    # ---------- 会话 ----------
    def _load_sessions(self):
        SESS_DIR.mkdir(parents=True, exist_ok=True)
        for f in SESS_DIR.glob("*.json"):
            try:
                s = Session.load(self, f)
                self.sessions[s.id] = s
            except Exception as e:
                print("跳过损坏的会话", f.name, e, flush=True)

    def new_session(self, title="新对话", origin="chat", cwd=None):
        s = Session(self, title=title, cwd=cwd)
        s.origin = origin
        with self.slock:
            self.sessions[s.id] = s
        s.save()
        self.broadcast({"ev": "sessions", "items": self.session_list()})
        return s

    def session_list(self):
        with self.slock:
            vals = list(self.sessions.values())
        return [s.meta() for s in sorted(vals, key=lambda x: -x.updated)][:200]

    # ---------- 推送 ----------
    def broadcast(self, obj):
        with self.clock:
            cl = list(self.clients)
        dead = [c for c in cl if not c.send(obj)]
        if dead:
            with self.clock:
                for c in dead:
                    if c in self.clients:
                        self.clients.remove(c)
        if obj.get("ev") in ("state", "done"):
            # 会话列表跟着变
            for c in cl:
                if c not in dead:
                    c.send({"ev": "sessions", "items": self.session_list()})

    def notify(self, title, body=""):
        try:
            subprocess.Popen(["notify-send", "-a", "Lumen 助手", "-i", "dialog-information", title, body[:400]],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception:
            pass

    def notify_approval(self, sess, tool, summary):
        self.broadcast({"ev": "approval", "sid": sess.id, "tool": tool, "summary": summary})
        with self.clock:
            watching = any(c.desktop for c in self.clients)
        if sess.origin != "chat" or not watching:
            self.notify("Lumen 助手等你批准", f"{tool}：{summary[:120]}")

    # ---------- 桌面能力（由界面进程代办）----------
    def desktop_call(self, op, args, timeout=15):
        with self.clock:
            c = next((c for c in self.clients if c.desktop), None)
        if not c:
            if op == "launch":
                r = subprocess.run(["gtk-launch", args["app"]], capture_output=True, text=True, timeout=15)
                return r.stderr.strip() or f"已启动 {args['app']}"
            raise tools.ToolError("Lumen 桌面没有在运行，无法操作窗口")
        rid = uuid.uuid4().hex[:10]
        ev = threading.Event()
        with self.slock:
            self.desk_wait[rid] = {"ev": ev, "res": None}
        c.send({"ev": "desktop_req", "qid": rid, "op": op, "args": args})
        if not ev.wait(timeout):
            with self.slock:
                self.desk_wait.pop(rid, None)
            raise tools.ToolError("桌面没有响应")
        with self.slock:
            res = self.desk_wait.pop(rid, {}).get("res")
        if isinstance(res, dict) and res.get("error"):
            raise tools.ToolError(res["error"])
        return res

    # ---------- 请求处理 ----------
    def _apply_opts(self, s, req, allow_title=False):
        with s.lock:
            if "model" in req and req["model"] is not None:
                if req["model"] not in llm.MODELS:
                    raise ValueError(f"不支持的模型：{req['model']}")
                s.model = req["model"]
            if "effort" in req and req["effort"] is not None:
                if req["effort"] not in ("off", "low", "high", "max"):
                    raise ValueError(f"不支持的思考强度：{req['effort']}")
                s.effort = req["effort"]
            if "mode" in req and req["mode"] is not None:
                if req["mode"] not in policy.MODES:
                    raise ValueError(f"不支持的权限模式：{req['mode']}")
                s.mode = req["mode"]
            if "cwd" in req and req["cwd"] is not None:
                p = policy.resolve(req["cwd"])
                if policy.is_secret_path(p) or not p.is_dir():
                    raise ValueError(f"非法的工作目录：{p}")
                s.cwd = str(p)
            if allow_title and "title" in req and req["title"] is not None:
                s.title = str(req["title"]).strip()[:120] or "新对话"

    def handle(self, c, req):
        op = req.get("op")
        with self.slock:
            s = self.sessions.get(req.get("sid") or "")
        if op == "hello":
            if bool(req.get("desktop")):
                c.wants_desktop = True
                with self.clock:
                    cur = next((x for x in self.clients if x is not c and x.desktop), None)
                    if cur is not None and not cur.alive():
                        cur.desktop = False          # 旧的 Lumen 已经没了，只是这边还没处理到断开
                        cur = None
                    if cur is None:
                        c.desktop = True
            return {"sessions": self.session_list(), "schedules": self.scheduler.list(), "hasKey": bool(llm.api_key()),
                    "models": [{"id": k, **{x: v[x] for x in ("label", "desc")}} for k, v in llm.MODELS.items()],
                    "defaultModel": llm.load_conf()["model"], "tools": [
                        {"name": t["name"], "risk": t["risk"], "desc": t["desc"][:60]} for t in tools.TOOLS.values()]}
        if op == "desktop_resp":
            if not c.desktop:
                return None
            with self.slock:
                w = self.desk_wait.get(req.get("for"))
            if w:
                w["res"] = req.get("res")
                w["ev"].set()
            return None
        if op == "new":
            cwd = req.get("cwd")
            if cwd is not None:
                p = policy.resolve(cwd)
                if policy.is_secret_path(p) or not p.is_dir():
                    raise ValueError(f"非法的工作目录：{p}")
                cwd = str(p)
            s = self.new_session(cwd=cwd)
            self._apply_opts(s, req)
            return {"session": s.full()}
        if op == "open":
            if not s:
                raise KeyError("会话不存在")
            return {"session": s.full()}
        if op == "send":
            if not s:
                s = self.new_session()
                self._apply_opts(s, req)
            ok = s.send(req.get("text", ""), req.get("attachments") or [])
            return {"sid": s.id, "accepted": ok}
        if op == "stop":
            s and s.stop()
            return {}
        if op == "answer":
            s and s.answer(req["call"], req["decision"])
            return {}
        if op == "set":
            if not s:
                raise KeyError("会话不存在")
            self._apply_opts(s, req, allow_title=True)
            s.save()
            s.emit("state", {"meta": s.meta()})
            return {"meta": s.meta()}
        if op == "delete":
            if s:
                s.stop()
                with self.slock:
                    self.sessions.pop(s.id, None)
                try:
                    s.path().unlink()
                except FileNotFoundError:
                    pass
            self.broadcast({"ev": "sessions", "items": self.session_list()})
            return {}
        if op == "sched_list":
            return {"items": self.scheduler.list()}
        if op == "sched_save":
            return {"task": self.scheduler.save(req["task"])}
        if op == "sched_delete":
            self.scheduler.delete(req["id"])
            return {}
        if op == "sched_toggle":
            self.scheduler.toggle(req["id"], req.get("on", True))
            return {}
        if op == "sched_run":
            return {"started": self.scheduler.run_now(req["id"])}
        if op == "sched_history":
            return {"items": self.scheduler.history(req["id"])}
        if op == "memory_get":
            return {"text": tools.MEMORY.read_text() if tools.MEMORY.exists() else ""}
        if op == "memory_set":
            tools.MEMORY.parent.mkdir(parents=True, exist_ok=True)
            tools.MEMORY.write_text(policy.redact(req.get("text", "")))
            return {}
        if op == "ping":
            return {"pong": time.time()}
        raise ValueError(f"未知操作 {op}")

    def serve_client(self, conn):
        if hasattr(socket, "SO_PEERCRED"):
            try:
                _pid, uid, _gid = struct.unpack("3i", conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
                if uid != os.getuid():
                    conn.close()
                    return
            except OSError:
                conn.close()
                return
        c = Client(conn)
        with self.clock:
            self.clients.append(c)
        buf = b""
        try:
            while True:
                data = conn.recv(65536)
                if not data:
                    break
                buf += data
                if len(buf) > 8 * 1024 * 1024:
                    break
                while b"\n" in buf:
                    line, buf = buf.split(b"\n", 1)
                    if not line.strip():
                        continue
                    try:
                        req = json.loads(line)
                        if not isinstance(req, dict):
                            continue
                    except Exception:
                        continue
                    try:
                        res = self.handle(c, req)
                        if res is not None:
                            c.send({"rid": req.get("rid"), "ok": True, **res})
                    except (KeyError, ValueError, ScheduleError) as e:
                        c.send({"rid": req.get("rid"), "ok": False, "error": str(e).strip("'")})
                    except Exception as e:
                        c.send({"rid": req.get("rid"), "ok": False, "error": f"{type(e).__name__}: {e}"})
        except OSError:
            pass
        finally:
            with self.clock:
                if c in self.clients:
                    self.clients.remove(c)
            if c.desktop:
                c.desktop = False
                with self.slock:
                    for w in self.desk_wait.values():
                        w["res"] = {"error": "桌面连接已断开"}
                        w["ev"].set()
                with self.clock:                     # 交给在排队的桌面客户端（Lumen 重启时新连接先到）
                    nxt = next((x for x in self.clients if x.wants_desktop and x.alive()), None)
                    if nxt is not None:
                        nxt.desktop = True
            conn.close()

    def run(self):
        self.sock_path.parent.mkdir(parents=True, exist_ok=True)
        try:
            self.sock_path.unlink()
        except FileNotFoundError:
            pass
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        old = os.umask(0o077)
        srv.bind(str(self.sock_path))
        os.umask(old)
        srv.listen(16)
        self.scheduler.start()
        print(f"lumen-agent 已启动：{self.sock_path}，{len(self.sessions)} 个会话，{len(self.scheduler.tasks)} 个定时任务", flush=True)
        while True:
            conn, _ = srv.accept()
            threading.Thread(target=self.serve_client, args=(conn,), daemon=True).start()


def main():
    Server(sys.argv[1] if len(sys.argv) > 1 else SOCK).run()


if __name__ == "__main__":
    main()
