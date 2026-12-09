"""应用索引：读取 XDG .desktop 文件，提供搜索、启动、使用习惯学习。"""
import configparser
import json
import os
import re
import shlex
import time
from pathlib import Path

from PySide6.QtCore import QObject, QProcess, Signal, Slot, Property
from PySide6.QtGui import QIcon, QColor

from . import pinyin

DATA = Path.home() / ".local/share/lumen"
USAGE_FILE = DATA / "usage.json"
APP_DIRS = [
    Path.home() / ".local/share/applications",
    Path("/usr/local/share/applications"),
    Path("/usr/share/applications"),
    Path("/var/lib/flatpak/exports/share/applications"),
    Path.home() / ".local/share/flatpak/exports/share/applications",
]
LANGS = ["zh_CN", "zh"]


def _localized(sec, key):
    for lang in LANGS:
        v = sec.get(f"{key}[{lang}]")
        if v:
            return v
    return sec.get(key, "")


def _clean_exec(cmd: str) -> list[str]:
    # 去掉 %f %U 等字段码
    cmd = re.sub(r"%[fFuUdDnNickvm]", "", cmd).replace("%%", "%")
    try:
        return shlex.split(cmd)
    except ValueError:
        return cmd.split()


CATS = [  # 分类：freedesktop 主分类 → 抽屉标签
    ("开发", ("Development", "IDE")), ("网络", ("Network", "WebBrowser")), ("办公", ("Office",)),
    ("图形", ("Graphics",)), ("影音", ("AudioVideo", "Audio", "Video")), ("游戏", ("Game",)),
    ("系统", ("System", "Settings", "Monitor")), ("工具", ("Utility", "Accessibility")),
]
PIN_FILE = Path.home() / ".config/lumen/dock.json"


def category_of(cats):
    c = set(cats.split(";"))
    for name, keys in CATS:
        if c & set(keys):
            return name
    return "其他"


