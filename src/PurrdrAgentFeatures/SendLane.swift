import Foundation

/// 送出的來源(#1540 診斷用,固定代碼)。
public enum SendSource: String, Sendable, Equatable {
    /// 輸入列送出。
    case submit
    /// 變更頁評論送出。
    case review
    /// 使用者點回音上的「重試」。
    case retry
    /// 使用者點「改送到目前的對話」。
    case redirect
    /// 離線佇列重連後補送。
    case offline
}

/// 一次要送進主機的內容(只供診斷:來源、識別碼、文字)。
public struct SendAttempt: Sendable, Equatable {
    public var source: SendSource
    public var idempotencyKey: String?
    public var text: String

    public init(source: SendSource, idempotencyKey: String?, text: String) {
        self.source = source
        self.idempotencyKey = idempotencyKey
        self.text = text
    }

    /// 診斷事件:只有來源、識別碼前 8 碼、長度與短雜湊,不含原文。
    var event: DiagnosticEvent {
        .sendAttempt(
            source: source.rawValue, keyPrefix: String((idempotencyKey ?? "").prefix(8)), length: text.count,
            hash: String(DiagnosticHash.reason(text).prefix(8)))
    }
}

/// 依序送出(#892):同一個對話(pane)的送出一次只跑一則,照呼叫順序;不同對話不互等。
/// 每台主機一份,聊天的送出、重試與離線佇列的補送共用,Agent 收到的順序和使用者送出的順序一樣。
@MainActor
public final class SendLane {
    /// 正在送出的 pane。
    private var busy: Set<String> = []
    /// 在等輪到自己的送出(依呼叫順序)。
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    /// 診斷事件的入口(每次取用時才問,設定可能晚於建立)。
    private let diagnostics: @MainActor () -> DiagnosticEvents

    public init(diagnostics: @escaping @MainActor () -> DiagnosticEvents = { .discarding }) {
        self.diagnostics = diagnostics
    }

    /// 輪到這個 pane 時才執行 `body`,回傳它的結果。等待中被取消仍照順序輪到,由 `body` 自己處理取消。
    /// 所有送進主機的入口(送出、重試、離線補送)都經過這裡,所以診斷事件只在這一處記(#1540)。
    public func run<T: Sendable>(pane: String, attempt: SendAttempt, _ body: @escaping @MainActor () async -> T) async -> T {
        if busy.contains(pane) {
            // 前一則結束時把位子直接交給這一則(`busy` 不移除),後到的插不了隊。
            await withCheckedContinuation { waiting[pane, default: []].append($0) }
        } else {
            busy.insert(pane)
        }
        defer { release(pane) }
        diagnostics().record(attempt.event)
        return await body()
    }

    private func release(_ pane: String) {
        if var queue = waiting[pane], !queue.isEmpty {
            let next = queue.removeFirst()
            waiting[pane] = queue
            next.resume()
        } else {
            waiting[pane] = nil
            busy.remove(pane)
        }
    }
}
