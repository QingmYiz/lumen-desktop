#!/usr/bin/env python3
"""Lumen —— 意图优先、触屏优先、算力随身的桌面。自带 Wayland 合成器，不依赖别的桌面环境。"""
import os
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))

os.environ.setdefault("QT_QUICK_CONTROLS_STYLE", "Basic")
os.environ.setdefault("QSG_RENDER_LOOP", "threaded")      # 渲染线程独立，动画不受 Python 阻塞
# 屏幕键盘在合成器进程里：客户端的输入框经 Wayland text-input 转到这里
os.environ.pop("QT_IM_MODULE", None)
os.environ["QT_IM_MODULES"] = "qtvirtualkeyboard"
SOCKET = os.environ.get("LUMEN_SOCKET", "lumen-0")
# 客户端交画面的方式：有 linux-dmabuf 插件就用（GPU 渲染的 GTK4、浏览器），没有就走共享内存
# Lumen 自带插件（linux-dmabuf v4，见 native/dmabuf）装在 ~/.local/share/lumen/plugins
PLUGINS = Path.home() / ".local/share/lumen/plugins"
if PLUGINS.is_dir():
    os.environ["QT_PLUGIN_PATH"] = os.pathsep.join(filter(None, [str(PLUGINS), os.environ.get("QT_PLUGIN_PATH")]))


def _hw_integration():
    from PySide6.QtCore import QLibraryInfo
    for d in (PLUGINS, Path(QLibraryInfo.path(QLibraryInfo.PluginsPath))):
        if (d / "wayland-graphics-integration-server/libqt-wayland-compositor-linux-dmabuf-v1.so").exists():
            return "linux-dmabuf-v1"
    return ""
if "QT_WAYLAND_HARDWARE_INTEGRATION" not in os.environ:
    hw = _hw_integration()
    if hw:
        os.environ["QT_WAYLAND_HARDWARE_INTEGRATION"] = hw

from PySide6.QtCore import QSize, Qt, QUrl, QTimer, QObject, Slot
from PySide6.QtGui import QGuiApplication, QIcon, QImage, QColor, QFont
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtQuick import QQuickImageProvider

from backend.ai import AI
from backend.apps import AppIndex
from backend.compute import Compute
from backend.intent import Intent
from backend.device import Device
from backend.wm import WindowManager
from backend.network import Network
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


def export_session_environment():
    """让 D-Bus / systemd 拉起的程序（钥匙环密码框 gcr-prompter、文件选择门户…）也连到 Lumen。
    必须在 client_environment() 之后：以前在它之前调用，WAYLAND_DISPLAY 还没设，
    钥匙环密码框打不开（cannot open display），Claude 等解锁就一直白屏卡住。"""
    import subprocess
    keys = ("WAYLAND_DISPLAY", "XDG_CURRENT_DESKTOP", "XDG_SESSION_TYPE", "QT_QPA_PLATFORM", "GDK_BACKEND", "MOZ_ENABLE_WAYLAND",
            "ELECTRON_OZONE_PLATFORM_HINT", "GNOME_DESKTOP_SESSION_ID")
    pairs = [f"{k}={os.environ[k]}" for k in keys if os.environ.get(k)]
    try:
        # 没有 X 服务器：清掉上一个会话留下的 DISPLAY，免得程序去连一个不存在的 X
        subprocess.run(["systemctl", "--user", "unset-environment", "DISPLAY"], timeout=5)
        subprocess.run(["dbus-update-activation-environment", "--systemd", *pairs], timeout=10)
        print("已把会话环境交给 D-Bus/systemd：", " ".join(pairs), flush=True)
    except Exception as e:
        print("更新 D-Bus 环境失败：", e, flush=True)


