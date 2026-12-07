import Foundation

// 中繼通道的接回與序號補送的純邏輯(#982、purrdr.host ADR-0029):重送緩衝、接收端去重與 ack 時機、session id。
// 沒有 I/O、沒有 task;時間以參數傳入,測試不用真的等。規則與主機端相同(各自一組序號,從 1 起),
// 以 purrdr.host 的 `fixtures/relay-resume/vectors.json` 對拍(`RelayResumeVectorTests`)。

/// 重送緩衝的上限(預設值與主機端一致:2 MiB、256 則、保留 30 秒)。
public struct RelayReplaySettings: Equatable, Sendable {
    public var bytes: Int
    public var frames: Int
    public var retention: Duration

    public init(bytes: Int = 2 * 1024 * 1024, frames: Int = 256, retention: Duration = .seconds(30)) {
        // 負值沒有意義(緩衝清不空會無窮迴圈),夾成 0:每則都立刻丟掉。
        self.bytes = max(0, bytes)
        self.frames = max(0, frames)
        self.retention = retention
    }
}

/// 送出方向的重送緩衝:存加密之前的文字,只在記憶體。序號從 1 起。
/// 斷線期間要送的訊息先放進來,重連後以原序號與原內容重送(不換新的)。
public struct RelaySendBuffer: Sendable {
    private struct Entry: Sendable {
        var seq: UInt64
        var text: String
        var at: ContinuousClock.Instant
    }

    private let settings: RelayReplaySettings
    private var entries: [Entry] = []
    private var bytes = 0
    private var nextSeq: UInt64 = 1
    /// 已經不在緩衝裡的最大序號(被 ack、被丟掉或過期);對方回報的最後序號比它小就補不回來。
    private var discardedThrough: UInt64 = 0

    public init(settings: RelayReplaySettings = RelayReplaySettings()) {
        // 欄位是 `var`,建構後可能被改成負值:這裡再夾一次。
        var clamped = settings
        clamped.bytes = max(0, settings.bytes)
        clamped.frames = max(0, settings.frames)
        self.settings = clamped
    }

    /// 最後送出的序號(還沒送過是 0)。
    public var lastSent: UInt64 { nextSeq - 1 }

    /// 放進一則訊息並回傳它的序號。超過上限時丟最舊的(包含它自己,若它比整個緩衝還大);不阻塞、不關連線。
    @discardableResult
    public mutating func push(_ text: String, at now: ContinuousClock.Instant) -> UInt64 {
        let seq = nextSeq
        nextSeq += 1
        bytes += text.utf8.count
        entries.append(Entry(seq: seq, text: text, at: now))
        while bytes > settings.bytes || entries.count > settings.frames { discardOldest() }
        return seq
    }

    private mutating func discardOldest() {
        guard !entries.isEmpty else { return }
        let entry = entries.removeFirst()
        bytes -= entry.text.utf8.count
        discardedThrough = entry.seq
    }

    /// 對方確認連續收到 `through` 為止:丟掉已確認的。
    public mutating func acknowledge(through: UInt64) {
        while let first = entries.first, first.seq <= through { discardOldest() }
    }

    /// 丟掉超過保留時間的。
    public mutating func expire(at now: ContinuousClock.Instant) {
        while let first = entries.first, first.at.duration(to: now) >= settings.retention { discardOldest() }
    }

    /// 對方回報連續收到 `lastReceived`:回傳之後所有要補送的訊息(依序號,沿用原序號);
    /// 緩衝已經涵蓋不到(被丟掉、被確認、過期,或對方回報的比我們送過的還大)回 `nil`,呼叫端要走重新同步。
    public mutating func replay(after lastReceived: UInt64, at now: ContinuousClock.Instant) -> [(seq: UInt64, text: String)]? {
        expire(at: now)
        guard lastReceived >= discardedThrough, lastReceived <= lastSent else { return nil }
        return entries.filter { $0.seq > lastReceived }.map { (seq: $0.seq, text: $0.text) }
    }
}

/// 一則收到的有序號訊息該怎麼處理。
public enum RelayArrival: Equatable, Sendable {
    /// 剛好是預期的下一則:交給處理端。
    case deliver
    /// 序號比預期小:重送的,丟掉。
    case duplicate
    /// 序號比預期大:通道內有序所以不該發生,視為錯誤(結束這條連線等重新連線接回)。
    case gap
}

/// 接收方向:去重與 ack 時機。
public struct RelayReceiveState: Sendable {
    /// 每收到這麼多則,或距離上次送出超過 `ackInterval`,就補送一個純 ack。
    public static let ackEveryFrames = 16
    public static let ackInterval: Duration = .seconds(1)

    private var expected: UInt64 = 1
    private var unacknowledged = 0
    private var lastAckAt: ContinuousClock.Instant

    public init(now: ContinuousClock.Instant) { lastAckAt = now }

    /// 連續收到第幾號(還沒收過是 0)。
    public var lastReceived: UInt64 { expected - 1 }
    public var hasUnacknowledged: Bool { unacknowledged > 0 }

    public mutating func arrive(_ seq: UInt64) -> RelayArrival {
        if seq == expected {
            expected += 1
            unacknowledged += 1
            return .deliver
        }
        return seq < expected ? .duplicate : .gap
    }

    /// 該補送純 ack 了嗎:有還沒確認的,而且累積 16 則或距離上次送出超過 1 秒。
    public func ackDue(at now: ContinuousClock.Instant) -> Bool {
        unacknowledged > 0
            && (unacknowledged >= Self.ackEveryFrames || lastAckAt.duration(to: now) >= Self.ackInterval)
    }

    /// 剛送出了帶 ack 的框(純 ack 或接回請求裡的 `last_received_seq`)。
    public mutating func acknowledged(at now: ContinuousClock.Instant) {
        unacknowledged = 0
        lastAckAt = now
    }
}

/// app 自己產生的 128-bit session id(32 位小寫 hex),只在加密通道裡傳,不進 log。
public enum RelaySessionID {
    public static func random() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }
}
