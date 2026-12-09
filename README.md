# Lumen

为触屏平板设计的 Linux 桌面外壳。它运行在 KDE Plasma 6（KWin / Wayland）之上，鼠标也能顺手使用。

Lumen 不是给 Plasma 换皮肤，而是重新设计了一套交互：主页就是"信息流"，可以用一句话说出想做什么（意图），窗口用平板方式管理，云端 GPU 随开随用。

## 功能
- **信息流主页**：
  - 时钟与问候；
  - AI 输入框；
  - 设备状态环、云算力卡片、日历、最近文件；
  - 按使用习惯推荐的应用。
- **意图栏**（Meta+Space）：
  - 直接输入"亮度 40""打开终端"之类的话就能执行；
  - 支持拼音搜索应用、设置项和文件；
  - 也可以把问题交给 AI（默认用 DeepSeek，在界面里填你自己的 API 密钥）。
- **平板式窗口管理**：
  - 新窗口自动全屏、去掉标题栏；
  - 窗口顶部有一个手柄：点一下展开操作条；往下拉变成悬浮小窗；往上推回到主页；手柄右边的 ✕ 一下关闭当前应用。
- **多分屏**：
  - 支持二分、主次、三列、四宫格、六宫格五种布局，按最近使用的顺序把窗口铺进去；
  - 入口在手柄展开后的第二排，以及多任务页。
- **侧滑应用栏**：
  - 屏幕右边缘有一根把手，点一下或往左滑就会展开常用应用；
  - 点某个应用，它会和当前窗口一起分屏打开。
- **手势与面板**：
  - 底边上滑回到主页；
  - 顶边下滑打开控制中心（快捷开关、亮度和音量、正在播放）；
  - 还有通知栏、多任务页（卡片上推关闭）、应用抽屉（分类和搜索）、剪贴板（Ctrl+Shift+V，疑似密钥的内容会自动打码）。
- **磨砂玻璃视觉**：实时模糊的玻璃效果、动态极光壁纸、预烘焙的阴影，以 120 Hz 为目标。
- **云算力**（可选）：
  - 配合 [AutoDL](https://www.autodl.com) 使用，`bin/autodl` 是命令行工具，`remote/` 下是运行在实例里的脚本；
  - 实例中的看门狗规则：有卡模式下 GPU 空闲 30 秒自动关机，无卡模式下空闲 10 分钟自动关机，防止忘记关机一直计费。

## 运行要求
- KDE Plasma 6 Wayland 会话。例如 Ubuntu 25.04 及以上的 Plasma 版本、Debian 13、Fedora KDE。
- Python 3.11 及以上（PySide6 由安装脚本自动安装）。
- `qdbus6`、`kreadconfig6`、`wpctl`（PipeWire）；剪贴板功能还需要 Klipper。

## 安装
```bash
git clone <本仓库地址> lumen-desktop && cd lumen-desktop
bash install.sh                  # 保留 Plasma 任务栏
bash install.sh --replace-panel  # 由 Lumen 完全接管桌面
```

**退回原版 Plasma**：
```bash
bash ~/.local/share/lumen/restore-plasma.sh
```

**切换平板模式 / 桌面模式**：在控制中心里切换。桌面模式下窗口保留标题栏，不会自动全屏。

## 目录结构
| 路径 | 内容 |
|---|---|
| `app/lumen.py` | 入口 |
| `app/backend/` | Python 后台：应用索引、KWin 桥接、系统状态、通知、AI、算力 |
| `app/kwin/bridge.js` | 常驻 KWin 的脚本：窗口列表、边缘手势、平板模式、手柄和侧栏定位 |
| `app/qml/` | 界面（QML）与着色器（`shaders/*.frag`，已预编译为 `.qsb`） |
| `remote/` | 运行在云实例里的看门狗、控制脚本、AI 服务 |
| `bin/` | `lumen` 启动器、`autodl` 命令行、着色器编译辅助脚本 |

**修改着色器后重新编译**：需要 Qt 的 `qsb` 工具（在 PySide6-Addons 包里）。命令如下：
```bash
qsb --glsl "100 es,120,150" -o glass.frag.qsb glass.frag
```

## 许可证
MIT
