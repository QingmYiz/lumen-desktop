"""权限策略：哪些操作自动执行、哪些要审批、哪些无论如何都拦下；以及输出里的密钥打码。"""
import os
import re
from pathlib import Path

HOME = Path.home()

# 任何模式下都不许读写的密钥 / 凭据位置
SECRET_PATHS = [
    HOME / ".config/autodl", HOME / ".config/lumen/ai_key", HOME / ".local/share/kwalletd", HOME / ".gnupg",
    HOME / ".antigravity_tools/accounts", HOME / ".antigravity_tools/accounts.json", HOME / ".antigravity_tools/user_tokens.db",
    HOME / ".gemini/oauth_creds.json", HOME / ".gemini/antigravity/antigravity-oauth-token",
    HOME / ".gemini/jetski-standalone-oauth-token", HOME / ".claude/.credentials.json",
]
SECRET_GLOBS = [re.compile(p) for p in (
    r"/\.ssh/id_[^/]*$", r"/\.ssh/.*_key$", r"/google-chrome/.*/(Login Data|Cookies|Web Data)(-journal)?$",
    r"/\.config/Claude/(Cookies|Local Storage|Session Storage)", r"/\.config/mihomo/config\.yaml$",
)]

# 命令里出现就直接拦下的模式
BLOCKED_CMD = [
    (re.compile(r"\brm\s+(-[a-zA-Z]*[rf][a-zA-Z]*\s+)+(/|~|\$HOME|/home|/\*|~/\*)(\s|$)"), "删除根目录或整个家目录"),
    (re.compile(r"\bmkfs(\.\w+)?\b"), "格式化磁盘"),
    (re.compile(r"\bdd\b[^|;&]*\bof=/dev/"), "直接写磁盘设备"),
    (re.compile(r"(^|[;&|]\s*)\s*(sudo|su|doas|pkexec)\b"), "提权命令（sudo 等）请你自己在终端运行"),
    (re.compile(r"\b(shutdown|poweroff|reboot|halt)\b"), "关闭或重启本机"),
    (re.compile(r":\(\)\s*\{\s*:\|:&\s*\};:"), "fork 炸弹"),
    (re.compile(r"\bchmod\s+-R\s+[0-7]*7[0-7]*\s+(/|~)(\s|$)"), "递归改整个系统的权限"),
    (re.compile(r"\bautodl\s+(token|web-token)\b"), "设置 AutoDL 凭据只能由你本人操作"),
]

SECRET_RE = [re.compile(p) for p in (
    r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}",      # JWT
    r"\bsk-[A-Za-z0-9_-]{16,}", r"\bghp_[A-Za-z0-9]{20,}", r"\bgh[osu]_[A-Za-z0-9]{20,}",
    r"\bAKIA[0-9A-Z]{16}\b", r"\bya29\.[A-Za-z0-9_-]{20,}", r"\b1//[A-Za-z0-9_-]{30,}",
    r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----",
    r"(?i)\b(api[_-]?key|secret|token|password|passwd)\b\s*[:=]\s*['\"]?[A-Za-z0-9_\-./+=]{12,}",
)]


def redact(text):
    """把疑似密钥替换成占位符，再交给模型 / 显示。"""
    if not text:
        return text
    for r in SECRET_RE:
        text = r.sub("‹已隐藏的密钥›", text)
    return text


def resolve(path, cwd=None):
    p = Path(os.path.expanduser(str(path)))
    if not p.is_absolute():
        p = Path(cwd or HOME) / p
    return Path(os.path.normpath(p))


def _match_secret(s):
    for sp in SECRET_PATHS:
        sp_s = str(sp)
        if s == sp_s or s.startswith(sp_s + "/"):
            return True
    return any(g.search(s) for g in SECRET_GLOBS)


def is_secret_path(p, cwd=None):
    p = resolve(p, cwd)
    if _match_secret(str(p)):
        return True
    try:
        real = os.path.realpath(str(p))
        if _match_secret(real):
            return True
    except OSError:
        pass
    # 新建文件时检查最近的已存在父目录是否经软链接指向敏感目录
    cur = p.parent
    while cur != cur.parent:
        if cur.exists():
            try:
                real_parent = os.path.realpath(str(cur))
                rel = os.path.relpath(str(p), str(cur))
                if _match_secret(os.path.normpath(os.path.join(real_parent, rel))):
                    return True
            except OSError:
                pass
            break
        cur = cur.parent
    return False


def check_command(cmd):
    """返回 None 表示放行；否则返回拦截原因。"""
    for r, why in BLOCKED_CMD:
        if r.search(cmd):
            return why
    for sp in SECRET_PATHS:
        short = str(sp).replace(str(HOME), "~")
        if str(sp) in cmd or short in cmd or short.replace("~", "$HOME") in cmd:
            return "命令涉及密钥文件，不允许"
    if re.search(r"\.ssh/id_|\.ssh/[^\s/]*_key|oauth_creds|ai_key|web_token|kdewallet|mihomo/config\.yaml|Login Data|Local Storage|Session Storage", cmd):
        return "命令涉及密钥文件，不允许"
    return None


# 风险等级：read（只读）/ auto（低风险，自动）/ write（改文件）/ exec（执行命令、打开东西）/ cost（会产生费用）
MODES = {
    "ask":       {"label": "逐项询问", "auto": {"read", "auto"}},
    "auto_edit": {"label": "自动改文件", "auto": {"read", "auto", "write"}},
    "full":      {"label": "全自动", "auto": {"read", "auto", "write", "exec"}},
}


def needs_approval(risk, mode, always_allowed, tool, allowed_tools=None):
    """allowed_tools 不为 None 时（定时任务）：只有列表里的工具能自动执行，其余一律暂停等审批。"""
    if risk == "cost":                 # 花钱的操作每次都要你点头（定时任务和"总是允许"均无效）
        return True
    if allowed_tools is not None:
        return tool not in allowed_tools and risk not in ("read", "auto")
    if risk in MODES.get(mode, MODES["ask"])["auto"]:
        return False
    return tool not in always_allowed
