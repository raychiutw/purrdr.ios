import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 磁碟滿了(`files_disk_full`)與檔案正在使用(`files_in_use`)的說明(#1732):兩個都代表這一項沒有做;
/// 批次逐項顯示、儲存文字檔保留打好的內容;較舊的主機沒回報原因時只給一般說明,不說成連不上。
@MainActor
@Suite("檔案操作失敗原因:磁碟滿了、檔案正在使用")
struct HostFileFailureReasonTests {
    nonisolated static let diskFull = "This host is out of disk space, so this wasn’t done. Free up some space on the host first."
    nonisolated static let inUse = "Another app on the host is using this, so this wasn’t done. Close that app, then try again."
    nonisolated static let general = "The host couldn’t finish this."

    static func error(_ code: String) -> HostFileManagementError {
        HostFileManagementError(code: code, message: "")!
    }

    @Test("批次刪除:每一項各自顯示原因,成功的照常算完成")
    func batchItems() async throws {
        let env = await FileOperationsModelTests.loaded()
        let ops = try #require(env.model.fileOperations)
        env.operations.failItems([
            "\(FileOperationsModelTests.home)/notes.txt": "files_disk_full",
            "\(FileOperationsModelTests.home)/README.md": "files_in_use",
        ])

        ops.requestDelete(["ledger", "notes.txt", "README.md"])
        await ops.confirmDelete()
        await ops.confirmDelete()

        let outcome = try #require(ops.outcome)
        #expect(outcome.succeeded == 1)
        #expect(outcome.failures.map(\.message) == [Self.diskFull, Self.inUse])
    }

    @Test("改名與新增資料夾:整個操作失敗時說明原因", arguments: [
        ("files_disk_full", diskFull), ("files_in_use", inUse),
    ])
    func renameAndMakeFolder(code: String, text: String) async throws {
        let env = await FileOperationsModelTests.loaded()
        let ops = try #require(env.model.fileOperations)
        env.operations.failWhole(with: Self.error(code))

        ops.beginRename("notes.txt")
        ops.renaming?.draft = "other.txt"
        await ops.commitRename()
        #expect(ops.notice?.text == text)

        ops.notice = nil
        ops.beginCreateFolder()
        ops.folderName = "new"
        await ops.commitCreateFolder()
        #expect(ops.notice?.text == text)
    }

    @Test("儲存文字檔失敗:說明原因,打好的內容還在", arguments: [
        ("files_disk_full", diskFull), ("files_in_use", inUse),
    ])
    func saveTextKeepsContent(code: String, text: String) async {
        let editor = FakeHostTextEditing(files: [TextFileEditorModelTests.path: "hello"])
        let model = TextFileEditorModelTests.model(editor)
        await model.load()
        editor.failWrites(with: Self.error(code))
        model.text = "edited"

        await model.save()

        #expect(model.notice?.text == text)
        #expect(model.text == "edited")
        #expect(model.hasUnsavedChanges)
    }

    @Test("較舊的主機只回 internal_error:一般說明,不猜原因、不說成連不上")
    func olderHost() async throws {
        let env = await FileOperationsModelTests.loaded()
        let ops = try #require(env.model.fileOperations)
        env.operations.failWhole(with: HostFileManagementError.other(code: "internal_error", message: ""))

        ops.beginCreateFolder()
        ops.folderName = "new"
        await ops.commitCreateFolder()

        #expect(ops.notice?.text == Self.general)
    }
}
