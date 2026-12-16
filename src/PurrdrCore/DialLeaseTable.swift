import Foundation
import Synchronization

/// 撥號被租約擋下時丟的錯誤(#1383):可重試,不是連線失敗——備援引擎與退避不當成「這組連不上」計次。
public struct DialDeferred: Error, Equatable, Sendable {
    public let key: ExclusivityKey

    public init(key: ExclusivityKey) {
        self.key = key
    }
}

/// 撥號租約表:退役一把舊權杖期間,持有那條線的互斥鍵,同一把鍵的撥號一律被擋(`DialDeferred`)。
/// 可同步查(取憑證處在非 main actor 的 async 函式裡),所以是 `Sendable` 的鎖保護表;租約由 `ConnectionCredentials` 取得與釋放。
public final class DialLeaseTable: Sendable {
    private let held = Mutex<Set<ExclusivityKey>>([])

    public init() {}

    public func acquire(_ key: ExclusivityKey) { held.withLock { _ = $0.insert(key) } }

    public func release(_ key: ExclusivityKey) { held.withLock { _ = $0.remove(key) } }

    public func isHeld(_ key: ExclusivityKey) -> Bool { held.withLock { $0.contains(key) } }

    /// 這把鍵被租約持有時丟 `DialDeferred`。
    public func checkPermit(_ key: ExclusivityKey?) throws {
        guard let key, isHeld(key) else { return }
        throw DialDeferred(key: key)
    }
}
