import QtQuick
import QtQuick.Controls
import "../core"

// 统一的数字输入框：外观与 KTextField 对齐，右侧使用应用自己的上下箭头。
// SpinBox 的输入校验、范围约束、滚轮和键盘行为保持不变。
SpinBox {
    id: control

    KTheme { id: theme }

    implicitWidth: 96
    implicitHeight: 36
    editable: true
    hoverEnabled: true
    leftPadding: control.mirrored ? 36 : 12
    rightPadding: control.mirrored ? 12 : 36
    topPadding: 0
    bottomPadding: 0
    font.pixelSize: theme.fontBody

    contentItem: TextInput {
        text: control.displayText
        readOnly: !control.editable
        validator: control.validator
        inputMethodHints: control.inputMethodHints
        selectByMouse: true
        clip: true
        leftPadding: 0
        rightPadding: 0
        font: control.font
        color: control.enabled ? theme.textPrimary : theme.textMuted
        selectionColor: theme.accent
        selectedTextColor: theme.accentForeground
        horizontalAlignment: control.mirrored ? Text.AlignRight : Text.AlignLeft
        verticalAlignment: Text.AlignVCenter
    }

    background: Rectangle {
        implicitWidth: 96
        implicitHeight: 36
        radius: theme.radiusControl
        color: theme.surfaceRaised
        border.width: control.activeFocus ? 2 : 1
        border.color: control.activeFocus ? theme.accent
                    : control.hovered ? Qt.rgba(palette.text.r, palette.text.g,
                                                palette.text.b, 0.22)
                    : theme.hairline
    }

    up.indicator: Rectangle {
        objectName: "spinBoxUp"
        x: control.mirrored ? 1 : control.width - width - 1
        y: 1
        implicitWidth: 28
        implicitHeight: 17
        radius: theme.radiusSmall
        color: control.up.pressed ? theme.surfacePressed
             : control.up.hovered ? theme.surfaceHover
             : theme.surfaceClear

        NavIcon {
            anchors.centerIn: parent
            implicitWidth: 12
            implicitHeight: 12
            name: "chevron-up"
            color: control.up.hovered || control.up.pressed
                   ? theme.textSecondary : theme.textMuted
            opacity: control.enabled && control.value < control.to ? 1 : 0.35
        }
    }

    down.indicator: Rectangle {
        objectName: "spinBoxDown"
        x: control.mirrored ? 1 : control.width - width - 1
        y: control.height - height - 1
        implicitWidth: 28
        implicitHeight: 17
        radius: theme.radiusSmall
        color: control.down.pressed ? theme.surfacePressed
             : control.down.hovered ? theme.surfaceHover
             : theme.surfaceClear

        NavIcon {
            anchors.centerIn: parent
            implicitWidth: 12
            implicitHeight: 12
            name: "chevron-down"
            color: control.down.hovered || control.down.pressed
                   ? theme.textSecondary : theme.textMuted
            opacity: control.enabled && control.value > control.from ? 1 : 0.35
        }
    }
}
