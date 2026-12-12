#!/bin/bash
# Lumen 算力看门狗 —— 运行在 AutoDL 实例里，空闲即关机，防止忘关计费
# 配置：/root/.lumen/guard.conf    暂停：/root/.lumen/hold（内容为截止时间戳）
# 日志：/root/.lumen/guard.log     状态：/root/.lumen/state
set -u
D=/root/.lumen
mkdir -p "$D"
exec 9>"$D/guard.lock"
flock -n 9 || exit 0          # 已有一个在跑
echo $$ > "$D/guard.pid"

# ---- 默认参数（guard.conf 可覆盖）----
IDLE_SECS=30          # 有卡模式：连续空闲多少秒关机
GRACE_SECS=120        # 开机后宽限期（期间从未有过负载则不判定）
GPU_UTIL_MAX=5        # GPU 利用率 ≤ 此值视为空闲（%）
CPU_CORES_MAX=1.0     # 容器 CPU 用量 ≤ 此值视为空闲（核）
APP_IDLE_SECS=600     # 有进程占着 GPU 但利用率为 0 超过此秒数，也算空闲（防止 notebook 忘关）
NOGPU_IDLE_SECS=600   # 无卡模式：连续空闲多少秒关机
NOGPU_NET_KBPS=50     # 无卡模式：网速 ≤ 此值视为空闲（KB/s）
NOGPU_CPU_MAX=0.2     # 无卡模式：CPU ≤ 此值视为空闲（核）
INTERVAL=3
WARN_SECS=10
[ -f "$D/guard.conf" ] && . "$D/guard.conf"

log() { echo "$(date '+%F %T') $*" >> "$D/guard.log"; }
# 日志只保留最后 2000 行
[ -f "$D/guard.log" ] && tail -n 2000 "$D/guard.log" > "$D/guard.log.tmp" && mv "$D/guard.log.tmp" "$D/guard.log"

# ---- 读容器自己的 CPU 用量（不能用 loadavg，那是整台宿主机的）----
cpu_usec() {
  if [ -r /sys/fs/cgroup/cpu.stat ]; then awk '/^usage_usec/{print $2}' /sys/fs/cgroup/cpu.stat
  elif [ -r /sys/fs/cgroup/cpuacct/cpuacct.usage ]; then echo $(( $(cat /sys/fs/cgroup/cpuacct/cpuacct.usage) / 1000 ))
  else awk '/^cpu /{print ($2+$3+$4)*10000}' /proc/stat; fi
}
net_bytes() { awk -F'[: ]+' 'NR>2 && $2!="lo"{s+=$3+$11} END{print s+0}' /proc/net/dev; }
now_us() { date +%s%6N; }
ssh_sessions() { local n; n=$(pgrep -fc 'sshd: root@' 2>/dev/null); echo "${n:-0}"; }
has_gpu() { nvidia-smi -L 2>/dev/null | grep -q '^GPU'; }

broadcast() {
  local msg="$1"
  wall "$msg" 2>/dev/null
  if command -v tmux >/dev/null; then
    for s in $(tmux ls -F '#S' 2>/dev/null); do tmux display-message -t "$s" -d 8000 "$msg" 2>/dev/null; done
  fi
}

boot_ts=$(stat -c %Y /proc/1 2>/dev/null || date +%s)
mode=nogpu; has_gpu && mode=gpu
log "启动 mode=$mode pid=$$"

last_busy=$(date +%s); had_activity=0; app_zero_since=0; warned=0; loop_cnt=0
prev_cpu=$(cpu_usec); prev_net=$(net_bytes); prev_t=$(now_us)

