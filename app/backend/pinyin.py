"""汉字 → 拼音首字母（离线、零依赖）。

GB2312 一级汉字按拼音排序，用每个声母区间的起始字的 GB2312 编码做二分即可。
二级汉字（不常用）没有按拼音排序，返回原字符。
"""
from bisect import bisect_right

_BOUNDS = "阿芭擦搭蛾发噶哈击喀垃妈拿哦啪期然撒塌挖昔压匝"
_LETTERS = "ABCDEFGHJKLMNOPQRSTWXYZ"
_CODES = [int.from_bytes(c.encode("gb2312"), "big") for c in _BOUNDS]
# GB2312 二级字（不按拼音排序）里应用名常见的字
_EXTRA = {"浏": "l", "渲": "x", "琐": "s", "碍": "a", "邮": "y", "录": "l", "屏": "p", "频": "p", "截": "j"}
_LEVEL1_END = int.from_bytes("座".encode("gb2312"), "big")


def initial(ch: str) -> str:
    if ch.isascii():
        return ch.lower()
    if ch in _EXTRA:
        return _EXTRA[ch]
    try:
        code = int.from_bytes(ch.encode("gb2312"), "big")
    except UnicodeEncodeError:
        return ch
    if code < _CODES[0] or code > _LEVEL1_END:
        return ch
    return _LETTERS[bisect_right(_CODES, code) - 1].lower()


def initials(text: str) -> str:
    return "".join(initial(c) for c in text if not c.isspace())


if __name__ == "__main__":
    for w in ["终端", "系统设置", "文件管理", "浏览器", "计算器", "谷歌浏览器"]:
        print(w, initials(w))
