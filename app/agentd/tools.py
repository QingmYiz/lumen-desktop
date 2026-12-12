"""Agent 工具集。每个工具：名字、说明、参数 schema、风险等级、实现。
实现签名：fn(args, ctx) -> (输出文本, 附加信息 dict)。ctx 提供 cwd、取消检查、进度回调、桌面调用、调度器。"""
import codecs
import difflib
import fnmatch
import html
import html.parser
import ipaddress
import json
import os
import re
import select
import shlex
import signal
import socket
import stat
import subprocess
import time
import urllib.parse
import urllib.request
from pathlib import Path

from . import policy
from .llm import _opener

HOME = Path.home()
MAX_OUT = 30000
MEMORY = Path(os.environ.get("LUMEN_AGENT_DATA") or HOME / ".local/share/lumen/agent") / "memory.md"
TOOLS = {}


class ToolError(Exception):
    pass


def tool(name, desc, params, risk, required=()):
    def deco(fn):
        TOOLS[name] = {"name": name, "desc": desc, "risk": risk, "fn": fn,
                       "schema": {"type": "function", "function": {
                           "name": name, "description": desc,
                           "parameters": {"type": "object", "properties": params, "required": list(required)}}}}
        return fn
    return deco


def clip(text, limit=MAX_OUT):
    text = policy.redact(text or "")
    if len(text) <= limit:
        return text
    head, tail = text[: limit * 2 // 3], text[-limit // 3:]
    return f"{head}\n…（中间省略 {len(text) - limit} 个字符）…\n{tail}"


def _path(args, ctx, key="path", must_exist=True):
    p = policy.resolve(args.get(key) or "", ctx.cwd)
    if policy.is_secret_path(p, ctx.cwd):
        raise ToolError(f"{p} 是密钥 / 凭据文件，不允许访问")
    if must_exist and not p.exists():
        raise ToolError(f"不存在：{p}")
    return p


def _diff(old, new, name):
    d = difflib.unified_diff(old.splitlines(), new.splitlines(), f"a/{name}", f"b/{name}", lineterm="", n=2)
    return "\n".join(d)


# ======================= 文件 =======================
MAX_READ_BYTES = 16 * 1024 * 1024


@tool("read_file", "读取文本文件，返回带行号的内容。大文件用 offset/limit 分段读。",
      {"path": {"type": "string", "description": "文件路径（绝对路径或相对当前目录，~ 表示家目录）"},
       "offset": {"type": "integer", "description": "从第几行开始（1 起），默认 1"},
       "limit": {"type": "integer", "description": "最多读多少行，默认 400"}}, "read", ["path"])
def read_file(a, ctx):
    p = _path(a, ctx)
    if p.is_dir():
        raise ToolError(f"{p} 是目录，请用 list_dir")
    st = p.stat()
    if not stat.S_ISREG(st.st_mode):
        raise ToolError(f"{p} 不是普通文件，无法读取")
    with p.open("rb") as f:
        head = f.read(4096)
    if b"\0" in head:
        return f"{p} 是二进制文件（{st.st_size} 字节），无法按文本读取", {}
    if st.st_size > MAX_READ_BYTES:
        # 大文件按行流式读取指定范围，避免整文件读入内存 OOM
        off = max(1, int(a.get("offset") or 1))
        lim = max(1, min(2000, int(a.get("limit") or 400)))
        selected, total, truncated = [], 0, False
        with p.open("r", encoding="utf-8", errors="replace") as f:
            for idx, line in enumerate(f, 1):
                total = idx
                if off <= idx < off + lim:
                    selected.append(f"{idx:>5}\t{line.rstrip(chr(10))}")
                elif idx >= off + lim:
                    truncated = True
                    break
        more = f"\n…（大文件 {_human(st.st_size)}，仅显示第 {off}–{off + len(selected) - 1} 行）" if truncated else ""
        return clip("\n".join(selected) + more), {"path": str(p), "lines": total}
    data = p.read_bytes()
    lines = data.decode(errors="replace").splitlines()
    off = max(1, int(a.get("offset") or 1))
    lim = max(1, min(2000, int(a.get("limit") or 400)))
    body = "\n".join(f"{i:>5}\t{l}" for i, l in enumerate(lines[off - 1: off - 1 + lim], off))
    more = f"\n…（共 {len(lines)} 行，还有 {len(lines) - (off - 1 + lim)} 行未显示）" if off - 1 + lim < len(lines) else ""
    return clip(body + more), {"path": str(p), "lines": len(lines)}


@tool("list_dir", "列出目录内容（名称、类型、大小）。",
      {"path": {"type": "string", "description": "目录，默认当前目录"},
       "hidden": {"type": "boolean", "description": "是否包含隐藏文件"}}, "read")
def list_dir(a, ctx):
    p = _path({"path": a.get("path") or "."}, ctx)
    rows = []
    for e in sorted(p.iterdir(), key=lambda x: (not x.is_dir(), x.name.lower())):
        if e.name.startswith(".") and not a.get("hidden"):
            continue
        try:
            size = "" if e.is_dir() else _human(e.stat().st_size)
        except OSError:
            size = "?"
        rows.append(f"{'📁' if e.is_dir() else '  '} {e.name}{'/' if e.is_dir() else ''}  {size}")
        if len(rows) >= 500:
            rows.append("…（只显示前 500 项）")
            break
    return clip("\n".join(rows) or "（空目录）"), {"path": str(p)}


def _human(n):
    for u in ("B", "K", "M", "G"):
        if n < 1024:
            return f"{n:.0f}{u}"
        n /= 1024
    return f"{n:.1f}T"


SKIP_DIRS = {".git", "node_modules", "__pycache__", ".cache", "venv", ".venv", "Cache", "Code Cache"}


@tool("glob", "按通配符查找文件，如 **/*.py。返回匹配的路径（按修改时间新到旧）。",
      {"pattern": {"type": "string"}, "path": {"type": "string", "description": "从哪个目录开始，默认当前目录"}},
      "read", ["pattern"])
def glob_files(a, ctx):
    root = _path({"path": a.get("path") or "."}, ctx)
    pat = a["pattern"]
    hits = []
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d not in SKIP_DIRS and not d.startswith(".")]
        for f in fns:
            full = os.path.join(dp, f)
            rel = os.path.relpath(full, root)
            if fnmatch.fnmatch(rel, pat) or fnmatch.fnmatch(f, pat):
                if not policy.is_secret_path(full):
                    hits.append(full)
        if len(hits) > 2000 or ctx.cancelled():
            break
    hits.sort(key=lambda x: -os.path.getmtime(x) if os.path.exists(x) else 0)
    return clip("\n".join(hits[:300]) + (f"\n…（共 {len(hits)} 个，只列前 300）" if len(hits) > 300 else "") or "没有匹配的文件"), {"count": len(hits)}


