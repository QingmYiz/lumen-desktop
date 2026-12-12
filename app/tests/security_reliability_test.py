#!/usr/bin/env python3
"""安全与可靠性回归测试：覆盖策略绕过、SSRF、非阻塞命令超时、Cron、AutoDL 解析、Intent 转义等。"""
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent
sys.path.insert(0, str(ROOT))

from agentd import policy, scheduler, tools  # noqa: E402
from backend.intent import Intent  # noqa: E402

TMP = Path(tempfile.mkdtemp(prefix="lumen-sec-test-"))


class _DummyCtx:
    def __init__(self, cwd):
        self.cwd = str(cwd)
        self._cancel = False

    def cancelled(self):
        return self._cancel

    def progress(self, _text):
        pass


def test_secret_path_symlink_blocked():
    # 指向敏感路径的软链接与父目录软链接均应拦截
    ssh_dir = TMP / ".ssh"
    ssh_dir.mkdir(exist_ok=True)
    key = ssh_dir / "id_ed25519"
    key.write_text("PRIVATE-KEY-DATA")

    link_file = TMP / "harmless.txt"
    link_file.symlink_to(key)
    assert policy.is_secret_path(link_file), "指向私钥文件的软链接未被拦截"

    link_dir = TMP / "link_ssh"
    link_dir.symlink_to(ssh_dir)
    assert policy.is_secret_path(link_dir / "id_new"), "经目录软链接的新建私钥路径未被拦截"


def test_check_command_hardening():
    assert policy.check_command("shutdown -h now # autodl") is not None, "带 autodl 注释绕过了 shutdown 拦截"
    assert policy.check_command("cat ~/.config/mihomo/config.yaml") is not None, "mihomo config 未被拦截"
    assert policy.check_command("cat ~/.ssh/work_key") is not None, ".ssh/*_key 未被拦截"


def test_cost_tool_always_requires_approval():
    # 即使在定时任务 allowed_tools 里显式包含 cloud_run，cost 风险也必须审批（无人值守时拒绝）
    assert policy.needs_approval("cost", "full", {"cloud_run"}, "cloud_run", allowed_tools={"cloud_run"}) is True
    assert policy.needs_approval("cost", "full", {"cloud_run"}, "cloud_run", allowed_tools=None) is True


def test_cron_parser_fixes():
    kind, spec = scheduler.parse("1,*/15 * * * *")
    assert kind == "cron"
    mins = spec[0]
    assert mins == {0, 1, 15, 30, 45}, f"期望 {{0,1,15,30,45}}，实际 {mins}"

    kind2, spec2 = scheduler.parse("0 0 * * */7")
    assert kind2 == "cron" and spec2[4] == {0}, f"*/7 解析错误：{spec2[4]}"

    kind3, spec3 = scheduler.parse("0 8 * * 7")
    assert kind3 == "cron" and spec3[4] == {0}, f"周日 7 解析错误：{spec3[4]}"


def test_scheduler_rejects_cost_tools():
    class _FakeServer:
        def broadcast(self, _o): pass
    orig_file, orig_runs = scheduler.FILE, scheduler.RUNS
    try:
        scheduler.FILE = TMP / "sched.json"
        scheduler.RUNS = TMP / "runs"
        sc = scheduler.Scheduler(_FakeServer())
        try:
            sc.save({"name": "自动开卡", "schedule": "every 1h", "kind": "agent",
                     "prompt": "跑任务", "tools": ["cloud_run"]})
            raise AssertionError("应拒绝定时任务配置 cloud_run")
        except scheduler.ScheduleError:
            pass
    finally:
        scheduler.FILE, scheduler.RUNS = orig_file, orig_runs


def test_web_fetch_blocks_ssrf():
    ctx = _DummyCtx(TMP)
    for bad in ("http://127.0.0.1:18000/v1/models", "http://localhost:9090/", "http://169.254.169.254/latest/meta-data/"):
        try:
            tools.web_fetch({"url": bad}, ctx)
            raise AssertionError(f"SSRF 未拦住：{bad}")
        except tools.ToolError:
            pass


