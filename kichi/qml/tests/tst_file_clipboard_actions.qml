import QtQuick
import QtTest
import "../files"

// 剪贴板与文件页交互层的接线：快捷键参数、显式菜单快照、动作完成后的消耗，
// 以及搜索 / 加载 / 未同步临时行等边界状态。
TestCase {
    name: "FileClipboardActions"
    when: windowShown
    width: 480
    height: 320

    QtObject {
        id: backend

        property bool filesLoading: false
        property string authState: "signedIn"
        property string currentDirId: "source"
        property var breadcrumb: ["全部文件", "源目录"]
        property var fileActionIds: []
        property int pasteCalls: 0
        property bool pasteCopy: false
        property var pasteIds: []
        property string pasteSource: ""
        property string pasteTarget: ""
        property string pasteTargetName: ""
        property bool acceptPaste: true

        function pasteEntries(copy, ids, sourceId, targetId, targetName) {
            pasteCalls += 1
            pasteCopy = copy
            pasteIds = ids.slice()
            pasteSource = sourceId
            pasteTarget = targetId
            pasteTargetName = targetName
            return acceptPaste
        }
    }

    FileSelection {
        id: selection
    }

    FileClipboard {
        id: clipboard
    }

    FilePageInteraction {
        id: interaction

        backend: backend
        selection: selection
        clipboard: clipboard
    }

    readonly property var entries: [
        { id: "a", name: "甲.mkv", kind: "file" },
        { id: "b", name: "乙", kind: "folder" },
        { id: "pending", name: "同步中", kind: "folder", pending: true }
    ]

    function init() {
        backend.filesLoading = false
        backend.authState = "signedIn"
        backend.currentDirId = "source"
        backend.breadcrumb = ["全部文件", "源目录"]
        backend.fileActionIds = []
        backend.pasteCalls = 0
        backend.pasteCopy = false
        backend.pasteIds = []
        backend.pasteSource = ""
        backend.pasteTarget = ""
        backend.pasteTargetName = ""
        backend.acceptPaste = true
        interaction.entries = entries.slice(0, 2)
        selection.clear()
        clipboard.clear()
    }

    function keyEvent(key) {
        return {
            modifiers: Qt.ControlModifier,
            key: key,
            accepted: false
        }
    }

    function test_shortcuts_stage_copy_and_cut() {
        selection.selectAll(interaction.entries)

        const copyEvent = keyEvent(Qt.Key_C)
        interaction.handleKey(copyEvent)
        compare(copyEvent.accepted, true)
        compare(clipboard.mode, "copy")
        compare(clipboard.ids().join(","), "a,b")
        compare(clipboard.sourceDirId, "source")

        const cutEvent = keyEvent(Qt.Key_X)
        interaction.handleKey(cutEvent)
        compare(cutEvent.accepted, true)
        compare(clipboard.mode, "cut")
        compare(clipboard.ids().join(","), "a,b")
    }

    function test_paste_passes_mode_source_target_and_target_name() {
        selection.selectAll(interaction.entries)
        interaction.copySelection()
        backend.currentDirId = "target"
        backend.breadcrumb = ["全部文件", "归档"]

        const event = keyEvent(Qt.Key_V)
        interaction.handleKey(event)

        compare(event.accepted, true)
        compare(backend.pasteCalls, 1)
        compare(backend.pasteCopy, true)
        compare(backend.pasteIds.join(","), "a,b")
        compare(backend.pasteSource, "source")
        compare(backend.pasteTarget, "target")
        compare(backend.pasteTargetName, "归档")

        clipboard.stage("cut", interaction.entries, "source")
        backend.currentDirId = "elsewhere"
        backend.breadcrumb = ["全部文件", "其它"]
        interaction.pasteClipboard()
        compare(backend.pasteCalls, 2)
        compare(backend.pasteCopy, false, "剪切必须传 copy=false")
    }

    function test_explicit_menu_snapshot_does_not_follow_changed_selection() {
        selection.selectOnly("b")

        verify(interaction.copySelectionSnapshot(["a", "b"]))
        compare(clipboard.ids().join(","), "a,b",
                "菜单点击应使用打开菜单时的快照")
    }

    function test_incomplete_selection_is_rejected_as_a_whole() {
        const all = entries
        interaction.entries = all
        selection.selectedIds = ({ a: true, pending: true })

        verify(!interaction.canStageSelection(null))
        verify(!interaction.copySelection())
        compare(clipboard.count, 0)

        verify(!interaction.canStageSelection(["a", "missing"]))
        compare(clipboard.count, 0)
    }

    function test_blocked_or_locked_state_disables_clipboard_actions() {
        selection.selectOnly("a")
        backend.filesLoading = true
        verify(!interaction.copySelection())
        backend.filesLoading = false

        backend.fileActionIds = ["a"]
        verify(!interaction.copySelection())
        compare(clipboard.count, 0)

        clipboard.stage("copy", interaction.entries, "source")
        backend.currentDirId = "target"
        verify(!interaction.canPasteClipboard())
        backend.fileActionIds = []
        verify(interaction.canPasteClipboard())
    }

    function test_same_directory_cut_reaches_backend_for_feedback() {
        clipboard.stage("cut", interaction.entries, "source")

        verify(!interaction.canPasteClipboard(), "菜单应禁用同目录粘贴")
        interaction.pasteClipboard()
        compare(backend.pasteCalls, 1)
        compare(backend.pasteSource, "source")
        compare(backend.pasteTarget, "source")
    }

    function test_completion_consumes_only_successful_cut() {
        clipboard.stage("cut", interaction.entries, "source")
        interaction.handleFileActionDone("move", false, ["a", "b"])
        compare(clipboard.ids().join(","), "a,b", "失败保留剪切板")

        interaction.handleFileActionDone("move", true, ["a", "b"])
        compare(clipboard.count, 0)

        clipboard.stage("copy", interaction.entries, "source")
        interaction.handleFileActionDone("move", true, ["a", "b"])
        compare(clipboard.ids().join(","), "a,b",
                "剪贴板模式为复制，不因一次移动完成而清空")
    }

    function test_successful_permanent_delete_removes_clipboard_item() {
        clipboard.stage("copy", interaction.entries, "source")
        interaction.handleFileActionDone("trashDelete", true, ["a"])
        compare(clipboard.ids().join(","), "b")
    }
}