@tool("grep", "在文件里搜索正则表达式，返回 文件:行号:内容。",
      {"pattern": {"type": "string", "description": "正则表达式"}, "path": {"type": "string", "description": "文件或目录，默认当前目录"},
       "include": {"type": "string", "description": "只搜这些文件，如 *.py"},
       "ignore_case": {"type": "boolean"}}, "read", ["pattern"])
def grep(a, ctx):
    root = _path({"path": a.get("path") or "."}, ctx)
    cmd = ["grep", "-rnIE", "--color=never", "-m", "50"]
    if a.get("ignore_case"):
        cmd.append("-i")
    for d in SKIP_DIRS:
        cmd.append(f"--exclude-dir={d}")
    if a.get("include"):
        cmd.append(f"--include={a['include']}")
    cmd += ["-e", a["pattern"], str(root)]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    lines = [l for l in r.stdout.splitlines() if not policy.is_secret_path(l.split(":", 1)[0])]
    out = "\n".join(lines[:400]) + (f"\n…（共 {len(lines)} 行，只列前 400）" if len(lines) > 400 else "")
    return clip(out or "没有匹配"), {"count": len(lines)}


@tool("write_file", "新建或整体覆盖一个文件。改已有文件的一部分请用 edit_file。",
      {"path": {"type": "string"}, "content": {"type": "string"}}, "write", ["path", "content"])
