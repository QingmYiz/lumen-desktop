import QtQuick

// 分屏布局的小示意图（格子比例和 KWin.LAYOUTS 一致）
Item {
    id: g
    property string kind: "2"
    property color fill: Qt.rgba(1, 1, 1, 0.85)
    readonly property var cells: ({
        "2":  [[0, 0, .5, 1], [.5, 0, .5, 1]],
        "3":  [[0, 0, .5, 1], [.5, 0, .5, .5], [.5, .5, .5, .5]],
        "3c": [[0, 0, 1/3, 1], [1/3, 0, 1/3, 1], [2/3, 0, 1/3, 1]],
        "4":  [[0, 0, .5, .5], [.5, 0, .5, .5], [0, .5, .5, .5], [.5, .5, .5, .5]],
        "6":  [[0, 0, 1/3, .5], [1/3, 0, 1/3, .5], [2/3, 0, 1/3, .5], [0, .5, 1/3, .5], [1/3, .5, 1/3, .5], [2/3, .5, 1/3, .5]]
    })[kind] || []
    Repeater {
        model: g.cells
        Rectangle {
            required property var modelData
            x: modelData[0] * g.width + 1; y: modelData[1] * g.height + 1
            width: modelData[2] * g.width - 2; height: modelData[3] * g.height - 2
            radius: 2.5; color: g.fill
        }
    }
}
