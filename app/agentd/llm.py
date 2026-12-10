"""DeepSeek（OpenAI 兼容）流式客户端：文本、思考过程、工具调用、用量。只用标准库。"""
import json
import os
import urllib.error
import urllib.request
from pathlib import Path

CONF_DIR = Path.home() / ".config/lumen"
KEY_FILE = CONF_DIR / "ai_key"
CONF_FILE = CONF_DIR / "ai.json"

# 每百万 token 价格（美元，按高峰价估算上限）：缓存命中输入、未命中输入、输出
MODELS = {
    "deepseek-flash":  {"label": "Flash", "desc": "快、便宜，日常任务", "price": (0.006, 0.30, 1.20)},
    "deepseek-v4-pro": {"label": "Pro", "desc": "更强推理，复杂任务", "price": (0.044, 1.32, 3.96)},
}
DEFAULT_MODEL = "deepseek-flash"
BASE = "https://api.deepseek.com"


class LLMError(Exception):
    def __init__(self, msg, code=0):
        super().__init__(msg)
        self.code = code


def load_conf():
    try:
        c = json.loads(CONF_FILE.read_text())
    except Exception:
        c = {}
    model = c.get("agent_model") or DEFAULT_MODEL
    if model not in MODELS:
        model = DEFAULT_MODEL
    base = os.environ.get("LUMEN_AGENT_BASE") or c.get("agent_base", BASE)
    return {"base": base.rstrip("/"), "model": model}


def api_key():
    if os.environ.get("LUMEN_AGENT_KEY"):
        return os.environ["LUMEN_AGENT_KEY"]
    try:
        return KEY_FILE.read_text().strip()
    except Exception:
        return ""


def cost_of(model, usage):
    """按用量估算花费（美元）。"""
    if not usage:
        return 0.0
    hit_p, miss_p, out_p = MODELS.get(model, MODELS[DEFAULT_MODEL])["price"]
    hit = usage.get("prompt_cache_hit_tokens", 0)
    miss = usage.get("prompt_cache_miss_tokens", max(0, usage.get("prompt_tokens", 0) - hit))
    out = usage.get("completion_tokens", 0)
    return (hit * hit_p + miss * miss_p + out * out_p) / 1e6


def _opener():
    proxies = {}
    for k in ("https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"):
        v = os.environ.get(k)
        if v and v.startswith("http"):
            proxies = {"https": v, "http": v}
            break
    return urllib.request.build_opener(urllib.request.ProxyHandler(proxies))


def stream_chat(messages, tools, model, effort, on_event, cancelled, base=None, key=None, timeout=300):
    """发一轮请求并流式解析。on_event(kind, data)：kind 为 text / reasoning。
    返回 (assistant_message, usage)。cancelled() 为真时中止并抛 LLMError("已停止")。"""
    key = key or api_key()
    if not key:
        raise LLMError("还没设置 API 密钥", 401)
    body = {"model": model, "messages": messages, "stream": True,
            "stream_options": {"include_usage": True}, "max_tokens": 32768}
    if effort == "off":
        body["thinking"] = {"type": "disabled"}
    else:
        body["thinking"] = {"type": "enabled"}
        body["reasoning_effort"] = effort if effort in ("low", "high", "max") else "high"
    if tools:
        body["tools"] = tools
    req = urllib.request.Request((base or BASE).rstrip("/") + "/chat/completions",
                                 data=json.dumps(body, ensure_ascii=False).encode(),
                                 headers={"Content-Type": "application/json", "Authorization": "Bearer " + key,
                                          "Accept": "text/event-stream"})
    try:
        resp = _opener().open(req, timeout=timeout)
    except urllib.error.HTTPError as e:
        detail = ""
        try:
            detail = json.loads(e.read().decode(errors="replace"))["error"]["message"]
        except Exception:
            pass
        msg = {401: "API 密钥无效", 402: "API 账户余额不足", 429: "请求太频繁，稍后再试"}.get(e.code, f"请求失败（HTTP {e.code}）")
        raise LLMError(f"{msg} {detail[:160]}".strip(), e.code)
    except Exception as e:
        raise LLMError(f"连不上模型服务：{e}")

    content, reasoning, calls, usage = [], [], {}, None
    try:
        for raw in resp:
            if cancelled():
                raise LLMError("已停止")
            line = raw.strip()
            if not line.startswith(b"data:"):
                continue
            data = line[5:].strip()
            if data == b"[DONE]":
                break
            try:
                chunk = json.loads(data)
            except Exception:
                continue
            if chunk.get("usage"):
                usage = chunk["usage"]
            for ch in chunk.get("choices") or []:
                d = ch.get("delta") or {}
                if d.get("reasoning_content"):
                    reasoning.append(d["reasoning_content"])
                    on_event("reasoning", d["reasoning_content"])
                if d.get("content"):
                    content.append(d["content"])
                    on_event("text", d["content"])
                for tc in d.get("tool_calls") or []:
                    slot = calls.setdefault(tc.get("index", 0), {"id": "", "name": "", "args": []})
                    if tc.get("id"):
                        slot["id"] = tc["id"]
                    fn = tc.get("function") or {}
                    if fn.get("name"):
                        slot["name"] = fn["name"]
                    if fn.get("arguments"):
                        slot["args"].append(fn["arguments"])
    finally:
        resp.close()

    msg = {"role": "assistant", "content": "".join(content)}
    if reasoning:
        msg["reasoning_content"] = "".join(reasoning)
    if calls:
        msg["tool_calls"] = [{"id": c["id"] or f"call_{i}", "type": "function",
                              "function": {"name": c["name"], "arguments": "".join(c["args"]) or "{}"}}
                             for i, c in sorted(calls.items())]
    return msg, usage
