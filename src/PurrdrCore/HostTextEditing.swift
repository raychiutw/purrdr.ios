import Foundation

// 主機檔案管理的文字檔編輯(spec #1131 故事 17~19、#1140):`files.text.read`／`files.text.write`。
// 獨立一個檔案與一個 protocol,不動 `HostFileManaging`(其他票也在加動作);線上訊息是 codegen 的 `FilesTextRead`／`FilesTextWrite`(`HTTPSHostTextEditing`)。`version` 是內容的 SHA-256,與 `files.download` 的版本(大小-修改時間奈秒)都是不透明字串,只比對相等、不可互比。

/// 讀回來的文字檔。`version` 是不透明字串,只比對相等。
public struct HostTextFile: Sendable, Equatable {
    public var path: String
    public var text: String
    public var version: String
    /// 檔案大小(bytes)。
    public var size: Int

    public init(path: String, text: String, version: String, size: Int) {
        self.path = path
        self.text = text
        self.version = version
        self.size = size
    }
}

/// `files.text.write` 的結果:版本不符不是錯誤,走結果(主機沒有寫入,回目前的版本)。
public enum HostTextWriteOutcome: Sendable, Equatable {
    /// 已寫入;`version` 是寫入後的新版本。
    case written(version: String, size: Int)
    /// 檔案已被改過,沒有寫入;`currentVersion` 是主機上目前的版本。
    case versionMismatch(currentVersion: String, size: Int)
}

/// 文字檔編輯特有的錯誤碼(其餘 `files_*` 是 `HostFileManagementError`)。
public enum HostTextError: Error, Equatable, Sendable {
    /// `files_not_utf8`:不是合法的 UTF-8,只能下載。
    case notUTF8
    /// `files_already_exists`:新增(不帶版本)時目的地已有同名項目。
    case alreadyExists
}

/// 主機檔案管理的文字檔編輯。實作是主機服務連線(`HTTPSHostConnection`,SSH 橋接與 HTTPS 共用)。
public protocol HostTextEditing: Sendable {
    /// 讀 UTF-8 文字檔(1 MiB 以內)。超過上限丟 `HostFileManagementError.tooLarge`,不是 UTF-8 丟 `HostTextError.notUTF8`。
    func filesTextRead(path: String) async throws -> HostTextFile
    /// 寫文字檔。`expectedVersion` 有值:目前版本相同才寫;沒有:新增檔案,已存在丟 `HostTextError.alreadyExists`。
    func filesTextWrite(path: String, text: String, expectedVersion: String?) async throws -> HostTextWriteOutcome
}

public enum HostTextLimits {
    /// 還沒讀到 `files.roots` 時的預設編輯上限(實際以主機回報的 `limits.text_maximum_bytes` 為準,1 MiB)。
    public static let maximumBytes = 1_048_576
}