def test_run_timeout_without_newline():
    # 子进程输出不带换行符并休眠，超时逻辑必须在 ~2 秒内终止而非卡死
    ctx = _DummyCtx(TMP)
    t0 = time.time()
    out, extra = tools._run(["python3", "-u", "-c", "import sys,time; sys.stdout.write('partial'); sys.stdout.flush(); time.sleep(20)"],
                            TMP, 1, ctx)
    dt = time.time() - t0
    assert dt < 4.5, f"无换行输出导致超时卡住：{dt:.1f}s"
    assert "partial" in out and "超时" in out, out


def test_read_file_rejects_device_node():
    ctx = _DummyCtx(TMP)
    try:
        tools.read_file({"path": "/dev/zero"}, ctx)
        raise AssertionError("应拒绝读取非普通文件 /dev/zero")
    except tools.ToolError:
        pass


def test_autodl_parse_dur_and_cpu_mode():
    script = REPO / "bin/autodl"
    # 提取 die 与 parse_dur 函数单测：验证合法时长与拒绝注入
    cmd = (
        f'set -euo pipefail; eval "$(sed -n \'/^die()/p; /^parse_dur()/,/^}}/p\' "{script}")"; '
        'test "$(parse_dur 20m)" = "1200"; '
        'test "$(parse_dur 1h)" = "3600"; '
        'test "$(parse_dur 90s)" = "90"; '
        'test "$(parse_dur 08m)" = "480"; '
        '! (parse_dur "$(id)h") 2>/dev/null; '
        '! (parse_dur "1;id;s") 2>/dev/null; '
        '! (parse_dur "0m") 2>/dev/null'
    )
    r = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
    assert r.returncode == 0, f"parse_dur 校验失败：{r.stderr}"

    # 验证 --cpu 映射到 mode=dl（无卡）而非 gpu
    text = script.read_text()
    assert "--cpu|--dl|--nogpu|-n) mode=dl" in text, "bin/autodl 中 --cpu 未映射到无卡模式"


def test_secret_edit_blocked_before_preview():
    from agentd.agent import Session
    events = []
    class _FakeSrv:
        scheduler = None
        def broadcast(self, obj): events.append(obj)
        def notify_approval(self, *_a): raise AssertionError("敏感文件不应进入审批流程")
    ssh_dir = TMP / ".ssh"
    ssh_dir.mkdir(exist_ok=True)
    secret = ssh_dir / "id_rsa"
    secret.write_text("TOP-SECRET-KEY-CONTENT")

    s = Session(_FakeSrv(), cwd=str(TMP))
    s.mode = "ask"
    res = s._call({"id": "c1", "function": {"name": "edit_file",
                   "arguments": json.dumps({"path": str(secret), "old_string": "TOP", "new_string": "BOT"})}})
    assert "安全策略拦截" in res["content"], res
    dumped = json.dumps(events, ensure_ascii=False)
    assert "TOP-SECRET-KEY-CONTENT" not in dumped, "审批/事件中泄露了敏感文件内容"
    assert s.timeline[-1]["state"] == "blocked", s.timeline[-1]


def test_ai_set_provider_preserves_agent_keys():
    from backend import ai as ai_mod
    orig_dir, orig_conf = ai_mod.CONF_DIR, ai_mod.CONF
    try:
        ai_mod.CONF_DIR = TMP / "ai_conf"
        ai_mod.CONF = ai_mod.CONF_DIR / "ai.json"
        ai_mod.CONF_DIR.mkdir(exist_ok=True)
        ai_mod.CONF.write_text(json.dumps({"agent_model": "deepseek-v4-pro", "agent_base": "https://example.invalid"}))
        a = ai_mod.AI()
        a.setProvider("deepseek")
        saved = json.loads(ai_mod.CONF.read_text())
        assert saved.get("agent_model") == "deepseek-v4-pro"
        assert saved.get("agent_base") == "https://example.invalid"
        assert saved.get("provider") == "deepseek"
    finally:
        ai_mod.CONF_DIR, ai_mod.CONF = orig_dir, orig_conf


