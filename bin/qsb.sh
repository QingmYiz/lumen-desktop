#!/bin/sh
# 着色器编译器（取自 PySide6-Addons），配合精简版 PySide6 的 Qt 库
Q=$HOME/.local/share/lumen/venv/lib/python3.13/site-packages/PySide6/Qt/lib
LD_LIBRARY_PATH="$HOME/.local/share/lumen/tools/lib:$Q" exec "$HOME/.local/share/lumen/tools/qsb" "$@"
