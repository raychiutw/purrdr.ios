import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 檔案頁的寫入動作(#1141、spec #1131 故事 11~16、34):永久刪除要確認(資料夾再確認一次)、重新命名、新增資料夾、
/// 移動與複製(目的地限允許的根目錄)、多選批次(全部成功或列出失敗項目)、唯讀停用。
@MainActor
@Suite("檔案頁:寫入動作")
struct FileOperationsModelTests {
    static let home = "/Users/demo"

    @MainActor final class Env {
        let files: FakeHostFileManagement
        let operations = FakeHostFileOperations()
        let model: FolderBrowserModel

        init() {
            let files = FakeHostFileManagement(
                roots: [HostFilesRoot(path: FileOperationsModelTests.home, isDefault: true), HostFilesRoot(path: "/srv/data", isDefault: false)],
                folders: [
                    FileOperationsModelTests.home: [
                        HostFilesEntry(name: "ledger", isDirectory: true), HostFilesEntry(name: "notes.txt", isDirectory: false, size: 12),
                        HostFilesEntry(name: "README.md", isDirectory: false, size: 3),
                    ],
                    "\(FileOperationsModelTests.home)/ledger": [HostFilesEntry(name: "inner", isDirectory: true)],
                    "\(FileOperationsModelTests.home)/ledger/inner": [],
                    "/srv/data": [HostFilesEntry(name: "archive", isDirectory: true)],
                    "/srv/data/archive": [],
                ])
            self.files = files
            let box = ReadOnlyBox()
            let operations = operations
            model = FolderBrowserModel(
                listing: HostFilesFolderListing(files: files), folders: HostFolders(transport: FolderBrowserModelTests.Uploader()),
                hostName: "Studio Mac", files: files, downloader: nil, operations: operations, isReadOnly: { box.value })
            readOnlyBox = box
        }

        let readOnlyBox: ReadOnlyBox
        func setReadOnly(_ value: Bool) { readOnlyBox.value = value }
    }

    @MainActor final class ReadOnlyBox { var value = false }

    static func loaded() async -> Env {
        let env = Env()
        await env.model.load()
        return env
    }

    // MARK: - 永久刪除

    @Test("刪除檔案:先確認一次,確認後送出並重新整理;沒確認前不送")
    func deleteFileNeedsConfirmation() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)

        ops.requestDelete(["notes.txt"])
        #expect(ops.deleteStep == .confirm(names: ["notes.txt"]))
        #expect(env.operations.calls.isEmpty)

        await ops.confirmDelete()

        #expect(env.operations.calls == [.delete(paths: ["\(Self.home)/notes.txt"], dryRun: false)])
        #expect(ops.deleteStep == nil)
        #expect(ops.outcome == .init(action: .deleted, succeeded: 1, failures: []))
        #expect(env.files.listCalls.count == 2)
    }

    @Test("取消刪除:什麼都不送")
    func cancelDelete() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)

        ops.requestDelete(["notes.txt"])
        ops.cancelDelete()
        await ops.confirmDelete()

        #expect(env.operations.calls.isEmpty)
    }

    @Test("刪除資料夾:第一次確認後先 dry_run 列出數量,再確認第二次才真的刪")
    func deleteFolderConfirmsTwice() async throws {
        let env = await Self.loaded()
        env.operations.setCount(of: "\(Self.home)/ledger", files: 12, directories: 3)
        let ops = try #require(env.model.fileOperations)

        ops.requestDelete(["ledger", "notes.txt"])
        await ops.confirmDelete()

        #expect(ops.deleteStep == .confirmFolders(names: ["ledger", "notes.txt"], preview: HostFileDeletePreview(files: 13, directories: 3)))
        #expect(env.operations.calls == [.delete(paths: ["\(Self.home)/ledger", "\(Self.home)/notes.txt"], dryRun: true)])

        await ops.confirmDelete()

        #expect(env.operations.calls.last == .delete(paths: ["\(Self.home)/ledger", "\(Self.home)/notes.txt"], dryRun: false))
        #expect(ops.outcome?.isCompleteSuccess == true)
        #expect(ops.deleteStep == nil)
    }

    @Test("批次刪除有失敗:列出失敗的項目與原因,失敗的留在選取裡")
    func batchDeleteListsFailures() async throws {
        let env = await Self.loaded()
        env.operations.failItems(["\(Self.home)/notes.txt": "files_permission_denied"])
        let ops = try #require(env.model.fileOperations)

        ops.beginSelecting()
        ops.toggle("notes.txt")
        ops.toggle("README.md")
        ops.requestDelete(ops.selectedNames)
        await ops.confirmDelete()

        let outcome = try #require(ops.outcome)
        #expect(outcome.succeeded == 1)
        #expect(outcome.failures.map(\.name) == ["notes.txt"])
        #expect(outcome.failures.first?.message == "Purrdr isn’t allowed to change this, so nothing was changed.")
        #expect(ops.selection == ["notes.txt"])
        #expect(ops.isSelecting)
    }

    @Test("批次全部成功:結束多選")
    func batchSuccessEndsSelecting() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)

        ops.beginSelecting()
        ops.selectAll(["notes.txt", "README.md"])
        ops.requestDelete(ops.selectedNames)
        await ops.confirmDelete()

        #expect(ops.outcome?.isCompleteSuccess == true)
        #expect(!ops.isSelecting)
        #expect(ops.selection.isEmpty)
    }

    // MARK: - 重新命名與新增資料夾

    @Test("重新命名:同名、含分隔符號、空白都擋在本機;改成新名字就送出並重新整理")
    func rename() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)

        ops.beginRename("notes.txt")
        #expect(ops.renameProblem == .unchanged)
        ops.renaming?.draft = "README.md"
        #expect(ops.renameProblem == .exists)
        ops.renaming?.draft = "a/b"
        #expect(ops.renameProblem == .containsSeparator)
        ops.renaming?.draft = "  "
        #expect(ops.renameProblem == .empty)
        await ops.commitRename()
        #expect(env.operations.calls.isEmpty)

        ops.renaming?.draft = "todo.txt"
        #expect(ops.renameProblem == nil)
        await ops.commitRename()

        #expect(env.operations.calls == [.rename(path: "\(Self.home)/notes.txt", newName: "todo.txt")])
        #expect(ops.renaming == nil)
        #expect(ops.outcome?.action == .renamed)
    }

    @Test("主機拒絕同名(files_already_exists):顯示說明,不當成成功")
    func renameRejectedByHost() async throws {
        let env = await Self.loaded()
        env.operations.failItems(["\(Self.home)/notes.txt": "files_already_exists"])
        let ops = try #require(env.model.fileOperations)

        ops.beginRename("notes.txt")
        ops.renaming?.draft = "other.txt"
        await ops.commitRename()

        #expect(ops.notice?.text == "Something with this name is already there.")
        #expect(ops.outcome == nil)
    }

    @Test("新增資料夾:建在目前的資料夾裡;已有同名的擋在本機")
    func createFolder() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)

        ops.beginCreateFolder()
        ops.folderName = "ledger"
        #expect(ops.folderNameProblem == .exists)
        ops.folderName = "reports"
        #expect(ops.folderNameProblem == nil)
        await ops.commitCreateFolder()

        #expect(env.operations.calls == [.mkdir(path: "\(Self.home)/reports")])
        #expect(!ops.isCreatingFolder)
        #expect(ops.outcome?.action == .createdFolder)
    }

    // MARK: - 移動與複製

    @Test("移動:目的地挑選從目前資料夾開始,可選允許的另一個根目錄;確認後送出")
    func moveToAnotherRoot() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)

        ops.beginTransfer(.move, names: ["notes.txt"])
        let picker = try #require(ops.transfer?.picker)
        await picker.load()
        #expect(picker.path == Self.home)
        #expect(picker.phase == .folders(["ledger"]))
        // 回到根目錄清單(上一層 /Users 不在允許範圍內)。
        await picker.goUp()
        #expect(picker.phase == .roots([HostFilesRoot(path: Self.home, isDefault: true), HostFilesRoot(path: "/srv/data", isDefault: false)]))
        #expect(!picker.canChoose)
        await picker.open(root: HostFilesRoot(path: "/srv/data", isDefault: false))
        await picker.open("archive")
        #expect(picker.path == "/srv/data/archive")

        await ops.confirmTransfer()

        #expect(env.operations.calls == [.move(paths: ["\(Self.home)/notes.txt"], destination: "/srv/data/archive")])
        #expect(ops.transfer == nil)
        #expect(ops.outcome == .init(action: .moved, succeeded: 1, failures: []))
    }

    @Test("目的地的路徑列:從允許的根目錄開始,範圍外的上層不列;可點回上面那一層")
    func destinationPathStartsAtAllowedRoot() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)
        ops.beginTransfer(.move, names: ["notes.txt"])
        let picker = try #require(ops.transfer?.picker)
        await picker.load()
        await picker.open("ledger")

        #expect(picker.breadcrumbs.map(\.path) == [Self.home, "\(Self.home)/ledger"])
        await picker.go(to: try #require(picker.breadcrumbs.first))
        #expect(picker.path == Self.home)
        #expect(picker.breadcrumbs.map(\.path) == [Self.home])
    }

    @Test("打不開的目的地不能選;往上一層可以離開")
    func failedDestinationCannotBeChosen() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)
        ops.beginTransfer(.move, names: ["notes.txt"])
        let picker = try #require(ops.transfer?.picker)
        await picker.load()
        await picker.open("missing")

        #expect(!picker.canChoose)
        await ops.confirmTransfer()
        #expect(env.operations.calls.isEmpty)
        await picker.goUp()
        #expect(picker.path == Self.home)
        #expect(picker.canChoose)
    }

    @Test("換目的地的途中不能確認:讀完、畫面換上之後才會移動")
    func cannotConfirmWhileOpeningDestination() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)
        ops.beginTransfer(.move, names: ["notes.txt"])
        let picker = try #require(ops.transfer?.picker)
        await picker.load()

        let (gate, release) = AsyncStream<Void>.makeStream()
        let (arrived, arrive) = AsyncStream<Void>.makeStream()
        env.files.setBeforeList {
            arrive.finish()
            for await _ in gate {}
        }
        let opening = Task { await picker.open("ledger") }
        for await _ in arrived {}
        #expect(picker.path == Self.home)
        #expect(!picker.canChoose)
        await ops.confirmTransfer()
        #expect(env.operations.calls.isEmpty)
        #expect(ops.transfer != nil)

        release.finish()
        await opening.value
        env.files.setBeforeList(nil)
        await ops.confirmTransfer()
        #expect(env.operations.calls == [.move(paths: ["\(Self.home)/notes.txt"], destination: "\(Self.home)/ledger")])
    }

    @Test("複製:逐項結果;同名被主機拒絕的列在失敗項目")
    func copyReportsFailures() async throws {
        let env = await Self.loaded()
        env.operations.failItems(["\(Self.home)/notes.txt": "files_already_exists"])
        let ops = try #require(env.model.fileOperations)

        ops.beginTransfer(.copy, names: ["notes.txt", "README.md"])
        let picker = try #require(ops.transfer?.picker)
        await picker.load()
        await picker.open("ledger")
        await ops.confirmTransfer()

        #expect(env.operations.calls == [.copy(paths: ["\(Self.home)/notes.txt", "\(Self.home)/README.md"], destination: "\(Self.home)/ledger")])
        let outcome = try #require(ops.outcome)
        #expect(outcome.failures == [.init(name: "notes.txt", message: "Something with this name is already in the destination.")])
        #expect(outcome.succeeded == 1)
    }

    @Test("不能把資料夾移進自己底下;移動到同一個資料夾沒有意義")
    func invalidDestinations() async throws {
        let env = await Self.loaded()
        let ops = try #require(env.model.fileOperations)

        ops.beginTransfer(.move, names: ["ledger"])
        let picker = try #require(ops.transfer?.picker)
        await picker.load()
        #expect(ops.transferProblem == "These items are already in this folder.")
        await picker.open("ledger")
        #expect(ops.transferProblem == "A folder can’t be put inside itself.")
        await ops.confirmTransfer()

        #expect(env.operations.calls.isEmpty)
    }

    // MARK: - 唯讀

    @Test("唯讀裝置:所有寫入動作都不動,沒有送出任何請求")
    func readOnlyDisablesEverything() async throws {
        let env = await Self.loaded()
        env.setReadOnly(true)
        let ops = try #require(env.model.fileOperations)

        #expect(!ops.canWrite)
        #expect(!ops.canAct)
        ops.beginSelecting()
        ops.requestDelete(["notes.txt"])
        ops.beginRename("notes.txt")
        ops.beginCreateFolder()
        ops.beginTransfer(.move, names: ["notes.txt"])

        #expect(!ops.isSelecting)
        #expect(ops.deleteStep == nil)
        #expect(ops.renaming == nil)
        #expect(!ops.isCreatingFolder)
        #expect(ops.transfer == nil)
        #expect(env.operations.calls.isEmpty)
    }

    @Test("主機回 read_only_device:說明這支裝置是唯讀")
    func hostRejectsReadOnlyDevice() async throws {
        let env = await Self.loaded()
        env.operations.failWhole(with: HostServiceError.readOnlyDevice)
        let ops = try #require(env.model.fileOperations)

        ops.requestDelete(["notes.txt"])
        await ops.confirmDelete()

        #expect(ops.notice?.text == "This device is paired read-only, so it can’t change files on this host.")
    }

    @Test("推入的下一層有自己的選取狀態與路徑")
    func childLevelHasOwnOperations() async throws {
        let env = await Self.loaded()
        let child = env.model.child(at: "\(Self.home)/ledger")
        await child.load()
        let ops = try #require(child.fileOperations)
        let parent = try #require(env.model.fileOperations)

        parent.beginSelecting()
        ops.beginCreateFolder()
        ops.folderName = "more"
        await ops.commitCreateFolder()

        #expect(!ops.isSelecting)
        #expect(env.operations.calls == [.mkdir(path: "\(Self.home)/ledger/more")])
    }
}
