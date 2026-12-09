#!/bin/bash
# 把桌面换回原来的 Plasma：停用 Lumen 自启，恢复任务栏
set -e
systemctl --user disable --now lumen.service
B=~/.config/lumen/plasma-backup
cp -a $B/plasma-org.kde.plasma.desktop-appletsrc $B/plasmashellrc ~/.config/
systemctl --user restart plasma-plasmashell.service
echo "已恢复 Plasma 桌面（任务栏回来了，Lumen 不再自启）。想再用 Lumen：systemctl --user enable --now lumen.service"