def write_file(a, ctx):
    p = _path(a, ctx, must_exist=False)
    old = p.read_text(errors="replace") if p.exists() else ""
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(a["content"])
    return (f"已写入 {p}（{len(a['content'])} 字符{'，覆盖原文件' if old else '，新文件'}）",
            {"path": str(p), "diff": _diff(old, a["content"], p.name)})


@tool("edit_file", "精确替换文件里的一段文字。old_string 必须在文件中唯一出现（或设 replace_all）。",
      {"path": {"type": "string"}, "old_string": {"type": "string", "description": "原文（要包含足够上下文以保证唯一）"},
       "new_string": {"type": "string"}, "replace_all": {"type": "boolean"}}, "write", ["path", "old_string", "new_string"])
def edit_file(a, ctx):
    p = _path(a, ctx)
    old = p.read_text(errors="replace")
    n = old.count(a["old_string"])
    if n == 0:
        raise ToolError("文件里找不到 old_string（注意空格、缩进要完全一致）")
    if n > 1 and not a.get("replace_all"):
        raise ToolError(f"old_string 出现了 {n} 次，请加上更多上下文或设 replace_all=true")
    new = old.replace(a["old_string"], a["new_string"]) if a.get("replace_all") else old.replace(a["old_string"], a["new_string"], 1)
    p.write_text(new)
    return f"已修改 {p}（替换 {n if a.get('replace_all') else 1} 处）", {"path": str(p), "diff": _diff(old, new, p.name)}


# ======================= 命令 =======================
@tool("bash", "在本机运行 bash 命令（Ubuntu + Lumen 桌面的平板）。返回输出和退出码。长任务请设 timeout；"
      "编译、渲染、训练等重活请用 cloud_run 放到云端 GPU。",
      {"command": {"type": "string"}, "cwd": {"type": "string", "description": "工作目录，默认当前目录"},
       "timeout": {"type": "integer", "description": "超时秒数，默认 120，最大 1800"}}, "exec", ["command"])
def bash(a, ctx):
    cmd = a["command"]
    why = policy.check_command(cmd)
    if why:
        raise ToolError(f"已拦截：{why}")
    cwd = policy.resolve(a.get("cwd") or ctx.cwd)
    tmo = max(1, min(1800, int(a.get("timeout") or 120)))
    return _run(["bash", "-lc", cmd], cwd, tmo, ctx)


def _kill_group(pid, sig):
    try:
        os.killpg(pid, sig)
    except ProcessLookupError:
        pass


def _run(argv, cwd, tmo, ctx, env=None):
    t0 = time.time()
    proc = subprocess.Popen(argv, cwd=str(cwd), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            start_new_session=True, env=env)
    fd = proc.stdout.fileno()
    os.set_blocking(fd, False)
    dec = codecs.getincrementaldecoder("utf-8")("replace")
    out, last = [], 0
    try:
        while True:
            if ctx.cancelled():
                _kill_group(proc.pid, signal.SIGTERM)
                out.append("\n（已被你停止）")
                break
            if time.time() - t0 > tmo:
                _kill_group(proc.pid, signal.SIGTERM)
                out.append(f"\n（超时 {tmo} 秒，已终止）")
                break
            ready, _, _ = select.select([fd], [], [], 0.2)
            if not ready:
                if proc.poll() is not None:
                    break
                continue
            try:
                chunk = os.read(fd, 4096)
            except BlockingIOError:
                continue
            if not chunk:
                break
            piece = dec.decode(chunk)
            if piece:
                out.append(piece)
                if time.time() - last > 0.5:
                    ctx.progress("".join(out)[-2000:])
                    last = time.time()
        tail = dec.decode(b"", final=True)
        if tail:
            out.append(tail)
    finally:
        try:
            proc.stdout.close()
        except Exception:
            pass
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            _kill_group(proc.pid, signal.SIGKILL)
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                pass
    code = proc.returncode
    text = "".join(out)
    return clip(f"{text}\n[退出码 {code}，用时 {time.time() - t0:.1f} 秒]"), {"exit": code}


