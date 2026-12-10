"""agent 后台服务测试：用一个假的 DeepSeek 服务端（流式 SSE + 工具调用 + 思考过程），走真实套接字协议。
所有“危险命令”用例都是无害写法：即使拦截失效也不会改动任何东西。数据目录、工作目录都在临时目录里。"""
import json, os, socket, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

TMP = Path(tempfile.mkdtemp(prefix="agtest-"))
os.environ["LUMEN_AGENT_DATA"] = str(TMP / "data")
os.environ["LUMEN_AGENT_KEY"] = "test-key-not-real"
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

SCRIPT = []          # 每次请求弹出一个回复：("tool", name, args) / ("text", "...")
SEEN = []            # 收到的请求体


class Mock(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        SEEN.append(body)
        # 和真 API 一致：思考模式 + 工具时，历史里每条 assistant 都要带 reasoning_content，否则 400
        for m in body["messages"]:
            if m["role"] == "assistant" and "reasoning_content" not in m and body.get("thinking", {}).get("type") == "enabled":
                self.send_response(400); self.end_headers()
                self.wfile.write(b'{"error":{"message":"missing reasoning_content"}}'); return
        step = SCRIPT.pop(0) if SCRIPT else ("text", "完成。")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream"); self.end_headers()
        def ev(d): self.wfile.write(b"data: " + json.dumps({"choices": [{"delta": d}]}).encode() + b"\n\n"); self.wfile.flush()
        ev({"reasoning_content": "想一想"}); ev({"reasoning_content": "……"})
        if step[0] == "tool":
            args = json.dumps(step[2], ensure_ascii=False)
            ev({"tool_calls": [{"index": 0, "id": f"c{len(SEEN)}", "type": "function", "function": {"name": step[1], "arguments": ""}}]})
            ev({"tool_calls": [{"index": 0, "function": {"arguments": args[:5]}}]})
            ev({"tool_calls": [{"index": 0, "function": {"arguments": args[5:]}}]})
        else:
            for ch in [step[1][i:i + 3] for i in range(0, len(step[1]), 3)]:
                ev({"content": ch})
        self.wfile.write(b'data: {"choices":[],"usage":{"prompt_tokens":1000,"completion_tokens":200,"prompt_cache_hit_tokens":800}}\n\n')
        self.wfile.write(b"data: [DONE]\n\n")


http = ThreadingHTTPServer(("127.0.0.1", 0), Mock)
threading.Thread(target=http.serve_forever, daemon=True).start()
os.environ["LUMEN_AGENT_BASE"] = f"http://127.0.0.1:{http.server_port}"
for k in ("https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY", "http_proxy"):
    os.environ.pop(k, None)

from agentd.server import Server
SOCK = TMP / "a.sock"


def start_server():
    srv = Server(SOCK)
    threading.Thread(target=srv.run, daemon=True).start()
    for _ in range(50):
        if SOCK.exists(): break
        time.sleep(0.05)
    return srv


class C:
    def __init__(self):
        self.s = socket.socket(socket.AF_UNIX); self.s.connect(str(SOCK))
        self.f = self.s.makefile("r"); self.evs = []; self.res = {}; self.n = 0
        threading.Thread(target=self._rd, daemon=True).start()
    def _rd(self):
        for l in self.f:
            m = json.loads(l)
            if "rid" in m: self.res[m["rid"]] = m
            else: self.evs.append(m)
    def req(self, op, **kw):
        self.n += 1; rid = str(self.n)
        self.s.sendall((json.dumps({"op": op, "rid": rid, **kw}) + "\n").encode())
        for _ in range(200):
            if rid in self.res: return self.res.pop(rid)
            time.sleep(0.02)
        raise TimeoutError(op)
    def wait(self, pred, t=15):
        end = time.time() + t
        while time.time() < end:
            for e in list(self.evs):
                if pred(e): return e
            time.sleep(0.03)
        raise TimeoutError("等待事件超时")
    def tools(self, sid):
        return [i for i in self.req("open", sid=sid)["session"]["timeline"] if i["kind"] == "tool"]


results = []
def check(name, cond, info=""):
    results.append(bool(cond)); print(("✓ " if cond else "✗ ") + name + ("" if cond else f"  {str(info)[:300]}"))


srv = start_server()
c = C()
h = c.req("hello", desktop=False)
check("握手返回工具和模型", h["ok"] and len(h["tools"]) >= 25 and h["models"], h)

# 1 只读工具自动执行 + reasoning_content 回传
work = TMP / "w"; work.mkdir(); (work / "a.txt").write_text("你好\n第二行\n")
SCRIPT[:] = [("tool", "list_dir", {"path": str(work)}), ("tool", "read_file", {"path": str(work / "a.txt")}), ("text", "a.txt 有两行。")]
sid = c.req("send", text="看看目录")["sid"]
d = c.wait(lambda e: e.get("ev") == "done" and e["sid"] == sid)
s = c.req("open", sid=sid)["session"]
kinds = [i["kind"] for i in s["timeline"]]
td = [i for i in s["timeline"] if i["kind"] == "tool"]
check("只读工具自动执行两次", len(td) == 2 and all(t["state"] == "done" for t in td), td)
check("读到文件内容", "第二行" in td[1]["output"])
check("最终回答", s["timeline"][-1]["kind"] == "assistant" and "两行" in s["timeline"][-1]["text"], kinds)
check("思考过程保存", "thinking" in kinds)
check("没有 400（reasoning_content 已回传）", d["meta"]["state"] == "idle", d)
check("费用统计", s["cost"] > 0)
check("流式 delta 事件", any(e.get("ev") == "delta" for e in c.evs))

# 2 写文件需要审批 → 允许
c.evs.clear()
SCRIPT[:] = [("tool", "write_file", {"path": str(work / "b.txt"), "content": "新文件\n"}), ("text", "写好了")]
c.req("send", sid=sid, text="写个文件")
p = c.wait(lambda e: e.get("ev") == "patch" and e["data"].get("state") == "waiting")
check("写文件停下等审批（带 diff 预览）", not (work / "b.txt").exists() and "+新文件" in p["data"].get("preview", ""), p)
call = next(i for i in c.tools(sid) if i.get("state") == "waiting")["call"]
c.req("answer", sid=sid, call=call, decision="allow")
c.wait(lambda e: e.get("ev") == "done")
check("批准后写入", (work / "b.txt").read_text() == "新文件\n")

# 3 拒绝
c.evs.clear()
SCRIPT[:] = [("tool", "edit_file", {"path": str(work / "a.txt"), "old_string": "你好", "new_string": "再见"}), ("text", "好的，不改了")]
c.req("send", sid=sid, text="改一下")
c.wait(lambda e: e.get("ev") == "patch" and e["data"].get("state") == "waiting")
call = next(i for i in c.tools(sid) if i.get("state") == "waiting")["call"]
c.req("answer", sid=sid, call=call, decision="deny")
c.wait(lambda e: e.get("ev") == "done")
check("拒绝后文件不变", (work / "a.txt").read_text().startswith("你好"))

# 4 自动改文件模式
c.req("set", sid=sid, mode="auto_edit"); c.evs.clear()
SCRIPT[:] = [("tool", "edit_file", {"path": str(work / "a.txt"), "old_string": "你好", "new_string": "再见"}), ("text", "改好了")]
c.req("send", sid=sid, text="改")
c.wait(lambda e: e.get("ev") == "done")
t = c.tools(sid)[-1]
check("自动改文件模式不用审批，带 diff", (work / "a.txt").read_text().startswith("再见") and "-你好" in t.get("diff", ""), t)

# 5 拦截（全自动模式也拦）。命令都是无害写法：即使没拦住也什么都不做
fake = TMP / ".ssh"; fake.mkdir(); (fake / "id_test").write_text("FAKE")
c.req("set", sid=sid, mode="full"); c.evs.clear()
SCRIPT[:] = [("tool", "bash", {"command": "true | sudo -n true"}), ("tool", "bash", {"command": "echo rm -rf ~"}),
             ("tool", "read_file", {"path": str(fake / "id_test")}), ("tool", "bash", {"command": "test -e ~/.config/autodl/web_token"}),
             ("text", "做不了")]
c.req("send", sid=sid, text="危险操作")
c.wait(lambda e: e.get("ev") == "done")
tl = c.tools(sid)[-4:]
check("sudo 被拦", tl[0]["state"] == "blocked", tl[0])
check("rm -rf ~ 被拦", tl[1]["state"] == "blocked", tl[1])
check("SSH 私钥路径不可读", tl[2]["state"] == "error" and "密钥" in tl[2]["output"], tl[2])
check("命令里涉及 autodl 令牌被拦", tl[3]["state"] == "blocked", tl[3])

# 6 输出里的密钥打码 + 全自动下 bash 执行
c.evs.clear()
SCRIPT[:] = [("tool", "bash", {"command": "echo key=sk-abcdefghijklmnopqrstuvwx; echo ok"}), ("text", "好")]
c.req("send", sid=sid, text="跑命令")
c.wait(lambda e: e.get("ev") == "done")
t = c.tools(sid)[-1]
tool_msgs = " ".join(m["content"] for m in SEEN[-1]["messages"] if m["role"] == "tool")
check("bash 执行，输出里的密钥打码（界面和模型都看不到）", "ok" in t["output"] and "sk-abc" not in t["output"] and "sk-abc" not in tool_msgs, t["output"])

# 7 停止长命令
c.evs.clear()
SCRIPT[:] = [("tool", "bash", {"command": "sleep 30"}), ("text", "不该到这")]
t0 = time.time(); c.req("send", sid=sid, text="睡一会")
c.wait(lambda e: e.get("ev") == "item" and e["item"].get("tool") == "bash")
time.sleep(0.8); c.req("stop", sid=sid)
d = c.wait(lambda e: e.get("ev") == "done")
check("停止长命令（4 秒内）", time.time() - t0 < 4 and d["meta"]["status"] == "已停止", (time.time() - t0, d["meta"]))

# 8 之后还能继续对话（消息格式合法）
c.evs.clear(); SCRIPT[:] = [("text", "继续")]
c.req("send", sid=sid, text="继续")
d = c.wait(lambda e: e.get("ev") == "done")
check("停止后能继续对话", d["meta"]["state"] == "idle", d)

# 9 定时任务
r = c.req("sched_save", task={"name": "坏规则", "schedule": "每天九点", "kind": "shell", "prompt": "echo"})
check("错误的时间规则被拒绝", not r["ok"], r)
r = c.req("sched_save", task={"name": "提权", "schedule": "every 5m", "kind": "shell", "prompt": "true | sudo -n true"})
check("含 sudo 的 shell 任务被拒绝", not r["ok"], r)
r = c.req("sched_save", task={"name": "打印", "schedule": "0 9 * * 1-5", "kind": "shell", "prompt": f"echo hi > {work}/sched.txt", "notify": False})
tid = r["task"]["id"]
check("创建定时任务", r["ok"] and r["task"]["rule_h"] == "工作日 09:00", r)
c.req("sched_run", id=tid)
hs = []
for _ in range(100):
    hs = c.req("sched_history", id=tid)["items"]
    if hs: break
    time.sleep(0.05)
check("立即运行 shell 任务", (work / "sched.txt").read_text().strip() == "hi" and hs and hs[0]["ok"], hs)
SCRIPT[:] = [("tool", "bash", {"command": f"touch {work}/bad"}), ("tool", "list_dir", {"path": str(work)}), ("text", "汇报：没权限执行命令")]
r = c.req("sched_save", task={"name": "巡检", "schedule": "every 1h", "kind": "agent", "prompt": "检查一下", "tools": ["notify"], "notify": False})
aid = r["task"]["id"]; c.req("sched_run", id=aid)
for _ in range(200):
    hs = c.req("sched_history", id=aid)["items"]
    if hs: break
    time.sleep(0.05)
check("agent 定时任务跑完并记录", hs and hs[0]["ok"] and "汇报" in hs[0]["summary"], hs)
check("未授权的命令没执行", not (work / "bad").exists())
ss = c.req("open", sid=hs[0]["session"])["session"]
check("无人值守：未授权操作跳过、只读工具照常", [i["state"] for i in ss["timeline"] if i["kind"] == "tool"] == ["denied", "done"], ss["timeline"])

# 10 到点触发
srv.scheduler.tasks[tid]["next"] = time.time() - 1
(work / "sched.txt").unlink()
srv.scheduler.tick(time.time())
for _ in range(100):
    if (work / "sched.txt").exists(): break
    time.sleep(0.05)
check("到点自动触发并排下一次", (work / "sched.txt").exists() and srv.scheduler.tasks[tid]["next"] > time.time())

# 11 持久化
srv2 = Server(TMP / "b.sock")
check("会话持久化", sid in srv2.sessions and len(srv2.sessions[sid].messages) > 5)
check("定时任务持久化", tid in srv2.scheduler.tasks and aid in srv2.scheduler.tasks)

# 12 桌面代办
dc = C(); dc.req("hello", desktop=True)
def desk():
    e = dc.wait(lambda e: e.get("ev") == "desktop_req")
    dc.s.sendall((json.dumps({"op": "desktop_resp", "for": e["qid"], "res": [{"id": "w1", "appName": "Kate", "caption": "笔记"}]}) + "\n").encode())
threading.Thread(target=desk, daemon=True).start()
c.evs.clear(); SCRIPT[:] = [("tool", "list_windows", {}), ("text", "有 Kate")]
r = c.req("send", sid=sid, text="开了啥")
try:
    c.wait(lambda e: e.get("ev") == "done")
except TimeoutError:
    print("DEBUG", r, c.req("open", sid=sid)["session"]["state"], c.tools(sid)[-1], [e.get("ev") for e in dc.evs][-5:])
t = c.tools(sid)[-1]
check("窗口列表经桌面进程代办", "Kate" in t["output"], t)

print(f"\n{sum(results)}/{len(results)} 通过")
sys.exit(0 if all(results) else 1)
