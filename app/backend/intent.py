"""意图引擎：一句话 → 可执行的结果卡片。

完全离线：模糊 + 拼音首字母匹配应用和窗口，识别算式、云端算力指令、系统指令，
按使用习惯排序。需要真正理解自然语言时，交给远端大模型（P5，按需开卡）。
"""
import ast
import math
import operator
import re

from PySide6.QtCore import QObject, Slot

_OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul, ast.Div: operator.truediv,
        ast.Pow: operator.pow, ast.Mod: operator.mod, ast.FloorDiv: operator.floordiv,
        ast.USub: operator.neg, ast.UAdd: operator.pos}
_FUNCS = {k: getattr(math, k) for k in ("sqrt", "sin", "cos", "tan", "log", "log10", "exp", "floor", "ceil")}
_CONSTS = {"pi": math.pi, "e": math.e}


def _calc(expr):
    expr = expr.replace("×", "*").replace("÷", "/").replace("^", "**").replace("，", ",")
    if not re.fullmatch(r"[\d\s.+\-*/%()^a-z,]+", expr) or not re.search(r"\d", expr) or not re.search(r"[+\-*/%^(]|[a-z]{2,}", expr):
        return None

    def ev(n):
        if isinstance(n, ast.Expression):
            return ev(n.body)
        if isinstance(n, ast.Constant) and isinstance(n.value, (int, float)):
            return n.value
        if isinstance(n, ast.BinOp) and type(n.op) in _OPS:
            a, b = ev(n.left), ev(n.right)
            if isinstance(n.op, ast.Pow) and abs(b) > 100:
                raise ValueError
            return _OPS[type(n.op)](a, b)
        if isinstance(n, ast.UnaryOp) and type(n.op) in _OPS:
            return _OPS[type(n.op)](ev(n.operand))
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in _FUNCS:
            return _FUNCS[n.func.id](*[ev(a) for a in n.args])
        if isinstance(n, ast.Name) and n.id in _CONSTS:
            return _CONSTS[n.id]
        raise ValueError
    try:
        v = ev(ast.parse(expr, mode="eval"))
    except Exception:
        return None
    if isinstance(v, float):
        if math.isnan(v) or math.isinf(v):
            return None
        v = round(v, 10)
        if v.is_integer():
            v = int(v)
    return v


def _r(kind, title, sub, icon, action, payload="", score=0, accent=""):
    return {"kind": kind, "title": title, "subtitle": sub, "icon": icon,
            "action": action, "payload": payload, "score": score, "accent": accent}


