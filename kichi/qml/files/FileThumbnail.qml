import QtQuick
import QtQuick.Shapes
import "../core"

// 文件列表与网格共用的缩略图槽。
//
// 普通媒体铺满圆角卡片；有封面的目录把最多三张 3:2 横图略微错位叠放，
// 照片下沿插进卡片底部的浅色前盖里。空目录把前盖上移合拢；小尺寸列表槽
// 仍使用普通文件图标。
Item {
    id: control

    property var backend: null
    property var entry: null
    property int iconPixelSize: 18
    property int radius: 3
    /// 播放角标尺寸：列表用小角标，网格可以放大
    property int videoBadgeSize: 16
    property int videoBadgeMargin: 2
    /// 非零时使用固定解码尺寸，避免网格卡片随窗口缩放时反复解码。
    property int decodeWidth: 0
    property int decodeHeight: 0
    /// 播放加载态优先于可播放角标：转圈出现时只保留一个视觉焦点。
    property bool loading: false
    /// 播放器已经真正开播、尚未退出
    property bool playing: false

    /// Rust 回传的是 file:// URI，测试里也可以注入其它本地 source。
    property string localUri: ""
    property var localUris: []
    /// 当前 id 已经请求过：组件在同一次委托生命周期里避免重复发请求。
    property string requestedId: ""

    readonly property bool isFolder: entry !== null && entry.kind === "folder"
    readonly property int folderTileLimit: 3
    readonly property bool showFolderSurface: isFolder && width >= 96 && height >= 64
    readonly property bool imageReady: isFolder ? showFolderSurface : tile0.ready
    readonly property bool showVideoBadge: entry !== null
                                            && entry.playable === true
                                            && !loading
                                            && !playing
    readonly property int videoBadgeRadius: videoBadgeSize >= 22
                                             ? Math.round(videoBadgeSize / 2)
                                             : theme.radiusSmall
    implicitWidth: 36
    implicitHeight: 24

    readonly property KTheme theme: KTheme { parent: control }
    readonly property color folderCoverColor: Qt.tint(
        theme.surfaceRaised,
        Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b,
                theme.darkMode ? 0.28 : 0.22))
    readonly property color folderCoverEdgeColor: Qt.rgba(
        theme.accent.r, theme.accent.g, theme.accent.b,
        theme.darkMode ? 0.58 : 0.44)
    readonly property color folderPhotoBackdrop: theme.surfaceRaised
    readonly property color folderPhotoOutline: theme.hairline

    readonly property bool folderHasMedia: isFolder && localUris.length > 0
    readonly property int folderCoverTop: Math.round(
        height * (folderHasMedia ? 0.78 : 0.26))
    readonly property int folderCoverTabRise:
        Math.max(4, Math.round(height * 0.04)) * 2
    readonly property int folderCoverTabWidth: Math.round(width * 0.30)
    readonly property int folderCoverShoulder: Math.round(width * 0.08)
    readonly property int folderCoverCorner: Math.max(1, radius - 1)
    readonly property int folderPageInset: Math.max(4, Math.round(width * 0.055))
    readonly property int folderPageRise:
        folderCoverTabRise + Math.max(6, Math.round(height * 0.10))
    readonly property int folderPageBaseTop: Math.round(height * 0.26)
    readonly property int folderPageTop: folderPageBaseTop - folderPageRise
    readonly property int folderPageRadius: Math.max(2, radius - 2)
    readonly property color folderPageColor: Qt.tint(
        theme.surfaceRaised,
        Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b,
                theme.darkMode ? 0.13 : 0.08))
    readonly property color folderPageEdgeColor: Qt.rgba(
        theme.accent.r, theme.accent.g, theme.accent.b,
        theme.darkMode ? 0.36 : 0.28)

    readonly property real folderPhotoWidth: width * 0.66
    readonly property real folderPhotoHeight: folderPhotoWidth / 1.5
    readonly property int folderPhotoTuck: Math.max(4, Math.round(height * 0.055))
    readonly property real folderPhotoBottom: folderCoverTop + folderPhotoTuck
    readonly property real folderPhotoTop: folderPhotoBottom - folderPhotoHeight
    readonly property real folderPhotoBaseX: (width - folderPhotoWidth) / 2
    readonly property real folderPhotoDx: Math.round(width * 0.032)
    readonly property real folderPhotoDy: Math.round(height * 0.02)
    readonly property real folderPhotoAngle: width < 180 ? 4 : 5
    readonly property int folderPhotoRadius: Math.max(3, Math.round(width * 0.022))

    readonly property int folderPhotoDecodeWidth:
        decodeWidth > 0 && width > 0
        ? Math.max(1, Math.round(decodeWidth * folderPhotoWidth / width))
        : 0
    readonly property int folderPhotoDecodeHeight:
        decodeHeight > 0 && width > 0
        ? Math.max(1, Math.round(decodeHeight * folderPhotoWidth / width))
        : 0

    function uriAt(index) {
        if (index === 0 && localUri.length > 0)
            return localUri
        if (!localUris || index < 0 || index >= localUris.length)
            return ""
        const uri = localUris[index]
        return uri ? String(uri) : ""
    }

    function folderPhotoRect(index) {
        const xOffset = index === 1 ? folderPhotoDx
                      : index === 2 ? -folderPhotoDx
                      : 0
        const yOffset = index === 1 ? -folderPhotoDy
                      : index === 2 ? -folderPhotoDy * 2
                      : 0
        return {
            x: folderPhotoBaseX + xOffset,
            y: folderPhotoTop + yOffset,
            width: folderPhotoWidth,
            height: folderPhotoHeight
        }
    }

    function folderPhotoRotation(index) {
        if (index === 1)
            return folderPhotoAngle
        if (index === 2)
            return -folderPhotoAngle * 1.2
        return 0
    }

    function folderCoverPath() {
        const top = folderCoverTop - folderCoverTabRise
        const tabEnd = folderCoverTabWidth
        const shoulderEnd = tabEnd + folderCoverShoulder
        const corner = folderCoverCorner
        return "M 0 " + top
                + " L " + tabEnd + " " + top
                + " C " + (tabEnd + folderCoverShoulder * 0.38) + " " + top
                + " " + (tabEnd + folderCoverShoulder * 0.62) + " "
                + (top + folderCoverTabRise * 0.46)
                + " " + shoulderEnd + " " + folderCoverTop
                + " L " + width + " " + folderCoverTop
                + " L " + width + " " + (height - corner)
                + " Q " + width + " " + height + " " + (width - corner)
                + " " + height
                + " L " + corner + " " + height
                + " Q 0 " + height + " 0 " + (height - corner)
                + " Z"
    }

    function folderCoverOutlinePath() {
        const corner = folderCoverCorner
        const top = folderCoverTop - folderCoverTabRise
        const tabEnd = folderCoverTabWidth
        const shoulderEnd = tabEnd + folderCoverShoulder
        return "M " + width + " " + folderCoverTop
                + " L " + width + " " + (height - corner)
                + " Q " + width + " " + height + " " + (width - corner)
                + " " + height
                + " L " + corner + " " + height
                + " Q 0 " + height + " 0 " + (height - corner)
                + " L 0 " + folderCoverTop
                + " L 0 " + top
                + " L " + tabEnd + " " + top
                + " C " + (tabEnd + folderCoverShoulder * 0.38) + " " + top
                + " " + (tabEnd + folderCoverShoulder * 0.62) + " "
                + (top + folderCoverTabRise * 0.46)
                + " " + shoulderEnd + " " + folderCoverTop
                + " L " + width + " " + folderCoverTop
    }

    function normalizedUris(paths) {
        const result = []
        if (!paths)
            return result
        for (let index = 0;
             index < paths.length && result.length < folderTileLimit;
             index += 1) {
            const uri = paths[index] ? String(paths[index]) : ""
            if (uri.length > 0)
                result.push(uri)
        }
        return result
    }

    function setUris(paths) {
        localUris = normalizedUris(paths)
        localUri = localUris.length > 0 ? localUris[0] : ""
    }

    function removeUri(uri) {
        const remaining = []
        for (let index = 0; index < localUris.length; index += 1) {
            if (localUris[index] !== uri)
                remaining.push(localUris[index])
        }
        setUris(remaining)
    }

    function clearAndFallback() {
        setUris([])
    }

    function refresh() {
        setUris([])
        if (!entry || entry.hasThumbnail !== true)
            return
        if (!backend)
            return
        if (isFolder && !showFolderSurface)
            return

        const entryId = String(entry.id)
        const hasFolderBackend = isFolder
                && typeof backend.folderThumbnailPaths === "function"
        if (hasFolderBackend) {
            const cached = backend.folderThumbnailPaths(entryId)
            if (cached && cached.length > 0) {
                setUris(cached)
                return
            }
        }

        if (typeof backend.thumbnailPath === "function") {
            const cached = backend.thumbnailPath(entryId)
            if (cached && cached.length > 0) {
                setUris([cached])
                if (!hasFolderBackend)
                    return
                // 旧单图先占位，但继续请求最多三张目录封面。
            }
        }

        if (typeof backend.requestThumbnail === "function"
                && requestedId !== entryId) {
            requestedId = entryId
            backend.requestThumbnail(entryId)
        }
    }

    onEntryChanged: refresh()
    onBackendChanged: refresh()
    onShowFolderSurfaceChanged: refresh()
    Component.onCompleted: refresh()

    Connections {
        target: control.backend
        ignoreUnknownSignals: true

        function onThumbnailReady(id, path) {
            if (control.entry && id === String(control.entry.id)
                    && !control.isFolder)
                control.setUris(path ? [path] : [])
        }

        function onFolderThumbnailsReady(id, paths) {
            if (control.entry && id === String(control.entry.id)
                    && control.isFolder)
                control.setUris(paths || [])
        }
    }

    Rectangle {
        id: frame
        objectName: "thumbnailFrame"

        anchors.fill: parent
        radius: control.radius
        color: control.isFolder
               || control.localUri.length > 0
               || control.localUris.length > 0
               ? control.theme.surfaceRaised
               : control.theme.surfaceClear
        clip: true
        antialiasing: true
        // 旋转照片交给未旋转的父层统一做 MSAA；圆角遮罩采样只平滑
        // 遮罩自身，不能覆盖子项旋转后的几何边缘。
        layer.enabled: control.showFolderSurface && control.localUris.length > 1
        layer.samples: 4

        Rectangle {
            objectName: "folderInnerPage"

            visible: control.showFolderSurface && !control.folderHasMedia
            x: control.folderPageInset
            y: control.folderPageTop
            width: control.width - control.folderPageInset * 2
            height: control.height - control.folderPageTop - control.folderPageInset
            radius: control.folderPageRadius
            color: control.folderPageColor
            border.width: 1
            border.color: control.folderPageEdgeColor
            z: control.folderHasMedia ? 0 : 4.5
        }

        ThumbnailImageTile {
            id: tile0
            objectName: "thumbnailTile0"

            x: control.isFolder ? control.folderPhotoRect(0).x : 0
            y: control.isFolder ? control.folderPhotoRect(0).y : 0
            width: control.isFolder ? control.folderPhotoRect(0).width : control.width
            height: control.isFolder ? control.folderPhotoRect(0).height : control.height
            rotation: control.isFolder ? control.folderPhotoRotation(0) : 0
            transformOrigin: Item.Center
            visible: control.isFolder
                     ? control.showFolderSurface && control.uriAt(0).length > 0
                     : control.uriAt(0).length > 0
            source: control.uriAt(0)
            cornerRadius: control.isFolder ? control.folderPhotoRadius : control.radius
            decodeWidth: control.isFolder ? control.folderPhotoDecodeWidth
                                          : control.decodeWidth
            decodeHeight: control.isFolder ? control.folderPhotoDecodeHeight
                                           : control.decodeHeight
            showBackdrop: control.isFolder && control.showFolderSurface
            backdropColor: control.folderPhotoBackdrop
            outlineColor: control.folderPhotoOutline
            z: control.isFolder ? 3 : 0

            onFailed: function(source) {
                control.removeUri(source)
            }
        }

        ThumbnailImageTile {
            id: tile1
            objectName: "thumbnailTile1"

            x: control.folderPhotoRect(1).x
            y: control.folderPhotoRect(1).y
            width: control.folderPhotoRect(1).width
            height: control.folderPhotoRect(1).height
            rotation: control.folderPhotoRotation(1)
            transformOrigin: Item.Center
            visible: control.showFolderSurface && control.uriAt(1).length > 0
            source: control.uriAt(1)
            cornerRadius: control.folderPhotoRadius
            decodeWidth: control.folderPhotoDecodeWidth
            decodeHeight: control.folderPhotoDecodeHeight
            showBackdrop: control.showFolderSurface
            backdropColor: control.folderPhotoBackdrop
            outlineColor: control.folderPhotoOutline
            z: 2

            onFailed: function(source) {
                control.removeUri(source)
            }
        }

        ThumbnailImageTile {
            id: tile2
            objectName: "thumbnailTile2"

            x: control.folderPhotoRect(2).x
            y: control.folderPhotoRect(2).y
            width: control.folderPhotoRect(2).width
            height: control.folderPhotoRect(2).height
            rotation: control.folderPhotoRotation(2)
            transformOrigin: Item.Center
            visible: control.showFolderSurface && control.uriAt(2).length > 0
            source: control.uriAt(2)
            cornerRadius: control.folderPhotoRadius
            decodeWidth: control.folderPhotoDecodeWidth
            decodeHeight: control.folderPhotoDecodeHeight
            showBackdrop: control.showFolderSurface
            backdropColor: control.folderPhotoBackdrop
            outlineColor: control.folderPhotoOutline
            z: 1

            onFailed: function(source) {
                control.removeUri(source)
            }
        }

        Shape {
            objectName: "folderBackCover"

            anchors.fill: parent
            visible: control.showFolderSurface
            preferredRendererType: Shape.CurveRenderer
            z: 4

            ShapePath {
                fillColor: control.folderCoverColor
                strokeWidth: 0

                PathSvg {
                    path: control.folderCoverPath()
                }
            }
        }

        Shape {
            objectName: "folderFrontCover"

            anchors.fill: parent
            visible: control.showFolderSurface
            preferredRendererType: Shape.CurveRenderer
            z: 5

            ShapePath {
                fillColor: control.folderCoverColor
                strokeWidth: 0

                PathSvg {
                    path: control.folderCoverPath()
                }
            }

            ShapePath {
                fillColor: "transparent"
                strokeColor: control.folderCoverEdgeColor
                strokeWidth: 1

                PathSvg {
                    path: control.folderCoverOutlinePath()
                }
            }
        }

        Rectangle {
            objectName: "thumbnailFrameOutline"

            anchors.fill: parent
            radius: control.radius
            color: control.theme.surfaceClear
            border.width: control.isFolder || control.imageReady ? 1 : 0
            border.color: control.theme.hairline
            z: 6
        }
    }

    FileIcon {
        id: fallback
        objectName: "thumbnailFallbackIcon"

        width: Math.min(control.iconPixelSize, control.width)
        height: width
        anchors.centerIn: parent
        visible: !control.imageReady
        kind: control.entry ? control.entry.kind : ""
        fileName: control.entry ? control.entry.name : ""
        color: control.theme.textPrimary
        opacity: control.entry && control.entry.kind === "folder" ? 1.0 : 0.6
    }

    // 播放中只加一圈内侧强调色，不遮住画面，也不改变缩略图槽尺寸。
    Rectangle {
        objectName: "playingRing"

        anchors.fill: parent
        anchors.margins: 1
        visible: control.playing
        radius: Math.max(0, control.radius - 1)
        color: control.theme.surfaceClear
        border.width: control.playing ? 2 : 0
        border.color: control.theme.accent
    }

    Rectangle {
        objectName: "videoBadge"

        visible: control.showVideoBadge
        width: control.videoBadgeSize
        height: control.videoBadgeSize
        radius: control.videoBadgeRadius
        anchors.right: parent.right
        anchors.rightMargin: control.videoBadgeMargin
        anchors.bottom: parent.bottom
        anchors.bottomMargin: control.videoBadgeMargin
        color: control.theme.mediaBadgeSoft
        border.width: 1
        border.color: Qt.rgba(control.theme.mediaForeground.r,
                              control.theme.mediaForeground.g,
                              control.theme.mediaForeground.b, 0.72)

        Item {
            width: 8
            height: 10
            anchors.centerIn: parent
            scale: control.videoBadgeSize / 20

            Shape {
                anchors.fill: parent

                ShapePath {
                    fillColor: "transparent"
                    strokeColor: control.theme.mediaForeground
                    strokeWidth: 1.1
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin

                    PathSvg {
                        path: "M1 1 L8 5 L1 9 Z"
                    }
                }
            }
        }
    }
}
