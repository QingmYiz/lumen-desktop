"""定时任务：cron 五段式 / every 30m / at 2026-12-11 08:00。错过的运行在服务启动后补跑一次。"""
import datetime as dt
import json
import os
import re
import subprocess
import threading
import time
import uuid
from pathlib import Path

from . import policy

DATA = Path(os.environ.get("LUMEN_AGENT_DATA") or Path.home() / ".local/share/lumen/agent")
FILE = DATA / "schedules.json"
RUNS = DATA / "runs"


class ScheduleError(Exception):
    pass


def _field(spec, lo, hi, names=None):
    vals = set()
    for part in spec.split(","):
        step = 1
        has_step = "/" in part
        if has_step:
            part, s = part.split("/", 1)
            step = int(s)
            if step < 1:
                raise ValueError
        if part in ("*", ""):
            a, b = lo, hi
        elif "-" in part:
            a, b = (int(names.get(x, x)) if names else int(x) for x in part.split("-", 1))
        else:
            a = int(names.get(part, part)) if names else int(part)
            b = hi if has_step else a
        if a < lo or b > hi or a > b:
            raise ValueError
        vals.update(range(a, b + 1, step))
    return vals


DOW = {"sun": 0, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6}


def parse(expr):
    """返回 (类型, 参数)。"""
    e = expr.strip().lower()
    m = re.fullmatch(r"every\s+(\d+)\s*(m|min|h|hour|d|day)s?", e)
    if m:
        n = int(m.group(1)) * {"m": 60, "min": 60, "h": 3600, "hour": 3600, "d": 86400, "day": 86400}[m.group(2)]
        if n < 60:
            raise ScheduleError("间隔至少 1 分钟")
        return ("every", n)
    m = re.fullmatch(r"at\s+(\d{4}-\d{2}-\d{2})[ t](\d{1,2}:\d{2})", e)
    if m:
        return ("at", dt.datetime.strptime(f"{m.group(1)} {m.group(2)}", "%Y-%m-%d %H:%M").timestamp())
    parts = e.split()
    if len(parts) != 5:
        raise ScheduleError("看不懂这个时间规则。可以写 cron 五段式（分 时 日 月 周）、every 30m 或 at 2026-12-11 08:00")
    try:
        dow = {d % 7 for d in _field(parts[4], 0, 7, DOW)}      # 0 和 7 都是周日
        return ("cron", (_field(parts[0], 0, 59), _field(parts[1], 0, 23), _field(parts[2], 1, 31),
                         _field(parts[3], 1, 12), dow, parts[2] != "*", parts[4] != "*"))
    except (ValueError, KeyError):
        raise ScheduleError(f"cron 写法有误：{expr}")


