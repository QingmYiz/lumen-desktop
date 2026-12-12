#!/usr/bin/env python3
"""网络解析逻辑。python3 app/tests/net_test.py"""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from backend.network import parse_bt, parse_wifi, split_terse  # noqa: E402


def test_split_terse_keeps_escaped_colons():
    assert split_terse(r"*:HONOR\:500:100:WPA2") == ["*", "HONOR:500", "100", "WPA2"]


def test_wifi_dedup_hidden_and_order():
    out = parse_wifi(" :A:40:WPA2\n :A:70:WPA2\n ::59:WPA2\n*:B:30:WPA2\n :C:90:\n")
    assert [n["ssid"] for n in out] == ["B", "C", "A"]          # 已连接最前，其余按信号
    assert out[2]["signal"] == 70 and out[1]["secured"] is False and out[0]["active"]


def test_bt_devices():
    t = "Device DD:69:F6:C3:BF:AD Kzzi-i75 5.0\nDevice E6:81:80:74:BF:AB ATK Mouse BT\n"
    assert parse_bt(t)[1] == {"mac": "E6:81:80:74:BF:AB", "name": "ATK Mouse BT"}


if __name__ == "__main__":
    ts = [v for k, v in dict(globals()).items() if k.startswith("test_")]
    for t in ts:
        t(); print("✓", t.__name__)
    print(f"{len(ts)}/{len(ts)} 通过")
