"""网络与蓝牙：状态栏图标、Wi-Fi 列表与连接、蓝牙开关与已配对设备。

走 NetworkManager（nmcli）和 BlueZ（bluetoothctl）。命令放到后台线程里跑，界面不卡。
"""
import os
import re
import subprocess
import threading

from PySide6.QtCore import QObject, QTimer, Signal, Slot, Property


def sh(args, timeout=20, stdin=None):
    try:
        # 固定英文输出：nmcli 在中文环境下会把“*”写成“是”，解析就乱了
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout, input=stdin, env=dict(os.environ, LC_ALL="C"))
        return r.returncode, r.stdout, r.stderr
    except Exception as e:
        return 1, "", str(e)


def split_terse(line):
    """nmcli -t 的一行：冒号分隔，字面冒号写成 \\:"""
    return [p.replace("\\:", ":").replace("\\\\", "\\") for p in re.split(r"(?<!\\):", line)]


def parse_wifi(text):
    """nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi → 去重（同名取信号最强）、隐藏网络丢掉、已连接的排最前。"""
    best = {}
    for line in text.splitlines():
        p = split_terse(line)
        if len(p) < 4 or not p[1]:
            continue
        item = {"ssid": p[1], "signal": int(p[2] or 0), "secured": p[3] not in ("", "--"), "active": p[0] == "*"}
        old = best.get(item["ssid"])
        if not old or item["active"] or (not old["active"] and item["signal"] > old["signal"]):
            best[item["ssid"]] = item
    return sorted(best.values(), key=lambda n: (not n["active"], -n["signal"]))


def parse_bt(text):
    return [{"mac": m.group(1), "name": m.group(2)} for m in re.finditer(r"^Device ([0-9A-F:]{17}) (.+)$", text, re.M)]


