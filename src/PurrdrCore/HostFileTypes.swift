// 主機檔案的領域型別(路徑、版本、狀態);主機上的讀寫都由主機服務做。
import Foundation

/// 主機上的一個檔案路徑，相對於家目錄(例如 `.claude/settings.json`)。
public struct HostPath: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let relative: String

    public init(_ relative: String) { self.relative = relative }
    public init(stringLiteral value: String) { self.init(value) }
    public var description: String { "~/" + relative }
}

/// 讀到的檔案版本：主機上 `cksum` 的結果(CRC 與大小)。只用來比對「讀取之後有沒有被改過」。
public struct HostFileVersion: Hashable, Sendable {
    public let checksum: String
    public init(checksum: String) { self.checksum = checksum }
}

/// 主機上一個檔案的狀態。
public enum HostFileState: Equatable, Sendable {
    /// 不存在，但所在的資料夾存在。
    case missing
    /// 不存在，連所在的資料夾也不存在。
    case missingDirectory
    case file(Data, version: HostFileVersion)
    /// 是資料夾、FIFO、裝置等，不是一般檔案(讀 FIFO 會卡住 SSH,行為規格 R-F03)。
    case notRegularFile
    case unreadable
    case tooLarge

    public var contents: Data? {
        if case .file(let data, _) = self { return data }
        return nil
    }
}

/// 條件式讀取的結果：檔案與已知版本相同，或變了(新的值與版本;不是一般檔案時版本是 `nil`)。
public enum HostFileUpdate<Value: Sendable>: Sendable {
    case unchanged
    case changed(Value, version: HostFileVersion?)
}

extension HostFileUpdate: Equatable where Value: Equatable {}

public enum HostFilesError: Error, Equatable {
    /// 路徑必須相對於家目錄、不含 `..`、只用安全字元。
    case invalidPath(String)
    /// 指令(含 base64 內容)超過 sshd 單一參數的上限(行為規格 §3.2)。
    case tooLarge
    /// 單一檔案的內容編碼後就超過指令上限，分批也送不出去(畫面說「設定檔太大」,不是「不安全」)。
    case contentTooLarge
    /// 讀取之後檔案被改過(或預期不存在卻存在):整批都沒寫。
    case changedSinceRead(HostPath)
    /// 要寫的檔案所在的資料夾不存在(只有 `.purrdr/` 底下會自動建立;其他地方要同一批先 `makeDirectory`)。
    case missingDirectory(HostPath)
    /// 主機上的輸出不是預期的格式。
    case malformedOutput
    /// 主機腳本失敗(非零 exit)。
    case failed(exitCode: Int32, message: String)

    /// 通道結束卻沒有結束狀態(例如斷線)時 `failed` 帶的 exit code。
    public static let unknownExitCode: Int32 = -1
}

extension HostPath {
    /// 只接受家目錄底下、由安全字元組成的相對路徑。這些路徑會原樣交給主機腳本。
    package func validate() throws {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/")
        let segments = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.isEmpty, relative.allSatisfy(allowed.contains),
              segments.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw HostFilesError.invalidPath(relative) }
    }
}
