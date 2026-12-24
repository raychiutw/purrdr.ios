import Foundation

/// herdr 回報的 session 參照:id 或路徑。
public enum TranscriptReference: Sendable, Equatable, Hashable {
    case id(String)
    case path(String)

    public var value: String {
        switch self {
        case .id(let value), .path(let value): value
        }
    }
}

/// 對話紀錄在主機上的位置:位置規則加 herdr 回報的參照(核心的主機連線只認得這個通用的定位請求)。
public struct TranscriptLocation: Sendable, Equatable, Hashable {
    public var locator: TranscriptLocator
    public var reference: TranscriptReference
    /// Agent 的工作資料夾(只有 `usesProjectFolder` 的位置規則用)。
    public var cwd: String

    public init(locator: TranscriptLocator, reference: TranscriptReference, cwd: String = "") {
        self.locator = locator
        self.reference = reference
        self.cwd = cwd
    }

    /// 主機服務協定的 session 參照。
    public var sessionReference: HostServiceProtocol.SessionReference {
        switch reference {
        case .id(let id): .init(kind: "id", value: id)
        case .path(let path): .init(kind: "path", value: path)
        }
    }

    /// 這個位置的 id 或路徑是否安全到可以交給主機(R-I12:不安全就拒絕，不進 shell)。
    package var isSafe: Bool {
        switch reference {
        case .id(let id): ClaudeTranscript.isSafeSessionID(id)
        case .path(let path): TranscriptReader.isValidPath(path)
        }
    }
}

/// 讀哪一段對話:開啟、往前翻、續讀與列表預覽都只認這個型別。
///
/// 規則:畫面與 model 不看字串長相判斷是哪一種;需要主機檔案路徑的功能(subagent、workflow、完整工具輸出、
/// 離開摘要、主機取檔的附檔資料夾)只讀 `transcriptPath`,沒有路徑就不提供。
/// 不透明參照由主機發給一條連線、重連後換新的(purrdr.host#ADR-0042):app 不解析、不保存(不寫進本機快取),
/// 也不當成聊天的身分——快取、釘選、靜音、未讀仍以 session 為身分。
public enum ConversationLocation: Sendable, Hashable {
    /// herdr 的對話紀錄:主機上的絕對 `.jsonl` 路徑。
    case transcript(path: String)
    /// 主機給的不透明對話參照(其他 Agent 來源)。
    case hostReference(String)

    public var transcriptPath: String? {
        if case .transcript(let path) = self { path } else { nil }
    }

    public var hostReference: String? {
        if case .hostReference(let reference) = self { reference } else { nil }
    }

    /// 可以交給主機:路徑要通過 `TranscriptReader.isValidPath`,參照只要不是空的。
    package var isSafe: Bool {
        switch self {
        case .transcript(let path): TranscriptReader.isValidPath(path)
        case .hostReference(let reference): !reference.isEmpty
        }
    }
}

/// 快取與「換了一段對話」偵測用的鍵(R-I01)。它**不是** session id:草稿、`expected_session`、離線佇列只能用
/// `sessionID`,型別不同所以混不進去。
public enum ConversationKey: Sendable, Equatable, Hashable {
    case session(String)
    /// 沒有 session 的其他來源對話:以 pane 辨識(同一台主機內唯一、跨連線不變)。
    case pane(String)

    private static let panePrefix = "pane:"

    /// 寫進本機快取與預讀紀錄的字串。
    public var stamp: String {
        switch self {
        case .session(let id): id
        case .pane(let paneID): Self.panePrefix + paneID
        }
    }

    /// 由快取裡的字串還原(session 的參照值是 id 或絕對路徑,不會以 `pane:` 開頭)。
    public init(stamp: String) {
        self = stamp.hasPrefix(Self.panePrefix) ? .pane(String(stamp.dropFirst(Self.panePrefix.count))) : .session(stamp)
    }

    public var sessionID: String? {
        if case .session(let id) = self { id } else { nil }
    }
}

/// 要讀的對話紀錄：方言與位置。由 herdr 回報的 session 參照或主機給的不透明參照決定，**永不猜檔**(R-I02)。
public struct TranscriptTarget: Sendable, Equatable, Hashable {
    /// 怎麼取得 `ConversationLocation`:herdr 的要先向主機定位;主機給了不透明參照的直接用。
    public enum Source: Sendable, Equatable, Hashable {
        case locate(TranscriptLocation)
        case hostReference(String)
    }

