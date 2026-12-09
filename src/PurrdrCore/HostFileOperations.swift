import Foundation

/// 主機檔案管理的寫入類操作(`files.delete`、`files.rename`、`files.mkdir`、`files.move`、`files.copy`,#1141、ADR-0031)。
/// 實作是主機服務連線(`HTTPSHostConnection`,SSH 橋接、HTTPS 與中繼共用)。皆為寫入類訊息:唯讀裝置回 `HostServiceError.readOnlyDevice`。
/// 批次動作(刪除、移動、複製)每個項目各自回報,某項失敗不影響其他項;同名一律拒絕(`files_already_exists`),不覆蓋、不合併。
public protocol HostFileOperating: Sendable {
    /// 永久刪除。`dryRun` 為 true 時不刪,每項回底下的檔案數與資料夾數(給二次確認用)。
    func filesDelete(paths: [String], dryRun: Bool) async throws -> [HostFilesItemResult]
    /// 在原資料夾內重新命名;回新路徑。
    func filesRename(path: String, newName: String) async throws -> String
    /// 新增資料夾(`path` 是要新增的資料夾本身,上層必須已存在);回路徑。
    func filesMkdir(path: String) async throws -> String
    /// 移到 `destinationDirectory`(同一台主機、同在允許的根目錄內)。
    func filesMove(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult]
    /// 複製到 `destinationDirectory`(資料夾遞迴複製)。
    func filesCopy(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult]
}

/// 新名稱的本機檢查(主機也會檢查;這裡先擋掉明顯不行的,不必送出):單一名稱,不能空白、不能含路徑分隔符號、不能是 `.` 或 `..`。
public enum HostFileName {
    public enum Problem: Equatable, Sendable {
        case empty
        case containsSeparator
        case reserved
    }

    /// 前後空白不算名稱的一部分。名稱沒問題回 `nil`。
    public static func problem(with name: String) -> Problem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed == "." || trimmed == ".." { return .reserved }
        if trimmed.contains("/") || trimmed.contains("\\") { return .containsSeparator }
        return nil
    }

    public static func cleaned(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension HostFileManagementError {
    /// `files_already_exists`:目的地已有同名項目(重新命名、新增資料夾、移動、複製)。
    public static let alreadyExistsCode = "files_already_exists"

    public var isAlreadyExists: Bool {
        if case .other(let code, _) = self { return code == Self.alreadyExistsCode }
        return false
    }
}

/// 批次動作的結果整理:全部成功,或列出失敗的項目。
public struct HostFileBatchOutcome: Sendable, Equatable {
    public struct Failure: Sendable, Equatable {
        public var path: String
        public var errorCode: String?
    }

    public var succeeded: [HostFilesItemResult]
    public var failures: [Failure]

    public init(results: [HostFilesItemResult]) {
        succeeded = results.filter(\.ok)
        failures = results.filter { !$0.ok }.map { Failure(path: $0.path, errorCode: $0.errorCode?.rawValue) }
    }

    public var isCompleteSuccess: Bool { failures.isEmpty }
}

/// 永久刪除前的預覽(`dry_run`):這些項目底下共有幾個檔案、幾個資料夾。
public struct HostFileDeletePreview: Sendable, Equatable {
    public var files: Int
    public var directories: Int

    public init(results: [HostFilesItemResult]) {
        files = results.reduce(0) { $0 + ($1.files ?? 0) }
        directories = results.reduce(0) { $0 + ($1.directories ?? 0) }
    }

    public init(files: Int, directories: Int) {
        self.files = files
        self.directories = directories
    }
}