def test_server_ipc_validation_and_desktop_guard():
    from agentd import agent as agent_mod, server as server_mod
    class _FakeConn:
        def sendall(self, _d): pass
    orig_sess_dir, orig_srv_sess_dir = agent_mod.SESS_DIR, server_mod.SESS_DIR
    orig_file, orig_runs = scheduler.FILE, scheduler.RUNS
    try:
        agent_mod.SESS_DIR = server_mod.SESS_DIR = TMP / "srv_sess"
        scheduler.FILE = TMP / "srv_sched.json"
        scheduler.RUNS = TMP / "srv_runs"
        srv = server_mod.Server(TMP / "ipc-val.sock")
        c1, c2 = server_mod.Client(_FakeConn()), server_mod.Client(_FakeConn())
        srv.clients.extend([c1, c2])
        srv.handle(c1, {"op": "hello", "desktop": True})
        srv.handle(c2, {"op": "hello", "desktop": True})
        assert c1.desktop is True and c2.desktop is False, "第二个客户端不应劫持 desktop 身份"

        r = srv.handle(c1, {"op": "new", "cwd": str(TMP)})
        sid = r["session"]["id"]
        for bad in ({"mode": "godmode"}, {"effort": "ultra"}, {"model": "unknown-model"},
                    {"cwd": str(TMP / "no-such-dir")}, {"cwd": str(Path.home() / ".config/autodl")}):
            try:
                srv.handle(c1, {"op": "set", "sid": sid, **bad})
                raise AssertionError(f"应拒绝非法参数：{bad}")
            except ValueError:
                pass
    finally:
        agent_mod.SESS_DIR, server_mod.SESS_DIR = orig_sess_dir, orig_srv_sess_dir
        scheduler.FILE, scheduler.RUNS = orig_file, orig_runs


def test_device_idle_inhibit():
    from PySide6.QtCore import QCoreApplication
    from backend.device import Device
    _app = QCoreApplication.instance() or QCoreApplication([])
    dev = Device(rotation=0)
    dev._started = True
    dev._idle.start()
    assert dev._idle.isActive()
    dev.setInhibitIdle(True)
    assert not dev._idle.isActive() and dev.idleInhibited
    dev.setInhibitIdle(False)
    assert dev._idle.isActive() and not dev.idleInhibited
    dev._idle.stop()


def test_autodl_cmd_use_validation():
    script = REPO / "bin/autodl"
    cmd = (
        f'set -euo pipefail; ID_FILE="{TMP}/inst_id"; '
        f'eval "$(sed -n \'/^die()/p; /^cmd_use()/,/^}}/p\' "{script}")"; '
        'cmd_use inst-123_abc >/dev/null; '
        'test "$(cat "$ID_FILE")" = "inst-123_abc"; '
        '! (cmd_use "../evil") 2>/dev/null; '
        '! (cmd_use "a;id") 2>/dev/null'
    )
    r = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
    assert r.returncode == 0, f"cmd_use 校验失败：{r.stderr}"


def test_intent_download_quotes_shell_chars():
    class _DummyApps:
        def search(self, _q): return []
    class _DummyWM:
        windows = []
    class _DummyCompute:
        price = 0.0
    it = Intent(_DummyApps(), _DummyWM(), _DummyCompute())
    res = it.query("下载 http://example.com/a'$(id)'.bin")
    dl = next(r for r in res if r["action"] == "run")
    assert "wget -c " in dl["payload"]
    # 确认没有裸未转义的 single-quote 闭合注入
    assert "'http://example.com/a'$(id)'.bin'" not in dl["payload"], dl["payload"]


def test_nmcli_args_have_no_double_dash():
    # nmcli 不认 "--"：会被当成连接名 / 多余参数，连接、忘记、断开 Wi-Fi 全部失败
    import ast
    src = (ROOT / "backend/network.py").read_text()
    for node in ast.walk(ast.parse(src)):
        if isinstance(node, ast.List) and node.elts and isinstance(node.elts[0], ast.Constant) \
                and node.elts[0].value == "nmcli":
            vals = [e.value for e in node.elts if isinstance(e, ast.Constant)]
            assert "--" not in vals, f"nmcli 参数里不能有 --：{vals}"


def test_fake_ip_proxy_allowed_private_still_blocked():
    # mihomo / Clash fake-ip 把所有域名解析到 198.18.0.0/15，必须放行，否则代理下网页全打不开
    import ipaddress
    for a in ("198.18.0.1", "198.19.255.254"):
        assert not tools._ip_forbidden(ipaddress.ip_address(a)), a
    for a in ("127.0.0.1", "10.0.0.1", "172.16.0.1", "192.168.1.1", "169.254.169.254", "::1", "fe80::1", "0.0.0.0"):
        assert tools._ip_forbidden(ipaddress.ip_address(a)), a