class Network(QObject):
    changed = Signal()
    message = Signal(str)

    def __init__(self):
        super().__init__()
        self._online = False
        self._wifi_on = True
        self._wifi_dev = ""
        self._ssid = ""
        self._signal = 0
        self._vpn = False
        self._nets = []
        self._known = set()
        self._bt_on = False
        self._bt_devices = []
        self._busy = ""
        self._lock = threading.Lock()
        self._active = True
        self._timer = QTimer(self, interval=12000, timeout=self.refresh)
        self._timer.start()
        self.refresh()

    @Slot(bool)
    def setActive(self, on):
        on = bool(on)
        if on == self._active:
            return
        self._active = on
        if on:
            self.refresh()
            self._timer.start()
        else:
            self._timer.stop()

    # ---------- 后台线程 ----------
    def _bg(self, fn, *a):
        threading.Thread(target=fn, args=a, daemon=True).start()

    @Slot()
    def refresh(self):
        self._bg(self._refresh_body)

    def _refresh_body(self):
        if not self._lock.acquire(blocking=False):
            return
        try:
            _, out, _ = sh(["nmcli", "-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device"], 5)
            wifi_state = ""
            wifi_dev = ""
            online = False
            for line in out.splitlines():
                dev, t, st, con = (split_terse(line) + ["", "", "", ""])[:4]
                if t == "wifi":
                    if not wifi_dev or st.startswith("connected"):
                        wifi_dev = dev
                    if st.startswith("connected"):
                        wifi_state = con
                if t in ("wifi", "ethernet") and st.startswith("connected"):
                    online = True
            self._wifi_dev = wifi_dev
            _, radio, _ = sh(["nmcli", "radio", "wifi"], 5)
            _, nets, _ = sh(["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "dev", "wifi", "list", "--rescan", "no"], 8)
            _, known, _ = sh(["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"], 5)
            _, vpn, _ = sh(["nmcli", "-t", "-f", "TYPE", "connection", "show", "--active"], 5)
            _, bt, _ = sh(["bluetoothctl", "show"], 5)
            _, devs, _ = sh(["bluetoothctl", "devices", "Paired"], 5)
            conn = set()
            for d in parse_bt(devs):
                _, info, _ = sh(["bluetoothctl", "info", d["mac"]], 4)
                if "Connected: yes" in info:
                    conn.add(d["mac"])
            self._online = online
            self._wifi_on = radio.strip() == "enabled"
            self._nets = parse_wifi(nets)
            self._ssid = wifi_state or next((n["ssid"] for n in self._nets if n["active"]), "")
            self._signal = next((n["signal"] for n in self._nets if n["ssid"] == self._ssid), 0)
            self._known = {split_terse(l)[0] for l in known.splitlines() if "wireless" in l}
            self._vpn = any(l.strip() in ("tun", "wireguard", "vpn") for l in vpn.splitlines())
            self._bt_on = "Powered: yes" in bt
            self._bt_devices = [dict(d, connected=d["mac"] in conn) for d in parse_bt(devs)]
        finally:
            self._lock.release()
        self.changed.emit()

    # ---------- 状态 ----------
    @Property(bool, notify=changed)
    def online(self): return self._online

    @Property(bool, notify=changed)
    def wifiOn(self): return self._wifi_on

    @Property(str, notify=changed)
    def ssid(self): return self._ssid

    @Property(int, notify=changed)
    def signal(self): return self._signal

    @Property(int, notify=changed)
    def bars(self):
        """0~4 格。"""
        if not self._wifi_on or not self._ssid:
            return 0
        return 1 if self._signal < 25 else 2 if self._signal < 50 else 3 if self._signal < 75 else 4

    @Property(bool, notify=changed)
    def vpn(self): return self._vpn

    @Property("QVariantList", notify=changed)
    def networks(self):
        return [dict(n, known=n["ssid"] in self._known) for n in self._nets]

    @Property(bool, notify=changed)
    def btOn(self): return self._bt_on

    @Property("QVariantList", notify=changed)
    def btDevices(self): return self._bt_devices

    @Property(str, notify=changed)
    def busy(self): return self._busy

    def _set_busy(self, s):
        self._busy = s
        self.changed.emit()

    # ---------- 操作 ----------
    @Slot(bool)
    def setWifi(self, on):
        self._bg(lambda: (sh(["nmcli", "radio", "wifi", "on" if on else "off"], 8), self._refresh_body()))

    @Slot()
    def scan(self):
        def run():
            self._set_busy("正在搜索网络…")
            sh(["nmcli", "dev", "wifi", "rescan"], 10)
            self._set_busy("")
            self._refresh_body()
        self._bg(run)

    @Slot(str, str)
    # 注意：nmcli 不支持用 "--" 结束选项（会把 "--" 当成连接名），这里也不需要：参数走列表、不经过 shell
    def connectWifi(self, ssid, password):
        def run():
            self._set_busy("正在连接 " + ssid + "…")
            args = ["nmcli", "--wait", "25", "dev", "wifi", "connect", ssid]
            # 密码走标准输入的 --ask，不出现在进程参数里
            if password:
                args = ["nmcli", "--ask", "--wait", "25", "dev", "wifi", "connect", ssid]
            code, out, err = sh(args, 40, stdin=(password + "\n") if password else None)
            self._set_busy("")
            self.message.emit("已连接 " + ssid if code == 0 else
                              "连接失败：" + (err.strip().splitlines() or ["未知错误"])[-1].replace("Error: ", ""))
            self._refresh_body()
        self._bg(run)

    @Slot(str)
    def forget(self, ssid):
        self._bg(lambda: (sh(["nmcli", "connection", "delete", "id", ssid], 10), self._refresh_body()))

    @Slot()
    def disconnectWifi(self):
        def run():
            dev = self._wifi_dev
            if not dev:
                _, out, _ = sh(["nmcli", "-t", "-f", "DEVICE,TYPE", "device"], 5)
                for line in out.splitlines():
                    d, t = (split_terse(line) + ["", ""])[:2]
                    if t == "wifi" and d:
                        dev = d
                        break
            if dev:
                sh(["nmcli", "dev", "disconnect", dev], 10)
            self._refresh_body()
        self._bg(run)

    @Slot(bool)
    def setBluetooth(self, on):
        self._bg(lambda: (sh(["bluetoothctl", "power", "on" if on else "off"], 8), self._refresh_body()))

    @Slot(str, bool)
    def btToggle(self, mac, connect):
        def run():
            self._set_busy("正在" + ("连接" if connect else "断开") + "蓝牙设备…")
            code, out, err = sh(["bluetoothctl", "connect" if connect else "disconnect", mac], 20)
            self._set_busy("")
            if connect and code != 0:
                self.message.emit("蓝牙连接失败")
            self._refresh_body()
        self._bg(run)
