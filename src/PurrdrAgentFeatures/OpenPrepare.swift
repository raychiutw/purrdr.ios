import Foundation

/// 點進聊天的「準備」狀態機(#941、spec #940 選 B):準備 = 快取排版 + 等主機最新內容。
///
/// 純值型別:吃事件、吐狀態,**不讀時鐘、不碰主機**,時間由呼叫端以 `at:` 帶入(同 `AnswerFlow`)。
/// 畫面在 `phase == .preparing`(或 `.failed`)時顯示骨架,`.ready` 才一次渲染並貼底。
///
/// 規則:
/// - 快取排版好(`cacheLoaded`)且主機內容到齊(`hostArrived`)→ 用主機內容渲染(一次到位、不再 append 一次)。
/// - 主機超過 `hostTimeout`(預設 1 秒)還沒回 → 有快取就用快取渲染;之後才回的內容屬於一般 append,不再影響本狀態。
/// - 主機失敗:有快取立刻用快取(不等上限);沒快取停在 `.failed`(骨架加錯誤與重試,不渲染空畫面)。
/// - 沒快取逾時:仍是骨架,`isSlow` 為真;主機到了就渲染。
/// - 最短顯示時間 `minimumDisplay`(150 ms):即使很快備妥,骨架也撐到這一刻才換成內容,避免一閃。
///   `nextWake` 告訴呼叫端何時要送 `.tick`。
public struct OpenPrepare: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case preparing
        /// 沒快取而主機失敗:骨架加既有的錯誤與重試說明。收到 `.hostArrived`(重試成功)可轉 `.ready`。
        case failed
        case ready(Source)
    }

    /// 一次渲染用哪份內容。
    public enum Source: Sendable, Equatable {
        /// 主機最新內容(含快取之後的新訊息)。
        case hostContent
        /// 主機逾時,先用快取;主機之後的內容照舊 append。
        case cacheTimedOut
        /// 主機失敗(離線),用快取並顯示既有的離線橫幅。
        case cacheHostFailed
    }

    public enum Event: Sendable, Equatable {
        /// 點進聊天。
        case started
        /// 快取取好、列高量完、貼底位置算好;`hasContent` 為 false 表示沒有快取。
        case cacheLoaded(hasContent: Bool)
        /// 主機最新內容讀回。
        case hostArrived
        /// 主機讀取失敗或離線。
        case hostFailed
        /// 時間到(`nextWake` 之後呼叫)。
        case tick
    }

    public static let defaultHostTimeout: Duration = .seconds(1)
    public static let minimumDisplay: Duration = .milliseconds(150)
    /// 準備超過這麼久才在工具列出現小型進度指示(HIG〈Progress indicators〉:很快完成就不要閃一下轉圈,#940)。
    public static let progressDelay: Duration = .milliseconds(400)

    public let hostTimeout: Duration
    public private(set) var phase: Phase = .preparing

    private var startedAt: Date?
    private var cache: Bool?  // nil = 還沒載入;true／false = 有／沒有內容
    private var hostDone = false
    private var hostFailure = false
    private var pending: Source?

    public init(hostTimeout: Duration = OpenPrepare.defaultHostTimeout) {
        self.hostTimeout = hostTimeout
    }

    /// 要顯示骨架(準備中或失敗)。
    public var showsSkeleton: Bool {
        if case .ready = phase { return false }
        return true
    }

    /// 準備已超過 `progressDelay` 還沒完成(也不是失敗):工具列顯示小型進度指示。準備好就消失。
    public private(set) var showsProgress = false

    /// 沒快取、主機超過上限仍沒內容:畫面可補「比平常慢」之類說明。
    public var isSlow: Bool { slow }
    private var slow = false

    /// 下一次需要送 `.tick` 的時間;`nil` 表示不用等(已完成或還沒開始)。
    public var nextWake: Date? {
        guard let startedAt, case .preparing = phase else { return nil }
        let minEnd = startedAt.addingTimeInterval(Self.seconds(Self.minimumDisplay))
        let indicatorAt: Date? = showsProgress ? nil : startedAt.addingTimeInterval(Self.seconds(Self.progressDelay))
        let other: Date?
        if pending != nil {
            other = minEnd
        } else {
            other = slow ? nil : startedAt.addingTimeInterval(Self.seconds(hostTimeout))
        }
        switch (indicatorAt, other) {
        case let (a?, b?): return min(a, b)
        case let (a?, nil): return a
        case let (nil, b): return b
        }
    }

    public mutating func apply(_ event: Event, at now: Date) {
        if case .ready = phase { return }
        switch event {
        case .started:
            guard startedAt == nil else { return }
            startedAt = now
        case .cacheLoaded(let hasContent):
            cache = hasContent
        case .hostArrived:
            hostDone = true
            hostFailure = false
        case .hostFailed:
            guard !hostDone else { return }
            hostFailure = true
        case .tick:
            break
        }
        guard let startedAt else { return }
        resolve(startedAt: startedAt, now: now)
    }

    private mutating func resolve(startedAt: Date, now: Date) {
        // Date 的浮點誤差(約 1e-7)不能讓剛好到期的判斷落空。
        let elapsed = now.timeIntervalSince(startedAt) + 1e-6
        if pending == nil, let cache {
            if hostDone {
                pending = .hostContent
            } else if hostFailure {
                if cache { pending = .cacheHostFailed } else { phase = .failed }
            } else if elapsed >= Self.seconds(hostTimeout) {
                if cache { pending = .cacheTimedOut } else { slow = true }
            }
        }
        if hostDone, case .failed = phase { phase = .preparing }
        if let pending, elapsed >= Self.seconds(Self.minimumDisplay) {
            phase = .ready(pending)
        }
        if case .preparing = phase, elapsed >= Self.seconds(Self.progressDelay) {
            showsProgress = true
        } else if case .preparing = phase {} else {
            showsProgress = false
        }
    }

    private static func seconds(_ d: Duration) -> TimeInterval {
        let c = d.components
        return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
    }
}
