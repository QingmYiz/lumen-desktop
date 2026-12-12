pragma Singleton
import QtQuick

// Lumen 设计系统 v2
// 参考：COSMIC 的磨砂玻璃（真实背景模糊）、Material 3 Expressive 的饱满色彩与弹性动效、
// Apple 2026 年对 Liquid Glass 的修正（降低透明度，保证文字可读）。
QtObject {
    id: t

    // ---------- 时段配色 ----------
    property int hour: new Date().getHours()
    readonly property string phase: hour >= 5 && hour < 9 ? "dawn"
                                  : hour >= 9 && hour < 17 ? "day"
                                  : hour >= 17 && hour < 20 ? "dusk" : "night"
    property var _tick: Timer { interval: 60000; running: true; repeat: true; onTriggered: t.hour = new Date().getHours() }

    readonly property var palettes: ({
        dawn:  { base: "#150d1c", c: ["#ff7a59", "#ff4f8b", "#ffc46b", "#8b5cf6", "#4f7cff"], accent: "#ff9a7a" },
        day:   { base: "#061520", c: ["#14b8a6", "#3b82f6", "#22d3ee", "#6366f1", "#84cc16"], accent: "#5eead4" },
        dusk:  { base: "#120a1e", c: ["#f43f5e", "#8b5cf6", "#f59e0b", "#ec4899", "#3b82f6"], accent: "#fb7185" },
        night: { base: "#06071a", c: ["#6d4cff", "#d63d8f", "#16b3d6", "#2f5bff", "#ff8a3d"], accent: "#a78bfa" }
    })
    readonly property var p: palettes[phase]
    readonly property color accent: p.accent

    // 由壁纸层注入：已模糊的壁纸纹理（磨砂玻璃采样它）
    property var frost: null
    property size stage: Qt.size(1440, 900)     // 舞台逻辑尺寸，由 Shell 注入
    property real flipY: 1

    // 全局提示 / 右键菜单（由 Main 里的 Tooltip、ContextMenu 响应）
    signal tipRequested(string text, var item)
    signal tipHidden()
    signal menuRequested(real x, real y, var items)   // items: [{label, icon, act, payload, danger}]
    function showTip(text, item) { tipRequested(text, item) }
    function hideTip() { tipHidden() }
    function menu(x, y, items) { menuRequested(x, y, items) }

    // ---------- 文字 ----------
    readonly property string font: "Noto Sans CJK SC"
    readonly property string mono: "Noto Sans Mono CJK SC"
    readonly property color text: "#ffffff"
    readonly property color textDim: Qt.rgba(1, 1, 1, 0.72)
    readonly property color textFaint: Qt.rgba(1, 1, 1, 0.48)
    // 字号阶梯
    readonly property int display: 120
    readonly property int title: 22
    readonly property int body: 15
    readonly property int caption: 12

    // ---------- 材质 ----------
    // 玻璃叠加色：深色、较不透明 —— 文字永远清晰（吸取 Liquid Glass 的教训）
    readonly property color glassTint: Qt.rgba(0.08, 0.09, 0.16, 0.38)
    readonly property color widgetTint: Qt.rgba(0.10, 0.11, 0.20, 0.30)   // 首页小组件：更通透
    readonly property color glassTintStrong: Qt.rgba(0.06, 0.07, 0.12, 0.62)
    readonly property color hover: Qt.rgba(1, 1, 1, 0.08)
    readonly property color pressed: Qt.rgba(1, 1, 1, 0.14)
    readonly property color stroke: Qt.rgba(1, 1, 1, 0.14)
    readonly property color scrim: Qt.rgba(0.02, 0.02, 0.06, 0.42)
    // 兼容旧组件
    readonly property color glass: glassTint
    readonly property color glassHi: Qt.rgba(1, 1, 1, 0.14)
    readonly property color glassStroke: stroke
    readonly property color glassStrokeLo: Qt.rgba(1, 1, 1, 0.06)

    // ---------- 尺寸 ----------
    readonly property int touch: 48
    readonly property int r1: 14
    readonly property int r2: 24
    readonly property int r3: 34
    readonly property int gap: 16

    // ---------- 动效 ----------
    readonly property int fast: 140
    readonly property int med: 260
    readonly property int slow: 420
}