def next_after(expr, after, anchor=None):
    """after 之后的下一次运行时间戳；没有则 None。"""
    kind, p = parse(expr)
    if kind == "at":
        return p if p > after else None
    if kind == "every":
        base = anchor or after
        k = max(1, int((after - base) // p) + 1)
        return base + k * p
    mins, hours, dom, mon, dow, dom_set, dow_set = p
    t = dt.datetime.fromtimestamp(after).replace(second=0, microsecond=0) + dt.timedelta(minutes=1)
    end = t + dt.timedelta(days=366 * 4)
    while t < end:
        if t.month not in mon:
            t = (t.replace(day=1, hour=0, minute=0) + dt.timedelta(days=32)).replace(day=1)
            continue
        wd = (t.weekday() + 1) % 7
        day_ok = (t.day in dom or wd in dow) if (dom_set and dow_set) else (t.day in dom and wd in dow)
        if not day_ok:
            t = t.replace(hour=0, minute=0) + dt.timedelta(days=1)
            continue
        if t.hour not in hours:
            t = t.replace(minute=0) + dt.timedelta(hours=1)
            continue
        if t.minute not in mins:
            t += dt.timedelta(minutes=1)
            continue
        return t.timestamp()
    return None


def human(ts):
    if not ts:
        return "不再运行"
    d = dt.datetime.fromtimestamp(ts)
    today = dt.date.today()
    day = {0: "今天", 1: "明天", 2: "后天"}.get((d.date() - today).days, d.strftime("%m-%d"))
    return f"{day} {d.strftime('%H:%M')}"


def describe_rule(expr):
    try:
        kind, p = parse(expr)
    except ScheduleError:
        return expr
    if kind == "every":
        return f"每 {p // 3600} 小时" if p % 3600 == 0 else f"每 {p // 60} 分钟"
    if kind == "at":
        return "一次：" + dt.datetime.fromtimestamp(p).strftime("%m-%d %H:%M")
    f = expr.split()
    if f[2] == "*" and f[3] == "*" and f[0].isdigit() and f[1].isdigit():
        hm = f"{int(f[1]):02d}:{int(f[0]):02d}"
        w = {"*": "每天", "1-5": "工作日", "0,6": "周末", "6,0": "周末"}.get(f[4])
        if w:
            return f"{w} {hm}"
        names = "日一二三四五六"
        try:
            return "每周" + "、".join(names[int(x) % 7] for x in f[4].split(",")) + " " + hm
        except ValueError:
            pass
    return expr


class Scheduler:
    def __init__(self, server):
        self.server = server
        self.tasks = {}
        self.lock = threading.RLock()
        self.running = {}          # task id -> session id / "shell"
        self._load()

    # ---------- 存储 ----------
    def _load(self):
        try:
            for t in json.loads(FILE.read_text()):
                self.tasks[t["id"]] = t
        except Exception:
            pass
        now = time.time()
        for t in self.tasks.values():
            if t.get("next") and t["next"] < now and t.get("enabled"):
                t["missed"] = True          # 补跑一次
            elif not t.get("next"):
                try:
                    t["next"] = next_after(t["schedule"], now, t.get("created"))
                except ScheduleError:
                    t["enabled"] = False
                    t["next"] = None

    def _save(self):
        DATA.mkdir(parents=True, exist_ok=True)
        tmp = FILE.with_suffix(".tmp")
        tmp.write_text(json.dumps(list(self.tasks.values()), ensure_ascii=False, indent=1))
        os.replace(tmp, FILE)

    def public(self, t):
        d = dict(t)
        d["next_h"] = human(t.get("next")) if t.get("enabled") else "已暂停"
        d["rule_h"] = describe_rule(t["schedule"])
        d["running"] = t["id"] in self.running
        return d

    def list(self):
        with self.lock:
            return [self.public(t) for t in sorted(self.tasks.values(), key=lambda x: x.get("next") or 9e18)]

    def describe(self):
        ts = self.list()
        if not ts:
            return "还没有定时任务"
        return "\n".join(f"- [{t['id']}] {t['name']}（{t['rule_h']}，{t['kind']}）下次：{t['next_h']}；上次：{t.get('last_result', '未运行')}" for t in ts)

    def save(self, t):
        parse(t["schedule"])                                  # 先校验，出错抛 ScheduleError
        if t.get("kind") == "shell":
            why = policy.check_command(t.get("prompt", ""))
            if why:
                raise ScheduleError(f"命令被安全策略拦截：{why}")
        else:
            from . import tools as _tools
            bad_cost = [n for n in (t.get("tools") or []) if _tools.TOOLS.get(n, {}).get("risk") == "cost"]
            if bad_cost:
                raise ScheduleError(f"定时任务不允许自动执行计费工具：{', '.join(bad_cost)}")
        with self.lock:
            old = self.tasks.get(t.get("id") or "", {})
            t = {**old, **t}
            t.setdefault("id", uuid.uuid4().hex[:6])
            t.setdefault("created", time.time())
            t.setdefault("enabled", True)
            t.setdefault("notify", True)
            t.setdefault("tools", [])
            t["next"] = next_after(t["schedule"], time.time(), t["created"]) if t["enabled"] else None
            t.pop("missed", None)
            self.tasks[t["id"]] = t
            self._save()
            self.server.broadcast({"ev": "schedules", "items": self.list()})
            return self.public(t)

    def delete(self, tid):
        with self.lock:
            if self.tasks.pop(tid, None) is None:
                raise ScheduleError("没有这个任务")
            self._save()
            self.server.broadcast({"ev": "schedules", "items": self.list()})

    def toggle(self, tid, on):
        t = self.tasks.get(tid)
        if t:
            self.save({"id": tid, "enabled": bool(on), "schedule": t["schedule"]})

    def history(self, tid, n=20):
        f = RUNS / f"{tid}.jsonl"
        try:
            return [json.loads(l) for l in f.read_text().splitlines()[-n:]][::-1]
        except Exception:
            return []

    # ---------- 运行 ----------
    def start(self):
        threading.Thread(target=self._tick_loop, daemon=True).start()

    def _tick_loop(self):
        while True:
            try:
                self.tick(time.time())
            except Exception as e:
                print("scheduler:", e, flush=True)
            time.sleep(15)

    def tick(self, now):
        due = []
        with self.lock:
            for t in self.tasks.values():
                if not t.get("enabled") or t["id"] in self.running:
                    continue
                if t.get("missed") or (t.get("next") and t["next"] <= now):
                    due.append(t)
                    t.pop("missed", None)
                    t["next"] = next_after(t["schedule"], now, t["created"])
                    if t["next"] is None:
                        t["enabled"] = False       # 一次性任务跑完就停
            if due:
                self._save()
        for t in due:
            self.run_now(t["id"])

    def run_now(self, tid):
        with self.lock:
            t = self.tasks.get(tid)
            if not t or tid in self.running:
                return False
            self.running[tid] = "…"
            snap = dict(t)
            items = self.list()
        threading.Thread(target=self._run, args=(snap,), daemon=True).start()
        self.server.broadcast({"ev": "schedules", "items": items})
        return True

    def _run(self, t):
        tid = t["id"]
        t0 = time.time()
        rec = {"start": t0, "ok": False, "summary": ""}
        try:
            if t["kind"] == "shell":
                why = policy.check_command(t["prompt"])
                if why:
                    raise ScheduleError(why)
                with self.lock:
                    self.running[tid] = "shell"
                r = subprocess.run(["bash", "-lc", t["prompt"]], capture_output=True, text=True, timeout=3600,
                                   cwd=str(Path.home()))
                out = policy.redact((r.stdout + r.stderr).strip())
                rec.update(ok=r.returncode == 0, summary=out[-1500:] or f"退出码 {r.returncode}", exit=r.returncode)
            else:
                s = self.server.new_session(title=f"⏰ {t['name']}", origin="schedule")
                s.unattended = True
                s.allowed_tools = set(t.get("tools") or [])
                s.effort = t.get("effort", "high")
                if t.get("model"):
                    s.model = t["model"]
                with self.lock:
                    self.running[tid] = s.id
                rec["session"] = s.id
                s.send(t["prompt"])
                s.thread.join(timeout=3 * 3600)
                if s.thread.is_alive():
                    s.stop()
                    s.thread.join(timeout=30)
                last = next((x["text"] for x in reversed(s.timeline) if x["kind"] in ("assistant", "error")), "")
                rec.update(ok=s.state != "error", summary=last[-1500:], cost=round(s.cost, 4))
        except Exception as e:
            rec["summary"] = f"运行失败：{e}"
        finally:
            rec["secs"] = round(time.time() - t0, 1)
            RUNS.mkdir(parents=True, exist_ok=True)
            with (RUNS / f"{tid}.jsonl").open("a") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
            with self.lock:
                cur = self.tasks.get(tid)
                if cur is not None:
                    cur["last"] = t0
                    cur["last_ok"] = rec["ok"]
                    cur["last_result"] = ("✓ " if rec["ok"] else "✗ ") + (rec["summary"].strip().splitlines() or [""])[-1][:80]
                    self._save()
                self.running.pop(tid, None)
                items = self.list()
        if t.get("notify", True) and t["kind"] == "shell":
            self.server.notify(f"定时任务「{t['name']}」{'完成' if rec['ok'] else '失败'}", rec["summary"][-300:])
        elif t.get("notify", True) and not rec["ok"]:
            self.server.notify(f"定时任务「{t['name']}」失败", rec["summary"][-300:])
        self.server.broadcast({"ev": "schedules", "items": items})
