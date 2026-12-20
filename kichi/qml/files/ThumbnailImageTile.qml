import QtQuick
import QtQuick.Effects

// 缩略图里的一张独立图片。Image 保持隐藏，由 MultiEffect 统一处理圆角与裁切。
Item {
    id: tile

    property string source: ""
    property int cornerRadius: 3
    property int decodeWidth: 0
    property int decodeHeight: 0
    property bool showBackdrop: false
    property color backdropColor: "transparent"
    property color outlineColor: "transparent"

    signal failed(string source)

    readonly property bool ready: source.length > 0 && image.status === Image.Ready
    readonly property bool hasFixedDecodeSize: decodeWidth > 0 && decodeHeight > 0

    Rectangle {
        objectName: "thumbnailPhotoBackdrop"

        anchors.fill: parent
        visible: tile.showBackdrop
        radius: tile.cornerRadius
        color: tile.backdropColor
    }

    Image {
        id: image
        objectName: "thumbnailImage"

        anchors.fill: parent
        source: tile.source
        asynchronous: true
        cache: true
        mipmap: true
        fillMode: Image.PreserveAspectCrop
        sourceSize.width: tile.hasFixedDecodeSize
                           ? tile.decodeWidth
                           : Math.max(1, Math.round(width * 2))
        sourceSize.height: tile.hasFixedDecodeSize
                            ? tile.decodeHeight
                            : Math.max(1, Math.round(height * 2))
        visible: false

        onStatusChanged: {
            if (status === Image.Error)
                tile.failed(source)
        }
    }

    Item {
        id: roundedMask
        objectName: "thumbnailMask"

        anchors.fill: parent
        visible: false
        layer.enabled: true
        // 保持与卡片圆角相同的 MSAA 质量，避免遮罩边缘出现锯齿。
        layer.samples: 16

        Rectangle {
            objectName: "thumbnailMaskShape"

            anchors.fill: parent
            radius: tile.cornerRadius
            color: "white"
        }
    }

    MultiEffect {
        objectName: "thumbnailEffect"

        anchors.fill: parent
        source: image
        visible: tile.ready
        autoPaddingEnabled: false
        maskEnabled: true
        maskSource: roundedMask
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1.0
    }

    Rectangle {
        objectName: "thumbnailPhotoOutline"

        anchors.fill: parent
        visible: tile.showBackdrop
        radius: tile.cornerRadius
        color: "transparent"
        border.width: 1
        border.color: tile.outlineColor
    }
}
