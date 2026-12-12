# Lumen

为触屏平板设计的 Linux 桌面，鼠标也能顺手使用。

Lumen 自带桌面引擎：它自己就是 Wayland 合成器（Qt Wayland Compositor），直接驱动屏幕，不需要 Plasma 或 GNOME 外壳。主页、面板、屏幕键盘和应用窗口在同一个场景里。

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
  - 还有通知栏、多任务页（卡片上推关闭）、应用抽屉（分类和搜索）、中英文屏幕键盘、自动旋转、闲置息屏。
- **磨砂玻璃视觉**：实时模糊的玻璃效果、动态极光壁纸、预烘焙的阴影，以 120 Hz 为目标。
- **云算力**（可选）：
  - 配合 [AutoDL](https://www.autodl.com) 使用，`bin/autodl` 是命令行工具，`remote/` 下是运行在实例里的脚本；
  - 实例中的看门狗规则：有卡模式下 GPU 空闲 30 秒自动关机，无卡模式下空闲 10 分钟自动关机，防止忘记关机一直计费。

## Lumen 助手（智能体 + 定时任务）

不是聊天框，而是会动手的智能体（模型：DeepSeek，OpenAI 兼容接口，支持思考模式 + 工具调用）。`Ctrl+Space` 或首页“问 AI”打开。

- **29 个工具**：读写 / 精确编辑文件（带 diff）、bash、glob / grep、网页搜索与抓取、窗口与应用、音量亮度、通知、
  云端 GPU（`cloud_run` 按需开机跑完即关，编译 / 渲染 / 训练放云端）、定时任务、长期记忆、任务清单。
- **权限**：逐项询问 / 自动改文件 / 全自动；计费操作每次都要确认；sudo、`rm -rf ~`、格式化、读取密钥文件等任何模式都拦截；
  工具输出里的疑似密钥先打码再交给模型。
- **定时任务**：cron 五段式、`every 30m`、`at 2026-12-31 20:00`；可以是助手指令（无人值守，只能用勾选的工具）或 shell 命令；
  运行记录、失败通知、错过的运行开机后补跑。也可以直接说“每天 8 点帮我……”让助手建。
- **后台服务** `lumen-agent`（systemd 用户服务，纯标准库）：界面关了任务照跑；会话持久化在 `~/.local/share/lumen/agent/`。
- 测试：`python3 app/tests/agent_test.py`（假模型服务端，30 项）。

## 运行要求
- Linux + KMS 显卡驱动，GDM 等能列出 `wayland-sessions` 的登录界面。
- 系统的 Python 3 + PySide6 + Qt 6（Ubuntu 源里的 python3-pyside6.*、qml6-module-qtwayland-compositor 等；缺什么 install.sh 会列出来）。
  输入走 Qt 的 libinput（键盘映射、蓝牙键鼠热插拔）。pip 版 PySide6 没有 libinput，不能用。
- `native/dmabuf/`：Lumen 自带的 linux-dmabuf 插件（加了 v4 设备反馈），应用才能用 GPU 交画面；install.sh 会编译。
- `native/fractional/`：wp_fractional_scale_v1，告诉应用窗口缩放（Claude、VS Code 等 Electron 应用靠它按 2 倍正确显示）；install.sh 会编译。
- Claude / Chrome / VS Code 这类 Electron 应用自动改用 Wayland 启动（去掉启动脚本里写死的 `--ozone-platform=x11`）。第一次打开要钥匙环时，会弹出“解锁登录钥匙环”的密码框，输入登录密码即可。
- 用户在 `input` 组里（合成器直接读触摸屏和键盘；代价是同账户的程序也能读到）。
- 在小米平板 6 Pro（Ubuntu 26.04）上开发。

## 安装
```bash
bash install.sh
sudo usermod -aG input $USER   # 只需一次，之后重启
```
在 GDM 登录界面右下角齿轮里选“Lumen”进入。**Lumen 不会把自己设成默认会话**；想开机直接进 Lumen，在控制中心打开“开机进入 Lumen”（随时可关）。
保险：60 秒内画不出第一帧就结束会话回到登录界面；打开了“开机进入 Lumen”时连续两次启动失败，默认会话自动改回 GNOME。
随时退回登录界面：**Ctrl+Alt+Backspace**（也可 Ctrl+Alt+Delete、Super+Shift+E、控制中心“注销”）。日志在 `~/.local/state/lumen/session.log`。

## 键鼠与窗口
- 接上实体键盘自动切到桌面模式（任务栏常驻、普通窗口），拔掉回到平板模式（应用铺满）；控制中心可手动切换。
- 鼠标指针跟着画面旋转；手指一碰指针隐藏，动鼠标再出现。接了键盘就不弹屏幕键盘。
- 窗口：拖标题栏移动，拖到左右边缘半屏、顶边最大化，双击标题栏最大化 / 还原，四边四角调整大小；自带标题栏的应用（GTK、Firefox、Electron）不重复加框，它们自己的移动 / 缩放 / 全屏请求都照做。
- 顶栏左边是当前应用名，点开是窗口菜单（最大化、半屏、全屏、分屏、最小化、关闭）。
- 窗口概览（GNOME 的“活动”）：单按 Super、鼠标顶左上角、Super+Tab 或 Dock 的多任务键。所有窗口实时缩略图铺开，点一个切过去，中键或 ✕ 关闭，直接打字就是搜索。
- Alt+Tab：按住 Alt 连按 Tab 选窗口，松开切过去；快速按一下就在两个窗口之间来回切。
- 桌面模式开着窗口时，桌面小组件自动淡出，只留壁纸；任务栏小一号常驻底部。
- 快捷键：Super+←/→ 半屏、Super+↑ 最大化、Super+↓ 还原 / 最小化、F11 全屏、Super+A 全部应用、Super+E 文件、Super+T 终端、Alt+F4 关闭、Super+D 回桌面。
- Electron / Chromium 应用（Claude、VS Code、Chrome）自动加 Wayland 参数启动（Lumen 没有 X 服务器）。

## 系统
- 顶栏：Wi-Fi 信号、蓝牙、代理 / VPN、音量、电量；点图标打开网络与蓝牙面板（连 Wi-Fi、输密码、忘记网络、连 / 断蓝牙设备）。
- AutoDL：算力岛或云端卡片显示“登录 AutoDL”时点一下，按提示粘贴网页登录凭证（保存在 `~/.config/autodl/web_token`，权限 600）。凭证过期会自动提示重新登录。
- 自动旋转：读 iio-sensor-proxy 的加速度计，控制中心可锁定方向。

## 快捷键
Meta+Space 意图栏 · Meta+Esc 主页 · Alt+Tab 多任务 · Meta+Q 关窗口 · 电源键息屏。

## 还没有的
- X11 应用（没有 XWayland）。
- 剪贴板历史、虚拟桌面、锁屏密码。
- 蓝牙新设备配对（目前只能连已配对的设备）。
- 需要提权的图形程序（没有 polkit 认证代理）。

## 目录结构
| 路径 | 内容 |
|---|---|
| `app/lumen.py` | 入口 |
| `app/backend/` | Python 后台：应用索引、窗口管理、设备（旋转 / 背光）、系统状态、通知服务、AI、算力 |
| `app/qml/` | 合成器（`Compositor.qml`）、界面（QML）与着色器（`shaders/*.frag`，已预编译为 `.qsb`） |
| `remote/` | 运行在云实例里的看门狗、控制脚本、AI 服务 |
| `bin/` | `lumen-session` 登录会话、`autodl` 命令行、着色器编译辅助脚本 |

**修改着色器后重新编译**：需要 Qt 的 `qsb` 工具（在 PySide6-Addons 包里）。命令如下：
```bash
qsb --glsl "100 es,120,150" -o glass.frag.qsb glass.frag
```

## 许可证
MIT
