#!/bin/bash
# Lumen AI 服务（远端）：vLLM 跑 Qwen3-8B，OpenAI 兼容接口在 127.0.0.1:8000
# 用法：ai.sh start | stop | status
D=/root/.lumen
MODEL=/root/autodl-tmp/models/Qwen3-8B
PORT=8000
export PATH=/root/autodl-tmp/vllm-env/bin:/root/miniconda3/bin:$PATH   # vLLM 用独立环境，避免和系统包冲突

alive() { [ -f "$D/ai.pid" ] && kill -0 "$(cat "$D/ai.pid")" 2>/dev/null; }
ready() { curl -sf -m 2 "http://127.0.0.1:$PORT/v1/models" >/dev/null; }

case "${1:-status}" in
  start)
    nvidia-smi -L >/dev/null 2>&1 || { echo "当前是无卡模式，AI 需要有卡模式"; exit 2; }
    [ -d "$MODEL" ] || { echo "模型不存在：$MODEL"; exit 3; }
    if ! alive; then
      # LUMEN_SERVICE=1：看门狗只按 GPU 利用率判断它是否在忙，不会因为它占着显存而不关机
      LUMEN_SERVICE=1 setsid -f vllm serve "$MODEL" --served-model-name lumen \
        --host 127.0.0.1 --port $PORT --max-model-len 16384 --gpu-memory-utilization 0.90 \
        --enable-prefix-caching --disable-log-requests > "$D/ai.log" 2>&1 < /dev/null
      sleep 1
      pgrep -f "vllm serve $MODEL" | head -1 > "$D/ai.pid"
    fi
    for i in $(seq 1 240); do
      ready && { echo "AI 就绪"; exit 0; }
      alive || { echo "AI 启动失败："; tail -5 "$D/ai.log"; exit 1; }
      sleep 1
    done
    echo "AI 启动超时"; exit 1 ;;
  stop)
    alive && kill "$(cat "$D/ai.pid")"; rm -f "$D/ai.pid"; echo "AI 已停止" ;;
  status)
    if ready; then echo ready; elif alive; then echo loading; else echo stopped; fi ;;
esac
