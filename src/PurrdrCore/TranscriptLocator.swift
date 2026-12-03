import Foundation

/// 對話紀錄在主機上的位置規則(行為規格 §4):app 端只記每種 Agent 的檢查規則(header、路徑形狀),
/// 實際找檔由主機服務做(#783;找不到、有歧義、只有壓縮檔都由主機回報)。
///
/// 位置規則以名稱為身分。核心的主機連線只認得這個通用的定位請求(`TranscriptLocation`),不分 Agent 種類(ADR-0013)。
public struct TranscriptLocator: Sendable, Hashable {
    /// 定位種類。
    public let name: String
    /// 定位參數除了 id 還要帶 cwd 轉成的資料夾名。
    public let usesProjectFolder: Bool
    /// 找到的檔案要再檢查前幾行(header)才算這個 session(Pi／OMP、Codex);`nil` 不讀 header。
    /// 參數是檔案前兩行之後的 header 行與預期的 id(路徑參照沒有 id)。
    let headerCheck: (@Sendable (_ header: [String], _ expectedID: String?) -> Bool)?
    /// 以 id 找到的路徑要符合的形狀;`nil` 不檢查。
    let pathCheck: (@Sendable (_ path: String, _ id: String) -> Bool)?

    public var readsHeader: Bool { headerCheck != nil }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.name == rhs.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }

    init(
        name: String, usesProjectFolder: Bool = false,
        headerCheck: (@Sendable (_ header: [String], _ expectedID: String?) -> Bool)? = nil,
        pathCheck: (@Sendable (_ path: String, _ id: String) -> Bool)? = nil
    ) {
        self.name = name
        self.usesProjectFolder = usesProjectFolder
        self.headerCheck = headerCheck
        self.pathCheck = pathCheck
    }

    /// `<Claude 設定目錄>/projects/<cwd 轉成的資料夾名>/<id>.jsonl`,含 worktree 後備(§4.1)。
    public static let claude = TranscriptLocator(
        name: "claude",
        usesProjectFolder: true
    )

    /// 在 `${GROK_HOME:-$HOME/.grok}/sessions` 下找名稱等於 id 的資料夾(§4.3)。
    public static let grok = TranscriptLocator(
        name: "grok",
        pathCheck: { path, id in TranscriptReader.hasComponents(path, "\(id)/updates.jsonl") }
    )

    /// `$HOME/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl`(§4.4)。
    public static let antigravity = TranscriptLocator(
        name: "agy"
    )

    /// 在 Pi／OMP 的 sessions 資料夾找 `*_<id>.jsonl` 或 `<id>.jsonl`(§4.5);讀前檢查 header。
    public static let piJournal = TranscriptLocator(
        name: "pi",
        headerCheck: { header, id in TranscriptLocator.piJournalHeaderMatches(header, expectedID: id) }
    )

    /// 在 `${CODEX_HOME:-$HOME/.codex}` 的 sessions 與 archived_sessions 下找 `rollout-*-<id>.jsonl`(§4.2);讀前檢查 header。
    public static let codex = TranscriptLocator(
        name: "codex",
        headerCheck: { header, id in
            guard let id, let first = header.first else { return false }
            return TranscriptLocator.codexHeaderMatches(first, expectedID: id)
        },
        // 路徑必須是 `-<id>(_<rolloutId>)?.jsonl`;第一行是這個 session 的 session_meta(§4.2)。
        pathCheck: { path, id in TranscriptReader.isCodexRollout(path, id: id) }
    )

    /// integration 以路徑回報的對話紀錄。`headerCheck` 與同一個 Agent 以 id 定位時相同(Pi／OMP 的路徑也要檢查 header)。
    public static func reportedPath(headerCheck: (@Sendable (_ header: [String], _ expectedID: String?) -> Bool)? = nil) -> TranscriptLocator {
        headerCheck == nil ? Self.reportedPathNoHeader : Self.reportedPathWithHeader
    }

    private static let reportedPathNoHeader = TranscriptLocator(name: "path")
    private static let reportedPathWithHeader = TranscriptLocator(
        name: "pipath",
        headerCheck: { header, id in TranscriptLocator.piJournalHeaderMatches(header, expectedID: id) }
    )

    /// Pi／OMP 讀前檢查 header(§4.5):檔案前兩行中，第一行可能是 OMP 的 `title`,接著必須是
    /// `{"type":"session","id":"<非空>"}`;`expectedID` 不是 `nil` 時必須相等。
    package static func piJournalHeaderMatches(_ lines: [String], expectedID: String?) -> Bool {
        var objects = lines.prefix(2).compactMap(TranscriptJSON.object)
        if objects.first?["type"] as? String == "title" { objects.removeFirst() }
        guard let header = objects.first, header["type"] as? String == "session",
              let id = header["id"] as? String, !id.isEmpty else { return false }
        return expectedID.map { $0 == id } ?? true
    }

    /// Codex 檔案第一行必須是 `{"type":"session_meta","payload":{"id":"<id>",…}}`(§4.2 驗證)。
    package static func codexHeaderMatches(_ line: String, expectedID: String) -> Bool {
        guard let object = TranscriptJSON.object(line), object["type"] as? String == "session_meta",
              let payload = object["payload"] as? [String: Any] else { return false }
        return payload["id"] as? String == expectedID
    }

    /// 全部的位置規則:預覽腳本、Windows 的定位腳本與要讀 header 的名單都依它產生(同樣讀 header 的種類排在一起)。
    package static let all: [TranscriptLocator] = [
        .claude, .grok, .antigravity, .piJournal, reportedPath(headerCheck: { _, _ in true }), .codex, reportedPath(),
    ]
}
