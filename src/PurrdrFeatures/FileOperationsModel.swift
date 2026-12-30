import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 檔案頁的寫入動作(#1141、spec #1131 故事 11~16、34):永久刪除(一律確認,資料夾先 `dry_run` 列出數量再確認一次)、重新命名、
/// 新增資料夾、移動、複製與多選批次。每個 `FolderBrowserModel` 一份(推入的每一層各自有選取狀態);
/// 列表狀態仍在 `FolderBrowserModel`,這裡只經注入的閉包讀目前資料夾、已載入的項目並在動作後重新整理。
/// 唯讀裝置不能做任何寫入動作(`canWrite` 為 false,畫面停用並說明);主機端也會拒絕(`read_only_device`)。
@MainActor
@Observable
public final class FileOperationsModel {
    public enum Kind: Equatable, Sendable {
        case delete, move, copy
    }

    /// 永久刪除的確認步驟:先確認一次;選到資料夾時再列出數量確認第二次。
    public enum DeleteStep: Equatable {
        case confirm(names: [String])
        case confirmFolders(names: [String], preview: HostFileDeletePreview)
    }

    public struct Renaming: Equatable {
        public var name: String
        public var draft: String

        public init(name: String, draft: String) {
            self.name = name
            self.draft = draft
        }
    }

    public struct Transfer {
        public var kind: Kind
        public var names: [String]
        public var picker: FileDestinationPickerModel
    }

    /// 批次動作做完的結果:全部成功,或列出失敗的項目與原因。
    public struct Outcome: Equatable {
        public struct Failure: Equatable, Identifiable {
            public var name: String
            public var message: String
            public var id: String { name }

            public init(name: String, message: String) {
                self.name = name
                self.message = message
            }
        }

        public enum Action: Equatable, Sendable { case deleted, moved, copied, renamed, createdFolder }

        public var action: Action
        public var succeeded: Int
        public var failures: [Failure]
        public var isCompleteSuccess: Bool { failures.isEmpty }

        public init(action: Action, succeeded: Int, failures: [Failure]) {
            self.action = action
            self.succeeded = succeeded
            self.failures = failures
        }
    }

    /// 新名稱的問題(重新命名、新增資料夾)。
    public enum NameProblem: Equatable, Sendable {
        case empty, containsSeparator, reserved
        /// 目前資料夾已有同名項目。
        case exists
        /// 沒有改名。
        case unchanged

        public var message: String {
            switch self {
            case .empty: String(localized: "Enter a name.")
            case .containsSeparator: String(localized: "A name can’t contain / or \\.")
            case .reserved: String(localized: "This name can’t be used.")
            case .exists: String(localized: "Something with this name is already in this folder.")
            case .unchanged: String(localized: "Enter a different name.")
            }
        }
    }

    public private(set) var isSelecting = false
    public private(set) var selection: Set<String> = []
    /// 動作進行中(送出到主機、等回應)。
    public private(set) var isWorking = false
    public var deleteStep: DeleteStep?
    public var renaming: Renaming?
    public var isCreatingFolder = false
    public var folderName = ""
    public var transfer: Transfer?
    /// 最近一次動作的結果(畫面顯示在列表最上面,可關閉)。
    public var outcome: Outcome?
    /// 整個動作失敗(連不上、唯讀、舊主機)的說明。
    public var notice: DisplayedError?

    private let operations: any HostFileOperating
    private let browser: (any HostFileManaging)?
    private let isReadOnly: @MainActor () -> Bool
    private let currentPath: @MainActor () -> String?
    private let loadedEntries: @MainActor () -> [FolderEntry]
    private let reload: @MainActor () async -> Void

    public init(
        operations: any HostFileOperating, browser: (any HostFileManaging)?, isReadOnly: @escaping @MainActor () -> Bool,
        currentPath: @escaping @MainActor () -> String?, loadedEntries: @escaping @MainActor () -> [FolderEntry],
        reload: @escaping @MainActor () async -> Void
    ) {
        self.operations = operations
        self.browser = browser
        self.isReadOnly = isReadOnly
        self.currentPath = currentPath
        self.loadedEntries = loadedEntries
        self.reload = reload
    }

    /// 這支裝置可以寫入(沒有配對成唯讀)。
    public var canWrite: Bool { !isReadOnly() }

    /// 動作能做:可寫入、已列出資料夾、沒有別的動作在進行。
    public var canAct: Bool { canWrite && currentPath() != nil && !isWorking }

    public var selectedNames: [String] { loadedEntries().map(\.name).filter(selection.contains) }

    // MARK: - 多選

    public func beginSelecting() {
        guard canWrite else { return }
        isSelecting = true
    }

    public func endSelecting() {
        isSelecting = false
        selection = []
    }

    public func toggle(_ name: String) {
        guard isSelecting else { return }
        if selection.contains(name) { selection.remove(name) } else { selection.insert(name) }
    }

    public func isSelected(_ name: String) -> Bool { selection.contains(name) }

    public func selectAll(_ names: [String]) { selection = Set(names) }

    // MARK: - 永久刪除

    /// 要求刪除:先問第一次確認。
    public func requestDelete(_ names: [String]) {
        guard canAct, !names.isEmpty else { return }
        deleteStep = .confirm(names: names)
    }

    public func cancelDelete() { deleteStep = nil }

    /// 使用者確認:第一次確認後,有資料夾的先 `dry_run` 取得數量再確認第二次;沒有資料夾或第二次確認就真的刪除。
    public func confirmDelete() async {
        guard let step = deleteStep, !isWorking else { return }
        // 先收掉確認(畫面的 alert 綁它):預覽或刪除進行中不能讓同一個 alert 又跳出來。
        deleteStep = nil
        switch step {
        case .confirm(let names):
            if names.contains(where: isFolderLike) {
                await previewDelete(names)
            } else {
                await delete(names)
            }
        case .confirmFolders(let names, _):
            await delete(names)
        }
    }

    private func previewDelete(_ names: [String]) async {
        guard let paths = self.paths(for: names) else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let results = try await operations.filesDelete(paths: paths, dryRun: true)
            deleteStep = .confirmFolders(names: names, preview: HostFileDeletePreview(results: results))
        } catch {
            fail(error)
        }
    }

    private func delete(_ names: [String]) async {
        guard let paths = self.paths(for: names) else { return }
        await batch(action: .deleted) { try await operations.filesDelete(paths: paths, dryRun: false) }
    }

    // MARK: - 重新命名

    public func beginRename(_ name: String) {
        guard canAct else { return }
        renaming = Renaming(name: name, draft: name)
    }

    public func cancelRename() { renaming = nil }

    public var renameProblem: NameProblem? {
        guard let renaming else { return nil }
        return problem(for: renaming.draft, unchangedFrom: renaming.name)
    }

    public func commitRename() async {
        guard let renaming, !isWorking, renameProblem == nil, let path = self.paths(for: [renaming.name])?.first else { return }
        let newName = HostFileName.cleaned(renaming.draft)
        self.renaming = nil
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await operations.filesRename(path: path, newName: newName)
            outcome = Outcome(action: .renamed, succeeded: 1, failures: [])
            await reload()
        } catch {
            fail(error)
        }
    }

    // MARK: - 新增資料夾

    public func beginCreateFolder() {
        guard canAct else { return }
        folderName = ""
        isCreatingFolder = true
    }

    public func cancelCreateFolder() { isCreatingFolder = false }

    public var folderNameProblem: NameProblem? { problem(for: folderName, unchangedFrom: nil) }

    public func commitCreateFolder() async {
        guard isCreatingFolder, !isWorking, folderNameProblem == nil else { return }
        let name = HostFileName.cleaned(folderName)
        guard let path = FolderNavigation(current: currentPath()).child(name) else { return }
        isCreatingFolder = false
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await operations.filesMkdir(path: path)
            outcome = Outcome(action: .createdFolder, succeeded: 1, failures: [])
            await reload()
        } catch {
            fail(error)
        }
    }

    // MARK: - 移動與複製

    /// 開目的地挑選(從目前的資料夾開始);沒有檔案管理的瀏覽能力時不動作。
    public func beginTransfer(_ kind: Kind, names: [String]) {
        guard canAct, kind != .delete, !names.isEmpty, let browser else { return }
        transfer = Transfer(kind: kind, names: names, picker: FileDestinationPickerModel(files: browser, start: currentPath()))
    }

    public func cancelTransfer() { transfer = nil }

    /// 挑的目的地能不能用:不能把資料夾移進自己底下;移動到同一個資料夾沒有意義。(複製到同一個資料夾由主機以同名拒絕。)
    public var transferProblem: String? {
        guard let transfer, let destination = transfer.picker.path else { return nil }
        if transfer.kind == .move, destination == currentPath() {
            return String(localized: "These items are already in this folder.")
        }
        for name in transfer.names where isFolderLike(name) {
            guard let source = FolderNavigation(current: currentPath()).child(name) else { continue }
            if destination == source || destination.hasPrefix(source + "/") || destination.hasPrefix(source + "\\") {
                return String(localized: "A folder can’t be put inside itself.")
            }
        }
        return nil
    }

    public func confirmTransfer() async {
        guard let transfer, transfer.picker.canChoose, let destination = transfer.picker.path, transferProblem == nil, !isWorking,
            let paths = self.paths(for: transfer.names)
        else { return }
        self.transfer = nil
        let kind = transfer.kind
        await batch(action: kind == .move ? .moved : .copied) {
            if kind == .move {
                return try await operations.filesMove(paths: paths, destinationDirectory: destination)
            }
            return try await operations.filesCopy(paths: paths, destinationDirectory: destination)
        }
    }

    // MARK: - 共用

    /// 批次動作:送出、整理每項結果、重新整理列表。全部成功就結束多選,有失敗就留著失敗的項目選取、列出原因。
    private func batch(action: Outcome.Action, _ run: () async throws -> [HostFilesItemResult]) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let results = try await run()
            let batch = HostFileBatchOutcome(results: results)
            let failures = batch.failures.map {
                Outcome.Failure(name: Self.name(of: $0.path), message: Self.message(forItemCode: $0.errorCode))
            }
            outcome = Outcome(action: action, succeeded: batch.succeeded.count, failures: failures)
            if failures.isEmpty {
                endSelecting()
            } else {
                selection = Set(failures.map(\.name))
            }
        } catch {
            fail(error)
            return
        }
        await reload()
    }

    private func fail(_ error: any Error) {
        if error is CancellationError { return }
        notice = DisplayedError(Self.message(for: error), error: error)
    }

    private func problem(for draft: String, unchangedFrom original: String?) -> NameProblem? {
        switch HostFileName.problem(with: draft) {
        case .empty: return .empty
        case .containsSeparator: return .containsSeparator
        case .reserved: return .reserved
        case nil: break
        }
        let name = HostFileName.cleaned(draft)
        if name == original { return .unchanged }
        if loadedEntries().contains(where: { $0.name == name }) { return .exists }
        return nil
    }

    private func isFolderLike(_ name: String) -> Bool {
        guard let entry = loadedEntries().first(where: { $0.name == name }) else { return false }
        return entry.kind == .folder || entry.kind == .symlink
    }

    private func paths(for names: [String]) -> [String]? {
        let navigation = FolderNavigation(current: currentPath())
        let paths = names.compactMap { navigation.child($0) }
        return paths.count == names.count ? paths : nil
    }

    private static func name(of path: String) -> String { HostPathSyntax.lastComponent(path).map(String.init) ?? path }

    /// 逐項失敗的原因(主機的 `files_*` 錯誤碼)。
    static func message(forItemCode code: String?) -> String {
        // 磁碟滿了、檔案正在使用:與整個操作失敗時同一句。
        if let failure = HostFileManagementError(code: code ?? "", message: ""), failure == .diskFull || failure == .inUse {
            return FolderBrowserModel.message(for: failure)
        }
        return switch code ?? "" {
        case HostFileManagementError.alreadyExistsCode: String(localized: "Something with this name is already in the destination.")
        case "files_not_found": String(localized: "It isn’t on the host anymore.")
        case "files_out_of_scope": String(localized: "Purrdr can’t manage this location.")
        case "files_permission_denied": String(localized: "Purrdr isn’t allowed to change this, so nothing was changed.")
        case "files_too_large": String(localized: "This is too large.")
        default: String(localized: "The host couldn’t finish this.")
        }
    }

    /// 整個動作失敗的說明。
    static func message(for error: any Error) -> String {
        if let failure = error as? HostFileManagementError, failure.isAlreadyExists {
            return String(localized: "Something with this name is already there.")
        }
        if case HostFileManagementError.permissionDenied = error {
            return String(localized: "Purrdr isn’t allowed to change this, so nothing was changed.")
        }
        if case HostServiceError.readOnlyDevice = error {
            return String(localized: "This device is paired read-only, so it can’t change files on this host.")
        }
        return FolderBrowserModel.message(for: error)
    }
}