# ======================= 网络 =======================
class _Text(html.parser.HTMLParser):
    SKIP = {"script", "style", "noscript", "svg", "nav", "footer", "header"}

    def __init__(self):
        super().__init__()
        self.out, self.skip, self.title, self._t = [], 0, "", False

    def handle_starttag(self, tag, attrs):
        if tag in self.SKIP:
            self.skip += 1
        if tag == "title":
            self._t = True
        if tag in ("p", "br", "li", "h1", "h2", "h3", "h4", "tr", "div", "pre"):
            self.out.append("\n")
        if tag in ("h1", "h2", "h3"):
            self.out.append("#" * int(tag[1]) + " ")

    def handle_endtag(self, tag):
        if tag in self.SKIP and self.skip:
            self.skip -= 1
        if tag == "title":
            self._t = False

    def handle_data(self, d):
        if self._t:
            self.title += d
        elif not self.skip:
            self.out.append(d)


# Clash / mihomo 的 fake-ip 模式把所有域名解析到 198.18.0.0/15（RFC 2544 基准测试段，不会有真实内网服务）。
# Python 把这段算作“私有地址”，不放行的话代理环境下所有网页都打不开。
FAKE_IP_NET = ipaddress.ip_network("198.18.0.0/15")


def _ip_forbidden(ip):
    if ip.version == 4 and ip in FAKE_IP_NET:
        return False
    return ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_reserved or ip.is_unspecified


def _check_url_safe(url):
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise ToolError("只支持合法的 http / https 网址")
    host = parsed.hostname.strip().lower()
    if host in ("localhost", "ip6-localhost", "ip6-loopback") or host.endswith(".local"):
        raise ToolError(f"不允许访问本机或内网地址：{host}")
    try:
        infos = socket.getaddrinfo(host, parsed.port or (443 if parsed.scheme == "https" else 80), type=socket.SOCK_STREAM)
    except OSError:
        # 走代理环境下本地可能无法解析公网域名；仅校验字面 IP
        try:
            ip = ipaddress.ip_address(host)
            if _ip_forbidden(ip):
                raise ToolError(f"不允许访问内网或本机地址：{host}")
        except ValueError:
            pass
        return
    for info in infos:
        addr = info[4][0].split("%", 1)[0]
        try:
            ip = ipaddress.ip_address(addr)
        except ValueError:
            continue
        if _ip_forbidden(ip):
            raise ToolError(f"不允许访问内网或本机地址：{host}（{addr}）")


class _SafeRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        _check_url_safe(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def _get(url, timeout=25):
    _check_url_safe(url)
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (X11; Linux) LumenAgent/1.0",
                                               "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8"})
    opener = _opener()
    opener.add_handler(_SafeRedirect())
    with opener.open(req, timeout=timeout) as r:
        raw = r.read(6_000_000)
        ctype = r.headers.get("Content-Type", "")
        enc = r.headers.get_content_charset() or "utf-8"
    return raw.decode(enc, errors="replace"), ctype


@tool("web_fetch", "抓取网页并转成纯文本（去掉脚本、导航）。",
      {"url": {"type": "string"}}, "read", ["url"])
def web_fetch(a, ctx):
    url = a["url"]
    if not re.match(r"https?://", url):
        raise ToolError("只支持 http / https 网址")
    body, ctype = _get(url)
    if "html" in ctype or body.lstrip().startswith("<"):
        p = _Text()
        p.feed(body)
        text = re.sub(r"\n\s*\n+", "\n\n", html.unescape("".join(p.out)))
        text = f"# {p.title.strip()}\n{text.strip()}"
    else:
        text = body
    return clip(text, 40000), {"url": url}


