import QtQuick
import QtQuick.Window
import QtWayland.Compositor
import QtWayland.Compositor.XdgShell
import Lumen

// Lumen 桌面引擎：自己就是 Wayland 合成器。主页、面板和应用窗口在同一个场景里。
WaylandCompositor {
    id: comp
    socketName: waylandSocket

    WaylandOutput {
        compositor: comp
        sizeFollowsWindow: true
        scaleFactor: Math.max(1, Math.round(screenWindow.Screen.devicePixelRatio))
        window: Window {
            id: screenWindow
            visible: true
            visibility: windowed ? Window.Windowed : Window.FullScreen
            width: 1440; height: 900
            color: "black"
            title: "Lumen"

            // 舞台：竖屏面板横着用时整体旋转（显示和触摸一起转）
            Item {
                id: stage
                readonly property bool turned: Device.rotation % 180 !== 0
                width: turned ? parent.height : parent.width
                height: turned ? parent.width : parent.height
                anchors.centerIn: parent
                rotation: Device.rotation
                layer.enabled: Device.rotation !== 0
                layer.smooth: true
                Binding { target: Theme; property: "stage"; value: Qt.size(stage.width, stage.height) }

                LumenShell {
                    id: shell
                    anchors.fill: parent
                    keyboardHeight: panel.item ? panel.item.takes : 0
                }
                // 屏幕键盘单独加载：缺库时桌面照常启动
                Loader {
                    id: panel
                    anchors.fill: parent
                    z: 200
                    source: "Keyboard.qml"
                }
                Cursor {                 // 自己画的指针（直接驱动屏幕时）；嵌套运行时宿主会画
                    z: 400
                    seat: comp.defaultSeat
                    visible: Input.cursorVisible && !windowed
                }
                MouseArea {              // 息屏：吞掉一切触摸，点一下唤醒
                    anchors.fill: parent; z: 300
                    visible: Device.blank
                    onClicked: Device.setBlank(false)
                    Rectangle { anchors.fill: parent; color: "black" }
                }
            }

            // 全局按键（应用拿着焦点时也生效）
            component Hotkey: Shortcut { context: Qt.ApplicationShortcut }
            Hotkey { sequences: ["Meta+Space"]; onActivated: shell.show("intent") }
            Hotkey { sequences: ["Meta+Esc", "Meta+D"]; onActivated: { shell.closeAll(); WM.home() } }
            Hotkey { sequences: ["Meta+Tab", "Meta+W"]; onActivated: shell.act("overview") }   // Alt+Tab 在 Python 里（要知道 Alt 何时松开）
            Hotkey { sequences: ["Meta+Q", "Alt+F4"]; onActivated: WM.closeTop() }
            // 窗口贴边（Windows / GNOME 同款）：Super+←/→ 半屏，Super+↑ 最大化，Super+↓ 还原 / 最小化
            Hotkey { sequences: ["Meta+Left"]; onActivated: if (WM.target) WM.snap(WM.target, "left") }
            Hotkey { sequences: ["Meta+Right"]; onActivated: if (WM.target) WM.snap(WM.target, "right") }
            Hotkey { sequences: ["Meta+Up"]; onActivated: if (WM.target) WM.snap(WM.target, "up") }
            Hotkey { sequences: ["Meta+Down"]; onActivated: if (WM.target) WM.snap(WM.target, "down") }
            Hotkey { sequences: ["F11"]; onActivated: if (WM.target) (WM.fullscreenActive ? WM.unfullscreen(WM.target) : WM.fullscreen(WM.target)) }
            Hotkey { sequences: ["Meta+A"]; onActivated: shell.show("apps") }
            Hotkey { sequences: ["Meta+E"]; onActivated: shell.act("files") }
            Hotkey { sequences: ["Meta+T", "Ctrl+Alt+T"]; onActivated: shell.act("terminal") }
            Hotkey { sequences: ["Meta+N"]; onActivated: shell.act("notes") }
            Hotkey { sequences: ["Volume Up"]; onActivated: Sys.setVolume(Sys.volume + 0.05) }
            Hotkey { sequences: ["Volume Down"]; onActivated: Sys.setVolume(Sys.volume - 0.05) }
            Hotkey { sequences: ["Volume Mute"]; onActivated: Sys.toggleMute() }
            Hotkey { sequences: ["Power Off", "Power Down", "Sleep"]; onActivated: Device.toggleBlank() }
            Hotkey { sequences: ["Meta+Shift+E", "Ctrl+Alt+Delete"]; onActivated: Qt.quit() }   // 退回登录界面（Ctrl+Alt+Backspace 在 Python 里，任何时候都有效）
        }
    }

    XdgShell {
        onToplevelCreated: (toplevel, xdgSurface) => shell.addWindow(toplevel, xdgSurface)
    }
    // 让客户端不要自己画标题栏
    XdgDecorationManagerV1 { preferredMode: XdgToplevel.ServerSideDecoration }
    // 客户端输入框 ↔ 合成器的屏幕键盘
    TextInputManager {}
    TextInputManagerV3 {}
    // 应用要求“别息屏”（视频播放器、浏览器放视频时会发）
    IdleInhibitManagerV1 {}
    QtTextInputMethodManager {}
}
