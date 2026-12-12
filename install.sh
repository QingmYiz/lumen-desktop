#!/bin/bash
# Lumen 安装脚本：装成一个独立的登录会话（自带 Wayland 合成器，不需要 Plasma / GNOME 外壳）。
# 运行时用系统的 Python 3 + PySide6 + Qt 6（libinput 输入、udev 热插拔），外加 Lumen 自己编的 linux-dmabuf 插件（应用走 GPU）。
# 用法：bash install.sh      装完注销，在登录界面右下角齿轮里选 “Lumen”。不会改默认会话。
set -euo pipefail
SRC=$(cd "$(dirname "$0")" && pwd)
L=$HOME/.local/share/lumen

echo "== 依赖（Ubuntu 官方源）"
NEED="python3-pyside6.qtcore python3-pyside6.qtgui python3-pyside6.qtqml python3-pyside6.qtquick python3-pyside6.qtnetwork
python3-pyside6.qtdbus qml6-module-qtwayland-compositor libqt6waylandcompositorxdgshell6 qt6-virtualkeyboard-plugin
qml6-module-qtquick-virtualkeyboard qml6-module-qtquick-controls qml6-module-qtquick-effects qt6-qpa-plugins libinput10
qt6-wayland-dev qt6-base-private-dev qt6-wayland-private-dev libdrm-dev libegl-dev libwayland-dev cmake ninja-build g++"
MISSING=$(for p in $NEED; do dpkg -s "$p" >/dev/null 2>&1 || echo "$p"; done)
if [ -n "$MISSING" ]; then
  echo "缺这些包：" $MISSING
  echo "执行：sudo apt install --no-install-recommends" $MISSING
  exit 1
fi

mkdir -p "$L" "$HOME/.local/bin" "$HOME/.config/systemd/user" "$HOME/.config/lumen"
rsync -a --delete --exclude __pycache__ --exclude tests "$SRC/app/" "$L/engine/"
rsync -a --delete "$SRC/remote/" "$L/remote/"
install -m 755 "$SRC/bin/lumen-session" "$SRC/bin/autodl" "$HOME/.local/bin/"

echo "== 编译 linux-dmabuf 插件（应用用 GPU 交画面）"
BUILD_DIRS=()
trap 'rm -rf "${BUILD_DIRS[@]}"' EXIT
B=$(mktemp -d); BUILD_DIRS+=("$B")
cmake -S "$SRC/native/dmabuf" -B "$B" -G Ninja -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$B" >/dev/null
install -D -m 644 "$B/libqt-wayland-compositor-linux-dmabuf-v1.so" \
  "$L/plugins/wayland-graphics-integration-server/libqt-wayland-compositor-linux-dmabuf-v1.so"

echo "== 编译 fractional-scale 扩展（Claude / VS Code 等 Electron 应用按 2 倍缩放正确显示）"
B=$(mktemp -d); BUILD_DIRS+=("$B")
cmake -S "$SRC/native/fractional" -B "$B" -G Ninja -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$B" >/dev/null
install -D -m 644 "$B/liblumen_fractional.so" "$L/lib/liblumen_fractional.so"
rm -rf "$L/venv"          # 旧版用的 pip PySide6（没有 libinput），不再需要

echo "== 助手后台服务"
sed -e "s#%h/.local/share/lumen/app#%h/.local/share/lumen/engine#g" \
    -e "s#%h/.local/share/lumen/venv/bin/python#/usr/bin/python3#g" \
    "$SRC/systemd/lumen-agent.service" > "$HOME/.config/systemd/user/lumen-agent.service"
(
  umask 077
  proxy_env=$(env | grep -iE '^(https?|all|no)_proxy=' || true)
  if [ -n "$proxy_env" ] || [ ! -f "$HOME/.config/lumen/agent.env" ]; then
    printf '%s\n' "$proxy_env" > "$HOME/.config/lumen/agent.env.tmp"
    mv "$HOME/.config/lumen/agent.env.tmp" "$HOME/.config/lumen/agent.env"
  else
    chmod 600 "$HOME/.config/lumen/agent.env"
  fi
)
systemctl --user daemon-reload
systemctl --user enable lumen-agent.service 2>/dev/null || true
systemctl --user restart lumen-agent.service 2>/dev/null || true

echo "== 注册登录会话（需要 sudo）"
sed "s#@HOME@#$HOME#" "$SRC/lumen-session.desktop" | sudo tee /usr/share/wayland-sessions/lumen.desktop >/dev/null
if ! id -nG "$USER" | tr ' ' '\n' | grep -qx input; then
  echo "合成器要直接读触摸屏和键盘。执行下面这条把自己加进 input 组，然后重启："
  echo "  sudo usermod -aG input $USER"
fi
echo "完成。注销后在登录界面右下角齿轮里选 “Lumen”。退出：Ctrl+Alt+Backspace。日志：~/.local/state/lumen/session.log"
