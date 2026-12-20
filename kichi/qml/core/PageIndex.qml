import QtQuick

// 侧栏、页头和页面栈共用同一组索引；新增页面时只改这里。
QtObject {
    readonly property int files: 0
    readonly property int shares: 1
    // 传输分组：上传 / 下载各自占一页，云下载沿用原离线任务页与 TasksPage。
    readonly property int upload: 2
    readonly property int trash: 3
    // 设置是独立窗口，不占页面索引与页面栈
    readonly property int recentSaved: 4
    readonly property int playbackHistory: 5
    readonly property int starred: 6
    readonly property int download: 7
    readonly property int cloudDownload: 8

    readonly property var libraryPages: [recentSaved, playbackHistory, starred]
    readonly property var transferPages: [upload, download, cloudDownload]
}
