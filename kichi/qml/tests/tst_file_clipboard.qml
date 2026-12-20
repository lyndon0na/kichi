import QtQuick
import QtTest
import "../files"

// 文件剪贴板逻辑：复制 / 剪切替换、快照隔离、同目录限制与动作完成后的消耗。
TestCase {
    name: "FileClipboard"
    when: windowShown
    width: 400
    height: 300

    Component {
        id: clipboardComponent
        FileClipboard {}
    }

    property var clipboard: null

    function init() {
        clipboard = clipboardComponent.createObject(parent)
        verify(clipboard !== null, "FileClipboard 创建失败")
    }

    function cleanup() {
        if (clipboard)
            clipboard.destroy()
        clipboard = null
    }

    function picked() {
        return clipboard.ids().join(",")
    }

    function sampleEntries() {
        return [
            { id: "a", name: "甲", kind: "file" },
            { id: "b", name: "乙", kind: "folder" },
            { id: "c", name: "丙", kind: "file" }
        ]
    }

    function test_copy_and_cut_replace_previous_contents() {
        clipboard.stage("copy", sampleEntries(), "dir-a")
        compare(clipboard.mode, "copy")
        compare(clipboard.sourceDirId, "dir-a")
        compare(picked(), "a,b,c")
        compare(clipboard.count, 3)
        verify(clipboard.hasItems)

        clipboard.stage("cut", [
            { id: "d", name: "丁", kind: "file" }
        ], "dir-b")
        compare(clipboard.mode, "cut")
        compare(clipboard.sourceDirId, "dir-b")
        compare(picked(), "d", "后一次复制或剪切替换全部旧内容")
        compare(clipboard.count, 1)
    }

    function test_stage_snapshots_input_entries() {
        const source = { id: "a", name: "原名称", kind: "file" }
        const entries = [source]

        clipboard.stage("copy", entries, "dir-a")
        compare(entries.length, 1, "不得修改传入数组")
        compare(source.name, "原名称", "不得修改传入对象")

        source.name = "新名称"
        source.kind = "folder"
        entries.push({ id: "b", name: "后来加入", kind: "file" })

        compare(clipboard.count, 1)
        compare(clipboard.items[0].name, "原名称")
        compare(clipboard.items[0].kind, "file")
        compare(picked(), "a")
    }

    function test_stage_filters_invalid_entries() {
        clipboard.stage("copy", [
            null,
            { id: "", name: "空 id" },
            { id: "   ", name: "空白 id" },
            { id: "trashed", name: "回收站", inTrash: true },
            { id: "pending", name: "临时行", pending: true },
            { id: "keep-file", name: "保留文件", kind: "file" },
            { id: "keep-folder", name: "保留目录", kind: "folder" }
        ], " dir-root ")

        compare(picked(), "keep-file,keep-folder")
        compare(clipboard.items[0].name, "保留文件")
        compare(clipboard.items[1].kind, "folder")
        compare(clipboard.sourceDirId, "dir-root",
                "来源目录 id 去掉首尾空白")
    }

    function test_invalid_stage_clears_existing_selection() {
        clipboard.stage("copy", sampleEntries(), "dir-a")
        clipboard.stage("link", sampleEntries(), "dir-b")
        compare(clipboard.mode, "")
        compare(clipboard.sourceDirId, "")
        compare(clipboard.count, 0)
        verify(!clipboard.hasItems)

        clipboard.stage("cut", sampleEntries(), "dir-a")
        clipboard.stage("copy", [{ id: "gone", inTrash: true }], "dir-b")
        compare(clipboard.count, 0, "没有有效条目时不能保留上一次内容")
        compare(clipboard.mode, "")
        compare(clipboard.sourceDirId, "")
    }

    function test_cut_rejects_source_directory_but_copy_can_duplicate_here() {
        verify(!clipboard.canPaste("dir-b"), "空剪贴板不能粘贴")

        clipboard.stage("copy", sampleEntries(), "dir-a")
        verify(clipboard.canPaste("dir-a"), "复制可在原目录生成副本")
        verify(clipboard.canPaste("dir-b"))
        verify(clipboard.canPaste(""))

        clipboard.stage("cut", sampleEntries(), "dir-a")
        verify(!clipboard.canPaste("dir-a"), "剪切不能移回源目录")
    }

    function test_root_directory_uses_empty_id() {
        clipboard.stage("cut", sampleEntries(), "")
        verify(!clipboard.canPaste(""), "根目录内不能粘贴回根目录")
        verify(!clipboard.canPaste(undefined), "缺省目标按根目录处理")
        verify(clipboard.canPaste("dir-child"))

        clipboard.stage("cut", sampleEntries(), "dir-child")
        verify(clipboard.canPaste(""), "根目录也可以作为粘贴目标")
    }

    function test_copy_success_does_not_consume_clipboard() {
        clipboard.stage("copy", sampleEntries(), "dir-a")
        clipboard.consume("copy", true, ["a", "b"])
        clipboard.consume("move", true, ["a", "b"])
        compare(picked(), "a,b,c")
        compare(clipboard.mode, "copy")
        compare(clipboard.sourceDirId, "dir-a")
        verify(clipboard.canPaste("dir-b"), "复制成功后仍可重复粘贴")
    }

    function test_successful_cut_clears_clipboard() {
        clipboard.stage("cut", sampleEntries(), "dir-a")
        clipboard.consume("move", true, ["a", "b", "c"])
        compare(clipboard.count, 0)
        compare(clipboard.mode, "")
        compare(clipboard.sourceDirId, "")
        verify(!clipboard.hasItems)
        verify(!clipboard.canPaste("dir-b"))
    }

    function test_failed_or_unrelated_action_keeps_clipboard() {
        clipboard.stage("cut", sampleEntries(), "dir-a")

        clipboard.consume("move", false, ["a", "b", "c"])
        compare(picked(), "a,b,c", "移动失败必须保留原内容")
        compare(clipboard.mode, "cut")
        compare(clipboard.sourceDirId, "dir-a")

        clipboard.consume("delete", true, ["a"])
        clipboard.consume("copy", true, ["b"])
        compare(picked(), "a,b,c", "其它成功动作不消耗剪切板")
        compare(clipboard.mode, "cut")
    }

    function test_partial_move_keeps_remaining_items() {
        clipboard.stage("cut", sampleEntries(), "dir-a")
        clipboard.consume("move", true, ["b"])
        compare(picked(), "a,c")
        compare(clipboard.count, 2)
        compare(clipboard.mode, "cut")
        compare(clipboard.sourceDirId, "dir-a")

        clipboard.consume("move", true, ["a", "c"])
        compare(clipboard.count, 0)
        compare(clipboard.mode, "")
        compare(clipboard.sourceDirId, "")
    }

    function test_remove_ids_drops_entries_deleted_elsewhere() {
        clipboard.stage("copy", sampleEntries(), "dir-a")
        clipboard.removeIds(["b", "not-present"])
        compare(picked(), "a,c")
        compare(clipboard.mode, "copy")
        compare(clipboard.sourceDirId, "dir-a")

        clipboard.removeIds(["a", "c"])
        compare(clipboard.count, 0)
        compare(clipboard.mode, "")
        compare(clipboard.sourceDirId, "")
    }

    function test_remove_ids_without_matches_is_noop() {
        clipboard.stage("cut", sampleEntries(), "dir-a")
        clipboard.removeIds([])
        clipboard.removeIds(["not-present"])
        compare(picked(), "a,b,c")
        compare(clipboard.mode, "cut")
        compare(clipboard.sourceDirId, "dir-a")
    }

    function test_clear_resets_all_state() {
        clipboard.stage("cut", sampleEntries(), "dir-a")
        clipboard.clear()
        compare(clipboard.mode, "")
        compare(clipboard.count, 0)
        compare(clipboard.sourceDirId, "")
        verify(!clipboard.hasItems)
        verify(!clipboard.canPaste("dir-b"))
    }
}
