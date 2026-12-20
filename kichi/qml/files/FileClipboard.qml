pragma ComponentBehavior: Bound

import QtQuick

// 文件页的应用内剪贴板状态（纯逻辑，不画界面）。
//
// 只保存选中条目的快照和来源目录，不持有页面模型或后端对象。
// `sourceDirId` 为空串表示根目录；剪贴板只在当前账号会话内有效，
// 登录状态与页面可用性由调用方负责清理和禁用。
QtObject {
    id: clipboard

    property string mode: ""
    property var items: []
    property string sourceDirId: ""

    readonly property int count: items ? items.length : 0
    readonly property bool hasItems: count > 0

    function ids() {
        const result = []
        for (let i = 0; i < clipboard.count; ++i)
            result.push(clipboard.items[i].id)
        return result
    }

    function stage(nextMode, entries, dirId) {
        if (nextMode !== "copy" && nextMode !== "cut") {
            clear()
            return
        }
        const snapshot = []
        const total = entries ? entries.length : 0
        for (let i = 0; i < total; ++i) {
            const entry = entries[i]
            if (!entry || typeof entry !== "object")
                continue
            const id = String(entry.id === undefined || entry.id === null
                              ? "" : entry.id).trim()
            if (id.length === 0
                    || entry.inTrash === true
                    || entry.pending === true)
                continue
            snapshot.push({
                id: id,
                name: String(entry.name || ""),
                kind: String(entry.kind || "")
            })
        }
        if (snapshot.length === 0) {
            clear()
            return
        }
        clipboard.sourceDirId = String(dirId === undefined || dirId === null
                                      ? "" : dirId).trim()
        clipboard.items = snapshot
        clipboard.mode = nextMode
    }

    function canPaste(targetDirId) {
        if (!clipboard.hasItems)
            return false
        const target = String(targetDirId === undefined || targetDirId === null
                              ? "" : targetDirId).trim()
        // 剪切是移动，目标目录不能还是源目录；复制允许留在原目录生成副本。
        return clipboard.mode === "copy" || target !== clipboard.sourceDirId
    }

    function consume(action, ok, movedIds) {
        if (clipboard.mode !== "cut" || action !== "move" || ok !== true)
            return
        removeIds(movedIds)
    }

    function removeIds(goneIds) {
        if (!clipboard.hasItems || !goneIds || goneIds.length === 0)
            return
        const gone = ({})
        for (let i = 0; i < goneIds.length; ++i) {
            const id = String(goneIds[i] === undefined || goneIds[i] === null
                              ? "" : goneIds[i]).trim()
            if (id.length > 0)
                gone[id] = true
        }
        const kept = []
        for (let i = 0; i < clipboard.count; ++i) {
            const item = clipboard.items[i]
            if (gone[item.id] !== true)
                kept.push(item)
        }
        if (kept.length === clipboard.count)
            return
        if (kept.length === 0) {
            clear()
            return
        }
        clipboard.items = kept
    }

    function clear() {
        clipboard.mode = ""
        clipboard.items = []
        clipboard.sourceDirId = ""
    }
}
