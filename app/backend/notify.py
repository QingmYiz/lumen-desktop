"""通知服务：Lumen 自己就是 org.freedesktop.Notifications，
在界面里汇成可滑动清除的通知卡片，并让顶部的岛短暂“吞下”新通知。"""
import time

from PySide6.QtCore import QObject, Signal, Slot, Property, ClassInfo
from PySide6.QtDBus import QDBusConnection, QDBusAbstractAdaptor, QDBusMessage

MAX = 30
SVC = "org.freedesktop.Notifications"


@ClassInfo({"D-Bus Interface": SVC})
class _Server(QDBusAbstractAdaptor):
    def __init__(self, owner):
        super().__init__(owner)
        self._owner = owner

    @Slot(str, "uint", str, str, str, "QStringList", "QVariantMap", int, result="uint")
    def Notify(self, app, replaces, icon, summary, body, actions, hints, timeout):
        return self._owner.push(app, icon, summary, body, replaces)

    @Slot("uint")
    def CloseNotification(self, nid):
        self._owner.dismiss(nid)

    @Slot(result="QStringList")
    def GetCapabilities(self):
        return ["body", "persistence"]

    # 要返回 4 个字符串：PySide 的返回值只能有一个，所以自己组回复
    @Slot(QDBusMessage)
    def GetServerInformation(self, msg):
        msg.setDelayedReply(True)
        reply = msg.createReply()
        reply.setArguments(["Lumen", "Lumen", "1.0", "1.2"])
        QDBusConnection.sessionBus().send(reply)


class Notifications(QObject):
    changed = Signal()
    arrived = Signal("QVariantMap")

    def __init__(self):
        super().__init__()
        self._items = []
        self._seq = 0
        self._server = _Server(self)
        bus = QDBusConnection.sessionBus()
        bus.registerObject("/org/freedesktop/Notifications", self)
        self.owned = bus.registerService(SVC)      # 别的桌面已占用时返回 False

    def _emit_closed(self, nid, reason):
        try:
            sig = QDBusMessage.createSignal("/org/freedesktop/Notifications", SVC, "NotificationClosed")
            sig.setArguments([int(nid), int(reason)])
            QDBusConnection.sessionBus().send(sig)
        except Exception:
            pass

    def push(self, app, icon, summary, body, replaces=0):
        if replaces:
            nid = replaces
            self._items = [n for n in self._items if n["id"] != nid]
        else:
            self._seq += 1
            nid = self._seq
        n = {"id": nid, "app": (app or "")[:80], "icon": (icon or "dialog-information")[:128],
             "summary": (summary or "")[:200], "body": (body or "")[:2000], "time": time.strftime("%H:%M")}
        self._items.insert(0, n)
        evicted = self._items[MAX:]
        del self._items[MAX:]
        for old in evicted:
            self._emit_closed(old["id"], 1)
        self.changed.emit()
        self.arrived.emit(n)
        return nid

    @Property("QVariantList", notify=changed)
    def items(self):
        return self._items

    @Slot(int)
    def dismiss(self, nid):
        before = len(self._items)
        self._items = [n for n in self._items if n["id"] != nid]
        if len(self._items) != before:
            self._emit_closed(nid, 2)
        self.changed.emit()

    @Slot()
    def clear(self):
        old = self._items
        self._items = []
        for n in old:
            self._emit_closed(n["id"], 2)
        self.changed.emit()