@tool("web_search", "搜索网页，返回标题、链接、摘要。需要细节时再用 web_fetch 打开结果。",
      {"query": {"type": "string"}, "max_results": {"type": "integer", "description": "默认 8"}}, "read", ["query"])
def web_search(a, ctx):
    q = urllib.parse.quote(a["query"])
    body, _ = _get(f"https://html.duckduckgo.com/html/?q={q}")
    res = []
    for m in re.finditer(r'class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>.*?class="result__snippet"[^>]*>(.*?)</a>', body, re.S):
        href = html.unescape(m.group(1))
        u = urllib.parse.parse_qs(urllib.parse.urlparse(href).query).get("uddg", [href])[0]
        strip = lambda s: html.unescape(re.sub(r"<[^>]+>", "", s)).strip()
        res.append(f"{len(res) + 1}. {strip(m.group(2))}\n   {u}\n   {strip(m.group(3))}")
        if len(res) >= int(a.get("max_results") or 8):
            break
    return clip("\n".join(res) or "没有搜到结果"), {"count": len(res)}


# ======================= 系统 / 桌面 =======================
@tool("system_info", "本机状态：CPU、内存、磁盘、电池、时间。", {}, "read")
def system_info(a, ctx):
    def rd(p):
        try:
            return Path(p).read_text().strip()
        except Exception:
            return "?"
    mem = dict(l.split(":", 1) for l in rd("/proc/meminfo").splitlines() if ":" in l)
    tot = int(mem.get("MemTotal", "0 kB").split()[0]) // 1024
    av = int(mem.get("MemAvailable", "0 kB").split()[0]) // 1024
    st = os.statvfs(str(HOME))
    bat = next((rd(p / "capacity") for p in Path("/sys/class/power_supply").glob("*") if (p / "capacity").exists()), "?")
    return (f"时间 {time.strftime('%Y-%m-%d %H:%M:%S %a')}\nCPU {os.cpu_count()} 核，负载 {rd('/proc/loadavg')}\n"
            f"内存 {tot - av}/{tot} MB 已用\n家目录磁盘剩余 {st.f_bavail * st.f_frsize / 2**30:.1f} GB\n电池 {bat}%"), {}


@tool("list_windows", "列出当前打开的应用窗口（标题、应用、是否最小化）。", {}, "read")
def list_windows(a, ctx):
    ws = ctx.desktop("windows", {})
    return "\n".join(f"- [{w.get('id')}] {w.get('appName')}：{w.get('caption')}{'（最小化）' if w.get('minimized') else ''}" for w in ws) or "没有打开的窗口", {}


@tool("list_apps", "搜索已安装的应用，返回名称和 id。", {"query": {"type": "string"}}, "read")
def list_apps(a, ctx):
    apps = ctx.desktop("apps", {"query": a.get("query", "")})
    return "\n".join(f"- {x['name']}（{x['id']}）" for x in apps[:40]) or "没找到", {}


@tool("open_app", "启动应用。app 可以是名称或 id（先用 list_apps 查）。", {"app": {"type": "string"}}, "exec", ["app"])
def open_app(a, ctx):
    r = ctx.desktop("launch", {"app": a["app"]})
    return r or f"已启动 {a['app']}", {}


@tool("open_url", "用默认程序打开网址或文件。", {"target": {"type": "string"}}, "exec", ["target"])
def open_url(a, ctx):
    t = a["target"]
    if not re.match(r"https?://", t):
        t = str(_path({"path": t}, ctx))
    subprocess.Popen(["xdg-open", t], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return f"已打开 {t}", {}


@tool("window_layout", "把当前窗口按布局铺开：2（左右）、3（主次）、3c（三列）、4（四宫格）、6（六宫格）；max 全屏当前窗口。",
      {"layout": {"type": "string", "enum": ["2", "3", "3c", "4", "6", "max"]}}, "exec", ["layout"])
def window_layout(a, ctx):
    ctx.desktop("layout", {"kind": a["layout"]})
    return f"已应用布局 {a['layout']}", {}


@tool("notify", "给用户发一条系统通知（定时任务汇报结果时常用）。",
      {"title": {"type": "string"}, "body": {"type": "string"}}, "auto", ["title"])
def notify(a, ctx):
    subprocess.run(["notify-send", "-a", "Lumen 助手", "-i", "dialog-information", a["title"], a.get("body", "")], timeout=10)
    return "已发送通知", {}


@tool("set_volume", "设置系统音量（0–100）或静音。",
      {"percent": {"type": "integer"}, "mute": {"type": "boolean"}}, "auto")
def set_volume(a, ctx):
    if a.get("mute") is not None:
        subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "1" if a["mute"] else "0"], timeout=5)
    if a.get("percent") is not None:
        v = max(0, min(100, int(a["percent"])))
        subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{v}%"], timeout=5)
    return "已调整音量", {}


