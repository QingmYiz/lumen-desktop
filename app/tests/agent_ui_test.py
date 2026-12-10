"""界面测试（在 Lumen 测试实例里运行）：连演示后台，点审批、切定时任务、建任务、发消息、停止。
用法：LUMEN_WINDOWED=1 LUMEN_AGENT_SOCK=… LUMEN_AGENT_OPEN=更新 LUMEN_TEST=tests/agent_ui_test.py python lumen.py ai"""
import os, time
from PySide6.QtCore import QPointF, QTimer, Qt, QEvent
from PySide6.QtGui import QMouseEvent
from PySide6.QtQuick import QQuickItem

OUT = os.environ.get("UITEST_OUT", "/tmp/agent_ui")
res = []
def check(n, c, info=""):
    res.append(bool(c)); print(("✓ " if c else "✗ ") + n + ("" if c else f"  {info}"), flush=True)

def find(name, root=None):
    root = root or win.contentItem()
    hits = []
    def walk(it):
        if it.objectName() == name and it.isVisible() and it.opacity() > 0:
            hits.append(it)
        for ch in it.childItems():
            walk(ch)
    walk(root)
    return hits

def click(item):
    p = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
    for t in (QEvent.MouseMove, QEvent.MouseButtonPress, QEvent.MouseButtonRelease):
        btn = Qt.NoButton if t == QEvent.MouseMove else Qt.LeftButton
        app.sendEvent(win, QMouseEvent(t, p, p, btn, Qt.LeftButton if t == QEvent.MouseButtonPress else Qt.NoButton, Qt.NoModifier))

steps = []
def step(f, delay=700):
    steps.append((f, delay))
def run_next():
    if not steps:
        print(f"\n{sum(res)}/{len(res)} 通过", flush=True); app.exit(0 if all(res) else 1); return
    f, d = steps.pop(0)
    ai = [o for o in win.findChildren(QQuickItem) if o.objectName() == "ai"][0]
    print("  ·", f.__name__, "panel", round(ai.property("progress"), 2), "tab", ai.property("tab"), flush=True)
    try: f()
    except Exception as e: check(f.__name__, False, repr(e))
    QTimer.singleShot(d, run_next)

def s1():
    check("打开了等审批的会话", Agent.state == "waiting" and Agent.title.startswith("更新"), (Agent.state, Agent.title))
    win.grabWindow().save(OUT + "_1_wait.png")
    b = find("allow"); check("看得到“允许”按钮", len(b) == 1, len(b)); click(b[0])
def s2():
    check("点允许后任务完成", Agent.state == "idle", Agent.state)
    tl = Agent.timeline
    states = [tl.data(tl.index(i), Qt.UserRole + 6) for i in range(tl.rowCount())]
    check("编辑卡片变为完成", "done" in states and "waiting" not in states, states)
def s3():
    click(find("tab_sched")[0])
def s4():
    check("定时任务页有 2 个任务", len(Agent.schedules) == 2)
    win.grabWindow().save(OUT + "_2_sched.png")
    click(find("newBtn")[0])
def s5():
    find("schedName")[0].childItems()[0].setProperty("text", "测试任务")
    find("schedPrompt")[0].childItems()[0].setProperty("text", "echo hi")
    find("schedRule")[0].childItems()[0].setProperty("text", "every 2h")
def s6():
    click(find("schedSave")[0])
def s7():
    names = [t["name"] for t in Agent.schedules]
    check("从界面新建定时任务", "测试任务" in names, names)
    win.grabWindow().save(OUT + "_3_new.png")
    click(find("tab_chat")[0])
def s8():
    click(find("newBtn")[0])
def s9():
    check("新对话显示空状态", Agent.currentId == "" and Agent.timeline.rowCount() == 0)
    win.grabWindow().save(OUT + "_4_empty.png")
    find("agentInput")[0].setProperty("text", "你好")
    click(find("agentSend")[0])
def s10():
    check("发送后建了会话并得到回答", Agent.currentId != "" and Agent.timeline.rowCount() >= 2 and Agent.state == "idle",
          (Agent.currentId, Agent.timeline.rowCount(), Agent.state))
    click(find("agentClose")[0])
def s11():
    ai = [o for o in win.findChildren(QQuickItem) if o.objectName() == "ai"][0]
    check("关闭面板", ai.property("progress") < 0.05, ai.property("progress"))

for f, d in [(s1, 1500), (s2, 700), (s3, 800), (s4, 600), (s5, 300), (s6, 900), (s7, 700), (s8, 600), (s9, 2500), (s10, 900), (s11, 300)]:
    step(f, d)
QTimer.singleShot(2000, run_next)
