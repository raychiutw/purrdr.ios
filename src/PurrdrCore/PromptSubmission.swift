import Foundation

/// 一次送出的身分(#892、purrdr.host#133):送出識別碼與「主機已收下」的通知。
///
/// 識別碼在送出管線入口產生(`OutgoingPrompt.idempotencyKey`),隨離線佇列一起保存;同一則訊息的每次重送都帶同一個值,
/// 主機服務認得識別碼就不再做一次,而是回第一次的結果——所以斷線後可以自動重送,Agent 只收到一次。
public struct PromptSubmission: Sendable {
    /// 送出識別碼(1 到 128 字元)。
    public let idempotencyKey: String
    /// 主機回 `request.accepted`(已送達)時呼叫;可能在任何執行緒、可能多次(每次重送)。
    public let onAccepted: @Sendable () -> Void

    /// 斷線後即將依退避排程重送時呼叫(每次重送前一次,第一次送出不算;#1064):畫面據此顯示「重新傳送中」。
    public let onResend: @Sendable () -> Void

    public init(idempotencyKey: String, onAccepted: @escaping @Sendable () -> Void = {}, onResend: @escaping @Sendable () -> Void = {}) {
        self.idempotencyKey = idempotencyKey
        self.onAccepted = onAccepted
        self.onResend = onResend
    }

    /// 產生新的送出識別碼。
    public static func makeKey() -> String { UUID().uuidString }
}

/// 斷線後重送的間隔(#892):指數拉長、有上限,次數用完就停,交給使用者判斷。
public struct PromptResendSchedule: Sendable, Equatable {
    /// 第一次重送前的等待。
    public var initialDelay: Duration
    /// 每次重送間隔乘上的倍數。
    public var multiplier: Int
    /// 單次等待的上限。
    public var maximumDelay: Duration
    /// 總共最多送幾次(含第一次)。
    public var maximumAttempts: Int

    public init(initialDelay: Duration, multiplier: Int, maximumDelay: Duration, maximumAttempts: Int) {
        self.initialDelay = initialDelay
        self.multiplier = multiplier
        self.maximumDelay = maximumDelay
        self.maximumAttempts = maximumAttempts
    }

    /// 1、2、4、8、16 秒(共 6 次、約 31 秒)。
    public static let standard = PromptResendSchedule(initialDelay: .seconds(1), multiplier: 2, maximumDelay: .seconds(30), maximumAttempts: 6)

    /// 第 `attempt` 次送出(從 1 起算;第 1 次不等)之前要等多久;超過次數回 `nil`(不再重送)。
    public func delay(beforeAttempt attempt: Int) -> Duration? {
        guard attempt >= 2, attempt <= maximumAttempts else { return nil }
        var delay = initialDelay
        for _ in 0..<(attempt - 2) {
            delay *= multiplier
            if delay >= maximumDelay { return maximumDelay }
        }
        return min(delay, maximumDelay)
    }

    /// 執行帶送出識別碼的請求:主機認得識別碼時,連線層失敗依排程等待後再做一次(每次內容必須相同);
    /// 次數用完、主機給了確定的回覆或取消時丟那個錯誤。
    public func resending<T: Sendable>(
        sleep: Sleep, isSupported: @Sendable () async -> Bool, onResend: @Sendable () -> Void = {}, _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        var attempt = 1
        var supported: Bool?
        while true {
            do {
                return try await operation()
            } catch {
                guard Self.isResendable(error), let delay = delay(beforeAttempt: attempt + 1) else { throw error }
                if supported == nil { supported = await isSupported() }
                guard supported == true else { throw error }
                onResend()
                try await sleep(delay)
                attempt += 1
            }
        }
    }

    /// 可以用同一個識別碼重送的失敗:連線層(斷線、連不上、期限到),不知道主機做了沒有。
    /// 逐一列出,其他一律當作確定的結果、不重送(herdr 拒絕、唯讀、對話已變更、權杖被拒、主機回報的錯誤、取消)。
    static func isResendable(_ error: any Error) -> Bool {
        switch error {
        case let error as HostServiceError:
            return [.connectionLost, .unreachable, .hostServiceNotRunning, .hostNotFound, .notOnTailnet].contains(error)
        case let error as HerdrError:
            switch error {
            case .deadlineExceeded, .noResponse: return true
            default: return false
            }
        case let error as SSHConnectionError:
            switch error {
            case .connectionRefused, .hostNotFound, .timedOut, .unreachable: return true
            default: return false
            }
        case HostServiceBridgeError.failed, HostCommandError.deadlineExceeded:
            return true
        default:
            return false
        }
    }
}
