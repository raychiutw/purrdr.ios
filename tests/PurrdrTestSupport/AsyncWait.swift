import Foundation
import PurrdrCore
import Testing

/// 測試等非同步副作用(背景 task、串流、actor 之間的往返)時的安全上限。
///
/// 等待都是「條件一成立就往下走」,所以這個值只影響失敗時多久才報;給得寬，
/// 機器很忙(平行跑多份測試、load average 數十)時才不會在條件成立前就逾時。
///
/// #493:CI runner 整輪 swift test 跑 13 分鐘以上時，單次等待曾超過 30 秒而偶發 CancellationError(前例 #153、#324)。
/// 這些測試的流程不依賴實際時間(sleep 都是注入的)，所以逾時只代表 runner 被卡住;放寬到 120 秒。
public let asyncWaitLimit: Duration = .seconds(120)

/// 去抖用的假 sleep:等待一直卡住，直到 `open()`(去抖時間到)或所在的 task 被取消;`open()` 之後的等待立刻結束。
/// `requested` 記下每次要求的時間,`completed` 記下沒被取消、真的等滿的次數(用來斷言「只有最後一次去抖等滿」)。
public actor DebounceGate {
    public private(set) var requested: [Duration] = []
    /// 等滿(沒被取消)的次數。
    public private(set) var completed = 0
    private var isOpen = false
    private var waiting: [Int: CheckedContinuation<Void, any Error>] = [:]
    private var nextID = 0

    public init() {}

    /// 給被測物注入的 closure。
    public nonisolated var sleep: Sleep {
        { duration in try await self.wait(duration) }
    }

    /// 去抖時間到：還在等的(沒被取消的)全部醒來，之後的等待也立刻結束。
    public func open() {
        isOpen = true
        let resumed = waiting
        waiting = [:]
        resumed.values.forEach { $0.resume() }
    }

    /// 之後的等待重新卡住(同一個時間要分好幾次到期的測試用)。
    public func close() {
        isOpen = false
    }

    private func wait(_ duration: Duration) async throws {
        requested.append(duration)
        defer { if !Task.isCancelled { completed += 1 } }
        guard !isOpen else { return try Task.checkCancellation() }
        let id = nextID
        nextID += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                register(continuation, id: id)
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    /// 已經被取消就不等(取消處理可能比登記先跑)。
    private func register(_ continuation: CheckedContinuation<Void, any Error>, id: Int) {
        if Task.isCancelled {
            continuation.resume(throwing: CancellationError())
        } else {
            waiting[id] = continuation
        }
    }

    private func cancel(_ id: Int) {
        waiting.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}

/// 一直等到所在的 task 被取消,然後丟 `CancellationError`(永不返回的替身用,取代「睡一小時」的假等待;#703)。
/// 不靠時間,所以不會在測試結束後留下計時。
public func suspendUntilCancelled() async throws {
    try await DebounceGate().sleep(.zero)
}

/// 排一件工作到 main actor 隊尾並等它跑完(哨兵):之前排進 main actor 的工作都已跑到第一個暫停點。
/// 用在「斷言沒發生」:比讓出執行緒幾次明確。
public func mainActorSentinel() async {
    await Task { @MainActor in }.value
}

/// 共用等待到了期限仍未達成。丟出後該條測試就結束,不會帶著不成立的前提往下執行
/// (往下取 `陣列[0]` 曾讓整個測試行程當掉,其他測試的結果全部消失;#1681)。
public struct PollTimeoutError: Error, CustomStringConvertible {
    public let what: String
    public let limit: Duration
    public let fileID: String
    public let line: Int

    public var description: String {
        "等了 \(limit) 仍未達成:\(what.isEmpty ? "條件" : what)(\(fileID):\(line));等待條件過時或永遠不成立"
    }
}

/// `condition` 為真的期間輪詢等待:一變成假就返回;超過 `limit` 丟 `PollTimeoutError`。
///
/// 取代各測試自己寫的 `for … where … { try await Task.sleep }` 迴圈:輪詢只在這一處(#703)。
/// 條件在呼叫端的隔離區(例如 `@MainActor` 測試)執行;條件還沒達成時所在的 task 被取消就丟 `CancellationError`。
///
/// `limit` 只算「行程有在跑」的時間:CI 的 runner 整個被卡住時(曾一次停了近兩分鐘,所有輪詢同時錯過期限),
/// 一次睡眠實際多出的時間超過容忍值就視為卡住,補回期限(與 UI 測試的 `UITestWait.until` 同一個做法);
/// 補回的總量有上限(`PollDeadline.maximumCredit`),真的永遠等不到時仍會報錯。
public func pollWhile(
    waitingFor what: String = "", limit: Duration = asyncWaitLimit, interval: Duration = .milliseconds(5),
    isolation: isolated (any Actor)? = #isolation, fileID: String = #fileID, line: Int = #line,
    _ condition: () async throws -> Bool
) async throws {
    let met = try await poll(limit: limit, interval: interval, isolation: isolation) { !(try await condition()) }
    guard !met else { return }
    try Task.checkCancellation()  // 被取消:條件沒成立,不讓呼叫端帶著它往下跑。
    throw PollTimeoutError(what: what, limit: limit, fileID: fileID, line: line)
}

/// 一直等到 `condition` 成立;規則同 `pollWhile`(逾時丟 `PollTimeoutError`)。各測試不要再自寫同名包裝。
public func waitUntil(
    waitingFor what: String = "", limit: Duration = asyncWaitLimit, interval: Duration = .milliseconds(5),
    isolation: isolated (any Actor)? = #isolation, fileID: String = #fileID, line: Int = #line,
    _ condition: () async throws -> Bool
) async throws {
    try await pollWhile(waitingFor: what, limit: limit, interval: interval, isolation: isolation, fileID: fileID, line: line) {
        // 條件裡取的那一筆還沒出現(`element(at:)`)就是還沒成立,繼續等;到期限照樣丟逾時。
        do { return !(try await condition()) } catch is MissingElementError { return true }
    }
}

/// `condition` 變成真就回 `true`;超過 `limit`(同 `pollWhile`,補回行程卡住的時間)或所在的 task 被取消回 `false`。
///
/// 只在「等不到也是合法結果」時用這個;其他等待用 `waitUntil`／`pollWhile`(逾時就丟錯)。
/// 測試裡「等某件事發生」的等待**只有這兩個入口**:不要自己寫 `ContinuousClock.now + timeout`
/// 的迴圈(runner 卡住時會誤觸發),也不要用 swift-testing 的 `.timeLimit`(它不能補回卡住時間;`NoWallClockTimeLimitGuardTests` 守門)。
public func pollUntil(
    limit: Duration = asyncWaitLimit, interval: Duration = .milliseconds(5),
    isolation: isolated (any Actor)? = #isolation, _ condition: () async -> Bool
) async -> Bool {
    await poll(limit: limit, interval: interval, isolation: isolation, condition)
}

/// 兩個入口共用的唯一輪詢迴圈:`condition` 成立回 `true`;到期或所在的 task 被取消回 `false`。
private func poll(
    limit: Duration, interval: Duration, isolation: isolated (any Actor)?, _ condition: () async throws -> Bool
) async rethrows -> Bool {
    var deadline = PollDeadline(start: .now, limit: limit)
    while !(try await condition()) {
        let before = ContinuousClock.now
        guard !deadline.hasExpired(at: before), !Task.isCancelled else { return false }
        try? await Task.sleep(for: interval)
        deadline.noteSleep(from: before, to: .now, expecting: interval)
    }
    return true
}

/// `pollWhile` 的期限:純值,時間由呼叫端帶入(測試用任意的 `ContinuousClock.Instant` 驗證,不靠真實等待)。
package struct PollDeadline {
    /// 補回卡住時間的總上限。
    package static let maximumCredit: Duration = .seconds(90)
    /// 一次睡眠多出多少才算卡住(一般排程延遲不算)。
    package static let stallTolerance: Duration = .seconds(1)

    private let end: ContinuousClock.Instant
    private(set) package var credited: Duration = .zero

    package init(start: ContinuousClock.Instant, limit: Duration) { end = start + limit }

    package func hasExpired(at now: ContinuousClock.Instant) -> Bool { now >= end + credited }

    /// 一次睡眠(預期 `interval`)實際從 `start` 到 `finish`:多出的時間超過容忍值就補回期限,總補回不超過上限。
    package mutating func noteSleep(from start: ContinuousClock.Instant, to finish: ContinuousClock.Instant, expecting interval: Duration) {
        let overshoot = (finish - start) - interval
        guard overshoot > Self.stallTolerance else { return }
        credited = min(credited + overshoot, Self.maximumCredit)
    }
}

/// 找不到第幾筆(取代測試裡直接寫 `陣列[0]`:超出範圍會讓整個測試行程當掉,#1681)。
public struct MissingElementError: Error, CustomStringConvertible {
    public let index: Int
    public let count: Int
    public let fileID: String
    public let line: Int

    public var description: String { "只有 \(count) 筆,取不到第 \(index) 筆(從 0 起算;\(fileID):\(line))" }
}

extension Collection where Index == Int {
    /// 同 `self[index]`(`index` 是原本的下標,切片不重新起算),超出範圍丟 `MissingElementError`。
    public func element(at index: Int, fileID: String = #fileID, line: Int = #line) throws -> Element {
        guard indices.contains(index) else { throw MissingElementError(index: index, count: count, fileID: fileID, line: line) }
        return self[index]
    }
}

extension MutableCollection where Index == Int {
    /// 改寫第 `index` 筆(取代 `陣列[0].x = …`);缺這一筆就記一筆失敗、不當掉。
    public mutating func update(at index: Int, sourceLocation: SourceLocation = #_sourceLocation, _ change: (inout Element) -> Void) {
        guard indices.contains(index) else {
            Issue.record("只有 \(count) 筆,改不到第 \(index) 筆(從 0 起算)", sourceLocation: sourceLocation)
            return
        }
        change(&self[index])
    }
}
