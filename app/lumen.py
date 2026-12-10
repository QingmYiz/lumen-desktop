#!/usr/bin/env python3
"""Lumen —— 意图优先、触屏优先、算力随身的桌面外壳。"""
import os
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))

os.environ.setdefault("QT_QUICK_CONTROLS_STYLE", "Basic")
os.environ.setdefault("QSG_RENDER_LOOP", "threaded")      # 渲染线程独立，动画不受 Python 阻塞
os.environ.setdefault("QT_QPA_PLATFORM", "wayland")

from PySide6.QtCore import QSize, Qt, QUrl, QTimer, QObject, Slot
from PySide6.QtDBus import QDBusConnection, QDBusMessage
from PySide6.QtGui import QGuiApplication, QIcon, QImage, QColor, QFont
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtQuick import QQuickImageProvider

from backend.ai import AI
from backend.apps import AppIndex
from backend.compute import Compute
from backend.intent import Intent
from backend.kwin import KWinBridge, SVC
from backend.notify import Notifications
from backend.system import System

CACHE = Path.home() / ".cache/lumen"


class IconProvider(QQuickImageProvider):
    def __init__(self):
        super().__init__(QQuickImageProvider.Pixmap)

    def requestPixmap(self, name, size, requested):
        s = requested if requested.isValid() and requested.width() > 0 else QSize(128, 128)
        icon = QIcon.fromTheme(name)
        if icon.isNull() and Path(name).is_file():
            icon = QIcon(name)
        if icon.isNull():
            icon = QIcon.fromTheme("application-x-executable")
        pm = icon.pixmap(s)
        size.setWidth(pm.width()); size.setHeight(pm.height())
        return pm


def make_grain():
    """胶片颗粒纹理：静态、平铺，给玻璃和背景一点质感。"""
    CACHE.mkdir(parents=True, exist_ok=True)
    p = CACHE / "grain.png"
    if not p.exists():
        img = QImage(256, 256, QImage.Format_ARGB32)
        rnd = random.Random(7)
        for y in range(256):
            for x in range(256):
                v = rnd.randint(0, 255)
                img.setPixelColor(x, y, QColor(v, v, v, 255))
        img.save(str(p))
    return QUrl.fromLocalFile(str(p)).toString()


class Shell(QObject):
    """少量只能在 Python 里做的窗口操作。"""
    def __init__(self, app):
        super().__init__()
        self._app = app

    @Slot()
    def minimize(self):
        w = self._app.topLevelWindows()
        if w:
            w[0].showMinimized()

    @Slot()
    def quit(self):
        self._app.quit()


def main():
    QGuiApplication.setHighDpiScaleFactorRoundingPolicy(Qt.HighDpiScaleFactorRoundingPolicy.PassThrough)
    app = QGuiApplication(sys.argv)
    app.setApplicationName("Lumen")
    # Wayland app_id，KWin 脚本靠它找到我们；测试实例换个名字，免得被当成桌面置底（也不打扰正在用的那个）
    app.setDesktopFileName("lumen-test" if (os.environ.get("LUMEN_TEST") or os.environ.get("LUMEN_SNAP")) else "lumen")
    app.setFont(QFont("Noto Sans CJK SC", 11))
    QIcon.setThemeSearchPaths([str(Path.home() / ".local/share/icons"), "/usr/share/icons"])
    QIcon.setThemeName("breeze-dark")
    QIcon.setFallbackThemeName("hicolor")

    # 单实例：已在运行就让它回到前台
    bus = QDBusConnection.sessionBus()
    testing = bool(os.environ.get("LUMEN_TEST") or os.environ.get("LUMEN_SNAP"))   # 测试实例不打扰正在用的那个
    if not testing and bus.interface().isServiceRegistered(SVC).value():
        msg = QDBusMessage.createMethodCall(SVC, "/Shell", SVC, "edge")
        msg.setArguments([sys.argv[1] if len(sys.argv) > 1 else "home"])
        bus.call(msg)
        # 再让 KWin 把窗口提到前台
        return 0

    apps = AppIndex()
    kwin = KWinBridge(apps)
    compute = Compute()
    system = System()
    intent = Intent(apps, kwin, compute)
    shell = Shell(app)
    ai = AI()
    notes = Notifications()
    from backend.desktop import Desktop
    desk = Desktop()
    from backend.agent_client import Agent
    agent = Agent(kwin, apps, desk)
    ai.keySaved.connect(agent.refreshKey)

    engine = QQmlApplicationEngine()
    engine.addImageProvider("icon", IconProvider())
    ctx = engine.rootContext()
    for name, obj in {"Apps": apps, "KWin": kwin, "Compute": compute, "Sys": system,
                      "Intent": intent, "Shell": shell, "AI": ai, "Notes": notes, "Desk": desk, "Agent": agent}.items():
        ctx.setContextProperty(name, obj)
    ctx.setContextProperty("grainUrl", make_grain())
    ctx.setContextProperty("startView", sys.argv[1] if len(sys.argv) > 1 else "home")
    ctx.setContextProperty("windowed", bool(os.environ.get("LUMEN_WINDOWED")))
    ctx.setContextProperty("perfOff", os.environ.get("LUMEN_PERF_OFF", ""))   # 测试：关闭某些效果
    ctx.setContextProperty("demo", os.environ.get("LUMEN_DEMO", ""))
    engine.addImportPath(str(ROOT / "qml"))
    engine.load(QUrl.fromLocalFile(str(ROOT / "qml" / "Main.qml")))
    if not engine.rootObjects():
        return 1
    if os.environ.get("LUMEN_FPS"):              # 测试用：每 2 秒打印帧率
        import time
        win0 = engine.rootObjects()[0]
        st = {"n": 0, "t": time.monotonic()}
        win0.frameSwapped.connect(lambda: st.__setitem__("n", st["n"] + 1))
        def report():
            now = time.monotonic()
            print(f"fps {st['n'] / (now - st['t']):.1f}", flush=True)
            st["n"], st["t"] = 0, now
        fps_timer = QTimer(app, interval=2000, timeout=report); fps_timer.start()
    test = os.environ.get("LUMEN_TEST")          # 测试用：加载后执行一个测试脚本
    if test:
        g = {"app": app, "engine": engine, "win": engine.rootObjects()[0], "ctx": {"kwin": kwin, "notes": notes, "ai": ai, "desk": desk}, "Agent": agent}
        QTimer.singleShot(1500, lambda: exec(open(test).read(), g))
    snap = os.environ.get("LUMEN_SNAP")          # 测试用：N 秒后截图并退出
    if snap:
        win = engine.rootObjects()[0]
        def grab():
            win.grabWindow().save(snap)
            app.quit()
        QTimer.singleShot(int(float(os.environ.get("LUMEN_SNAP_DELAY", "4")) * 1000), grab)
    import signal
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda *_: app.quit())
    ret = app.exec()
    # 直接 _exit：避开 PySide 退出时 QML 与后端对象的析构顺序问题（会段错误）
    sys.stdout.flush()
    os._exit(ret)


if __name__ == "__main__":
    sys.exit(main())
