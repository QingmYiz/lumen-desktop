"""通知流：旁听会话总线上的 org.freedesktop.Notifications.Notify 调用（Plasma 照常弹窗），
在 Lumen 里汇成可滑动清除的通知卡片，并让顶部的岛短暂“吞下”新通知。"""
import time

from PySide6.QtCore import QObject, QProcess, Signal, Slot, Property

MAX = 30


class Notifications(QObject):
    changed = Signal()
    arrived = Signal("QVariantMap")

    def __init__(self):
        super().__init__()
        self._items = []
        self._seq = 0
        self._buf = ""
        self._cur = None          # 正在解析的一条：收集到的字符串参数
        self._open = None         # 跨行字符串
        self._p = QProcess(self)
        self._p.readyReadStandardOutput.connect(self._read)
        self._p.start("dbus-monitor", ["interface='org.freedesktop.Notifications',member='Notify'"])

    def _read(self):
        self._buf += bytes(self._p.readAllStandardOutput()).decode(errors="replace")
        *lines, self._buf = self._buf.split("\n")
        for line in lines:
            self._line(line)

    def _line(self, line):
        if line.startswith("method call") and "member=Notify" in line:
            self._finish()
            self._cur = []
            return
        if self._cur is None:
            return
        if self._open is not None:                      # 多行正文的后续行
            self._open += "\n" + line
            if line.endswith('"'):
                self._cur.append(self._open[:-1]); self._open = None
            return
        if line.startswith('   string "'):
            s = line[len('   string "'):]
            if s.endswith('"'):
                self._cur.append(s[:-1])
            else:
                self._open = s
        elif line.startswith("   int32"):                # 最后一个参数（超时）
            self._finish()

    def _finish(self):
        cur, self._cur, self._open = self._cur, None, None
        if not cur or len(cur) < 3:
            return
        app, icon, summary = cur[0], cur[1], cur[2]
        body = cur[3] if len(cur) > 3 else ""
        self._seq += 1
        n = {"id": self._seq, "app": app, "icon": icon or "dialog-information",
             "summary": summary, "body": body, "time": time.strftime("%H:%M")}
        self._items.insert(0, n)
        del self._items[MAX:]
        self.changed.emit()
        self.arrived.emit(n)

    @Property("QVariantList", notify=changed)
    def items(self):
        return self._items

    @Slot(int)
    def dismiss(self, nid):
        self._items = [n for n in self._items if n["id"] != nid]
        self.changed.emit()

    @Slot()
    def clear(self):
        self._items = []
        self.changed.emit()
