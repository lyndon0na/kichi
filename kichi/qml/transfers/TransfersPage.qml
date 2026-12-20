import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../components"
import "../core"

// 上传 / 下载页：进行中、排队和历史共用一张表，按 direction 过滤当前方向。
//
// 文件夹批次默认只占父行；点名称或箭头后，子文件按 index 就地插在父行下面。
// 同一时间只展开一个文件夹。进度心跳只刷新 transferLive，不重建 ListModel。
Item {
    id: page

    property var backend: null
    /// 方向视图："upload" / "download"；上传页、下载页各用一份 TransfersPage。
    property string direction: "download"
    readonly property bool isUpload: page.direction === "upload"
    readonly property string directionLabel: page.isUpload ? qsTr("上传") : qsTr("下载")
    /// 主窗口宽度。响应式阈值按用户实际看到的窗口判断，不按内容区宽度判断。
    property int viewportWidth: 0
    /// 页面在前台时保留行模型；离开后释放委托和缩略图纹理，回来再按快照重建。
    property bool active: true

    /// 记录结构版本：只有增删 / 状态变化才重新对齐 ListModel。
    property int revision: -1
    property alias savedContentY: scrollMemory.savedY
    property alias pendingScrollRestore: scrollMemory.pending
    property alias scrollRestoreAttempts: scrollMemory.attempts

    /// 来源条目 id（文件页重复点已占用条目时定位到这里）。
    property string focusSourceId: ""
    property string highlightedKey: ""

    /// 当前唯一展开的文件夹父行 key。
    property string expandedKey: ""
    property int expandedIndex: -1
    property int expandedChildCount: 0
    property var expandedRowData: null
    /// 「已完成」折叠组是否展开。最新完成的一批始终留在列表里，更早的收进组头。
    property bool completedExpanded: false

    readonly property real responsiveWidth: viewportWidth > 0 ? viewportWidth : width
    readonly property bool showRate: responsiveWidth >= 1180
    readonly property bool showSize: responsiveWidth >= 980
    readonly property int stickyTop: expandedIndex >= 0
                                       ? expandedIndex * tableDensity.rowHeight : 0
    readonly property int stickyBottom: expandedIndex >= 0
                                         ? (expandedIndex + expandedChildCount + 1)
                                           * tableDensity.rowHeight : 0
    readonly property bool stickyVisible: expandedRowData !== null
                                          && list.height > 0
                                          && list.contentY > stickyTop
                                          && list.contentY < stickyBottom

    readonly property int activeCount: backend
                                      ? (page.isUpload ? (backend.uploadActive || 0)
                                                       : (backend.downloadActive || 0))
                                      : 0
    readonly property int queuedCount: backend
                                        ? (page.isUpload ? (backend.uploadQueued || 0)
                                                         : (backend.downloadQueued || 0))
                                        : 0
    readonly property int pausedCount: {
        var source = backend ? backend.transfers || [] : []
        var count = 0
        for (let i = 0; i < source.length; i++) {
            const item = source[i]
            if (item.folder !== undefined && item.state === "paused"
                    && page.matchesDirection(item))
                count += 1
        }
        return count
    }
    readonly property int workingCount: Math.max(activeCount - queuedCount, 0)
    readonly property bool hasFinished: backend !== null
                                         && (page.isUpload
                                             ? backend.uploadHasFinished === true
                                             : backend.downloadHasFinished === true)
    readonly property bool hasRetryable: backend !== null
                                          && (page.isUpload
                                              ? backend.uploadHasRetryable === true
                                              : backend.downloadHasRetryable === true)
    readonly property string statusText: {
        var parts = []
        if (workingCount > 0)
            parts.push(qsTr("%1 项%2中").arg(workingCount).arg(page.directionLabel))
        if (queuedCount > 0)
            parts.push(workingCount > 0 || pausedCount > 0
                       ? qsTr("%1 项等待").arg(queuedCount)
                       : qsTr("%1 项等待开始").arg(queuedCount))
        if (pausedCount > 0)
            parts.push(qsTr("%1 项已暂停").arg(pausedCount))
        if (parts.length > 0)
            return parts.join(" · ")
        return qsTr("暂无%1任务").arg(page.directionLabel)
    }

    UiMetrics { id: metrics }
    KTheme { id: theme }
    TransferTableDensity { id: tableDensity }

    KScrollMemory {
        id: scrollMemory
        flickable: list
    }

    ListModel { id: rows }

    Connections {
        target: page.backend

        function onChanged() {
            if (!page.active || !page.backend)
                return
            if (page.backend.transferRevision !== page.revision) {
                page.revision = page.backend.transferRevision
                page.syncRows()
            }
        }
    }

    Component.onCompleted: {
        page.revision = page.backend ? page.backend.transferRevision : -1
        page.syncRows()
    }

    onActiveChanged: {
        if (!page.active) {
            scrollMemory.remember()
            scrollMemory.cancel()
            page.expandedIndex = -1
            page.expandedChildCount = 0
            page.expandedRowData = null
            rows.clear()
            if (list) {
                list.positionViewAtBeginning()
                list.contentY = 0
            }
            return
        }
        if (list)
            list.positionViewAtBeginning()
        // 上传 / 下载共用同一份后端展开快照；回到本页时重新选中自己上次展开的文件夹。
        if (page.expandedKey.length > 0 && page.backend) {
            if (page.sourceFolder(page.expandedKey) === null)
                page.expandedKey = ""
            else
                page.backend.openTransferFolder(page.expandedKey)
        }
        page.revision = page.backend ? page.backend.transferRevision : -1
        page.syncRows()
        scrollMemory.begin()
    }

    onDirectionChanged: {
        page.expandedKey = ""
        page.completedExpanded = false
        if (!page.active)
            return
        page.revision = page.backend ? page.backend.transferRevision : -1
        page.syncRows()
    }

    Timer {
        id: highlightTimer
        interval: 1200
        repeat: false
        onTriggered: page.highlightedKey = ""
    }

    readonly property var liveByKey: {
        var map = {}
        var list = page.active && page.backend ? page.backend.transferLive : []
        for (let i = 0; i < list.length; i++)
            map[list[i].key] = list[i]
        return map
    }

    function matchesDirection(item) {
        if (!item)
            return false
        if (item.state === "notice")
            return true
        return (item.direction || "download") === page.direction
    }

    function isActivePhase(phase) {
        return phase === "queued" || phase === "preparing"
                || phase === "running" || phase === "pausing"
    }

    function isExpandable(folder) {
        return folder !== null && folder !== undefined
                && folder.folder === true
                && folder.childCount > 0
                && folder.state !== "preparing"
    }

    function sourceFolder(key) {
        var source = page.backend ? page.backend.transfers || [] : []
        for (let i = 0; i < source.length; i++) {
            if (source[i].key === key && page.matchesDirection(source[i])
                    && page.isExpandable(source[i]))
                return source[i]
        }
        return null
    }

    function folderScreenY(key) {
        if (!list)
            return -1
        var currentIndex = -1
        for (let row = 0; row < rows.count; row++) {
            if (rows.get(row).key === key && rows.get(row).rowKind === "folder") {
                currentIndex = row
                break
            }
        }
        return currentIndex < 0 ? -1
                             : currentIndex * tableDensity.rowHeight - list.contentY
    }

    /// 切换展开项会同时删除旧子行、插入新子行。先记下被点父行的屏幕位置，
    /// 等模型改完后重挂一次同一个 ListModel 并设 contentY，避免委托保留旧 y。
    function restoreFolderPosition(key, screenY) {
        if (!list || screenY < 0)
            return
        var currentIndex = -1
        for (let row = 0; row < rows.count; row++) {
            if (rows.get(row).key === key && rows.get(row).rowKind === "folder") {
                currentIndex = row
                break
            }
        }
        if (currentIndex < 0)
            return
        var targetY = Math.max(0,
            currentIndex * tableDensity.rowHeight - screenY)
        // forceLayout 仍可能留下旧委托；同步卸载 / 重挂同一模型可强制完整重排。
        // 仅用于用户切换展开项的这一次结构变化，普通轮询同步绝不能这样重灌。
        var model = list.model
        list.model = null
        list.model = model
        var maxY = Math.max(0, list.contentHeight - list.height)
        list.contentY = Math.min(targetY, maxY)
    }

    function toggleFolder(key) {
        if (!page.backend || page.sourceFolder(key) === null)
            return
        if (page.expandedKey === key) {
            const parentIndex = page.expandedIndex
            const restoreParent = page.stickyVisible
            if (restoreParent)
                page.positionExpandedParent(parentIndex)
            page.expandedKey = ""
            page.backend.closeTransferFolder()
            page.syncRows()
            return
        }

        var switchScreenY = page.expandedKey.length > 0
                            ? page.folderScreenY(key) : -1
        page.expandedKey = key
        page.backend.openTransferFolder(key)
        page.syncRows()
        if (!page.backend.transferDetailActive)
            page.expandedKey = ""
        else if (switchScreenY >= 0)
            page.restoreFolderPosition(key, switchScreenY)
    }

    function positionExpandedParent(index) {
        if (!list || index < 0 || index >= rows.count)
            return
        var maxY = Math.max(0, list.contentHeight - list.height)
        list.contentY = Math.min(index * tableDensity.rowHeight, maxY)
    }

    function normalizeParent(item) {
        var notice = item.state === "notice"
        return {
            modelKey: "top:" + item.key,
            key: item.key,
            name: item.name,
            sourceId: item.sourceId || "",
            direction: item.direction || page.direction,
            phase: item.state,
            stateText: item.stateText || "",
            running: item.running === true,
            progress: item.progress || 0,
            progressText: item.progressText || "",
            sizeText: item.sizeText || "",
            detail: item.detail || "",
            path: item.path || "",
            folder: item.folder === true,
            childCount: item.childCount || 0,
            failedCount: item.failedCount || 0,
            failedDirs: item.failedDirs || 0,
            depth: 0,
            rowKind: notice ? "notice" : (item.folder === true ? "folder" : "file"),
            parentKey: "",
            expandable: !notice && page.isExpandable(item),
            expanded: !notice && page.expandedKey === item.key
        }
    }

    function normalizeChild(item) {
        var notice = item.state === "notice"
        return {
            modelKey: "child:" + item.key,
            key: item.key,
            name: item.name,
            sourceId: item.sourceId || "",
            direction: item.direction || page.direction,
            phase: item.state,
            stateText: item.stateText || "",
            running: item.running === true,
            progress: item.progress || 0,
            progressText: item.progressText || "",
            sizeText: item.sizeText || "",
            detail: item.detail || "",
            path: item.path || "",
            folder: false,
            childCount: 0,
            failedCount: 0,
            failedDirs: 0,
            depth: notice ? 0 : 1,
            rowKind: notice ? "notice" : "child",
            parentKey: page.expandedKey,
            expandable: false,
            expanded: false
        }
    }

    function normalizeGroup(count) {
        return {
            modelKey: "group:done",
            key: "group:done",
            name: qsTr("已完成 %1 项").arg(count),
            sourceId: "",
            direction: page.direction,
            phase: "group",
            stateText: "",
            running: false,
            progress: 0,
            progressText: "",
            sizeText: "",
            detail: "",
            path: "",
            folder: false,
            childCount: 0,
            failedCount: 0,
            failedDirs: 0,
            depth: 0,
            rowKind: "group",
            parentKey: "",
            expandable: true,
            expanded: page.completedExpanded
        }
    }

    /// 追加一条顶层行；如果它就是当前展开的文件夹，紧接着插入子行。
    function appendParent(wanted, item) {
        wanted.push(page.normalizeParent(item))
        if (page.expandedKey.length === 0 || item.key !== page.expandedKey
                || !page.backend.transferDetailActive)
            return
        var children = page.backend.transferDetail || []
        for (let child = 0; child < children.length; child++) {
            if (page.matchesDirection(children[child]))
                wanted.push(page.normalizeChild(children[child]))
        }
    }

    function wantedRows() {
        var source = page.backend ? page.backend.transfers || [] : []
        var expandedFolder = page.sourceFolder(page.expandedKey)
        if (page.expandedKey.length > 0
                && (expandedFolder === null || !page.backend.transferDetailActive)) {
            page.expandedKey = ""
            expandedFolder = null
        }

        var wanted = []
        var completed = []
        for (let i = 0; i < source.length; i++) {
            const item = source[i]
            if (!page.matchesDirection(item))
                continue
            if (item.state === "done")
                completed.push(item)
            else
                page.appendParent(wanted, item)
        }
        if (completed.length === 0)
            return wanted

        // 最新完成的一批留在列表里，打开位置不用先展开；更早的折进组头。
        page.appendParent(wanted, completed[0])
        if (completed.length > 1) {
            wanted.push(page.normalizeGroup(completed.length - 1))
            if (page.completedExpanded) {
                for (let older = 1; older < completed.length; older++)
                    page.appendParent(wanted, completed[older])
            }
        }
        return wanted
    }

    function toggleRow(rowKey) {
        if (rowKey === "group:done") {
            page.completedExpanded = !page.completedExpanded
            page.syncRows()
            return
        }
        page.toggleFolder(rowKey)
    }

    /// 按 modelKey 就地增删 / 搬移 / 补字段，避免整表重灌冲回顶部。
    function syncRows() {
        if (!page.active) {
            rows.clear()
            return
        }
        var wanted = page.wantedRows()
        var wantedKeys = {}
        for (let i = 0; i < wanted.length; i++)
            wantedKeys[wanted[i].modelKey] = true

        for (let stale = rows.count - 1; stale >= 0; stale--) {
            if (wantedKeys[rows.get(stale).modelKey] === undefined)
                rows.remove(stale)
        }

        var present = {}
        for (let p = 0; p < rows.count; p++)
            present[rows.get(p).modelKey] = true
        for (let add = 0; add < wanted.length; add++) {
            if (present[wanted[add].modelKey] === undefined) {
                rows.append(wanted[add])
                present[wanted[add].modelKey] = true
            }
        }

        for (let target = wanted.length - 1; target >= 0 && target < rows.count; target--) {
            const modelKey = wanted[target].modelKey
            if (rows.get(target).modelKey === modelKey)
                continue
            let from = -1
            for (let scan = target - 1; scan >= 0; scan--) {
                if (rows.get(scan).modelKey === modelKey) {
                    from = scan
                    break
                }
            }
            if (from >= 0)
                rows.move(from, target, 1)
        }

        while (rows.count > wanted.length)
            rows.remove(rows.count - 1)

        for (let at = 0; at < wanted.length && at < rows.count; at++) {
            const next = wanted[at]
            const current = rows.get(at)
            for (let field in next) {
                if (current[field] !== next[field])
                    rows.setProperty(at, field, next[field])
            }
        }

        var stickyIndex = -1
        var stickyChildren = 0
        for (let find = 0; find < wanted.length; find++) {
            if (wanted[find].key !== page.expandedKey
                    || wanted[find].rowKind !== "folder")
                continue
            stickyIndex = find
            for (let child = find + 1;
                 child < wanted.length && wanted[child].rowKind === "child";
                 child++)
                stickyChildren += 1
            break
        }
        page.expandedIndex = stickyIndex
        page.expandedChildCount = stickyChildren
        page.expandedRowData = stickyIndex >= 0 ? wanted[stickyIndex] : null
    }

    function focusSource(sourceId) {
        if (sourceId.length === 0)
            return
        page.focusSourceId = sourceId
        Qt.callLater(page.locate)
    }

    function locate() {
        if (!page.active || page.focusSourceId.length === 0)
            return
        page.syncRows()

        var fallback = -1
        for (let i = 0; i < rows.count; i++) {
            if (rows.get(i).sourceId !== page.focusSourceId)
                continue
            if (fallback < 0)
                fallback = i
            if (!page.isActivePhase(rows.get(i).phase))
                continue
            page.showRowAt(i)
            return
        }
        if (fallback >= 0)
            page.showRowAt(fallback)
    }

    function showRowAt(index) {
        list.positionViewAtIndex(index, ListView.Contain)
        page.highlightedKey = rows.get(index).key
        highlightTimer.restart()
    }

    function rowDataForKey(key) {
        for (let i = 0; i < rows.count; i++) {
            const item = rows.get(i)
            if (item.key === key)
                return item
        }
        return null
    }

    function openRowContext(key, point) {
        var item = page.rowDataForKey(key)
        if (item !== null)
            transferContextMenu.openFor(item, point)
    }

    function retryFailedTransfers() {
        if (page.backend)
            page.backend.retryFailedTransfers(page.direction)
    }

    readonly property string clearConfirmMessage: page.isUpload
        ? qsTr("将清空所有已完成的上传记录。\n"
               + "进行中、排队、暂停、失败与已中断的上传记录会保留。确定清空？")
        : qsTr("将清空所有已完成的下载记录。\n"
               + "进行中、排队、暂停、失败与已中断的下载记录会保留。确定清空？")
    readonly property string cancelAllConfirmMessage: page.isUpload
        ? qsTr("将取消所有上传任务（包括进行中、排队和已暂停）。\n"
               + "上传会停止并丢弃断点，之后只能从头重试。确定取消全部上传？")
        : qsTr("将取消所有下载任务（包括进行中、排队和已暂停）。\n"
               + "未完成下载的断点会被删除。已下载完成的文件会保留。确定取消全部下载？")
    property string pendingRemoveKey: ""
    property string pendingRemoveName: ""
    property bool pendingRemoveIsFolder: false
    property int pendingRemoveChildCount: 0
    readonly property string removeRecordMessage: {
        if (page.pendingRemoveIsFolder && page.pendingRemoveChildCount > 0) {
            return (page.isUpload
                    ? qsTr("将从上传历史中移除文件夹「%1」及整批 %2 条子记录。\n"
                           + "本地源文件与上传断点都会保留。确定移除？")
                    : qsTr("将从下载历史中移除文件夹「%1」及整批 %2 条子记录。\n"
                           + "本地源文件、已下载文件和断点都会保留。确定移除？"))
                .arg(page.pendingRemoveName)
                .arg(page.pendingRemoveChildCount)
        }
        return (page.isUpload
                ? qsTr("将从上传历史中移除「%1」。\n"
                       + "本地源文件与上传断点都会保留。确定移除？")
                : qsTr("将从下载历史中移除「%1」。\n"
                       + "本地源文件、已下载文件和断点都会保留。确定移除？"))
            .arg(page.pendingRemoveName)
    }

    function confirmClear() {
        if (page.backend)
            clearDialog.open()
    }

    function confirmCancelAll() {
        if (page.backend && (page.activeCount > 0 || page.pausedCount > 0))
            cancelAllDialog.open()
    }

    function confirmRemoveRecord(key, name, isFolder, childCount) {
        if (!page.backend)
            return
        page.pendingRemoveKey = key
        page.pendingRemoveName = name
        page.pendingRemoveIsFolder = isFolder
        page.pendingRemoveChildCount = childCount
        removeRecordDialog.open()
    }

    ColumnLayout {
        anchors.fill: parent
        // 内容铺满页面，左右留白由表头 / 行内边距提供；条悬浮在右侧留白里
        anchors.topMargin: metrics.pageMargin
        anchors.bottomMargin: metrics.pageMargin
        spacing: theme.gapXs

        TransferTableHeader {
            Layout.fillWidth: true
            showRate: page.showRate
            showSize: page.showSize
        }

        Item {
            id: listHost
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: list
                objectName: "transferList"
                anchors.fill: parent
                clip: true
                spacing: 0
                model: rows
                boundsBehavior: Flickable.StopAtBounds
                onContentHeightChanged: scrollMemory.restore()
                // 切换展开项会重挂模型强制重排；缓存中的旧委托在 reset 时
                // 会刷 `DelegateModel::cancel: index out range`（QTBUG-66749
                // 同类）。只在展开期间关闭预加载，收起后恢复。
                cacheBuffer: page.expandedKey.length > 0 ? 0 : 400
                ScrollBar.vertical: KScrollBar {}

                delegate: TransferMainRow {
                    width: list.width
                    live: page.liveByKey
                    showSize: page.showSize
                    showRate: page.showRate
                    flash: key === page.highlightedKey
                    onToggleRequested: function(rowKey) {
                        page.toggleRow(rowKey)
                    }
                    onPauseRequested: function(rowKey) {
                        page.backend.pauseTransfer(rowKey)
                    }
                    onResumeRequested: function(rowKey) {
                        page.backend.resumeTransfer(rowKey)
                    }
                    onCancelRequested: function(rowKey) {
                        page.backend.cancelTransfer(rowKey)
                    }
                    onRetryRequested: function(rowKey) {
                        page.backend.retryTransfer(rowKey)
                    }
                    onRevealRequested: function(rowKey) {
                        page.backend.revealTransfer(rowKey)
                    }
                    onContextRequested: function(rowKey, point) {
                        page.openRowContext(rowKey, point)
                    }
                }

                Label {
                    objectName: "emptyHint"
                    anchors.centerIn: parent
                    visible: list.count === 0
                    text: page.isUpload
                          ? qsTr("暂无上传任务\n可在文件页「添加」菜单上传文件或文件夹")
                          : qsTr("暂无下载任务\n可在文件页右键下载文件或文件夹")
                    horizontalAlignment: Text.AlignHCenter
                    color: theme.textMuted
                    font.pixelSize: theme.fontBody
                }
            }

            ScrollFirstClickArea {
                id: firstClickArea
                view: list
                scrollBarSlot: metrics.scrollBarSlot
                z: 0

                onClickedAt: function (index, modifiers, position) {
                    const item = list.itemAtIndex(index)
                    firstClickArea.invokeFirstClick(
                        item, index, 0, position.x, position.y)
                }
            }

            TransferStickyRow {
                width: list.width
                rowData: page.expandedRowData
                live: page.liveByKey
                wheelTarget: list
                showSize: page.showSize
                showRate: page.showRate
                flash: page.expandedRowData !== null
                       && page.expandedRowData.key === page.highlightedKey
                visible: page.stickyVisible
                anchors.left: list.left
                anchors.top: list.top
                z: 2
                onToggleRequested: function(rowKey) {
                    page.toggleRow(rowKey)
                }
                onPauseRequested: function(rowKey) {
                    page.backend.pauseTransfer(rowKey)
                }
                onResumeRequested: function(rowKey) {
                    page.backend.resumeTransfer(rowKey)
                }
                onCancelRequested: function(rowKey) {
                    page.backend.cancelTransfer(rowKey)
                }
                onRetryRequested: function(rowKey) {
                    page.backend.retryTransfer(rowKey)
                }
                onRevealRequested: function(rowKey) {
                    page.backend.revealTransfer(rowKey)
                }
                onContextRequested: function(rowKey, point) {
                    page.openRowContext(rowKey, point)
                }
            }
        }
    }

    TransferContextMenu {
        id: transferContextMenu
        backend: page.backend
        onPauseRequested: function(key) {
            if (page.backend)
                page.backend.pauseTransfer(key)
        }
        onResumeRequested: function(key) {
            if (page.backend)
                page.backend.resumeTransfer(key)
        }
        onCancelRequested: function(key) {
            if (page.backend)
                page.backend.cancelTransfer(key)
        }
        onRetryRequested: function(key) {
            if (page.backend)
                page.backend.retryTransfer(key)
        }
        onRevealRequested: function(key) {
            if (page.backend)
                page.backend.revealTransfer(key)
        }
        onRemoveRequested: function(key, name, isFolder, childCount) {
            page.confirmRemoveRecord(key, name, isFolder, childCount)
        }
    }

    KDialog {
        id: clearDialog
        objectName: "clearConfirmDialog"
        parent: Overlay.overlay
        title: qsTr("清空%1记录").arg(page.directionLabel)
        modal: true
        anchors.centerIn: Overlay.overlay
        width: 380 + leftPadding + rightPadding
        footer: DialogFooter {
            objectName: "clearConfirmBox"
            outerMargin: clearDialog.padding
            onOkClicked: {
                if (page.backend)
                    page.backend.clearFinishedTransfers(page.direction)
                clearDialog.close()
            }
            onCancelClicked: clearDialog.close()
        }

        Label {
            objectName: "clearConfirmText"
            text: page.clearConfirmMessage
            wrapMode: Text.Wrap
            width: 380
        }
    }

    KDialog {
        id: cancelAllDialog
        objectName: "cancelAllConfirmDialog"
        parent: Overlay.overlay
        title: qsTr("取消全部%1").arg(page.directionLabel)
        modal: true
        anchors.centerIn: Overlay.overlay
        width: 420 + leftPadding + rightPadding
        footer: DialogFooter {
            objectName: "cancelAllConfirmBox"
            outerMargin: cancelAllDialog.padding
            okObjectName: "cancelAllConfirmButton"
            okText: qsTr("取消全部")
            okVariant: "danger"
            onOkClicked: {
                if (page.backend)
                    page.backend.cancelAllTransfers(page.direction)
                cancelAllDialog.close()
            }
            onCancelClicked: cancelAllDialog.close()
        }

        Label {
            objectName: "cancelAllConfirmText"
            text: page.cancelAllConfirmMessage
            wrapMode: Text.Wrap
            width: 420
        }

    }

    KDialog {
        id: removeRecordDialog
        objectName: "removeRecordConfirmDialog"
        parent: Overlay.overlay
        title: qsTr("移除%1记录").arg(page.directionLabel)
        modal: true
        anchors.centerIn: Overlay.overlay
        width: 440 + leftPadding + rightPadding
        footer: DialogFooter {
            objectName: "removeRecordConfirmBox"
            outerMargin: removeRecordDialog.padding
            okObjectName: "removeRecordConfirmButton"
            okText: qsTr("移除")
            okVariant: "danger"
            onOkClicked: {
                var key = page.pendingRemoveKey
                if (page.backend && key.length > 0)
                    page.backend.removeTransfer(key)
                removeRecordDialog.close()
            }
            onCancelClicked: removeRecordDialog.close()
        }

        Label {
            objectName: "removeRecordConfirmText"
            text: page.removeRecordMessage
            wrapMode: Text.Wrap
            width: 440
        }
    }
}