class Intent(QObject):
    def __init__(self, apps, kwin, compute):
        super().__init__()
        self.apps, self.kwin, self.compute = apps, kwin, compute

    @Slot(str, result="QVariantList")
    def query(self, text):
        q = text.strip()
        if not q:
            return []
        low = q.lower()
        out = []

        # 1. 算式
        v = _calc(low)
        if v is not None:
            out.append(_r("calc", f"= {v}", q, "accessories-calculator", "copy", str(v), 120, "#7dd3fc"))

        # 2. 云端算力指令
        out += self._cloud(q, low)

        # 3. 系统指令
        out += self._system(low)

        # 4. 窗口
        for w in self.kwin.windows:
            hay = (w["caption"] + " " + w["appName"] + " " + w["cls"]).lower()
            if low in hay:
                out.append(_r("window", w["caption"] or w["appName"], "切换到窗口 · " + w["appName"],
                              w["icon"], "activate", w["id"], 75))

        # 5. 应用
        for score, a in self.apps.search(q):
            out.append(_r("app", a["name"], a["generic"] or a["comment"] or "应用", a["icon"],
                          "launch", a["id"], score))

        # 6. 兜底：交给大模型 / 网页搜索
        if len(q) >= 2:
            out.append(_r("ai", f"问 AI：{q}", "云端大模型回答（DeepSeek 等，不占显卡）",
                          "help-hint", "ask", q, 5, "#c4b5fd"))
            out.append(_r("web", f"搜索网页：{q}", "用浏览器打开", "internet-web-browser", "web", q, 1))

        out.sort(key=lambda r: -r["score"])
        # 去重（同一应用可能被多条规则命中）
        seen, uniq = set(), []
        for r in out:
            k = (r["action"], r["payload"])
            if k not in seen:
                seen.add(k)
                uniq.append(r)
        return uniq[:9]

    def _cloud(self, q, low):
        c = self.compute
        price = f"¥{c.price:.2f}/时" if c.price else ""
        res = []
        m = re.match(r"^(?:跑|运行|执行|run)\s*[:：]?\s*(.+)$", q, re.I)
        if m:
            cmd = m.group(1).strip()
            dl = bool(re.search(r"(download|wget|curl|git clone|pip install|下载)", cmd, re.I))
            res.append(_r("cloud", f"云端执行：{cmd}",
                          "无卡模式 ¥0.1/时，跑完即关" if dl else "有卡模式（vGPU-32GB，没货自动换 48GB），空闲 30 秒自动关",
                          "cloud-upload", "run", cmd, 110, "#34d399"))
        m = re.match(r"^(?:下载|download)\s+(\S+)", q, re.I)
        if m:
            target = m.group(1)
            if re.fullmatch(r"[\w.-]+/[\w.-]+", target):
                cmd = f"huggingface-cli download {target} --local-dir /root/autodl-tmp/models/{target.split('/')[-1]}"
                sub = f"HuggingFace 模型 → /root/autodl-tmp/models（无卡模式 ¥0.1/时）"
            else:
                cmd = f"cd /root/autodl-tmp/data && wget -c '{target}'"
                sub = "下载到 /root/autodl-tmp/data（无卡模式 ¥0.1/时）"
            res.append(_r("cloud", f"云端下载：{target}", sub, "download", "run", cmd, 112, "#34d399"))
        if re.search(r"(开卡|开显卡|开\s*gpu|gpu\s*开|启动显卡|开机)", low):
            res.append(_r("cloud", "开卡（有卡模式）", "vGPU-32GB 优先，没货自动换 vGPU-48GB · 空闲 30 秒自动关机",
                          "cpu", "boot", "gpu", 105, "#f472b6"))
        if re.search(r"(无卡|nogpu|传文件|下载模型)", low):
            res.append(_r("cloud", "无卡模式开机", "¥0.1/时 · 适合下载、传文件、装环境",
                          "network-server", "boot", "nogpu", 104, "#60a5fa"))
        if re.search(r"(关卡|关机|关显卡|停止计费|shutdown)", low):
            res.append(_r("cloud", "关闭云端实例", "立即停止计费", "system-shutdown", "off", "", 106, "#fb7185"))
        m = re.search(r"(?:暂停|hold|保持)\s*(\d+)\s*(分钟|小时|m|h)?", low)
        if m:
            unit = "h" if m.group(2) in ("小时", "h") else "m"
            res.append(_r("cloud", f"暂停看门狗 {m.group(1)}{'小时' if unit == 'h' else '分钟'}",
                          "调试期间不会被自动关机", "chronometer-pause", "hold", m.group(1) + unit, 103, "#fbbf24"))
        return res

    def _system(self, low):
        res = []
        m = re.search(r"(?:音量|volume)\s*(\d{1,3})", low)
        if m:
            res.append(_r("system", f"音量调到 {m.group(1)}%", "", "audio-volume-high", "volume",
                          str(int(m.group(1)) / 100), 100))
        m = re.search(r"(?:亮度|brightness)\s*(\d{1,3})", low)
        if m:
            res.append(_r("system", f"亮度调到 {m.group(1)}%", "", "brightness-high", "bright",
                          str(min(100, int(m.group(1))) / 100), 100))
        table = [
            (r"(夜间|护眼|夜灯|night)", "夜间模式 开 / 关", "屏幕偏暖，减少蓝光", "redshift-status-on", "night"),
            (r"(勿扰|免打扰|dnd)", "勿扰 开 / 关", "通知照收，但不弹出", "notifications-disabled", "dnd"),
            (r"(剪贴板|clipboard|粘贴板|复制历史)", "剪贴板历史", "Ctrl Shift V", "edit-paste", "clipboard"),
            (r"(通知|notification)", "通知中心", "", "preferences-desktop-notification", "notes"),
            (r"(新建桌面|新桌面|虚拟桌面|new desktop)", "新建虚拟桌面", "", "list-add", "newdesk"),
            (r"(全部应用|应用列表|所有应用)", "全部应用", "", "view-app-grid", "apps"),
            (r"(截图|截屏|screenshot)", "截图", "选取区域", "spectacle", "screenshot"),
            (r"(锁屏|lock)", "锁屏", "", "system-lock-screen", "lock"),
            (r"(静音|mute)", "静音 / 取消静音", "", "audio-volume-muted", "mute"),
            (r"(控制中心|快捷设置)", "控制中心", "", "preferences-system", "control"),
            (r"(终端|terminal|ssh 云|连云)", "连接云端终端", "autodl ssh（tmux 会话）", "utilities-terminal", "cloudssh"),
        ]
        for pat, title, sub, icon, act in table:
            if re.search(pat, low):
                res.append(_r("system", title, sub, icon, act, "", 95))
        return res