def enable_fractional_scale(compositor, window):
    """wp_fractional_scale_v1（native/fractional 编的小库）：告诉应用窗口缩放。
    没有它，Chromium / Electron 应用（Claude、VS Code…）会画出两倍大的画面，只看得到左上角一片白。"""
    import ctypes
    import shiboken6
    lib = PLUGINS.parent / "lib" / "liblumen_fractional.so"
    if not lib.exists():
        print("缺少 liblumen_fractional.so：Electron 应用可能显示不全（重新运行 install.sh）", flush=True)
        return
    try:
        scale = window.devicePixelRatio() if window else 1.0
        ok = ctypes.CDLL(str(lib)).lumen_fractional_scale_init(
            ctypes.c_void_p(shiboken6.getCppPointer(compositor)[0]), ctypes.c_uint(round(scale * 120)))
        print(f"fractional-scale：{'已开启' if ok else '未开启'}，缩放 {scale}", flush=True)
    except Exception as e:
        print("fractional-scale 开启失败：", e, flush=True)


def client_environment():
    """之后启动的应用都连到 Lumen 自己的 Wayland 套接字。"""
    env = os.environ
    for k in ("QT_PLUGIN_PATH", "QT_IM_MODULE", "QT_IM_MODULES", "GTK_IM_MODULE", "DISPLAY", "QT_SCALE_FACTOR", "QT_QPA_PLATFORM",
              "QT_QPA_EGLFS_INTEGRATION", "QT_QPA_EGLFS_KMS_CONFIG", "QT_WAYLAND_HARDWARE_INTEGRATION", "QSG_RENDER_LOOP", "QT_QUICK_CONTROLS_STYLE"):
        env.pop(k, None)
    env.update(WAYLAND_DISPLAY=SOCKET, XDG_SESSION_TYPE="wayland", XDG_CURRENT_DESKTOP="Lumen",
               QT_QPA_PLATFORM="wayland", MOZ_ENABLE_WAYLAND="1", ELECTRON_OZONE_PLATFORM_HINT="wayland",
               GDK_BACKEND="wayland", SDL_VIDEODRIVER="wayland", CLUTTER_BACKEND="wayland", _JAVA_AWT_WM_NONREPARENTING="1",
               # 凭据存储要和 GNOME 会话一致：Chromium / Electron 只认得 GNOME、KDE 等桌面名，遇到 “Lumen” 会退回
               # “basic” 明文密钥，读不出 GNOME 下用钥匙环（libsecret）加密的登录凭据 → Claude、VS Code、Chrome 每次都掉登录。
               # GNOME 自己也设这个变量（值就是这句），Chromium 看到它就选 libsecret；不改 XDG_CURRENT_DESKTOP，门户配置不受影响。
               GNOME_DESKTOP_SESSION_ID="this-is-deprecated")


