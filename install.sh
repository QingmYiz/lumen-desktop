#!/bin/bash
# Lumen 安装脚本（需要 KDE Plasma 6 Wayland 会话）
# 用法：bash install.sh                 装好并随 Plasma 会话自启（Plasma 任务栏保留）
#       bash install.sh --replace-panel 同时移除 Plasma 任务栏，让 Lumen 完全接管桌面（可用 restore-plasma.sh 恢复）
set -euo pipefail
SRC=$(cd "$(dirname "$0")" && pwd)
L=$HOME/.local/share/lumen
command -v kwin_wayland >/dev/null || echo "提示：没找到 kwin_wayland。Lumen 依赖 KDE Plasma 6 的 KWin（Wayland）。"

mkdir -p "$L" "$HOME/.local/bin" "$HOME/.config/systemd/user" "$HOME/.local/share/applications" "$HOME/.config/lumen"
rsync -a --delete --exclude venv "$SRC/app/" "$L/app/"
cp -a "$SRC/remote" "$SRC/restore-plasma.sh" "$L/"
mkdir -p "$L/tools" && cp "$SRC/bin/qsb.sh" "$L/tools/"
install -m 755 "$SRC/bin/lumen" "$SRC/bin/autodl" "$HOME/.local/bin/"
cp "$SRC/lumen.desktop" "$HOME/.local/share/applications/"
cp "$SRC/systemd/lumen.service" "$SRC/systemd/lumen-agent.service" "$HOME/.config/systemd/user/"

echo "== 建 Python 环境（PySide6）"
[ -x "$L/venv/bin/python" ] || python3 -m venv "$L/venv"
"$L/venv/bin/pip" install -q -r "$SRC/requirements.txt"

echo "== 备份当前 Plasma 布局（restore-plasma.sh 用它恢复）"
B=$HOME/.config/lumen/plasma-backup; mkdir -p "$B"
cp -a "$HOME/.config/plasma-org.kde.plasma.desktop-appletsrc" "$HOME/.config/plasmashellrc" "$B/" 2>/dev/null || true

if [ "${1:-}" = "--replace-panel" ]; then
  echo "== 移除 Plasma 任务栏"
  qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript 'panels().forEach(p => p.remove())' || true
fi

systemctl --user daemon-reload
env | grep -iE '^(https?|all|no)_proxy=' > "$HOME/.config/lumen/agent.env" || true; chmod 600 "$HOME/.config/lumen/agent.env"
# lumen-agent 不依赖 KWin，可以在任意会话先跑；lumen.service 只在 Plasma 下启动，
# 避免在 GNOME/其他桌面里误弹一个没有 KWin 桥接的窗口。
systemctl --user enable lumen-agent.service 2>/dev/null || true
systemctl --user enable lumen.service 2>/dev/null || true
systemctl --user restart lumen-agent.service 2>/dev/null || true
if [[ "${XDG_CURRENT_DESKTOP:-}" == *KDE* ]]; then
  systemctl --user restart lumen.service 2>/dev/null || true
  echo "完成：Lumen 已启动，并会随 Plasma 会话自启。退回原版桌面：bash ~/.local/share/lumen/restore-plasma.sh"
else
  echo "完成：当前不是 Plasma 会话，Lumen 已设为随 Plasma 自启，但没有在这里启动。"
  echo "请注销并登录 Plasma (Wayland) 后再使用；退回原版桌面：bash ~/.local/share/lumen/restore-plasma.sh"
fi
