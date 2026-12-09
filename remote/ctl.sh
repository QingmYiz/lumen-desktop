#!/bin/bash
# Lumen 看门狗控制：start | stop | restart | status
# 用进程锁判断是否在运行，不按名字搜进程（避免匹配到调用者自己）
D=/root/.lumen
running() { ! flock -n "$D/guard.lock" true 2>/dev/null; }
case "${1:-status}" in
  start)   running || setsid -f bash "$D/guard.sh" >/dev/null 2>&1 </dev/null
           for _ in 1 2 3 4 5 6 7 8 9 10; do running && break; sleep 0.2; done
           running && echo "看门狗：运行中" || { echo "看门狗：启动失败"; exit 1; } ;;
  stop)    # 看门狗是会话首进程，杀整个进程组（连同它的 sleep 等子进程）
           [ -f "$D/guard.pid" ] && { p=$(cat "$D/guard.pid"); kill -- "-$p" 2>/dev/null || kill "$p" 2>/dev/null; }
           for _ in $(seq 25); do running || break; sleep 0.2; done
           running && { echo "看门狗：停止失败"; exit 1; } || echo "看门狗：已停止" ;;
  restart) bash "$0" stop >/dev/null; bash "$0" start ;;
  status)  cat "$D/state" 2>/dev/null || echo "state=unknown"
           running && echo "看门狗：运行中" || echo "看门狗：未运行" ;;
esac