def test_cron_dow_ranges_with_seven():
    for expr, want in (("0 9 * * 1-7", {0, 1, 2, 3, 4, 5, 6}), ("0 9 * * 5-7", {0, 5, 6}),
                       ("0 9 * * 7", {0}), ("0 9 * * sun", {0}), ("0 9 * * */2", {0, 2, 4, 6})):
        assert scheduler.parse(expr)[1][4] == want, expr
    for bad in ("0 9 * * 8", "0 9 * * 7-1"):
        try:
            scheduler.parse(bad)
            raise AssertionError(f"应拒绝：{bad}")
        except scheduler.ScheduleError:
            pass


def test_desktop_takeover_only_when_old_dead():
    import socket as _s
    from agentd import server as server_mod
    srv = server_mod.Server(TMP / "ipc-take.sock")
    a1, a2 = _s.socketpair()
    b1, b2 = _s.socketpair()
    old, new = server_mod.Client(a1), server_mod.Client(b1)
    srv.clients.extend([old, new])
    srv.handle(old, {"op": "hello", "desktop": True})
    srv.handle(new, {"op": "hello", "desktop": True})
    assert old.desktop and not new.desktop, "旧桌面还活着时不能被抢"
    a2.close()                                   # 旧 Lumen 崩溃
    srv.handle(new, {"op": "hello", "desktop": True})
    assert new.desktop and not old.desktop, "旧连接已死时新 Lumen 应接手"
    for x in (a1, b1, b2):
        x.close()


def test_backlight_falls_back_to_sysfs():
    from PySide6.QtCore import QCoreApplication, QEventLoop, QTimer
    from backend import device as dev_mod
    app = QCoreApplication.instance() or QCoreApplication([])
    d = TMP / "bl"
    d.mkdir(exist_ok=True)
    (d / "brightness").write_text("0")
    orig = dev_mod.BACKLIGHT
    env_path = os.environ.get("PATH", "")
    try:
        dev_mod.BACKLIGHT = d
        os.environ["PATH"] = str(TMP / "no-bin")          # busctl 起不来 → 必须退回直接写 sysfs
        assert dev_mod.set_backlight_async(123)
        loop = QEventLoop()
        QTimer.singleShot(1500, loop.quit)
        loop.exec()
        assert (d / "brightness").read_text() == "123", "logind 失败后没有退回写 sysfs"
    finally:
        dev_mod.BACKLIGHT = orig
        os.environ["PATH"] = env_path


def test_blank_screen_keeps_network():
    src = (ROOT / "lumen.py").read_text()
    body = src[src.index("def _sync_power"):]
    body = body[:body.index("\n\n")]
    assert "network.setActive" not in body, "息屏不能暂停网络"


def test_electron_keeps_gnome_keyring_login():
    # Lumen 里 Electron / Chromium 必须和 GNOME 一样用钥匙环（libsecret）存凭据，否则 Claude 每次进 Lumen 都掉登录
    from backend import apps as apps_mod
    orig = apps_mod._chromium_exe
    try:
        apps_mod._chromium_exe = lambda a: "/usr/lib/claude-desktop/claude-desktop"
        argv = apps_mod.wayland_args(["/usr/bin/claude-desktop", "--ozone-platform=x11"])
        assert "--password-store=gnome-libsecret" in argv, argv
        assert "--ozone-platform=x11" not in argv, argv
        argv = apps_mod.wayland_args(["/usr/bin/claude-desktop", "--password-store=basic"])
        assert argv.count("--password-store=basic") == 1 and "--password-store=gnome-libsecret" not in argv, argv
    finally:
        apps_mod._chromium_exe = orig
    src = (ROOT / "lumen.py").read_text()
    assert 'GNOME_DESKTOP_SESSION_ID="this-is-deprecated"' in src
    assert '"GNOME_DESKTOP_SESSION_ID")' in src, "D-Bus / systemd 拉起的程序也要拿到这个变量"


if __name__ == "__main__":
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for fn in tests:
        fn()
        print("✓", fn.__name__)
    print(f"\n{len(tests)}/{len(tests)} 通过")
