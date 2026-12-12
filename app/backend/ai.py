"""Lumen AI：云端大模型 API（默认 DeepSeek，OpenAI 兼容流式接口）。

不占用租来的显卡，也不用开机：随问随答，按 token 计费（很便宜）。
配置：~/.config/lumen/ai.json（服务商、模型），密钥：~/.config/lumen/ai_key（权限 600）。
密钥由用户在系统密码框里自己输入，Lumen 只读取本地文件。
"""
import json
import os
import re
from pathlib import Path

from PySide6.QtCore import QObject, QProcess, QTimer, QUrl, Signal, Slot, Property, QByteArray
from PySide6.QtNetwork import QNetworkAccessManager, QNetworkRequest, QNetworkReply

CONF_DIR = Path.home() / ".config/lumen"
CONF = CONF_DIR / "ai.json"
KEY = CONF_DIR / "ai_key"

PROVIDERS = {
    "deepseek": {"name": "DeepSeek", "base": "https://api.deepseek.com/v1", "model": "deepseek-chat",
                 "site": "https://platform.deepseek.com/api_keys"},
    "qwen":     {"name": "通义千问", "base": "https://dashscope.aliyuncs.com/compatible-mode/v1", "model": "qwen-plus",
                 "site": "https://bailian.console.aliyun.com/"},
    "kimi":     {"name": "Kimi", "base": "https://api.moonshot.cn/v1", "model": "kimi-latest",
                 "site": "https://platform.moonshot.cn/console/api-keys"},
    "glm":      {"name": "智谱 GLM", "base": "https://open.bigmodel.cn/api/paas/v4", "model": "glm-4-flash",
                 "site": "https://open.bigmodel.cn/usercenter/apikeys"},
}

SYSTEM = ("你是 Lumen 桌面里的助手。回答简洁、直接，用中文，善用 Markdown。"
          "用户的电脑是 Ubuntu 平板（Lumen 桌面，触屏 + 鼠标键盘）；另有一台 AutoDL 云服务器"
          "（Ubuntu 22.04，数据盘 /root/autodl-tmp，按需开机，下载类任务用无卡模式）。"
          "需要执行命令时，给出可直接运行的 bash 代码块，并说明它该在本机还是云端运行。")