def main():
    QGuiApplication.setHighDpiScaleFactorRoundingPolicy(Qt.HighDpiScaleFactorRoundingPolicy.PassThrough)
    app = QGuiApplication(sys.argv)
    app.setApplicationName("Lumen")
    app.setDesktopFileName("lumen")
    app.setFont(QFont("Noto Sans CJK SC", 11))
    QIcon.setThemeSearchPaths([str(Path.home() / ".local/share/icons"), "/usr/share/icons"])
    QIcon.setThemeName("breeze-dark")
    QIcon.setFallbackThemeName("hicolor")

    apps = AppIndex()
    wm = WindowManager(apps)
    rot = os.environ.get("LUMEN_ROTATE")
    device = Device(None if rot is None else int(rot))
    network = Network()
    app.installEventFilter(device)
    from backend.input import InputRouter
    inp = InputRouter(device)
    app.installEventFilter(inp)
    inp.emergency.connect(app.quit)
    compute = Compute()
    system = System()
    intent = Intent(apps, wm, compute)
    ai = AI()
    notes = Notifications()
    from backend.desktop import Desktop
    desk = Desktop()
    from backend.agent_client import Agent
    agent = Agent(wm, apps, desk)
    ai.keySaved.connect(agent.refreshKey)
    # 息屏时暂停界面用的周期轮询省电，唤醒后立刻恢复。
    # 网络不受影响：息屏只关背光，不断网、不停网络状态刷新（下载、助手、云端任务照常）
    def _sync_power():
        awake = not device.blank
        system.setActive(awake)
        inp.setActive(awake)
    device.changed.connect(_sync_power)

    engine = QQmlApplicationEngine()
    engine.addImageProvider("icon", IconProvider())
    ctx = engine.rootContext()
    for name, obj in {"Apps": apps, "WM": wm, "Device": device, "Network": network, "Input": inp, "Compute": compute, "Sys": system,
                      "Intent": intent, "AI": ai, "Notes": notes, "Desk": desk, "Agent": agent}.items():
        ctx.setContextProperty(name, obj)
    ctx.setContextProperty("grainUrl", make_grain())
    ctx.setContextProperty("startView", sys.argv[1] if len(sys.argv) > 1 else "home")
    ctx.setContextProperty("waylandSocket", SOCKET)
    ctx.setContextProperty("windowed", bool(os.environ.get("LUMEN_WINDOWED")))
    ctx.setContextProperty("perfOff", os.environ.get("LUMEN_PERF_OFF", ""))   # 测试：关闭某些效果
    ctx.setContextProperty("demo", os.environ.get("LUMEN_DEMO", ""))
    engine.addImportPath(str(ROOT / "qml"))
    engine.load(QUrl.fromLocalFile(str(ROOT / "qml" / "Compositor.qml")))
    if not engine.rootObjects():
        return 1
    screen_window = next((w for w in app.topLevelWindows() if w.title() == "Lumen"), None)
    if screen_window is None:
        return 1
    enable_fractional_scale(engine.rootObjects()[0], screen_window)
    inp.attach(screen_window, app.platformName() == "eglfs")
    # 第一帧画出来就留个记号：登录脚本的看门狗靠它判断桌面起来了
    alive = Path.home() / ".local/state/lumen/alive"
    def beat():
        import threading
        # 合成器在场景图初始化时才读 QT_WAYLAND_HARDWARE_INTEGRATION 选缓冲插件，所以第一帧之后再换成应用的环境
        client_environment()
        if app.platformName() == "eglfs" and not os.environ.get("LUMEN_TTY_TEST"):
            threading.Thread(target=export_session_environment, daemon=True).start()
        alive.parent.mkdir(parents=True, exist_ok=True)
        alive.write_text(str(os.getpid()))
        print("第一帧已画出；输入设备：", inp.devices, flush=True)
    QTimer.singleShot(0, lambda: screen_window.frameSwapped.connect(beat, Qt.SingleShotConnection))
    if app.platformName() == "eglfs":                 # 直接驱动屏幕时才管旋转和息屏
        g = app.primaryScreen().geometry()
        device.start(g.height() > g.width())
    if os.environ.get("LUMEN_FPS"):              # 测试用：每 2 秒打印帧率
        import time
        win0 = screen_window
        st = {"n": 0, "t": time.monotonic()}
        win0.frameSwapped.connect(lambda: st.__setitem__("n", st["n"] + 1))
        def report():
            now = time.monotonic()
            print(f"fps {st['n'] / (now - st['t']):.1f}", flush=True)
            st["n"], st["t"] = 0, now
        fps_timer = QTimer(app, interval=2000, timeout=report); fps_timer.start()
    test = os.environ.get("LUMEN_TEST") if os.environ.get("LUMEN_WINDOWED") else None  # 仅窗口测试模式允许
    if test:
        g = {"app": app, "engine": engine, "win": screen_window, "ctx": {"inp": inp, "wm": wm, "device": device, "network": network, "compute": compute, "notes": notes, "ai": ai, "desk": desk}, "Agent": agent}
        QTimer.singleShot(1500, lambda: exec(open(test).read(), g))
    snap = os.environ.get("LUMEN_SNAP")          # 测试用：N 秒后截图并退出
    if snap:
        win = screen_window
        def grab():
            win.grabWindow().save(snap)
            app.quit()
        QTimer.singleShot(int(float(os.environ.get("LUMEN_SNAP_DELAY", "4")) * 1000), grab)
    import signal
    for sig in (signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, lambda *_: app.quit())
    ret = app.exec()
    device.stop()
    # 直接 _exit：避开 PySide 退出时 QML 与后端对象的析构顺序问题（会段错误）
    sys.stdout.flush()
    os._exit(ret)


if __name__ == "__main__":
    sys.exit(main())
