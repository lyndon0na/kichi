import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// 由 build.rs 的 QmlModule("io.kichi") 生成
import io.kichi 1.0

ApplicationWindow {
    id: root

    title: "kichi"
    // 上次关窗时的尺寸在 Component.onCompleted 里赋一次（见下），这里只放默认值。
    // ⚠ 绝不能写成绑定读 appBackend.windowWidth：cxx-qt 所有属性共用一个 NOTIFY 信号，
    //   任何一次 notify()（包括最大化后 0.5 s 的防抖存盘自己）都会让绑定重新求值，
    //   把已经最大化的窗口按旧尺寸 resize 回去——现象是点最大化后放大一下又缩回
    //   原尺寸、落到屏幕左上角（2026-10-28 用户实机 + kdotool 0.4 s 内复现）。
    width: 1000
    height: 640
    visible: true
    // 窗口底色 = 内容「白纸」色：页头、列表共用一块面，靠侧栏的浅灰区分出外壳
    // 走 KTheme 而不是直接 `palette.base`：运行中切换系统深浅色时，
    // ApplicationWindow 自身的 palette 绑定不一定跟着应用调色板更新，
    // 子项里的 KTheme 会更新（否则会出现卡片已变暗、窗口底色还是浅色）。
    color: appTheme.surface

    // 会话对象：构造时自动恢复 KWallet 里的登录态
    Kichi {
        id: appBackend
    }

    // 文件直链是带签名的临时地址：只在 Rust 侧取一次，信号一到就写剪贴板，
    // 不存属性、不绑定到界面文字。
    ClipboardHelper {
        id: fileLinkClipboard
    }

    Connections {
        target: appBackend

        function onFileLinkReady(id, url) {
            fileLinkClipboard.copyText(url)
        }
    }

    property bool signedIn: appBackend.authState === "signedIn"
    // 退出登录（或令牌失效）后设置对话框不能再留着
    onSignedInChanged: {
        if (!root.signedIn)
            settingsDialog.close()
    }
    /// 当前是否最大化（Wayland 下窗口状态由混成器管，这里跟踪自己的意图）
    property bool isMaximized: false
    /// 缩到托盘后窗口隐藏，这里记住「是托盘收起来的」，不是用户主动关
    property bool hiddenToTray: false
    /// 真的要退出（托盘菜单「退出」/注销托盘后），不缩回托盘
    property bool reallyQuitting: false

    Component.onCompleted: {
        // 记忆的尺寸只在这里赋一次：赋值会替换声明处的默认值，之后 appBackend 再怎么
        // notify 也不会带着窗口尺寸跑（原因见 title 上方注释）
        if (appBackend.windowWidth > 0)
            root.width = appBackend.windowWidth
        if (appBackend.windowHeight > 0)
            root.height = appBackend.windowHeight
        appBackend.warmUp()
        if (appBackend.windowMaximized)
            showMaximized()
        else
            isMaximized = false
    }

    onWidthChanged: saveGeometryTimer.restart()
    onHeightChanged: saveGeometryTimer.restart()
    onVisibilityChanged: function (visibility) {
        if (visibility === Window.Maximized || visibility === Window.FullScreen)
            isMaximized = true
        else if (visibility === Window.Windowed)
            isMaximized = false
        saveGeometryTimer.restart()
    }
    // 重新获得焦点：让本地索引与网盘对一次账（Rust 侧有 60 秒冷却与单飞）
    onActiveChanged: {
        if (root.active && root.signedIn)
            appBackend.onWindowActivated()
    }

    // 拖窗口边缘会连续触发尺寸变化：防抖后再落盘
    Timer {
        id: saveGeometryTimer
        interval: 500
        onTriggered: {
            var w = root.isMaximized ? appBackend.windowWidth : root.width
            var h = root.isMaximized ? appBackend.windowHeight : root.height
            appBackend.saveWindowGeometry(w, h, root.isMaximized)
        }
    }

    onClosing: function (close) {
        // 托盘点「退出」= 真退出，不能又被下面的缩托盘逻辑拦下来
        // （Qt.quit() 同样会触发 onClosing，不特判就会出现
        //  「点了退出图标还在、窗口也点不回来」——2026-10-26 用户实测）
        if (root.reallyQuitting) {
            appBackend.shutdownTray()
            appBackend.shutdownPlayers()
            return
        }
        if (appBackend.closeToTray && appBackend.trayAvailable) {
            close.accepted = false
            saveGeometryTimer.stop()
            // 最大化时保留上一次普通尺寸，别把最大化尺寸当成还原尺寸
            const w = root.isMaximized ? appBackend.windowWidth : root.width
            const h = root.isMaximized ? appBackend.windowHeight : root.height
            appBackend.saveWindowGeometry(w, h, root.isMaximized)
            settingsDialog.close()
            root.hiddenToTray = true
            root.hide()
        } else {
            // 真退出：注销托盘，否则 KDE 面板留下点不动的僵尸图标；
            // 连同正在播放的 mpv / VLC / 内嵌播放一起关（缩托盘时不关，见 ADR 0007）。
            // main.rs 关掉了 quitOnLastWindowClosed（播放窗口是独立顶层窗口），
            // 所以这里必须显式退出，不能指望「最后一个窗口关掉自动结束进程」。
            root.reallyQuitting = true
            appBackend.shutdownTray()
            appBackend.shutdownPlayers()
            Qt.quit()
        }
    }

    // —— 托盘 ——
    // ⚠ 2026-10-26 实测：Qt.labs.platform 的 SystemTrayIcon 在 KDE 平台主题下
    // 会走 KStatusNotifierItem，它要构造 QMenu（QtWidgets），而本应用只有
    // QGuiApplication → qFatal → 启动即 abort。容器一变就崩，连「关掉设置」
    // 的机会都没有。已改用 Rust 侧 ksni（纯 D-Bus），见 cxxqt_object/tray.rs。

    // 托盘事件：用 Connections 而不是 onXxxChanged（后者对 cxx-qt 生成的
    // 信号名推导不可靠，实测会报 "Cannot assign to non-existent property"）
    Connections {
        target: appBackend

        function onChanged() {
            // 显示：托盘点了图标或「显示 kichi」
            if (appBackend.trayShowRequested > 0 && root.lastTrayShow !== appBackend.trayShowRequested) {
                root.lastTrayShow = appBackend.trayShowRequested
                root.restoreFromTray()
            }
            // 退出：托盘「退出」，真退出而不是缩回托盘。
            // 必须先注销托盘，否则 KDE 面板会留下点不动的僵尸图标；
            // 停播要在这里显式做一次，主窗口可能已经缩在托盘里。
            if (appBackend.quitRequested) {
                root.reallyQuitting = true
                appBackend.shutdownTray()
                appBackend.shutdownPlayers()
                Qt.quit()
            }
        }

        // 已占用的条目再点一次：按条目方向切到上传 / 下载页并定位那一行。
        // 第一次下载不发这个信号——不打断用户正在浏览的目录。
        // 窗口最小化 / 在托盘时照常切页，但不主动把窗口弹出来（现状）。
        function onLocateTransfer(sourceId) {
            appBackend.clearStatusMessage()
            const target = root.transferPageForSource(sourceId)
            root.currentPage = target
            const view = target === pageIds.upload ? uploadPage : downloadPage
            view.focusSource(sourceId)
        }

        // 离线任务文件夹的路径与内容已在后台准备好，这时才切页。
        function onTaskFolderReady() {
            root.currentPage = pageIds.files
        }

        // 离线任务产物的父目录已准备好，切到文件页后按产物 id 选中目标。
        function onTaskLocationReady(targetId) {
            root.currentPage = pageIds.files
            filesPage.revealEntryById(targetId)
        }

        function onLibraryFolderReady() {
            root.currentPage = pageIds.files
        }

        // 资料库右键定位：父目录已就绪后切到文件页并选中目标。
        function onLibraryLocationReady(targetId) {
            root.currentPage = pageIds.files
            filesPage.revealEntryById(targetId)
        }
    }

    property int lastTrayShow: 0

    /// 从托盘唤回窗口。窗口本来就在前台时也执行 show/raise，当作「置顶」处理。
    function restoreFromTray() {
        root.hiddenToTray = false
        if (!root.visible)
            root.show()
        root.raise()
        root.requestActivate()
    }

    // 后台线程的结果由主线程抽水投递（cxx-qt 0.10 下不能用 qsignal）
    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: appBackend.pump()
    }

    StackLayout {
        anchors.fill: parent
        currentIndex: root.signedIn ? 1 : 0

        LoginPage {
            backend: appBackend
        }

        RowLayout {
            spacing: 0

            SideBar {
                Layout.preferredWidth: root.width < 760 ? 168 : 208
                Layout.fillHeight: true
                backend: appBackend
                currentIndex: root.currentPage
                localTaskCount: appBackend.downloadActive + appBackend.uploadActive
                uploadTaskCount: appBackend.uploadActive
                downloadTaskCount: appBackend.downloadActive
                offlineTaskCount: cloudDownloadPage.activeCount
                settingsActive: settingsDialog.visible
                onPageRequested: function (index) {
                    root.navigateTo(index)
                }
                onNewTaskRequested: {
                    // 文件页按当前目录落盘；其它页面沿用官方默认下载目录。
                    if (root.currentPage === pageIds.files && appBackend) {
                        const crumbs = appBackend.breadcrumb || []
                        const parts = []
                        for (let i = 0; i < crumbs.length; ++i)
                            parts.push(String(crumbs[i]))
                        const folderPath = parts.length > 0
                                         ? parts.join(" / ") : qsTr("全部文件")
                        cloudDownloadPage.openNewTaskDialog(
                            appBackend.currentDirId, folderPath,
                            appBackend.currentPath())
                    } else {
                        cloudDownloadPage.openNewTaskDialog()
                    }
                }
                onSettingsRequested: root.openSettings()
            }

            // 侧栏与内容之间的细线：两边的底色只差一点点，没有线就看不出边界
            Rectangle {
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                color: appTheme.hairline
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                // 页头两行，和列表同一块底色（页头是内容的一部分，不单独成栏）：
                //   上行 页名 + 搜索框 + 目录操作
                //   下行 面包屑（仅文件页）
                Item {
                    id: titleRow

                    Layout.fillWidth: true
                    // 左边对齐列表行的图标列（行内边距 12），右边对齐「修改时间」的右边缘
                    // （行内边距 12；滚动条悬浮在这段留白里，不占布局）——页头和列表
                    // 共用两条竖轴，换页时内容不会横向错开
                    Layout.leftMargin: metrics.pageMargin
                    Layout.rightMargin: metrics.pageMargin
                    Layout.topMargin: 10
                    Layout.preferredHeight: 38

                    Label {
                        id: pageTitleLabel

                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.pageTitle()
                        opacity: 1
                        transform: Translate {
                            id: pageTitleShift
                            y: 0
                        }
                        // 一级标题：18px Bold，和正文（13）拉开层级
                        font.pixelSize: appTheme.fontTitle
                        font.weight: Font.Bold
                        color: appTheme.textPrimary
                    }

                    ShareHeaderControls {
                        id: shareHeaderControls

                        visible: root.currentPage === pageIds.shares
                        anchors.left: pageTitleLabel.right
                        anchors.leftMargin: appTheme.gapSm
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        target: sharesPage
                    }

                    TransferHeaderControls {
                        visible: root.currentPage === pageIds.upload
                                 || root.currentPage === pageIds.download
                        anchors.left: pageTitleLabel.right
                        anchors.leftMargin: appTheme.gapSm
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        target: root.currentPage === pageIds.upload ? uploadPage : downloadPage
                    }

                    TaskHeaderControls {
                        visible: root.currentPage === pageIds.cloudDownload
                        anchors.left: pageTitleLabel.right
                        anchors.leftMargin: appTheme.gapSm
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        target: cloudDownloadPage
                    }

                    TrashHeaderControls {
                        visible: root.currentPage === pageIds.trash
                        anchors.left: pageTitleLabel.right
                        anchors.leftMargin: appTheme.gapSm
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        target: trashPage
                    }

                    LibraryHeaderControls {
                        id: libraryHeaderControls

                        visible: pageIds.libraryPages.indexOf(root.currentPage) >= 0
                        target: root.currentPage === pageIds.recentSaved
                                ? recentSavedPage
                                : root.currentPage === pageIds.playbackHistory
                                  ? playbackHistoryPage : starredPage
                        anchors.left: pageTitleLabel.right
                        anchors.leftMargin: appTheme.gapSm
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    FilesPageSearchBar {
                        id: searchBar

                        visible: root.currentPage === pageIds.files
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        // 真正居中，同时按左右标题 / 操作区的剩余空间收窄，避免重叠。
                        width: {
                            const center = titleRow.width / 2
                            const leftEdge = pageTitleLabel.x + pageTitleLabel.width
                                            + appTheme.gapMd
                            const rightEdge = filesHeaderActions.x - appTheme.gapMd
                            const available = 2 * Math.min(center - leftEdge,
                                                           rightEdge - center)
                            return Math.max(160, Math.min(420, available))
                        }
                        backend: appBackend
                    }

                    // 目录操作带文字；刷新固定排在最后。
                    FilesPageHeaderActions {
                        id: filesHeaderActions

                        visible: root.currentPage === pageIds.files
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        backend: appBackend
                        target: filesPage
                        newTaskTarget: cloudDownloadPage
                    }
                }

                // —— 下行：面包屑 ——
                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: metrics.pageMargin
                    Layout.rightMargin: metrics.pageMargin
                    Layout.topMargin: metrics.pageMargin
                    // 下边距交给内容自己的 topMargin（同样是 pageMargin）：
                    // 面包屑到表头的距离 = 页名到面包屑的距离
                    Layout.bottomMargin: 0
                    Layout.preferredHeight: 30
                    visible: root.currentPage === pageIds.files
                    spacing: 4

                    // 面包屑：上一级 + 各级目录，可点着往回跳。
                    // 独占一行，宽度全归自己；放不下时由 plan 决定显示哪几级，
                    // clip 兜底，只会截断末尾，不会盖住旁边。
                    Item {
                        id: crumbBar

                        // 目录面包屑只属于文件页
                        visible: root.currentPage === pageIds.files
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        // 不写 Layout.fillHeight：布局里的 fillHeight 子项会把整行撑到
                        // 占满剩余高度（实测页头涨成 900px、列表被挤到底部）。
                        // 内容本来就靠 verticalCenter 居中，不需要它。
                        Layout.preferredHeight: 30
                        clip: true

                        // 字号比页名（18）小两级，和正文同档：面包屑是路径，
                        // 不该和页标题一样重
                        readonly property int crumbPixelSize: 13
                        // 一级目录名最多占多宽；超过就中间截断（名字末尾常是版本号，
                        // 掐中间留得住「漫威合集...PTer」）
                        readonly property int nameMaxWidth: 220
                        // 「›」+ 间距，估算每一级额外的固定开销
                        readonly property int separatorWidth: 13
                        // 「...」标记占的宽度（含前面的「›」）
                        readonly property int ellipsisWidth: 23
                        // 中间某一级读不全会截断时，最少留给它这么宽
                        // （约五个汉字：够认出是哪一层）
                        readonly property int minCrumbWidth: 76
                        // 量文字宽度：当前级是 DemiBold，宽度和普通级不一样，得分开量。
                        // 用 FontMetrics 的纯测宽函数，不在 plan 绑定里改 TextMetrics.text；
                        // 后者会让 plan 读到自己在计算过程中改写的依赖，触发绑定循环。
                        FontMetrics {
                            id: normalMetrics
                            font.pixelSize: crumbBar.crumbPixelSize
                        }

                        FontMetrics {
                            id: boldMetrics
                            font.pixelSize: crumbBar.crumbPixelSize
                            font.weight: Font.DemiBold
                        }

                        function crumbWidth(text, bold) {
                            var m = bold ? boldMetrics : normalMetrics
                            return Math.min(crumbBar.nameMaxWidth, m.advanceWidth(text))
                        }

                        // 要显示哪几级 + 每一级给多宽：{ i: 目录下标（-1 = 省略号）, w: 宽度 }。
                        //
                        // 为什么要自己算，不交给布局压缩：QtQuick 布局在宽度不够时，
                        // 是让「每一级」按各自的收缩余地等比变窄——四级目录平摊下来
                        // 「全部文件」会被截成「全...件」、「Movie」只剩「M...e」，
                        // 屏幕上全是碎片，一个名字也读不出来。
                        //
                        // 现在的规则：
                        // 1. 当前目录优先占满（最多 nameMaxWidth）；
                        // 2. 第一级永远显示（「全部文件」）；
                        // 3. 中间几级从最靠近当前的那级往回带：整级放得下就整级显示，
                        //    只差一点就截断到剩余宽度（≥ minCrumbWidth），再早的折掉；
                        // 4. 有级别被折掉时，第一级后面补一个「...」。
                        // 名字因此只有「完整」和「整段截断」两种，不会碎成几个字。
                        readonly property var plan: {
                            var names = root.crumbs
                            var n = names.length
                            if (n === 0)
                                return []
                            if (n === 1)
                                return [{ i: 0, w: crumbBar.crumbWidth(names[0], true) }]

                            var sep = crumbBar.separatorWidth
                            var widths = []
                            for (let i = 0; i < n; ++i)
                                widths.push(crumbBar.crumbWidth(names[i], i === n - 1))

                            // 当前级优先占位；容器窄到连它都放不下时也让它让一点，
                            // 免得名字被截在容器外面
                            var currentWidth = widths[n - 1]
                            var avail = crumbBar.width - upButton.width - sep
                                    - widths[0] - sep
                            if (currentWidth > avail)
                                currentWidth = Math.max(120, avail)
                            avail -= currentWidth

                            var items = [{ i: 0, w: widths[0] }]
                            var middle = []
                            for (let j = n - 2; j >= 1; --j) {
                                // 更早的层级还没显示时，中间要留「...」的位置
                                const reserve = (j > 1 ? crumbBar.ellipsisWidth : 0) + sep
                                const room = avail - reserve
                                if (room >= widths[j]) {
                                    middle.unshift({ i: j, w: widths[j] })
                                    avail -= widths[j] + sep
                                } else if (room >= crumbBar.minCrumbWidth) {
                                    middle.unshift({ i: j, w: room })
                                    break
                                } else {
                                    break
                                }
                            }

                            // 中间有级别被折掉：第一级后面标「...」
                            var firstShownMiddle = middle.length > 0 ? middle[0].i : n - 1
                            if (firstShownMiddle > 1)
                                items.push({ i: -1, w: crumbBar.ellipsisWidth })
                            items = items.concat(middle)
                            items.push({ i: n - 1, w: currentWidth })
                            return items
                        }

                        RowLayout {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            // 「›」两侧各留 4px：贴住名字会读成一个字
                            spacing: 4

                            KIconButton {
                                id: upButton

                                iconName: "arrow-up"
                                iconSize: 14
                                iconOpacity: 0.65
                                enabled: root.crumbs.length > 1
                                onClicked: filesPage.goUp()
                            }

                            Repeater {
                                model: crumbBar.plan

                                delegate: RowLayout {
                                    id: crumb

                                    // 目录下标；-1 是省略号
                                    readonly property int crumbIndex: modelData.i
                                    readonly property bool ellipsis: crumbIndex < 0
                                    readonly property bool current: crumbIndex === root.crumbs.length - 1

                                    spacing: 4

                                    Label {
                                        text: "›"
                                        visible: index > 0
                                        font.pixelSize: crumbBar.crumbPixelSize
                                        color: palette.placeholderText
                                    }

                                    // 省略号：表示中间还有目录，不响应点击
                                    Label {
                                        visible: crumb.ellipsis
                                        text: "..."
                                        font.pixelSize: crumbBar.crumbPixelSize
                                        color: palette.placeholderText
                                    }

                                    ElidedLabel {
                                        id: crumbName
                                        objectName: "crumbNameText"

                                        visible: !crumb.ellipsis
                                        text: crumb.ellipsis ? "" : root.crumbs[crumb.crumbIndex]
                                        font.pixelSize: crumbBar.crumbPixelSize
                                        // 当前目录半粗 + 正文色，前几级普通字重 + 弱化色：
                                        // 整行不跟页名抢，又看得出哪一级是「现在这里」
                                        font.weight: crumb.current
                                                     ? Font.DemiBold : Font.Normal
                                        color: crumb.current
                                               ? palette.text
                                               : Qt.rgba(palette.text.r, palette.text.g,
                                                         palette.text.b, 0.7)
                                        elide: Text.ElideMiddle
                                        // 宽度由 plan 算好，不再交给布局压缩：
                                        // 布局压缩会按比例切短名字（见 plan 处的说明）
                                        Layout.preferredWidth: crumb.ellipsis ? 0 : modelData.w
                                        externallyHovered: crumbMouse.containsMouse

                                        MouseArea {
                                            id: crumbMouse
                                            anchors.fill: parent
                                            enabled: !crumb.current
                                            hoverEnabled: true
                                            cursorShape: enabled ? Qt.PointingHandCursor
                                                                 : Qt.ArrowCursor
                                            onClicked: filesPage.goCrumb(crumb.crumbIndex)
                                        }

                                        // 内部拖拽落到面包屑：目标 id 取并列的
                                        // breadcrumbIds，名字只用于底栏文案。
                                        DropArea {
                                            objectName: "crumbDropArea"
                                            anchors.fill: parent
                                            anchors.margins: -4
                                            keys: filesPage.internalDrag
                                                  ? [filesPage.internalDrag.mimeType] : []
                                            enabled: !crumb.ellipsis
                                                     && root.currentPage === pageIds.files
                                                     && filesPage.internalDrag.enabled
                                            onEntered: function (drag) {
                                                drag.accepted = filesPage.internalDrag
                                                        .hoverCrumb(crumb.crumbIndex)
                                            }
                                            onExited: filesPage.internalDrag.clearHover()
                                            onDropped: function (drop) {
                                                filesPage.internalDrag.dropOnCrumb(
                                                    crumb.crumbIndex,
                                                    drop.getDataAsString(
                                                        filesPage.internalDrag.mimeType))
                                            }
                                        }

                                        // 悬停高亮：面包屑各级共用一个强调底 + 描边。
                                        Rectangle {
                                            objectName: "crumbDropHighlight"
                                            anchors.fill: parent
                                            anchors.margins: -4
                                            radius: appTheme.radiusSmall
                                            color: appTheme.accentSoft
                                            border.width: 2
                                            border.color: appTheme.accent
                                            visible: !crumb.ellipsis
                                                     && filesPage.internalDrag
                                                        .isHoveredCrumb(
                                                            crumb.crumbIndex)
                                            z: -1
                                        }
                                    }

                                    // 加载中转圈：只跟在当前目录名后面
                                    BusyIndicator {
                                        visible: crumb.current
                                                 && (appBackend.filesLoading
                                                     || appBackend.filesRefreshing)
                                        running: visible
                                        Layout.preferredWidth: 18
                                        Layout.preferredHeight: 18
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                }
                            }

                        }
                    }

                    // 文件页常驻的筛选入口：搜索状态行里的那个只在搜索时出现，
                    // 这一处在浏览目录时也能先把条件设好，下次搜索直接用。
                    SearchFilterButton {
                        id: pageFilterButton

                        Layout.alignment: Qt.AlignVCenter
                        // 搜索时状态行已经有一个，避免同屏出现两个一模一样的按钮
                        visible: !filesPage.searching
                        backend: appBackend
                        onFilterChanged: searchBar.rerunAfterFilterChange()
                    }
                }

                // 内容区：与页头同一块底色（窗口色就是 palette.base），中间不画分隔线
                StackLayout {
                    id: contentStack

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: root.currentPage
                    opacity: 1

                    FilesPage {
                        id: filesPage
                        backend: appBackend
                        windowVisible: root.visible
                        playMenuEnabled: root.currentPage === pageIds.files
                                         || pageIds.transferPages.indexOf(root.currentPage) >= 0
                        // 筛选变化后复用搜索框的同一条防抖重跑当前关键词
                        onSearchFilterChanged: searchBar.rerunAfterFilterChange()
                    }

                    SharesPage {
                        id: sharesPage
                        backend: appBackend
                        active: root.currentPage === pageIds.shares
                    }

                    TransfersPage {
                        id: uploadPage
                        backend: appBackend
                        direction: "upload"
                        active: root.currentPage === pageIds.upload
                        viewportWidth: root.width
                    }

                    TrashPage {
                        id: trashPage
                        backend: appBackend
                    }

                    RecentSavedPage {
                        id: recentSavedPage
                        backend: appBackend
                        active: root.currentPage === pageIds.recentSaved
                    }

                    PlaybackHistoryPage {
                        id: playbackHistoryPage
                        backend: appBackend
                        active: root.currentPage === pageIds.playbackHistory
                    }

                    StarredPage {
                        id: starredPage
                        backend: appBackend
                        active: root.currentPage === pageIds.starred
                    }

                    TransfersPage {
                        id: downloadPage
                        backend: appBackend
                        direction: "download"
                        active: root.currentPage === pageIds.download
                        viewportWidth: root.width
                    }

                    TasksPage {
                        id: cloudDownloadPage
                        backend: appBackend
                        active: root.currentPage === pageIds.cloudDownload
                        onOpenFolderRequested: function (fileId) {
                            appBackend.openTaskFolder(fileId)
                        }
                        onRevealLocationRequested: function (fileId) {
                            appBackend.revealTaskEntry(fileId)
                        }
                        onPlayRequested: function (fileId, position) {
                            filesPage.preparePlayMenu(position)
                            appBackend.requestTaskPlay(fileId)
                        }
                    }
                }
            }
        }
    }

    // 播放错误 / 回退提示条：加载中的条目在当前列表里由缩略图内联显示，
    // 条目不再可见（切目录 / 退出搜索 / 换标签页）或离开对应页面时，这里接管取消入口。
    // 底部居中浮动，只占自身尺寸（踩坑第 6 / 18 条）。
    // ApplicationWindow 的 contentItem 已经把 footer 的高度扣掉，
    // 所以贴 parent.bottom 就已经在底栏之上。
    PlayToast {
        id: playToast
        backend: appBackend
        inlineLoading: {
            if (root.currentPage === pageIds.files)
                return filesPage.showsInlinePlayLoading
            if (root.currentPage === pageIds.cloudDownload)
                return cloudDownloadPage.showsInlinePlayLoading
            if (root.currentPage === pageIds.recentSaved)
                return recentSavedPage.showsInlinePlayLoading
            if (root.currentPage === pageIds.playbackHistory)
                return playbackHistoryPage.showsInlinePlayLoading
            if (root.currentPage === pageIds.starred)
                return starredPage.showsInlinePlayLoading
            return false
        }
    }

    // 内嵌播放：独立的顶层播放窗口，Ready 后由 embedActive 拉起；
    // 主窗口照常可以浏览文件。关闭 / 播完自动收起（见 PlaybackWindow.qml）。
    PlaybackWindow {
        id: playbackWindow
        backend: appBackend
    }

    // 底栏：左侧单槽消息 + 右侧当前页面的数量摘要。消息默认显示当前页面 /
    // 目录上下文，进度、错误和需要留意的结果临时覆盖它，结束后自动回到上下文。
    // 容量在侧栏账号区（AccountCard.qml / QuotaIndicator.qml）。
    // 登录页只在本就有错误时出现。
    footer: Item {
        id: statusBar

        readonly property int barHeight: 32
        readonly property string message: appBackend.statusMessage
        readonly property string shownText: message.length > 0
                                             ? message : root.pageContextText()
        readonly property bool taskNavigationLoading: appBackend !== null
                && String(appBackend.taskFolderLoadingId || "").length > 0
        readonly property bool indexBuilding: appBackend !== null
                && appBackend.indexBuilding === true
        // 右侧数量摘要的宽度上限：太长时截断，不把左侧上下文挤没
        readonly property real countWidth: Math.min(statusBarCount.implicitWidth, 220)
        // 状态文字允许占用的最大宽度：扣掉页边距、其它底栏控件与间距。
        // 建库时进度条 / 取消紧跟在文字右边，剩余空间由 spacer 吃掉，
        // 文字过长就在这个上限内截断。
        readonly property real textMaxWidth: Math.max(
            0,
            width
            - metrics.pageMargin * 2
            - appTheme.gapSm * 4
            - (taskNavigationLoading ? 14 : 0)
            - (indexBuilding ? statusBarIndexBuild.implicitWidth : 0)
            - statusBar.countWidth)

        implicitHeight: visible ? barHeight : 0
        visible: (root.signedIn || message.length > 0)

        Rectangle {
            anchors.fill: parent
            color: appTheme.surfaceRaised
        }

        // 顶部细线：与内容自然过渡，不用硬边框
        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            implicitHeight: 1
            color: appTheme.hairline
        }

        // 磁链秒传进度：顶边细线按完成比例推进，结束后由后端归零隐藏。
        Rectangle {
            objectName: "statusBarSaveProgress"
            anchors.top: parent.top
            anchors.left: parent.left
            height: 2
            visible: appBackend !== null && appBackend.magnetSaving === true
            width: parent.width * (appBackend !== null
                                   ? Math.max(0, Math.min(1, appBackend.magnetSaveProgress))
                                   : 0)
            color: appTheme.accent
            Behavior on width {
                NumberAnimation { duration: appTheme.motionFast }
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: metrics.pageMargin
            anchors.rightMargin: metrics.pageMargin
            spacing: appTheme.gapSm

            BusyIndicator {
                objectName: "statusBarLoadingSpinner"
                Layout.preferredWidth: 14
                Layout.preferredHeight: 14
                Layout.alignment: Qt.AlignVCenter
                visible: statusBar.taskNavigationLoading
                running: visible
            }

            ElidedLabel {
                objectName: "statusBarLabel"
                // 不用 fillWidth：文字按自身宽度排，进度条 / 取消才能紧跟其后
                Layout.fillWidth: false
                Layout.preferredWidth: Math.min(implicitWidth, statusBar.textMaxWidth)
                Layout.fillHeight: true
                text: statusBar.shownText
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
                color: statusBar.message.length > 0 ? appTheme.textSecondary : appTheme.textMuted
                font.pixelSize: appTheme.fontMeta
            }

            // 本地索引全量建库：不确定进度 + 取消，紧挨着状态文字
            IndexBuildStatus {
                id: statusBarIndexBuild
                objectName: "statusBarIndexBuild"
                backend: appBackend
                Layout.alignment: Qt.AlignVCenter
            }

            // 文字不再撑满整行，剩下的宽度由这里吃掉
            Item {
                Layout.fillWidth: true
            }

            // 右侧数量摘要：和左侧上下文互补，页面切换时始终有内容
            ElidedLabel {
                id: statusBarCount
                objectName: "statusBarCount"
                Layout.alignment: Qt.AlignVCenter
                Layout.maximumWidth: 220
                visible: text.length > 0
                text: root.pageCountText()
                color: appTheme.textMuted
                font.pixelSize: appTheme.fontMeta
                elide: Text.ElideRight
            }
        }
    }

    // 设置是应用内模态浮层，不占页面栈；Ctrl+, 与侧栏齿轮都走 openSettings()
    SettingsDialog {
        id: settingsDialog
        backend: appBackend
        onSignOutRequested: signOutDialog.open()
    }

    SignOutDialog {
        id: signOutDialog
        onConfirmed: {
            settingsDialog.close()
            appBackend.signOut()
        }
    }

    property int currentPage: pageIds.files

    onCurrentPageChanged: pageTransition.restart()

    ParallelAnimation {
        id: pageTransition

        NumberAnimation {
            target: contentStack
            property: "opacity"
            from: 0
            to: 1
            duration: appTheme.motionNormal
            easing.type: Easing.OutCubic
        }

        NumberAnimation {
            target: pageTitleLabel
            property: "opacity"
            from: 0
            to: 1
            duration: appTheme.motionNormal
            easing.type: Easing.OutCubic
        }

        NumberAnimation {
            target: pageTitleShift
            property: "y"
            from: appTheme.motionPageLift
            to: 0
            duration: appTheme.motionNormal
            easing.type: Easing.OutCubic
        }
    }

    Shortcut {
        sequence: "Ctrl+,"
        enabled: root.signedIn
        onActivated: root.openSettings()
    }

    /// 面包屑的各级目录名。模板里的 model / 长度 / 折叠判断都从这里取，
    // 保证三者永远是同一份数据（分开读后端时，改一处容易忘另一处）
    readonly property var crumbs: appBackend ? appBackend.breadcrumb : []
    /// 与 crumbs 下标一一对应的目录 id（根目录为空串）：拖到面包屑时用它定位目标
    readonly property var crumbIds: appBackend ? appBackend.breadcrumbIds : []

    // 页面级尺寸常量（滚动条悬浮宽度 / 页边距），与各页共用同一套数字
    UiMetrics {
        id: metrics
    }

    PageIndex {
        id: pageIds
    }

    // 全局视觉令牌（圆角 / 间距 / 字号 / 表面色）
    KTheme {
        id: appTheme
    }

    function pageTitle() {
        if (root.currentPage === pageIds.shares)
            return qsTr("分享")
        if (root.currentPage === pageIds.upload)
            return qsTr("上传")
        if (root.currentPage === pageIds.download)
            return qsTr("下载")
        if (root.currentPage === pageIds.cloudDownload)
            return qsTr("云下载")
        if (root.currentPage === pageIds.trash)
            return qsTr("回收站")
        if (root.currentPage === pageIds.recentSaved)
            return qsTr("最近保存")
        if (root.currentPage === pageIds.playbackHistory)
            return qsTr("播放历史")
        if (root.currentPage === pageIds.starred)
            return qsTr("已加星标")
        return qsTr("我的文件")
    }

    function navigateTo(pageIndex) {
        // 秒传在后台跑时保留进度文案，切页不能把「正在保存 x/y」清掉。
        if (root.currentPage !== pageIndex && !(appBackend !== null && appBackend.magnetSaving))
            appBackend.clearStatusMessage()
        root.currentPage = pageIndex
    }

    /// 传输条目再一次被点击定位时，按记录方向选择上传页或下载页。
    function transferPageForSource(sourceId) {
        const source = Array.from(appBackend ? appBackend.transfers || [] : [])
        const target = String(sourceId || "")
        for (let i = 0; i < source.length; ++i) {
            const row = source[i]
            if (!row || row.state === "notice")
                continue
            if (String(row.sourceId || "") !== target)
                continue
            return row.direction === "upload" ? pageIds.upload : pageIds.download
        }
        return pageIds.download
    }

    /// 设置对话框：已打开时保持原样，不重建，保留上次停留的分组。
    function openSettings() {
        if (!root.signedIn)
            return
        if (!settingsDialog.opened)
            settingsDialog.open()
    }

    /// 底栏无提醒时显示的上下文。读取的是各页已经维护的加载态与计数，
    /// 不另起网络请求，也不把常规刷新写进 statusMessage。
    /// 底栏左侧：当前页面 / 目录的上下文；数量摘要拆到 pageCountText。
    function pageContextText() {
        if (!appBackend)
            return ""
        if (root.currentPage === pageIds.files) {
            if (appBackend.searchActive) {
                if (!appBackend.searchSettled) {
                    // 本地索引没有「已扫多少条」的进度，别借用网络扫描的文案
                    if (appBackend.searchSource === "index")
                        return qsTr("正在本地索引里搜索…")
                    return qsTr("全盘搜索并建立索引")
                }
                return qsTr("搜索「%1」").arg(appBackend.searchQuery)
            }
            const folder = root.crumbs.length > 0
                    ? root.crumbs[root.crumbs.length - 1] : qsTr("全部文件")
            if (appBackend.filesLoading)
                return qsTr("正在读取「%1」…").arg(folder)
            return folder
        }
        if (root.currentPage === pageIds.shares)
            return qsTr("分享")
        if (root.currentPage === pageIds.upload)
            return qsTr("上传")
        if (root.currentPage === pageIds.download)
            return qsTr("下载")
        if (root.currentPage === pageIds.cloudDownload)
            return qsTr("云下载")
        if (root.currentPage === pageIds.trash)
            return qsTr("回收站")
        if (pageIds.libraryPages.indexOf(root.currentPage) >= 0)
            return root.pageTitle()
        return ""
    }

    /// 底栏右侧：当前页面的数量 / 进度摘要；没有可显示的内容时返回空串。
    function pageCountText() {
        if (!appBackend)
            return ""
        if (root.currentPage === pageIds.files) {
            if (appBackend.searchActive) {
                if (!appBackend.searchSettled) {
                    if (appBackend.searchSource === "index")
                        return ""
                    return qsTr("已扫 %1 条，命中 %2 条")
                            .arg(appBackend.searchScanned)
                            .arg(appBackend.searchHits)
                }
                return qsTr("命中 %1 条").arg(appBackend.searchHits)
            }
            if (appBackend.filesLoading)
                return ""
            // 有筛选时底栏报的是「看得见的条目数」，和列表一致
            const visibleFiles = appBackend.filteredFiles !== undefined
                               ? appBackend.filteredFiles : appBackend.files
            const shown = Array.from(visibleFiles).length
            if (appBackend.filesRefreshing)
                return qsTr("共 %1 项 · 正在刷新…").arg(shown)
            return qsTr("共 %1 项").arg(shown)
        }
        if (root.currentPage === pageIds.shares) {
            if (appBackend.sharesLoading)
                return qsTr("正在读取…")
            return qsTr("共 %1 条").arg(Array.from(appBackend.shares).length)
        }
        if (root.currentPage === pageIds.upload || root.currentPage === pageIds.download) {
            const view = root.currentPage === pageIds.upload ? uploadPage : downloadPage
            const active = view.activeCount
            const queued = view.queuedCount
            const paused = view.pausedCount
            if (active + queued + paused === 0)
                return qsTr("暂无进行中的%1任务").arg(view.directionLabel)
            return view.statusText
        }
        if (root.currentPage === pageIds.cloudDownload) {
            if (cloudDownloadPage.tasksLoading)
                return qsTr("正在读取…")
            const count = Array.from(appBackend.tasks).length
            const active = cloudDownloadPage.activeCount
            if (active > 0) {
                return qsTr("共 %1 条，%2 条进行中")
                        .arg(count)
                        .arg(active)
            }
            return qsTr("共 %1 条").arg(count)
        }
        if (root.currentPage === pageIds.trash) {
            if (appBackend.trashLoading
                    || (!appBackend.trashLoaded && appBackend.trashError === ""))
                return qsTr("正在读取…")
            if (!appBackend.trashLoaded && appBackend.trashError !== "")
                return qsTr("读取失败")
            return qsTr("共 %1 项").arg(Array.from(appBackend.trashFiles).length)
        }
        if (pageIds.libraryPages.indexOf(root.currentPage) >= 0) {
            if (appBackend.libraryLoading)
                return qsTr("正在读取…")
            if (appBackend.libraryError !== "")
                return qsTr("读取失败")
            if (appBackend.libraryKind === "recent-saved" && root.currentPage === pageIds.recentSaved
                    || appBackend.libraryKind === "playback-history"
                       && root.currentPage === pageIds.playbackHistory
                    || appBackend.libraryKind === "starred" && root.currentPage === pageIds.starred) {
                return qsTr("共 %1 项").arg(Array.from(appBackend.libraryRows).length)
            }
            return ""
        }
        return ""
    }
}