@tool("set_brightness", "设置屏幕亮度（5–100）。", {"percent": {"type": "integer"}}, "auto", ["percent"])
def set_brightness(a, ctx):
    ctx.desktop("brightness", {"percent": max(5, min(100, int(a["percent"])))})
    return f"亮度已设为 {a['percent']}%", {}


# ======================= 云算力（AutoDL）=======================
def _autodl(args, ctx, tmo):
    exe = HOME / ".local/bin/autodl"
    if not exe.exists():
        raise ToolError("没装 autodl 命令行")
    return _run([str(exe)] + args, HOME, tmo, ctx)


@tool("cloud_status", "查看云算力实例状态（开机 / 关机、显卡）。", {}, "read")
def cloud_status(a, ctx):
    return _autodl(["status"], ctx, 60)


@tool("cloud_run", "在云端按需开机运行一个任务，跑完自动关机（会产生费用）。"
      "mode：gpu = 有卡（编译、渲染、训练），cpu = 无卡（普通计算），dl = 无卡下载。"
      "输入文件先用 cloud_push 传上去，结果用 cloud_pull 取回。远端数据盘是 /root/autodl-tmp。",
      {"command": {"type": "string", "description": "在云端 bash 里执行的命令"},
       "mode": {"type": "string", "enum": ["gpu", "cpu", "dl"]},
       "timeout": {"type": "integer", "description": "最长秒数，默认 3600"}}, "cost", ["command", "mode"])
def cloud_run(a, ctx):
    flag = {"gpu": "--gpu", "cpu": "--cpu", "dl": "--dl"}[a.get("mode", "gpu")]
    return _autodl(["run", flag, a["command"]], ctx, max(60, min(6 * 3600, int(a.get("timeout") or 3600))))


@tool("cloud_exec", "在已经开机的云实例上执行命令（不会自动开机）。", {"command": {"type": "string"}}, "exec", ["command"])
def cloud_exec(a, ctx):
    return _autodl(["ssh", a["command"]], ctx, 1800)


def _safe_remote_path(s):
    if not s or "\n" in s or "\r" in s or "\0" in s or s.startswith("-"):
        raise ToolError(f"非法的远端路径：{s!r}")
    if any(ch in s for ch in (";", "&", "|", "`", "$", "(", ")", "<", ">")):
        raise ToolError(f"远端路径包含不安全字符：{s!r}")
    return s


@tool("cloud_push", "把本机文件上传到云端（默认 /root/autodl-tmp/）。实例需已开机。",
      {"paths": {"type": "array", "items": {"type": "string"}}, "remote_dir": {"type": "string"}}, "exec", ["paths"])
def cloud_push(a, ctx):
    ps = [str(_path({"path": p}, ctx)) for p in a["paths"]]
    rdir = [":" + _safe_remote_path(a["remote_dir"])] if a.get("remote_dir") else []
    return _autodl(["push"] + ps + rdir, ctx, 3600)


@tool("cloud_pull", "从云端下载文件到本机（默认 ~/下载）。", {"remote": {"type": "string"}, "local_dir": {"type": "string"}},
      "exec", ["remote"])
def cloud_pull(a, ctx):
    remote = _safe_remote_path(a["remote"])
    local = str(_path({"path": a.get("local_dir") or "~/下载"}, ctx, must_exist=False))
    return _autodl(["pull", remote, local], ctx, 3600)


