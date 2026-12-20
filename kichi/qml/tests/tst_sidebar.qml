import QtQuick
import QtTest
import "../shell"
import "../core"

// 侧栏：顶部分组滑块 + 分组内导航；显示顺序与页面索引解耦。
TestCase {
    name: "SideBar"
    when: windowShown
    width: 320
    height: 700

    PageIndex { id: pages }

    Component {
        id: sidebarComponent

        SideBar {
            backend: testBackend
            width: 208
            height: 680
        }
    }

    QtObject {
        id: testBackend

        property string account: "tester"
        property string displayName: "Tester"
        property string avatarPath: ""
    }

    property var sidebar: null

    SignalSpy {
        id: pageSpy
        signalName: "pageRequested"
    }

    SignalSpy {
        id: newTaskSpy
        signalName: "newTaskRequested"
    }

    SignalSpy {
        id: settingsSpy
        signalName: "settingsRequested"
    }

    Connections {
        target: sidebar

        function onPageRequested(pageIndex) {
            sidebar.currentIndex = pageIndex
        }
    }

    function init() {
        sidebar = sidebarComponent.createObject(parent, {
            backend: testBackend,
            currentIndex: pages.files,
            visible: true
        })
        verify(sidebar !== null, "SideBar 创建失败")
        pageSpy.target = sidebar
        newTaskSpy.target = sidebar
        settingsSpy.target = sidebar
        wait(50)
    }

    function cleanup() {
        pageSpy.target = null
        newTaskSpy.target = null
        settingsSpy.target = null
        if (sidebar)
            sidebar.destroy()
        sidebar = null
    }

    function navItem(page) {
        return findChild(sidebar, "sidebarNav_" + page)
    }

    function filesGroupButton() {
        return findChild(sidebar, "sidebarGroupFiles")
    }

    function transferGroupButton() {
        return findChild(sidebar, "sidebarGroupTransfer")
    }

    function test_files_group_order_and_page_mapping() {
        // 文件分组：我的文件 / 最近保存 / 播放历史 / 已加星标 / 分享 / 回收站
        const expectedPages = [
            pages.files, pages.recentSaved, pages.playbackHistory,
            pages.starred, pages.shares, pages.trash
        ]
        compare(sidebar.currentGroup, "files")
        let previousY = -1

        for (let i = 0; i < expectedPages.length; ++i) {
            const page = expectedPages[i]
            const item = navItem(page)
            verify(item !== null, "缺少页面 " + page + " 的侧栏入口")
            compare(item.checkable, false, "导航按钮不能自行切换勾选")

            const y = item.mapToItem(sidebar, 0, 0).y
            verify(y > previousY, "页面 " + page + " 的侧栏顺序不正确")
            previousY = y

            pageSpy.clear()
            item.clicked()
            compare(pageSpy.count, 1)
            compare(pageSpy.signalArguments[0][0], page)
            wait(0)
        }
    }

    function test_transfer_group_order_and_page_mapping() {
        sidebar.currentIndex = pages.upload
        wait(50)
        compare(sidebar.currentGroup, "transfer")

        // 传输分组：上传 / 下载 / 云下载
        const expectedPages = [pages.upload, pages.download, pages.cloudDownload]
        let previousY = -1

        for (let i = 0; i < expectedPages.length; ++i) {
            const page = expectedPages[i]
            const item = navItem(page)
            verify(item !== null, "缺少页面 " + page + " 的传输入口")
            compare(item.checkable, false, "导航按钮不能自行切换勾选")

            const y = item.mapToItem(sidebar, 0, 0).y
            verify(y > previousY, "页面 " + page + " 的侧栏顺序不正确")
            previousY = y

            pageSpy.clear()
            item.clicked()
            compare(pageSpy.count, 1)
            compare(pageSpy.signalArguments[0][0], page)
            wait(0)
        }
    }

    function test_group_labels_and_selection_indicator() {
        const filesTab = filesGroupButton()
        const transferTab = transferGroupButton()
        const indicator = findChild(sidebar, "sidebarGroupSelectionIndicator")
        verify(filesTab !== null && transferTab !== null, "缺少分组滑块按钮")
        verify(indicator !== null, "缺少分组滑块指示器")
        compare(filesTab.text, "文件")
        compare(transferTab.text, "传输")
        compare(filesTab.checkable, false)
        compare(transferTab.checkable, false)

        sidebar.currentIndex = pages.files
        tryCompare(sidebar, "currentGroup", "files")
        tryVerify(function () {
            return Math.abs(indicator.x
                            - filesTab.mapToItem(indicator.parent, 0, 0).x) <= 0.5
                   && Math.abs(indicator.width - filesTab.width) <= 0.5
        }, 1000, "选中指示器没有跟住文件分组")

        sidebar.currentIndex = pages.download
        tryCompare(sidebar, "currentGroup", "transfer")
        tryVerify(function () {
            return Math.abs(indicator.x
                            - transferTab.mapToItem(indicator.parent, 0, 0).x) <= 0.5
                   && Math.abs(indicator.width - transferTab.width) <= 0.5
        }, 1000, "选中指示器没有跟住传输分组")
    }

    function test_cloud_download_shortcut_right_of_group_switch() {
        const groupSwitch = findChild(sidebar, "sidebarGroupSwitch")
        const cloudButton = findChild(sidebar, "sidebarCloudDownloadButton")
        verify(groupSwitch !== null && cloudButton !== null,
               "缺少分组滑块或云下载快捷按钮")

        const transferTab = transferGroupButton()
        const divider = findChild(sidebar, "sidebarGroupDivider")
        verify(divider !== null, "传输与云下载之间缺少分隔线")
        const switchWidth = groupSwitch.width
        const buttonLeft = cloudButton.mapToItem(groupSwitch, 0, 0).x
        const buttonRight = cloudButton.mapToItem(groupSwitch, cloudButton.width, 0).x
        const transferRight = transferTab.mapToItem(groupSwitch, transferTab.width, 0).x
        const dividerLeft = divider.mapToItem(groupSwitch, 0, 0).x
        const dividerRight = divider.mapToItem(groupSwitch, divider.width, 0).x
        verify(buttonLeft >= 0 && buttonRight <= switchWidth,
               "云下载按钮应包在分组滑块轨道内部")
        verify(dividerLeft >= transferRight && buttonLeft >= dividerRight,
               "分隔线应位于传输分段与云下载按钮之间")
        verify(divider.height > divider.width, "分隔线应为竖线")
        compare(groupSwitch.width > 0, true, "分组滑块应保持可见宽度")

        const switchBottom = groupSwitch.mapToItem(
            sidebar, 0, groupSwitch.height).y
        const firstNavTop = navItem(pages.files).mapToItem(sidebar, 0, 0).y
        verify(firstNavTop - switchBottom >= 10,
               "分组滑块与首个导航项之间应留出间距")

        compare(cloudButton.checked, false)
        pageSpy.clear()
        newTaskSpy.clear()
        mouseClick(cloudButton, cloudButton.width / 2, cloudButton.height / 2)
        wait(50)
        compare(newTaskSpy.count, 1, "点击云下载应请求新建任务")
        compare(pageSpy.count, 0, "点击云下载不能跳转页面")
        compare(sidebar.currentIndex, pages.files)

        // 已停留在云下载页时同样只弹新建任务框，不重复切页。
        sidebar.currentIndex = pages.cloudDownload
        wait(50)
        pageSpy.clear()
        newTaskSpy.clear()
        mouseClick(cloudButton, cloudButton.width / 2, cloudButton.height / 2)
        wait(50)
        compare(newTaskSpy.count, 1)
        compare(pageSpy.count, 0)
        compare(sidebar.currentIndex, pages.cloudDownload)
    }

    function test_group_click_remembers_last_page_and_defaults() {
        // 首次进入文件/传输分别打开「我的文件」/「上传」。
        sidebar.currentIndex = pages.upload
        wait(50)
        pageSpy.clear()
        mouseClick(filesGroupButton(), filesGroupButton().width / 2,
                   filesGroupButton().height / 2)
        wait(50)
        compare(pageSpy.count, 1)
        compare(pageSpy.signalArguments[0][0], pages.files,
                "首次进入文件分组应打开我的文件")
        compare(sidebar.currentIndex, pages.files)

        // 文件分组停到最近保存，切去传输再切回来要回到最近保存。
        sidebar.currentIndex = pages.recentSaved
        wait(50)
        pageSpy.clear()
        mouseClick(transferGroupButton(), transferGroupButton().width / 2,
                   transferGroupButton().height / 2)
        wait(50)
        compare(pageSpy.signalArguments[0][0], pages.upload,
                "首次进入传输分组应打开上传")

        sidebar.currentIndex = pages.download
        wait(50)
        pageSpy.clear()
        mouseClick(filesGroupButton(), filesGroupButton().width / 2,
                   filesGroupButton().height / 2)
        wait(50)
        compare(pageSpy.signalArguments[0][0], pages.recentSaved,
                "文件分组应记住上次停留页面")

        pageSpy.clear()
        mouseClick(transferGroupButton(), transferGroupButton().width / 2,
                   transferGroupButton().height / 2)
        wait(50)
        compare(pageSpy.signalArguments[0][0], pages.download,
                "传输分组应记住上次停留页面")

        // 点当前分组不能重置回默认页。
        pageSpy.clear()
        mouseClick(transferGroupButton(), transferGroupButton().width / 2,
                   transferGroupButton().height / 2)
        wait(50)
        compare(pageSpy.signalArguments[0][0], pages.download,
                "重复点击当前分组不能重置页面")
        compare(sidebar.currentIndex, pages.download)
    }

    function test_nav_badges_and_hidden_transfer_hint() {
        const groupBadge = findChild(sidebar, "sidebarGroupTransferBadge")
        verify(groupBadge !== null, "传输分组滑块缺少未结束提示")
        compare(groupBadge.visible, false)

        sidebar.uploadTaskCount = 1
        sidebar.downloadTaskCount = 2
        sidebar.offlineTaskCount = 3
        wait(0)
        compare(groupBadge.visible, true, "文件分组时应提示隐藏的传输任务")
        compare(groupBadge.text, "6")

        // 文件分组不显示传输入口。
        compare(navItem(pages.upload), null)
        compare(navItem(pages.download), null)
        compare(navItem(pages.cloudDownload), null)

        sidebar.currentIndex = pages.upload
        wait(50)
        compare(groupBadge.visible, false,
                "进入传输分组后改由各入口分别显示徽标")

        const uploadBadge = findChild(sidebar, "sidebarUploadBadge")
        const downloadBadge = findChild(sidebar, "sidebarDownloadBadge")
        const cloudBadge = findChild(sidebar, "sidebarCloudDownloadBadge")
        verify(uploadBadge !== null && downloadBadge !== null && cloudBadge !== null,
               "传输入口缺少各自徽标")
        compare(uploadBadge.visible, true)
        compare(uploadBadge.text, "1")
        compare(downloadBadge.visible, true)
        compare(downloadBadge.text, "2")
        compare(cloudBadge.visible, true)
        compare(cloudBadge.text, "3")

        sidebar.uploadTaskCount = 0
        sidebar.offlineTaskCount = 120
        wait(0)
        compare(uploadBadge.visible, false)
        compare(cloudBadge.text, "99+")

        sidebar.downloadTaskCount = 0
        sidebar.offlineTaskCount = 0
        wait(0)
        compare(downloadBadge.visible, false)
        compare(cloudBadge.visible, false)
    }

    function test_repeated_click_keeps_current_page_selected() {
        sidebar.currentIndex = pages.upload
        wait(50)
        const page = pages.download
        const item = navItem(page)
        verify(item !== null)
        compare(item.checkable, false, "导航按钮不能自行切换勾选")

        pageSpy.clear()

        mouseClick(item, 4, item.height / 2)
        wait(0)
        compare(pageSpy.count, 1)
        compare(sidebar.currentIndex, page)
        compare(item.navSelected, true, "第一次点击后当前页应保持选中")

        mouseClick(item, 4, item.height / 2)
        wait(0)
        compare(pageSpy.count, 2)
        compare(sidebar.currentIndex, page)
        compare(item.navSelected, true, "再次点击当前入口不能取消选中")

        sidebar.currentIndex = pages.upload
    }

    function test_account_row_vertical_insets_match() {
        const divider = findChild(sidebar, "accountDivider")
        const button = findChild(sidebar, "accountSettingsButton")
        verify(divider !== null && button !== null, "账号区缺少分隔线或设置入口")

        // 分隔线到账号行、账号行到侧栏底要一样高；底部那段由侧栏的 12px
        // 外边距补齐，账号卡自己不能再留内边距（否则整行偏上）。
        const rowTop = button.mapToItem(sidebar, 0, 0).y
        const dividerBottom = divider.mapToItem(sidebar, 0, divider.height).y
        const below = sidebar.height - (rowTop + button.height)
        compare(rowTop - dividerBottom, below, "账号区上下留白必须一致")
    }

    function test_account_settings_entry_requests_settings_page() {
        const settingsButton = findChild(sidebar, "accountSettingsButton")
        verify(settingsButton !== null, "账号行缺少设置入口")
        compare(settingsButton.checkable, false, "设置按钮不能自行切换勾选")

        settingsSpy.clear()
        settingsButton.clicked()
        compare(settingsSpy.count, 1)
    }

    function test_selection_surface_follows_current_page() {
        const filesSurface = findChild(navItem(pages.files), "sidebarSelectionSurface")
        const targetSurface = findChild(navItem(pages.recentSaved), "sidebarSelectionSurface")
        const selectionBar = findChild(sidebar, "sidebarSelectionBar")
        verify(filesSurface !== null, "当前页缺少选中底色")
        verify(targetSurface !== null, "目标页缺少选中底色")
        verify(selectionBar !== null, "侧栏缺少滑动选中竖条")

        sidebar.currentIndex = pages.files
        tryCompare(filesSurface, "opacity", 1, 1000)
        tryCompare(targetSurface, "opacity", 0, 1000)
        compare(selectionBar.visible, true)

        sidebar.currentIndex = pages.recentSaved
        tryCompare(targetSurface, "opacity", 1, 1000)
        tryCompare(filesSurface, "opacity", 0, 1000)

        const target = navItem(pages.recentSaved)
        const expectedY = target.mapToItem(
            sidebar, 0, (target.height - selectionBar.height) / 2).y
        tryCompare(selectionBar, "y", expectedY, 1000)

        // 传输分组也共用一个滑动竖条。
        sidebar.currentIndex = pages.download
        wait(50)
        const downloadItem = navItem(pages.download)
        verify(downloadItem !== null)
        verify(downloadItem.navSelected, "下载页应选中侧栏入口")
        compare(selectionBar.visible, true)
        const downloadY = downloadItem.mapToItem(
            sidebar, 0, (downloadItem.height - selectionBar.height) / 2).y
        tryCompare(selectionBar, "y", downloadY, 1000)
        const downloadSurface = findChild(downloadItem, "sidebarSelectionSurface")
        verify(downloadSurface !== null, "下载页缺少选中底色")
        tryCompare(downloadSurface, "opacity", 1, 1000)

        // 设置是独立窗口：不占页面索引，齿轮点亮只看 settingsActive
        sidebar.currentIndex = pages.starred
        wait(50)
        const starredItem = navItem(pages.starred)
        const settingsButton = findChild(sidebar, "accountSettingsButton")
        sidebar.settingsActive = true
        wait(0)
        compare(settingsButton.checked, true, "设置对话框打开时应点亮账号行设置按钮")
        compare(selectionBar.visible, true, "主导航仍保持当前页的选中竖条")
        verify(starredItem.navSelected, "打开设置不应改变主导航选中项")

        sidebar.settingsActive = false
        sidebar.currentIndex = pages.files
        wait(50)
        compare(settingsButton.checked, false)
    }
}
