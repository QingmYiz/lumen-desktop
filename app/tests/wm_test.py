#!/usr/bin/env python3
"""窗口管理器的布局逻辑（不需要显示器）。python3 app/tests/wm_test.py"""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from backend.wm import WindowManager  # noqa: E402

AREA = (0, 44, 1440, 838)


def make():
    wm = WindowManager(config=Path(tempfile.mkdtemp()) / "windows.json")
    wm.setArea(*AREA)
    return wm


def geo(wm, wid):
    return next(w for w in wm.windows if w["id"] == wid)["geo"]


def test_new_window_fills_area_and_takes_focus():
    wm = make()
    a, b = wm.add("a", "A", 0, ""), wm.add("b", "B", 0, "")
    assert geo(wm, a.wid) == list(AREA) and wm.target == b.wid and b.active and not a.active


def test_area_change_reflows():
    wm = make()
    a = wm.add("a", "A", 0, "")
    wm.setArea(0, 44, 1440, 500)           # 屏幕键盘弹出
    assert geo(wm, a.wid) == [0, 44, 1440, 500]


def test_split_leaves_gap_and_stays_inside():
    wm = make()
    ids = [wm.add(n, n, 0, "").wid for n in "abcdef"]
    for kind, n in (("2", 2), ("3", 3), ("3c", 3), ("4", 4), ("6", 6)):
        wm.layout(kind)
        rects = [w["geo"] for w in wm.windows if not w["minimized"]]
        assert len(rects) == n, (kind, rects)
        for i, (x, y, w, h) in enumerate(rects):
            assert x >= 0 and y >= 44 and x + w <= 1440 and y + h <= 882
            for X, Y, W, H in rects[i + 1:]:
                assert x + w <= X or X + W <= x or y + h <= Y or Y + H <= y, (kind, rects)
    assert len(ids) == 6


def test_home_and_activate():
    wm = make()
    a, b = wm.add("a", "A", 0, ""), wm.add("b", "B", 0, "")
    wm.home()
    assert not wm.covered and wm.target == ""
    wm.activate(a.wid)
    assert wm.covered and wm.target == a.wid and b.minimized


def test_close_and_remove_moves_focus():
    wm = make()
    a, b = wm.add("a", "A", 0, ""), wm.add("b", "B", 0, "")
    asked = []
    b.closeRequested.connect(lambda: asked.append(1))
    wm.targetOp("close")
    assert asked == [1] and len(wm.windows) == 2     # 只是请求，客户端自己决定
    wm.remove(b.wid)
    assert wm.target == a.wid and a.active


def test_dialog_is_centered_at_natural_size():
    wm = make()
    a = wm.add("a", "A", 0, "")
    d = wm.add("a", "dlg", 0, a.wid)
    wm.naturalSize(d.wid, 400, 300)
    assert geo(wm, d.wid) == [520, 313, 400, 300] and wm.target == a.wid


def test_floating_cannot_be_lost_offscreen():
    wm = make()
    a = wm.add("a", "A", 0, "")
    wm.floating(a.wid)
    assert wm.targetFloating
    wm.moveBy(a.wid, 5000, 5000)
    x, y, w, h = geo(wm, a.wid)
    assert x <= 1440 - 80 and y <= 882 - 48


def test_desktop_mode_persists():
    wm = make()
    a = wm.add("a", "A", 0, "")
    wm.setTablet(False)
    assert a.mode == "float" and wm.add("b", "B", 0, "").mode == "float"
    assert WindowManager(config=wm._config).tablet is False


if __name__ == "__main__":
    tests = [v for k, v in dict(globals()).items() if k.startswith("test_")]
    for t in tests:
        t()
        print("✓", t.__name__)
    print(f"{len(tests)}/{len(tests)} 通过")
