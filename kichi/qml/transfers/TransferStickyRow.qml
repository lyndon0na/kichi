import QtQuick

// 文件夹子行滚动时，在列表顶部叠一层与父行同款的吸附行。
//
// 不把父行从 ListModel 里搬走：原父行仍占自己的位置，离开子文件范围后
// 这层自然隐藏。数据仍由页面传入，进度通过 transferLive 单独刷新。
Item {
    id: stickyRow

    property var rowData: null
    property var live: ({})
    property var wheelTarget: null
    property bool showSize: true
    property bool showRate: true
    property bool flash: false

    signal toggleRequested(string key)
    signal pauseRequested(string key)
    signal resumeRequested(string key)
    signal cancelRequested(string key)
    signal retryRequested(string key)
    signal revealRequested(string key)
    signal contextRequested(string key, point position)

    objectName: "transferStickyRow"
    implicitHeight: density.rowHeight
    height: implicitHeight

    function value(field, fallback) {
        if (stickyRow.rowData === null || stickyRow.rowData === undefined)
            return fallback
        var result = stickyRow.rowData[field]
        return result === undefined || result === null ? fallback : result
    }

    TransferTableDensity { id: density }

    // 吸附层盖在 ListView 上方，滚轮落在父行上时仍交给下面的列表。
    WheelHandler {
        target: stickyRow.wheelTarget
        property: "contentY"
        orientation: Qt.Vertical
    }

    TransferMainRow {
        anchors.fill: parent
        key: stickyRow.value("key", "")
        name: stickyRow.value("name", "")
        sourceId: stickyRow.value("sourceId", "")
        direction: stickyRow.value("direction", "download")
        phase: stickyRow.value("phase", "")
        stateText: stickyRow.value("stateText", "")
        running: stickyRow.value("running", false)
        progress: stickyRow.value("progress", 0)
        progressText: stickyRow.value("progressText", "")
        sizeText: stickyRow.value("sizeText", "")
        detail: stickyRow.value("detail", "")
        path: stickyRow.value("path", "")
        folder: stickyRow.value("folder", true)
        childCount: stickyRow.value("childCount", 0)
        failedCount: stickyRow.value("failedCount", 0)
        failedDirs: stickyRow.value("failedDirs", 0)
        depth: 0
        rowKind: "folder"
        parentKey: ""
        expandable: stickyRow.value("expandable", true)
        expanded: true
        sticky: true
        live: stickyRow.live
        showSize: stickyRow.showSize
        showRate: stickyRow.showRate
        flash: stickyRow.flash
        onToggleRequested: function(key) { stickyRow.toggleRequested(key) }
        onPauseRequested: function(key) { stickyRow.pauseRequested(key) }
        onResumeRequested: function(key) { stickyRow.resumeRequested(key) }
        onCancelRequested: function(key) { stickyRow.cancelRequested(key) }
        onRetryRequested: function(key) { stickyRow.retryRequested(key) }
        onRevealRequested: function(key) { stickyRow.revealRequested(key) }
        onContextRequested: function(key, position) {
            stickyRow.contextRequested(key, position)
        }
    }
}
