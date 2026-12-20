import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"
import "../core"

// 登录后的固定导航栏：顶部分段滑块把「文件 | 传输」和右侧云下载快捷入口收在同一条轨道里，
// 下方只显示当前分组的入口：
//   文件：我的文件 / 最近保存 / 播放历史 / 已加星标 / 分享 / 回收站
//   传输：上传 / 下载 / 云下载
// 当前分组由 currentIndex 推导，不单独维护，避免侧栏显示传输但内容仍是文件页。
// 设置收进账号行右侧；退出登录在设置页「账号」一节。
//
// 视觉：侧栏底色比内容区低半档，导航项是圆角卡片；选中态用「淡强调色底 +
// 3px 竖条 + 强调色图标」，不铺满饱和色块（与文件列表的选中语言一致）。
// 全侧栏只有账号区上方一条分隔线。
Rectangle {
    id: bar

    property var backend: null
    property int currentIndex: 0
    property Item selectedNavItem: null
    property bool hasNavSelection: false
    /// 设置对话框是否显示：账号行齿轮的点亮状态由窗口可见性决定
    property bool settingsActive: false
    /// 本机传输（下载 + 上传）与云下载未结束任务数；传输分组滑块提示用
    property int localTaskCount: 0
    property int offlineTaskCount: 0
    /// 上传 / 下载各自未结束任务数；传输分组里两个入口的徽标用
    property int uploadTaskCount: 0
    property int downloadTaskCount: 0
    /// 每个分组记住上次停留的页面；首次进入传输打开「上传」，文件打开「我的文件」。
    property int lastFilesPage: pages.files
    property int lastTransferPage: pages.upload

    readonly property int resolvedUploadCount: bar.uploadTaskCount > 0
                                               ? bar.uploadTaskCount
                                               : (bar.backend && bar.backend.uploadActive !== undefined
                                                  ? Math.max(0, bar.backend.uploadActive) : 0)
    readonly property int resolvedDownloadCount: bar.downloadTaskCount > 0
                                                 ? bar.downloadTaskCount
                                                 : (bar.backend && bar.backend.downloadActive !== undefined
                                                    ? Math.max(0, bar.backend.downloadActive) : 0)
    readonly property int resolvedOfflineCount: bar.offlineTaskCount > 0
                                                ? bar.offlineTaskCount
                                                : bar.unfinishedTaskCount()
    readonly property int directionTaskCount: bar.resolvedUploadCount + bar.resolvedDownloadCount
    readonly property int taskCount: Math.max(bar.localTaskCount, bar.directionTaskCount)
                                     + bar.resolvedOfflineCount
    readonly property string taskCountText: bar.taskCount > 99
                                            ? "99+" : String(bar.taskCount)
    readonly property string currentGroup: bar.isTransferPage(bar.currentIndex)
                                           ? "transfer" : "files"

    readonly property var filesEntries: [
        { "page": pages.files, "label": qsTr("我的文件"), "icon": "folder" },
        { "page": pages.recentSaved, "label": qsTr("最近保存"), "icon": "clock" },
        { "page": pages.playbackHistory, "label": qsTr("播放历史"), "icon": "history" },
        { "page": pages.starred, "label": qsTr("已加星标"), "icon": "star" },
        { "page": pages.shares, "label": qsTr("分享"), "icon": "share" },
        { "page": pages.trash, "label": qsTr("回收站"), "icon": "trash" }
    ]
    readonly property var transferEntries: [
        { "page": pages.upload, "label": qsTr("上传"), "icon": "upload" },
        { "page": pages.download, "label": qsTr("下载"), "icon": "download" },
        { "page": pages.cloudDownload, "label": qsTr("云下载"), "icon": "cloud-download" }
    ]

    signal pageRequested(int pageIndex)
    signal newTaskRequested()
    signal settingsRequested()

    KTheme { id: theme }
    PageIndex { id: pages }

    Component.onCompleted: bar.rememberPage(bar.currentIndex)
    onCurrentIndexChanged: bar.rememberPage(bar.currentIndex)

    color: theme.surfaceSheet

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: theme.gapMd
        spacing: theme.gapXs

        // 分组滑块：文件 / 传输 / 云下载共用同一条轨道，视觉上是一个整体。
        Rectangle {
            id: groupSegment

            objectName: "sidebarGroupSwitch"
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: theme.radiusControl
            color: theme.surfaceRaised
            border.width: 1
            border.color: theme.hairline

            Rectangle {
                id: groupSelectionIndicator

                objectName: "sidebarGroupSelectionIndicator"
                readonly property Item targetGroup: bar.currentGroup === "transfer"
                                                   ? transferGroupButton : filesGroupButton
                x: groupRow.x + (targetGroup ? targetGroup.x : 0)
                y: groupRow.y
                width: targetGroup ? targetGroup.width : 0
                height: groupRow.height
                radius: theme.radiusSmall
                color: theme.accentSoft
                visible: targetGroup !== null

                Behavior on x {
                    NumberAnimation {
                        duration: theme.motionFast
                        easing.type: Easing.OutCubic
                    }
                }

                Behavior on width {
                    NumberAnimation {
                        duration: theme.motionFast
                        easing.type: Easing.OutCubic
                    }
                }
            }

            RowLayout {
                id: groupRow

                anchors.fill: parent
                anchors.margins: 2
                spacing: 2

                Button {
                    id: filesGroupButton

                    objectName: "sidebarGroupFiles"
                    readonly property bool selected: bar.currentGroup === "files"

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    checkable: false
                    padding: 0
                    hoverEnabled: true
                    focusPolicy: Qt.StrongFocus
                    text: qsTr("文件")
                    Accessible.name: text
                    onClicked: bar.requestGroup("files")

                    background: Rectangle {
                        radius: theme.radiusSmall
                        color: filesGroupButton.down ? theme.surfacePressed
                             : filesGroupButton.hovered
                               ? (filesGroupButton.selected ? theme.accentGhost
                                                            : theme.surfaceHover)
                             : theme.surfaceClear
                    }

                    contentItem: RowLayout {
                        spacing: 6

                        Item { Layout.fillWidth: true }

                        Label {
                            objectName: "sidebarGroupFilesLabel"
                            Layout.alignment: Qt.AlignVCenter
                            text: filesGroupButton.text
                            color: filesGroupButton.selected ? theme.accent : theme.textSecondary
                            font.pixelSize: theme.fontBody
                            font.weight: filesGroupButton.selected ? Font.DemiBold : Font.Normal
                        }

                        Item { Layout.fillWidth: true }
                    }
                }

                Button {
                    id: transferGroupButton

                    objectName: "sidebarGroupTransfer"
                    readonly property bool selected: bar.currentGroup === "transfer"

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    checkable: false
                    padding: 0
                    hoverEnabled: true
                    focusPolicy: Qt.StrongFocus
                    text: qsTr("传输")
                    Accessible.name: text
                    Accessible.description: bar.taskCount > 0
                                            ? qsTr("%1 个未结束任务").arg(bar.taskCount)
                                            : qsTr("没有未结束任务")
                    onClicked: bar.requestGroup("transfer")

                    background: Rectangle {
                        radius: theme.radiusSmall
                        color: transferGroupButton.down ? theme.surfacePressed
                             : transferGroupButton.hovered
                               ? (transferGroupButton.selected ? theme.accentGhost
                                                               : theme.surfaceHover)
                             : theme.surfaceClear
                    }

                    contentItem: RowLayout {
                        spacing: 5

                        Item { Layout.fillWidth: true }

                        Label {
                            objectName: "sidebarGroupTransferLabel"
                            Layout.alignment: Qt.AlignVCenter
                            text: transferGroupButton.text
                            color: transferGroupButton.selected ? theme.accent : theme.textSecondary
                            font.pixelSize: theme.fontBody
                            font.weight: transferGroupButton.selected ? Font.DemiBold : Font.Normal
                        }

                        // 在文件分组时提示隐藏的传输项里还有未结束任务；
                        // 进入传输分组后改由各入口分别显示。
                        KStatusBadge {
                            objectName: "sidebarGroupTransferBadge"
                            Layout.alignment: Qt.AlignVCenter
                            visible: bar.currentGroup === "files" && bar.taskCount > 0
                            text: bar.taskCountText
                            tone: "accent"
                        }

                        Item { Layout.fillWidth: true }
                    }
                }

                // 云下载是动作入口，用细竖线和分组切换隔开，但仍在同一条轨道里。
                Rectangle {
                    objectName: "sidebarGroupDivider"
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 14
                    color: theme.hairline
                }

                KIconButton {
                    id: cloudDownloadButton

                    objectName: "sidebarCloudDownloadButton"
                    Layout.fillHeight: true
                    Layout.preferredWidth: 32
                    iconName: "cloud-download"
                    iconSize: 16
                    iconOpacity: 0.7
                    Accessible.name: qsTr("云下载")
                    Accessible.description: qsTr("新建云下载任务")
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("新建云下载任务")
                    onClicked: bar.newTaskRequested()
                }
            }
        }

        // 分段滑块与导航列表之间留出呼吸空间：加上布局上下两侧的 gapXs，
        // 实际间距正好是一档 gapMd。
        Item {
            objectName: "sidebarNavTopGap"
            Layout.preferredHeight: theme.gapXs
        }

        Repeater {
            // 显示顺序与 main.qml 的页面索引解耦；page 始终对应实际页面。
            model: bar.currentGroup === "transfer"
                   ? bar.transferEntries : bar.filesEntries

            delegate: Button {
                id: navButton
                required property var modelData

                // Button 的 checkable 会在点击时自行改写 checked，并永久切断与当前页的
                // 绑定；选中态只认 currentIndex，避免连点当前入口后高亮消失。
                readonly property bool navSelected: bar.currentIndex === modelData.page
                readonly property int badgeCount: {
                    if (modelData.page === pages.upload)
                        return bar.resolvedUploadCount
                    if (modelData.page === pages.download)
                        return bar.resolvedDownloadCount
                    if (modelData.page === pages.cloudDownload)
                        return bar.resolvedOfflineCount
                    return 0
                }
                readonly property string badgeObjectName: {
                    if (modelData.page === pages.upload)
                        return "sidebarUploadBadge"
                    if (modelData.page === pages.download)
                        return "sidebarDownloadBadge"
                    if (modelData.page === pages.cloudDownload)
                        return "sidebarCloudDownloadBadge"
                    return ""
                }

                objectName: "sidebarNav_" + modelData.page
                Layout.fillWidth: true
                Layout.preferredHeight: 40
                checkable: false
                padding: 0
                leftPadding: 12
                rightPadding: 12
                Component.onCompleted: bar.updateNavSelection(navButton, navSelected)
                onNavSelectedChanged: bar.updateNavSelection(navButton, navSelected)
                onClicked: bar.pageRequested(modelData.page)

                background: Rectangle {
                    radius: theme.radiusCard
                    color: navButton.hovered ? theme.accentGhost : theme.accentClear

                    // 选中底色单独一层，只过渡透明度；悬停仍即时变色。
                    Rectangle {
                        objectName: "sidebarSelectionSurface"
                        anchors.fill: parent
                        radius: parent.radius
                        color: theme.accentSoft
                        opacity: navButton.navSelected ? 1 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: theme.motionFast
                                easing.type: Easing.OutCubic
                            }
                        }
                    }
                }

                contentItem: RowLayout {
                    spacing: 10

                    NavIcon {
                        implicitWidth: 18
                        implicitHeight: 18
                        name: navButton.modelData.icon
                        color: navButton.navSelected ? theme.accent : theme.textMuted
                        Layout.alignment: Qt.AlignVCenter
                    }

                    ElidedLabel {
                        Layout.fillWidth: true
                        text: navButton.modelData.label
                        font.pixelSize: theme.fontBody
                        font.weight: navButton.navSelected ? Font.DemiBold : Font.Normal
                        color: navButton.navSelected ? theme.textPrimary : theme.textSecondary
                        elide: Text.ElideRight
                    }

                    KStatusBadge {
                        objectName: navButton.badgeObjectName
                        visible: navButton.badgeCount > 0
                        Layout.alignment: Qt.AlignVCenter
                        text: navButton.badgeCount > 99 ? "99+" : String(navButton.badgeCount)
                        tone: "accent"
                    }
                }
            }
        }

        Item { Layout.fillHeight: true }

        AccountCard {
            Layout.fillWidth: true
            account: bar.backend ? String(bar.backend.account) : ""
            displayName: bar.backend ? String(bar.backend.displayName) : ""
            avatarPath: bar.backend ? String(bar.backend.avatarPath) : ""
            // 测试替身只会实现自己用到的属性：缺失时按「没有容量」处理
            quotaUsed: bar.backend && bar.backend.quotaUsed !== undefined
                       ? String(bar.backend.quotaUsed) : ""
            quotaLimit: bar.backend && bar.backend.quotaLimit !== undefined
                        ? String(bar.backend.quotaLimit) : ""
            quotaLoading: bar.backend && bar.backend.quotaLoading === true
            quotaRatio: bar.backend && bar.backend.quotaRatio !== undefined
                        ? bar.backend.quotaRatio : -1
            settingsActive: bar.settingsActive
            onSettingsRequested: bar.settingsRequested()
        }
    }

    // 全侧栏只有一根选中竖条，切页时滑动到新入口。
    Rectangle {
        id: selectionBar

        objectName: "sidebarSelectionBar"
        visible: bar.hasNavSelection && bar.selectedNavItem !== null
        enabled: false
        x: theme.gapMd + 1
        y: bar.selectedNavItem
           ? bar.selectedNavItem.mapToItem(
                 bar, 0, (bar.selectedNavItem.height - height) / 2).y
           : 0
        width: 3
        height: 24
        radius: 1.5
        z: 2
        color: theme.accent

        Behavior on y {
            NumberAnimation {
                duration: theme.motionNormal
                easing.type: Easing.OutCubic
            }
        }
    }

    function unfinishedTaskCount() {
        var tasks = bar.backend && bar.backend.tasks ? bar.backend.tasks : []
        var count = 0
        for (var i = 0; i < tasks.length; ++i) {
            if (tasks[i] && tasks[i].settled !== true)
                count += 1
        }
        return count
    }

    function isTransferPage(page) {
        return page === pages.upload || page === pages.download
                || page === pages.cloudDownload
    }

    function rememberPage(page) {
        if (bar.isTransferPage(page))
            bar.lastTransferPage = page
        else
            bar.lastFilesPage = page
    }

    function requestGroup(group) {
        bar.pageRequested(group === "transfer" ? bar.lastTransferPage
                                               : bar.lastFilesPage)
    }

    function updateNavSelection(item, selected) {
        if (selected) {
            bar.selectedNavItem = item
            bar.hasNavSelection = true
        } else if (bar.selectedNavItem === item) {
            bar.hasNavSelection = false
        }
    }
}
