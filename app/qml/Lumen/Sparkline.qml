import QtQuick

// GPU 利用率波形：平滑曲线 + 渐变填充
Canvas {
    id: c
    property var values: []
    property color color: Theme.accent
    onValuesChanged: requestPaint()
    onColorChanged: requestPaint()
    renderStrategy: Canvas.Cooperative

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        const v = values || []
        if (v.length < 2) {
            ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.15); ctx.lineWidth = 1
            ctx.beginPath(); ctx.moveTo(0, height - 1); ctx.lineTo(width, height - 1); ctx.stroke()
            return
        }
        const n = 40, step = width / (n - 1)
        const pts = v.map((u, i) => [width - (v.length - 1 - i) * step, height - 2 - (height - 4) * Math.min(100, u) / 100])
        ctx.beginPath()
        ctx.moveTo(pts[0][0], pts[0][1])
        for (let i = 1; i < pts.length; i++) {
            const mx = (pts[i - 1][0] + pts[i][0]) / 2
            ctx.bezierCurveTo(mx, pts[i - 1][1], mx, pts[i][1], pts[i][0], pts[i][1])
        }
        ctx.strokeStyle = color; ctx.lineWidth = 2; ctx.stroke()
        ctx.lineTo(pts[pts.length - 1][0], height); ctx.lineTo(pts[0][0], height); ctx.closePath()
        const g = ctx.createLinearGradient(0, 0, 0, height)
        g.addColorStop(0, Qt.rgba(color.r, color.g, color.b, 0.35)); g.addColorStop(1, Qt.rgba(color.r, color.g, color.b, 0))
        ctx.fillStyle = g; ctx.fill()
    }
}