class AI(QObject):
    changed = Signal()
    token = Signal(str)
    done = Signal()
    keySaved = Signal()
    keyRequested = Signal(str)

    def __init__(self):
        super().__init__()
        self._state = "idle"          # idle / thinking / answering / error / nokey
        self._status = ""
        self._messages = []
        self._answer = ""
        self._net = QNetworkAccessManager(self)
        self._reply = None
        self._buf = b""
        self._flush = QTimer(self, interval=33, singleShot=True)
        self._flush.timeout.connect(self.changed.emit)
        self._conf = self._load_conf()
        if not self._key():
            self._state = "nokey"

    # ---------- 配置 ----------
    def _load_conf(self):
        try:
            c = json.loads(CONF.read_text())
        except Exception:
            c = {}
        p = PROVIDERS.get(c.get("provider", "deepseek"), PROVIDERS["deepseek"])
        return {"provider": c.get("provider", "deepseek"), "base": c.get("base", p["base"]),
                "model": c.get("model", p["model"])}

    def _key(self):
        try:
            return KEY.read_text().strip()
        except Exception:
            return ""

    @Property(str, notify=changed)
    def provider(self): return self._conf["provider"]

    @Property(str, notify=changed)
    def providerName(self): return PROVIDERS.get(self._conf["provider"], {}).get("name", self._conf["provider"])

    @Property(str, notify=changed)
    def model(self): return self._conf["model"]

    @Property(bool, notify=changed)
    def hasKey(self): return bool(self._key())

    @Property("QVariantList", constant=True)
    def providers(self):
        return [{"id": k, "name": v["name"], "model": v["model"]} for k, v in PROVIDERS.items()]

    @Slot(str)
    def setProvider(self, pid):
        if pid not in PROVIDERS:
            return
        p = PROVIDERS[pid]
        self._conf = {"provider": pid, "base": p["base"], "model": p["model"]}
        CONF_DIR.mkdir(parents=True, exist_ok=True)
        try:
            existing = json.loads(CONF.read_text())
            if not isinstance(existing, dict):
                existing = {}
        except Exception:
            existing = {}
        existing.update(self._conf)
        CONF.write_text(json.dumps(existing, ensure_ascii=False, indent=1))
        self.changed.emit()

    @Slot()
    def enterKey(self):
        """让界面弹出输入面板；Lumen 只把密钥写进本地 600 文件。"""
        self.keyRequested.emit(self._conf["provider"])

    @Slot(str)
    def saveKey(self, key):
        p = PROVIDERS.get(self._conf["provider"], {})
        key = key.strip()
        if not re.fullmatch(r"[A-Za-z0-9._\-]{16,200}", key):
            self._set("error", "密钥格式不对（应为一串字母数字），没有保存")
            return
        CONF_DIR.mkdir(parents=True, exist_ok=True)
        fd = os.open(KEY, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(key)
        self._set("idle", f"{p.get('name', '')} 密钥已保存")
        self.keySaved.emit()

    @Slot(result="QVariantMap")
    def keySpec(self):
        p = PROVIDERS.get(self._conf["provider"], {})
        return {"kind": "ai", "title": f"设置 {p.get('name', '')} 密钥",
                "hint": "密钥只保存在本机，文件权限 600，不会上传。",
                "steps": [f"在 {p.get('site', '服务商控制台')} 创建 API 密钥", "复制后回到这里粘贴"],
                "url": "https://" + p.get("site", "").split("://")[-1] if p.get("site") else "", "urlLabel": "打开控制台",
                "pattern": "^[A-Za-z0-9._\\-]{16,200}$", "patternError": "密钥应是一串 16 位以上的字母数字，请检查是否复制完整"}

    # ---------- 对话 ----------
    @Property(str, notify=changed)
    def state(self): return self._state

    @Property(str, notify=changed)
    def status(self): return self._status

    @staticmethod
    def _extract_blocks(text):
        return [b.strip() for b in re.findall(r"```(?:bash|sh|shell)?\n(.*?)```", text, re.S)]

    @Property("QVariantList", notify=changed)
    def messages(self):
        out = []
        for m in self._messages:
            if m["role"] == "system":
                continue
            item = dict(m)
            if "blocks" not in item:
                item["blocks"] = self._extract_blocks(item["content"])
                m["blocks"] = item["blocks"]
            out.append(item)
        if self._state in ("thinking", "answering"):
            out.append({"role": "assistant", "content": self._answer, "live": True,
                        "blocks": self._extract_blocks(self._answer)})
        return out

    def _set(self, state, status=""):
        self._state, self._status = state, status
        self.changed.emit()

    @Slot()
    def reset(self):
        self.stop()
        self._messages = []
        self._answer = ""
        self._set("idle" if self._key() else "nokey")

    @Slot()
    def stop(self):
        if self._reply:
            self._reply.abort()

    @Slot(str)
    def ask(self, q):
        q = q.strip()
        if not q or self._state in ("thinking", "answering"):
            return
        key = self._key()
        if not key:
            self._set("nokey", "先设置 API 密钥")
            return
        if not self._messages:
            self._messages.append({"role": "system", "content": SYSTEM})
        self._messages.append({"role": "user", "content": q})
        self._answer = ""
        self._set("thinking", "思考中…")

        req = QNetworkRequest(QUrl(self._conf["base"].rstrip("/") + "/chat/completions"))
        req.setHeader(QNetworkRequest.ContentTypeHeader, "application/json")
        req.setRawHeader(b"Authorization", ("Bearer " + key).encode())
        req.setTransferTimeout(120000)
        body = {"model": self._conf["model"], "stream": True,
                "messages": [{"role": m["role"], "content": m["content"]} for m in self._messages], "temperature": 0.7}
        self._buf = b""
        self._reply = self._net.post(req, QByteArray(json.dumps(body).encode()))
        self._reply.readyRead.connect(self._on_data)
        self._reply.finished.connect(self._on_finished)

    def _on_data(self):
        self._buf += bytes(self._reply.readAll())
        while b"\n" in self._buf:
            line, self._buf = self._buf.split(b"\n", 1)
            line = line.strip()
            if not line.startswith(b"data:") or line.endswith(b"[DONE]"):
                continue
            try:
                delta = json.loads(line[5:])["choices"][0]["delta"].get("content") or ""
            except Exception:
                continue
            if delta:
                if self._state != "answering":
                    self._set("answering", "")
                self._answer += delta
                self.token.emit(delta)
                if not self._flush.isActive():
                    self._flush.start()

    def _on_finished(self):
        r, self._reply = self._reply, None
        err, code = r.error(), r.attribute(QNetworkRequest.HttpStatusCodeAttribute)
        tail = bytes(r.readAll()).decode(errors="replace")
        r.deleteLater()
        if err == QNetworkReply.NoError or self._answer:
            self._flush.stop()
            self._messages.append({"role": "assistant", "content": self._answer,
                                   "blocks": self._extract_blocks(self._answer)})
            self._answer = ""
            self._set("idle")
            self.done.emit()
            return
        self._messages.pop()
        if err == QNetworkReply.OperationCanceledError:
            self._set("idle", "已停止")
        elif code == 401:
            self._set("nokey", "密钥无效，请重新设置")
        elif code == 402:
            self._set("error", "API 账户余额不足")
        else:
            msg = ""
            try:
                msg = json.loads(self._buf.decode() + tail)["error"]["message"]
            except Exception:
                pass
            self._set("error", f"请求失败（{code or r.errorString()}）{msg[:80]}")