class AppIndex(QObject):
    changed = Signal()
    pinsChanged = Signal()

    def __init__(self):
        super().__init__()
        self._apps = []
        self._usage = self._load_usage()
        self.reload()

    # ---------- 索引 ----------
    def reload(self):
        seen, apps = set(), []
        for d in APP_DIRS:
            if not d.is_dir():
                continue
            for f in sorted(d.glob("*.desktop")):
                if f.name in seen:
                    continue
                seen.add(f.name)
                app = self._parse(f)
                if app:
                    apps.append(app)
        apps.sort(key=lambda a: a["name"].lower())
        self._apps = apps
        self.changed.emit()

    def _parse(self, f: Path):
        cp = configparser.RawConfigParser(strict=False, interpolation=None)
        cp.optionxform = str
        try:
            cp.read(f, encoding="utf-8")
            sec = cp["Desktop Entry"]
        except Exception:
            return None
        if sec.get("Type") != "Application" or sec.get("NoDisplay") == "true" or sec.get("Hidden") == "true":
            return None
        desk = os.environ.get("XDG_CURRENT_DESKTOP", "KDE").split(":")
        only = sec.get("OnlyShowIn", "")
        if only and not any(x in only.split(";") for x in desk):
            return None
        if any(x in sec.get("NotShowIn", "").split(";") for x in desk):
            return None
        name = _localized(sec, "Name")
        if not name or not sec.get("Exec"):
            return None
        generic = _localized(sec, "GenericName")
        keys = " ".join([name, generic, _localized(sec, "Keywords").replace(";", " "),
                         sec.get("Name", ""), sec.get("GenericName", ""), f.stem])
        return {
            "id": f.name,
            "name": name,
            "generic": generic,
            "comment": _localized(sec, "Comment"),
            "icon": sec.get("Icon", "application-x-executable"),
            "exec": sec.get("Exec"),
            "terminal": sec.get("Terminal") == "true",
            "categories": sec.get("Categories", ""),
            "search": keys.lower(),
            "py": pinyin.initials(name),
        }

    # ---------- 使用习惯 ----------
    def _load_usage(self):
        try:
            return json.loads(USAGE_FILE.read_text())
        except Exception:
            return {}

    def _record(self, app_id):
        u = self._usage.setdefault(app_id, {"n": 0, "h": [0] * 24, "last": 0})
        u["n"] += 1
        u["h"][time.localtime().tm_hour] += 1
        u["last"] = time.time()
        DATA.mkdir(parents=True, exist_ok=True)
        USAGE_FILE.write_text(json.dumps(self._usage))

    def habit_score(self, app_id) -> float:
        """频率 × 时段相似度 × 新近度：本地的“猜你要用”。"""
        u = self._usage.get(app_id)
        if not u:
            return 0.0
        h = time.localtime().tm_hour
        hours = u["h"]
        near = hours[h] * 1.0 + 0.5 * (hours[(h - 1) % 24] + hours[(h + 1) % 24])
        recency = 1.0 / (1.0 + (time.time() - u["last"]) / 86400)
        return u["n"] ** 0.5 + 2.0 * near + 3.0 * recency

    # ---------- 对 QML 暴露 ----------
    # ---------- Dock 固定 ----------
    def _pins(self):
        try:
            return json.loads(PIN_FILE.read_text())
        except Exception:
            return None          # 从没设置过：用习惯预测

    @Property("QVariantList", notify=pinsChanged)
    def pinned(self):
        ids = self._pins() or []
        return [self._public(a) for i in ids for a in self._apps if a["id"] == i]

    @Slot(str, result=bool)
    def isPinned(self, app_id):
        return app_id in (self._pins() or [])

    @Slot(str)
    def pin(self, app_id):
        ids = self._pins()
        if ids is None:          # 第一次固定：把当前 Dock 上的预测应用一起固定，免得 Dock 突然变空
            ids = [a["id"] for a in self.predicted(6)]
        if app_id not in ids:
            ids.append(app_id)
        PIN_FILE.parent.mkdir(parents=True, exist_ok=True)
        PIN_FILE.write_text(json.dumps(ids))
        self.pinsChanged.emit()

    @Slot(str)
    def unpin(self, app_id):
        ids = self._pins()
        if ids is None:
            ids = [a["id"] for a in self.predicted(6)]
        ids = [i for i in ids if i != app_id]
        PIN_FILE.parent.mkdir(parents=True, exist_ok=True)
        PIN_FILE.write_text(json.dumps(ids))
        self.pinsChanged.emit()

    @Property(bool, notify=pinsChanged)
    def hasPins(self):
        return self._pins() is not None

    @Slot(str, result="QVariantList")
    def filter(self, q):
        """抽屉搜索：名称 / 拼音首字母 / 子序列。"""
        q = q.strip().lower()
        if not q:
            return self.all
        return [self._public(a) for _, a in sorted(
            ((0 if a["name"].lower().startswith(q) or a["py"].startswith(q) else 1, a) for a in self._apps
             if q in a["name"].lower() or q in a["py"] or q in a["search"] or _subseq(q, a["py"])), key=lambda x: x[0])]

    @Property("QVariantList", notify=changed)
    def categories(self):
        have = {category_of(a.get("categories", "")) for a in self._apps}
        return [n for n, _ in CATS if n in have] + (["其他"] if "其他" in have else [])

    @Property("QVariantList", notify=changed)
    def all(self):
        return [self._public(a) for a in self._apps]

    @Slot(int, result="QVariantList")
    def predicted(self, n):
        ranked = sorted(self._apps, key=lambda a: self.habit_score(a["id"]), reverse=True)
        picks = [a for a in ranked if self.habit_score(a["id"]) > 0][:n]
        # 冷启动：没有使用记录时，给常用工具
        if len(picks) < n:
            prefer = ["konsole", "dolphin", "systemsettings", "chrome", "firefox", "kate", "claude", "spectacle"]
            for p in prefer:
                for a in self._apps:
                    if p in a["id"].lower() and a not in picks:
                        picks.append(a)
                        break
                if len(picks) >= n:
                    break
        if len(picks) < n:  # 还不够就按名字补齐，首页格子不留空
            picks += [a for a in sorted(self._apps, key=lambda a: a["name"].lower()) if a not in picks
                      and not any(k in a["id"].lower() for k in ("debug", "migrator", "idle-", "drkonqi", "fcitx", "kbd-layout", "keyboard"))][:n - len(picks)]
        return [self._public(a) for a in picks[:n]]

    def search(self, q: str, limit=8):
        q = q.strip().lower()
        if not q:
            return []
        out = []
        for a in self._apps:
            s = 0.0
            name = a["name"].lower()
            if name == q:
                s = 100
            elif name.startswith(q):
                s = 80
            elif a["py"].startswith(q):
                s = 70
            elif q in name:
                s = 60
            elif q in a["py"]:
                s = 45
            elif q in a["search"]:
                s = 35
            elif _subseq(q, name) or _subseq(q, a["py"]):
                s = 20
            if s:
                out.append((s + min(self.habit_score(a["id"]), 20), a))
        out.sort(key=lambda x: -x[0])
        return [(sc, self._public(a)) for sc, a in out[:limit]]

    def by_id(self, app_id):
        return next((a for a in self._apps if a["id"] == app_id), None)

    def _public(self, a):
        return {k: a[k] for k in ("id", "name", "generic", "comment", "icon", "categories")}

    @Slot(str, result=str)
    def mimeIcon(self, path):
        from PySide6.QtCore import QMimeDatabase
        m = QMimeDatabase().mimeTypeForFile(path)
        for n in (m.iconName(), m.genericIconName()):
            if n and QIcon.hasThemeIcon(n):
                return n
        return "text-x-generic"

    @Slot(str, result=str)
    def iconColor(self, name):
        return icon_color(name)

    @Slot(str, result=bool)
    def launch(self, app_id):
        a = self.by_id(app_id)
        if not a:
            return False
        argv = _clean_exec(a["exec"])
        if a["terminal"]:
            argv = ["konsole", "-e"] + argv
        if not argv:
            return False
        ok = QProcess.startDetached(argv[0], argv[1:], str(Path.home()))[0]
        if ok:
            self._record(app_id)
        return ok


_COLOR_CACHE = {}


def icon_color(name):
    """图标主色：按饱和度 × 不透明度加权平均色相，再提成饱满的中等亮度（Material You 式取色）。"""
    if name in _COLOR_CACHE:
        return _COLOR_CACHE[name]
    icon = QIcon.fromTheme(name)
    if icon.isNull() and Path(name).is_file():
        icon = QIcon(name)
    img = icon.pixmap(32, 32).toImage()
    import math
    sx = sy = wsum = 0.0
    for y in range(0, img.height(), 2):
        for x in range(0, img.width(), 2):
            c = img.pixelColor(x, y)
            if c.alpha() < 128:
                continue
            h, sat, v, _ = c.getHsvF()
            w = sat * v * (c.alphaF())
            if h < 0 or w < 0.08:
                continue
            sx += math.cos(h * 2 * math.pi) * w; sy += math.sin(h * 2 * math.pi) * w; wsum += w
    if wsum < 1.0:
        col = "#6b7280"                       # 灰色图标：中性色
    else:
        h = (math.atan2(sy, sx) / (2 * math.pi)) % 1.0
        col = QColor.fromHsvF(h, 0.62, 0.78).name()
    _COLOR_CACHE[name] = col
    return col


def _subseq(q, s):
    it = iter(s)
    return all(c in it for c in q)