# ======================= 定时任务 =======================
@tool("schedule_list", "列出所有定时任务。", {}, "read")
def schedule_list(a, ctx):
    return ctx.scheduler.describe(), {}


@tool("schedule_create", "新建定时任务。schedule 写法：cron 五段式（如 '0 9 * * 1-5' 工作日 9 点）、"
      "'every 30m' / 'every 2h'、或 'at 2026-12-11 08:00'（只跑一次）。"
      "kind=agent 时 prompt 是交给助手的指令；kind=shell 时 prompt 是命令。tools 是无人值守时允许自动执行的工具名列表。",
      {"name": {"type": "string"}, "schedule": {"type": "string"}, "kind": {"type": "string", "enum": ["agent", "shell"]},
       "prompt": {"type": "string"}, "tools": {"type": "array", "items": {"type": "string"}},
       "notify": {"type": "boolean", "description": "完成后发通知，默认 true"}}, "exec", ["name", "schedule", "kind", "prompt"])
def schedule_create(a, ctx):
    t = ctx.scheduler.save({"name": a["name"], "schedule": a["schedule"], "kind": a["kind"], "prompt": a["prompt"],
                            "tools": a.get("tools") or [], "notify": a.get("notify", True), "enabled": True})
    return f"已创建定时任务「{t['name']}」，下次运行：{t.get('next_h', '?')}", {"task": t["id"]}


@tool("schedule_delete", "删除定时任务。", {"id": {"type": "string"}}, "exec", ["id"])
def schedule_delete(a, ctx):
    ctx.scheduler.delete(a["id"])
    return "已删除", {}


# ======================= 记忆 / 计划 =======================
@tool("memory_read", "读取长期记忆（用户偏好、常用路径、项目约定）。", {}, "read")
def memory_read(a, ctx):
    return (MEMORY.read_text() if MEMORY.exists() else "（还没有记忆）"), {}


@tool("memory_write", "记下值得长期记住的事（用户偏好、约定）。mode=append 追加一条，replace 整体重写。",
      {"text": {"type": "string"}, "mode": {"type": "string", "enum": ["append", "replace"]}}, "auto", ["text"])
def memory_write(a, ctx):
    MEMORY.parent.mkdir(parents=True, exist_ok=True)
    text = policy.redact(a["text"].strip())
    if a.get("mode") == "replace":
        MEMORY.write_text(text + "\n")
    else:
        with MEMORY.open("a") as f:
            f.write(f"- {text}\n")
    return "已记住", {}


@tool("update_todos", "维护本次任务的步骤清单（多步任务开始时列出，每完成一步更新）。status：pending / in_progress / done。",
      {"items": {"type": "array", "items": {"type": "object", "properties": {
          "content": {"type": "string"}, "status": {"type": "string", "enum": ["pending", "in_progress", "done"]}},
          "required": ["content", "status"]}}}, "auto", ["items"])
def update_todos(a, ctx):
    ctx.set_todos(a["items"])
    done = sum(1 for i in a["items"] if i.get("status") == "done")
    return f"清单已更新（{done}/{len(a['items'])} 完成）", {}


def schemas():
    return [t["schema"] for t in TOOLS.values()]


def summarize(name, args):
    """工具卡片上的一行摘要。"""
    a = args or {}
    key = {"read_file": "path", "list_dir": "path", "glob": "pattern", "grep": "pattern", "write_file": "path",
           "edit_file": "path", "bash": "command", "web_fetch": "url", "web_search": "query", "open_app": "app",
           "open_url": "target", "window_layout": "layout", "notify": "title", "cloud_run": "command",
           "cloud_exec": "command", "cloud_pull": "remote", "schedule_create": "name", "set_brightness": "percent",
           "set_volume": "percent", "list_apps": "query"}.get(name)
    v = a.get(key) if key else ""
    if name == "cloud_push":
        v = ", ".join(a.get("paths") or [])
    return str(v if v is not None else "")[:200]