    /// 這種 Agent 的方言;其他來源可能回報 app 不認得的種類,讀對話照樣可以。
    public var dialect: TranscriptDialect?
    public var source: Source
    /// 快取與「換了一段對話」偵測用的鍵。不是釘選、靜音、未讀的身分——那些只看 `Agent.sessionID`。
    public var key: ConversationKey
    /// 其他來源與它這時的能力(herdr 是 `nil`):跟著內容寫進快取。
    public var conversationSource: ConversationSource?

    public init(dialect: TranscriptDialect, location: TranscriptLocation, key: ConversationKey) {
        self.dialect = dialect
        source = .locate(location)
        self.key = key
    }

    public init(dialect: TranscriptDialect?, hostReference: String, key: ConversationKey) {
        self.dialect = dialect
        source = .hostReference(hostReference)
        self.key = key
    }

    /// 要向主機定位的位置(herdr);主機給了不透明參照時是 `nil`。
    public var location: TranscriptLocation? {
        if case .locate(let location) = source { location } else { nil }
    }

    /// 目標轉成讀取位置,只有這一處分辨兩種來源:主機給的參照直接用(不沿用別的),要定位的才向 `locatingPath` 要路徑
    /// (呼叫端在那裡決定沿用快取或向主機定位)。
    package func conversationLocation(
        isolation: isolated (any Actor)? = #isolation, locatingPath: (TranscriptLocation) async throws -> String
    ) async rethrows -> ConversationLocation {
        switch source {
        case .hostReference(let reference): .hostReference(reference)
        case .locate(let location): .transcript(path: try await locatingPath(location))
        }
    }

    /// 可以交給主機讀(不安全的 id、路徑或空參照不讀)。
    package var isSafe: Bool {
        switch source {
        case .locate(let location): location.isSafe
        case .hostReference(let reference): ConversationLocation.hostReference(reference).isSafe
        }
    }
}

extension Agent {
    /// 這個 Agent 的對話鍵:有 session 是它;其他來源沒有 session 時是 pane。讀不讀得到對話都一樣
    /// (來源斷線時仍認得出快取與預覽是哪一段)。
    public var conversationKey: ConversationKey? {
        if let sessionID { return .session(sessionID) }
        return source == nil ? nil : .pane(paneID)
    }

    /// 這個 Agent 的對話紀錄;讀不了時為 `nil`。
    ///
    /// **其他來源**(`source`):只看能力與主機給的不透明參照,有 `read` 與參照就讀得到(不要求 session 或認得的種類);
    /// 否則 `nil`,**絕不**退回用 session id 定位檔案。
    ///
    /// **herdr**:還不知道是哪個 session、參照不安全或這種 agent 沒有可讀的對話紀錄時為 `nil`。
    /// - kind `id`:必須是安全字元(`^[A-Za-z0-9-]+$`),不符合就拒絕而不是引號化(R-I12)。
    /// - kind `path`:只有設定檔接受路徑參照的 Agent(agy),且必須是絕對、`.jsonl` 結尾、沒有 `..` 段與 NUL／CR／LF 的路徑(§4.0)。
    /// - 有主機給的不透明參照(`conversationReference`)時直接用它,不定位檔案。
    public var transcriptTarget: TranscriptTarget? {
        let dialect = AgentCatalog.profile(forHerdrName: kind).transcript
        if let source {
            guard source.capabilities.contains(.read), let conversationReference,
                  ConversationLocation.hostReference(conversationReference).isSafe
            else { return nil }
            var target = TranscriptTarget(
                dialect: dialect, hostReference: conversationReference, key: session.map { .session($0.value) } ?? .pane(paneID))
            target.conversationSource = source
            return target
        }
        guard let dialect, let session else { return nil }
        if let conversationReference {
            guard ConversationLocation.hostReference(conversationReference).isSafe else { return nil }
            return TranscriptTarget(dialect: dialect, hostReference: conversationReference, key: .session(session.value))
        }
        guard let location = dialect.location(kind: session.kind, value: session.value, cwd: cwd ?? ""), location.isSafe else { return nil }
        return TranscriptTarget(dialect: dialect, location: location, key: .session(session.value))
    }
}
