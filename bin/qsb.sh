#!/bin/sh
# Qt 着色器编译器包装：优先用系统 Qt6 的 qsb，其次 PATH 中的 qsb
for cand in /usr/lib/qt6/bin/qsb /usr/bin/qsb "$(command -v qsb 2>/dev/null || true)"; do
  if [ -n "$cand" ] && [ -x "$cand" ]; then
    exec "$cand" "$@"
  fi
done
echo "找不到 Qt6 着色器编译器 qsb（可安装：sudo apt install qt6-shader-baker）" >&2
exit 1
