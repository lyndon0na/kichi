import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"
import "../core"
import "../files"

// 云下载页：任务表格由后台轮询自动刷新；新任务从页头按钮打开弹窗添加。
// 内部沿用离线任务 / tasks 命名。
// 顶层用 Item 而非 Page：Page 自带 header/footer，放进 StackLayout 容易撑爆高度。
Item {
    id: page

    property var backend: null
    /// 页面被侧栏切到前台：首次进入立即刷新，之后由 Rust 冷却与轮询合并请求。
    property bool active: false
    // 页面切走时先把 ListView 的 model 摘掉再清空 ListModel：
    // 直接 clear 时缓存中的委托会触发 Qt 的
    // `DelegateModel::cancel: index out range`（QTBUG-66749 同类）。
    property var taskViewModel: taskRows
    property alias savedContentY: scrollMemory.savedY
    property alias pendingScrollRestore: scrollMemory.pending
    property alias scrollRestoreAttempts: scrollMemory.attempts
    property string pendingDeleteId: ""
    property string pendingDeleteName: ""
    property string pendingRetryId: ""
    property string pendingRetryName: ""
    property string pendingRetryPhase: ""

    signal openFolderRequested(string fileId)
    signal revealLocationRequested(string fileId)
    signal playRequested(string fileId, point position)

    readonly property bool tasksLoading: backend ? backend.tasksLoading : false
    readonly property bool tasksClearing: backend ? backend.tasksClearing === true : false
    readonly property bool backendSessionActive: page.backend === null
                                                 || typeof page.backend.authState === "undefined"
                                                 || page.backend.authState === "signedIn"
    readonly property bool showLoadingSkeleton: loadingSkeletonGate.showSkeleton
    readonly property bool showEmptyState: taskRows.count === 0 && !tasksLoading
    readonly property bool showLoadingState: taskRows.count === 0 && tasksLoading
                                             && !showLoadingSkeleton
    readonly property int taskCount: taskRows.count
    readonly property int finishedCount: {
        var tasks = page.backend ? page.backend.tasks : []
        var n = 0
        for (let i = 0; i < tasks.length; i++) {
            if (tasks[i].settled === true)
                n++
        }
        return n
    }
    readonly property int tableHeaderHeight: 34
    readonly property int tableRowHeight: 48
    readonly property int thumbnailColumnWidth: 36
    readonly property int thumbnailSlotHeight: 24
    readonly property int sizeColumnWidth: 84
    readonly property int createdColumnWidth: 120
    readonly property int statusColumnWidth: 100
    readonly property int progressColumnWidth: 150
    readonly property int tableColumnSpacing: 8
    readonly property int tableContentPadding: 12
    readonly property bool showSizeColumn: width >= 560
    readonly property bool showCreatedColumn: width >= 680

    onActiveChanged: {
        if (!active) {
            scrollMemory.remember()
            scrollMemory.cancel()
            page.taskViewModel = null
            taskRows.clear()
            // 清空后再挂回去；否则测试 / 调用点读 list.model 会拿到 null。
            page.taskViewModel = taskRows
            if (list) {
                list.positionViewAtBeginning()
                list.contentY = 0
            }
            return
        }
        page.taskViewModel = taskRows
        if (list)
            list.positionViewAtBeginning()
        page.syncRows()
        scrollMemory.begin()
        if (page.backend && typeof page.backend.ensureTasksFresh === "function")
            page.backend.ensureTasksFresh()
        else
            page.refresh()
    }

    // 页面尺寸常量：滚动条悬浮宽度（见 KScrollBar）
    UiMetrics {
        id: metrics
    }

    KTheme { id: theme }

    KScrollMemory {
        id: scrollMemory
        flickable: list
    }

    LoadingSkeletonGate {
        id: loadingSkeletonGate

        active: page.active
        sessionActive: page.backendSessionActive
        loading: page.tasksLoading
        count: taskRows.count
    }

    // —— 列表模型 ——
    // ⚠ 不能把 `backend.tasks` 直接当 ListView.model：每次轮询都是一个新数组，
    // ListView 会整表重灌，用户滚到哪都会被甩回顶部（2026-10-28）。
    // 这里用 ListModel 就地做差异：只有增删 / 重排才动行，字段变化只打补丁。
    ListModel {
        id: taskRows
    }

    Connections {
        target: page.backend

        function onChanged() {
            if (!page.active)
                return
            page.syncRows()
        }
    }

    Component.onCompleted: syncRows()

    readonly property int activeCount: {
        var tasks = page.backend ? page.backend.tasks : []
        var n = 0
        for (let i = 0; i < tasks.length; i++) {
            if (!tasks[i].settled)
                n++
        }
        return n
    }

    ColumnLayout {
        objectName: "tasksTableLayout"
        anchors.fill: parent
        // 内容铺满页面，左右留白由表头 / 行内边距提供；条悬浮在右侧留白里
        anchors.topMargin: metrics.pageMargin
        anchors.bottomMargin: metrics.pageMargin
        spacing: theme.gapXs

        TaskTableHeader {
            Layout.fillWidth: true
            Layout.preferredHeight: page.tableHeaderHeight
            rowHeight: page.tableHeaderHeight
            thumbnailColumnWidth: page.thumbnailColumnWidth
            sizeColumnWidth: page.sizeColumnWidth
            createdColumnWidth: page.createdColumnWidth
            statusColumnWidth: page.statusColumnWidth
            progressColumnWidth: page.progressColumnWidth
            columnSpacing: page.tableColumnSpacing
            contentPadding: page.tableContentPadding
            showSize: page.showSizeColumn
            showCreated: page.showCreatedColumn
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: list
                objectName: "tasksList"

                anchors.fill: parent
                clip: true
                spacing: 0
                model: page.taskViewModel
                boundsBehavior: Flickable.StopAtBounds
                onContentHeightChanged: scrollMemory.restore()

                // 列表铺到窗口右缘，条悬浮在右侧留白里
                ScrollBar.vertical: KScrollBar {}

                delegate: TaskRow {
                    id: row

                    width: list.width
                    rowHeight: page.tableRowHeight
                    backend: page.backend
                    thumbnailColumnWidth: page.thumbnailColumnWidth
                    thumbnailSlotHeight: page.thumbnailSlotHeight
                    sizeColumnWidth: page.sizeColumnWidth
                    createdColumnWidth: page.createdColumnWidth
                    statusColumnWidth: page.statusColumnWidth
                    progressColumnWidth: page.progressColumnWidth
                    columnSpacing: page.tableColumnSpacing
                    contentPadding: page.tableContentPadding
                    showSize: page.showSizeColumn
                    showCreated: page.showCreatedColumn
                    playLoading: page.isTaskPlayLoading(fileId)
                    playing: page.isTaskPlaying(fileId)
                    folderLoading: page.isTaskFolderLoading(fileId)
                    // ⚠ 这里**不要**再写 `key: model.key ?? ""` 这类绑定：TaskRow
                    // 的字段都是 required property，ListView 会按同名角色自动注入；
                    // 一旦手写 `model.xxx` 覆盖上去，自动注入就被顶掉，而 ListModel
                    // 的 `model` 对象在这里读不到这些角色 → 整行字段全空。
                    onContextMenu: function (point) {
                        taskMenu.openFor(row.key, row.name,
                                         row.mapToItem(null, point.x, point.y),
                                         row.fileId, row.kind, row.phase, row.playable,
                                         row.retryable)
                    }
                    onOpenFolderRequested: function (id) {
                        page.openFolderRequested(id)
                    }
                    onPlayRequested: function (id, point) {
                        page.playRequested(id, row.mapToItem(null, point.x, point.y))
                    }
                }

                Label {
                    objectName: "tasksEmptyState"
                    anchors.centerIn: parent
                    visible: page.showEmptyState
                    text: qsTr("暂无云下载任务\n点击右上角「新任务」添加磁力链接或下载地址")
                    horizontalAlignment: Text.AlignHCenter
                    color: theme.textMuted
                    font.pixelSize: theme.fontBody
                }

                Column {
                    objectName: "tasksLoadingState"
                    anchors.centerIn: parent
                    width: 240
                    spacing: theme.gapSm
                    visible: page.showLoadingState

                    BusyIndicator {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 30
                        height: 30
                        running: parent.visible
                    }

                    Label {
                        objectName: "tasksLoadingLabel"
                        width: parent.width
                        text: qsTr("正在加载云下载任务…")
                        horizontalAlignment: Text.AlignHCenter
                        color: theme.textMuted
                        font.pixelSize: theme.fontBody
                    }
                }
            }

            LoadingSkeleton {
                anchors.fill: parent
                visible: page.showLoadingSkeleton
                columnSpacing: page.tableColumnSpacing
                trailingColumnWidths: {
                    const widths = [page.statusColumnWidth,
                                    page.progressColumnWidth]
                    if (page.showSizeColumn)
                        widths.push(page.sizeColumnWidth)
                    if (page.showCreatedColumn)
                        widths.push(page.createdColumnWidth)
                    return widths
                }
            }

            ScrollFirstClickArea {
                id: firstClickArea
                view: list
                scrollBarSlot: metrics.scrollBarSlot

                onClickedAt: function (index, modifiers, position) {
                    const item = list.itemAtIndex(index)
                    if (!item)
                        return
                    list.forceActiveFocus()
                    firstClickArea.invokeFirstClick(
                        item, index, modifiers, position.x, position.y)
                }
            }
        }
    }

    /// 不传目录时使用官方默认下载目录；传空串表示文件页根目录。
    function openNewTaskDialog(targetFolderId, targetFolderPath, startPath) {
        if (!page.backend)
            return
        if (typeof targetFolderId === "string") {
            newTaskDialog.targetFolderId = targetFolderId
            newTaskDialog.targetFolderPath = String(targetFolderPath || "")
            newTaskDialog.pickerStartPath = startPath ? startPath.slice() : []
        } else {
            newTaskDialog.targetFolderId = null
            newTaskDialog.targetFolderPath = ""
            newTaskDialog.pickerStartPath = []
        }
        newTaskDialog.resetForOpen()
        newTaskDialog.open()
    }

    function refresh() {
        if (page.backend && !page.tasksLoading)
            page.backend.refreshTasks()
    }

    function taskById(id) {
        const tasks = page.backend && page.backend.tasks ? page.backend.tasks : []
        for (let i = 0; i < tasks.length; i++) {
            if (String(tasks[i].id) === String(id))
                return tasks[i]
        }
        return null
    }

    function confirmClearFinished() {
        if (page.backend && page.finishedCount > 0 && !page.tasksClearing)
            clearFinishedDialog.open()
    }

    function isTaskPlayLoading(id) {
        return page.backend !== null
                && page.backend.playLoading === true
                && String(page.backend.playLoadingId || "") === String(id)
    }

    /// 加载中的条目是否就在当前离线任务列表里。
    /// 切到传输标签或离开任务页后它不再可见，底部提示条接管取消入口。
    readonly property bool showsInlinePlayLoading: {
        if (!page.active || page.backend === null || page.backend.playLoading !== true)
            return false
        const id = String(page.backend.playLoadingId || "")
        if (id.length === 0)
            return false
        const tasks = page.backend.tasks || []
        for (let i = 0; i < tasks.length; ++i) {
            if (tasks[i] && String(tasks[i].fileId || "") === id)
                return true
        }
        return false
    }

    function isTaskPlaying(id) {
        if (!page.backend || typeof page.backend.playingIds === "undefined")
            return false
        const ids = page.backend.playingIds || []
        const target = String(id)
        for (let i = 0; i < ids.length; i++) {
            if (String(ids[i]) === target)
                return true
        }
        return false
    }

    function isTaskFolderLoading(id) {
        return page.backend !== null
                && String(page.backend.taskFolderLoadingId || "") === String(id)
    }

    /// 把 Rust 推来的任务列表同步进 ListModel：增删 / 移位 / 改字段都就地做，
    /// 列表本身不重建（重建会把滚动位置冲回顶部）。
    function syncRows() {
        if (!page.active) {
            taskRows.clear()
            return
        }
        var wanted = page.backend && page.backend.tasks ? page.backend.tasks : []
        var wantedIds = {}
        for (let i = 0; i < wanted.length; i++)
            wantedIds[wanted[i].id] = true

        // 1. 倒序删掉已经不在列表里的任务
        for (let stale = taskRows.count - 1; stale >= 0; stale--) {
            if (wantedIds[taskRows.get(stale).key] === undefined)
                taskRows.remove(stale)
        }

        // 2. 缺的先追加到末尾，保证下一步行数与目标一致
        var present = {}
        for (let p = 0; p < taskRows.count; p++)
            present[taskRows.get(p).key] = true
        for (let add = 0; add < wanted.length; add++) {
            if (present[wanted[add].id] === undefined) {
                taskRows.append(normalize(wanted[add]))
                present[wanted[add].id] = true
            }
        }

        // 3. 从尾往前对齐顺序：后面的位置已经固定，要的行一定在前面
        for (let target = wanted.length - 1; target >= 0 && target < taskRows.count; target--) {
            const id = wanted[target].id
            if (taskRows.get(target).key === id)
                continue
            let from = -1
            for (let scan = target - 1; scan >= 0; scan--) {
                if (taskRows.get(scan).key === id) {
                    from = scan
                    break
                }
            }
            if (from >= 0)
                taskRows.move(from, target, 1)
        }

        // 4. 理论上不会多出行；防御性删掉，避免残留
        while (taskRows.count > wanted.length)
            taskRows.remove(taskRows.count - 1)

        // 位置对上后，再补字段差异（进度 / 状态 / 说明）
        for (let at = 0; at < wanted.length && at < taskRows.count; at++) {
            const item = normalize(wanted[at])
            const current = taskRows.get(at)
            for (let field in item) {
                if (current[field] !== item[field])
                    taskRows.setProperty(at, field, item[field])
            }
        }
    }

    /// 只留列表需要的字段（`id` 换个名字，免得和 QML 的 id 概念混在一起）。
    function normalize(task) {
        return {
            key: task.id,
            name: task.name,
            kind: task.kind,
            phase: task.phase,
            phaseText: task.phaseText,
            progress: task.progress,
            progressText: task.progressText,
            sizeText: task.sizeText,
            createdText: task.createdText,
            detail: task.detail,
            settled: task.settled,
            fileId: task.fileId || "",
            hasThumbnail: task.hasThumbnail === true,
            video: task.video === true,
            playable: task.playable === true,
            retryable: task.retryable === true
        }
    }

    TaskContextMenu {
        id: taskMenu
        backend: page.backend
        onDeleteRequested: function (id, name) {
            page.pendingDeleteId = id
            page.pendingDeleteName = name
            deleteDialog.open()
        }
        onOpenFolderRequested: function (fileId) {
            page.openFolderRequested(fileId)
        }
        onRevealLocationRequested: function (fileId) {
            page.revealLocationRequested(fileId)
        }
        onPlayRequested: function (fileId, point) {
            page.playRequested(fileId, point)
        }
        onPropertiesRequested: function (fileId, name, kind) {
            // 任务行只有产物 id / 名称 / 类型；任务自身的创建时间不是产物的时间，
            // 所以其余字段一律留给详情接口补，缺的显示「—」。
            propertiesDialog.openFor({
                id: fileId,
                name: name,
                kind: kind,
                sizeText: "",
                createdText: "",
                modifiedText: ""
            }, true)
        }
        onRetryRequested: function (id) {
            const task = page.taskById(id)
            page.pendingRetryId = id
            page.pendingRetryName = task ? String(task.name || "") : ""
            page.pendingRetryPhase = task ? String(task.phase || "") : ""
            retryTaskDialog.open()
        }
    }

    FilePropertiesDialog {
        id: propertiesDialog
        backend: page.backend
    }

    KDialog {
        id: clearFinishedDialog
        objectName: "clearFinishedTasksDialog"
        title: qsTr("清理已结束的云下载任务")
        modal: true
        anchors.centerIn: parent
        width: 420 + leftPadding + rightPadding
        footer: DialogFooter {
            objectName: "clearFinishedTasksFooter"
            outerMargin: clearFinishedDialog.padding
            onOkClicked: {
                if (page.backend)
                    page.backend.clearFinishedTasks()
                clearFinishedDialog.close()
            }
            onCancelClicked: clearFinishedDialog.close()
        }

        Label {
            objectName: "clearFinishedTasksText"
            width: 420
            wrapMode: Text.Wrap
            text: qsTr("确定清理 %1 条已结束的云下载任务记录吗？\n"
                       + "包括已完成、失败和产物已删除；只会移除任务记录，已下载的云端文件不会删除。")
                .arg(page.finishedCount)
        }

        onAccepted: {
            if (page.backend)
                page.backend.clearFinishedTasks()
        }
    }

    KDialog {
        id: retryTaskDialog
        objectName: "retryTaskDialog"
        title: qsTr("重新提交云下载任务")
        modal: true
        anchors.centerIn: parent
        width: 380 + leftPadding + rightPadding
        footer: DialogFooter {
            outerMargin: retryTaskDialog.padding
            okText: qsTr("重新提交")
            onOkClicked: {
                if (page.backend)
                    page.backend.retryTask(page.pendingRetryId)
                retryTaskDialog.close()
            }
            onCancelClicked: retryTaskDialog.close()
        }

        Label {
            objectName: "retryTaskText"
            width: 380
            wrapMode: Text.Wrap
            text: qsTr("确定使用原链接重新提交云下载任务「%1」吗？\n"
                       + "会新建一条任务记录，原任务记录保留。").arg(page.pendingRetryName)
                  + (page.pendingRetryPhase === "unknown"
                     ? qsTr("\n该任务状态未知，可能仍在下载；重新提交会再建一条任务。")
                     : "")
        }
    }

    KDialog {
        id: deleteDialog
        objectName: "deleteTaskDialog"
        title: qsTr("删除云下载任务")
        modal: true
        anchors.centerIn: parent
        width: 380 + leftPadding + rightPadding
        footer: DialogFooter {
            outerMargin: deleteDialog.padding
            okText: qsTr("删除")
            okVariant: "danger"
            onOkClicked: {
                if (page.backend)
                    page.backend.deleteTask(page.pendingDeleteId)
                deleteDialog.close()
            }
            onCancelClicked: deleteDialog.close()
        }

        Label {
            width: 380
            wrapMode: Text.Wrap
            text: qsTr("确定删除云下载任务「%1」吗？\n只会移除这条任务记录，已下载的云端文件不会删除。")
                .arg(page.pendingDeleteName)
        }
    }

    NewTaskDialog {
        id: newTaskDialog
        backend: page.backend
    }
}