while sleep "$INTERVAL" 9>&-; do   # 子进程不继承锁
  loop_cnt=$((loop_cnt + 1))
  if [ $((loop_cnt % 200)) -eq 0 ] && [ -f "$D/guard.log" ]; then
    tail -n 2000 "$D/guard.log" > "$D/guard.log.tmp" && mv "$D/guard.log.tmp" "$D/guard.log"
  fi
  t=$(now_us); c=$(cpu_usec); n=$(net_bytes); now=$(date +%s)
  dt=$(( t - prev_t )); [ "$dt" -le 0 ] && dt=1
  cores=$(awk -v a="$c" -v b="$prev_cpu" -v d="$dt" 'BEGIN{printf "%.2f", (a-b)/d}')
  kbps=$(awk -v a="$n" -v b="$prev_net" -v d="$dt" 'BEGIN{printf "%.0f", (a-b)/1024/(d/1e6)}')
  prev_cpu=$c; prev_net=$n; prev_t=$t

  # 暂停
  hold_until=0; [ -f "$D/hold" ] && hold_until=$(cat "$D/hold" 2>/dev/null || echo 0)
  if [ "${hold_until:-0}" -gt "$now" ]; then
    last_busy=$now
    echo "mode=$mode state=hold until=$hold_until cores=$cores" > "$D/state"; continue
  fi

  busy=0; why=""
  if [ "$mode" = gpu ]; then
    util=$(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>/dev/null | sort -n | tail -1)
    # 常驻服务（如 Lumen AI，带 LUMEN_SERVICE=1 环境变量）占显存不算忙，只看它是否真的在算
    apps=0; hidden_apps=0
    for p in $(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2>/dev/null | grep -o '[0-9]*'); do
      if [ -r /proc/$p/environ ]; then
        tr '\0' '\n' < /proc/$p/environ | grep -qx 'LUMEN_SERVICE=1' && continue
        apps=$((apps + 1))
      else
        hidden_apps=$((hidden_apps + 1))
      fi
    done
    # 容器里看不到宿主 PID 时：即使 AI 服务在跑，也只扣除 AI 本身（最多 1 个），避免把用户训练进程也忽略掉
    if [ "$hidden_apps" -gt 0 ]; then
      if [ -f "$D/ai.pid" ] && kill -0 "$(cat "$D/ai.pid")" 2>/dev/null; then
        hidden_apps=$((hidden_apps - 1))
      fi
      apps=$((apps + hidden_apps))
    fi
    util=${util:-0}
    if [ "$util" -gt "$GPU_UTIL_MAX" ]; then busy=1; why="gpu=${util}%"; app_zero_since=0
    elif [ "$apps" -gt 0 ]; then
      [ "$app_zero_since" -eq 0 ] && app_zero_since=$now
      if [ $(( now - app_zero_since )) -lt "$APP_IDLE_SECS" ]; then busy=1; why="gpu进程=$apps"; fi
    else app_zero_since=0; fi
    if awk -v x="$cores" -v m="$CPU_CORES_MAX" 'BEGIN{exit !(x>m)}'; then busy=1; why="$why cpu=${cores}核"; fi
    limit=$IDLE_SECS
  else
    util=-; apps=-
    sess=$(ssh_sessions)
    if [ "$kbps" -gt "$NOGPU_NET_KBPS" ]; then busy=1; why="net=${kbps}KB/s"; fi
    if awk -v x="$cores" -v m="$NOGPU_CPU_MAX" 'BEGIN{exit !(x>m)}'; then busy=1; why="$why cpu=${cores}核"; fi
    if [ "$sess" -gt 0 ]; then busy=1; why="$why ssh=$sess"; fi
    limit=$NOGPU_IDLE_SECS
  fi

  if [ "$busy" -eq 1 ]; then
    last_busy=$now; had_activity=1
  fi
  idle=$(( now - last_busy ))
  in_grace=0
  if [ "$had_activity" -eq 0 ] && [ $(( now - boot_ts )) -lt "$GRACE_SECS" ]; then in_grace=1; fi
  left=$(( limit - idle )); [ "$in_grace" -eq 1 ] && left=$(( GRACE_SECS - (now - boot_ts) + limit ))
  echo "mode=$mode state=$([ $busy -eq 1 ] && echo busy || echo idle) idle=$idle left=$left util=$util apps=$apps cores=$cores kbps=$kbps grace=$in_grace why=${why# }" > "$D/state"

  # 预警包含在空闲时长之内：空闲到 (limit - WARN_SECS) 时提醒，满 limit 秒关机
  if [ "$in_grace" -eq 0 ] && [ "$busy" -eq 0 ]; then
    if [ "$idle" -ge "$limit" ]; then
      log "空闲 ${idle}s，执行关机（mode=$mode util=$util apps=$apps cores=$cores kbps=$kbps）"
      echo "mode=$mode state=shutting_down" > "$D/state"
      /usr/bin/shutdown
      exit 0
    elif [ "$idle" -ge $(( limit - WARN_SECS )) ] && [ "$warned" -eq 0 ]; then
      broadcast "[Lumen] 已空闲 ${idle} 秒，$(( limit - idle )) 秒后自动关机。保持开机：autodl hold"
      log "空闲 ${idle}s，已预警"
      warned=1
    fi
  fi
  [ "$busy" -eq 1 ] && warned=0
done
