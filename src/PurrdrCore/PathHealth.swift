import Foundation

/// 一組連線方式「能不能連上」的判斷(spec #1494、#1495):純值,每組一份,吃連線層送出的 `DialEvent`、吐結論給備援引擎。
///
/// 規則(使用者決定):
/// - **從沒連上過**:`dialStalled`(同一次撥號超過 15 秒)或連續 2 次 `dialFailed(.unreachable)` → `down`。
/// - **連上過、掉線(`dropped`)後是「接回中」**:次數歸零、忽略 `dialStalled`,只有連續 2 次撥號失敗才 `down`。
/// - **其他失敗**(身分不符、要配對、中繼額度):`unusable`,不等次數;`actionRequired`(要使用者處理)不計次、不下結論。
/// - 連上(`connected`)→ `up`,次數歸零。
///
/// 掉線後要不要先回優先序第一組由引擎(ADR-0033)決定;換組時新那組用全新的 `PathHealth`(視同從沒連上過)。
public struct PathHealth: Sendable, Equatable {
    /// 連續幾次撥號失敗才算這組連不上。
    public static let failureThreshold = 2

    public enum Verdict: Sendable, Equatable {
        case up
        case down
        case unusable(Unusable)
    }

    /// 這組要換掉、不等次數的原因(`DialFailure` 裡「連不上」與「要使用者處理」不在其中,所以引擎的 switch 不會有到不了的分支)。
    public enum Unusable: Sendable, Equatable {
        case identityMismatch
        case needsPairing
        case relayLimit(retryAfter: Duration)
    }

    private enum Phase: Sendable, Equatable {
        case neverConnected
        case connected
        case reconnecting
    }

    private var phase: Phase = .neverConnected
    private var failures = 0

    public init() {}

    public mutating func note(_ event: DialEvent) -> Verdict? {
        switch event {
        case .connected:
            phase = .connected
            failures = 0
            return .up
        case .dropped:
            guard phase == .connected else { return nil }
            phase = .reconnecting
            failures = 0
            return nil
        case .dialStalled:
            // 接回中、或連上之後的重撥:卡住不算,等撥號真的失敗。
            guard phase == .neverConnected else { return nil }
            failures = 0
            return .down
        case .dialFailed(let failure):
            switch failure {
            case .actionRequired:
                return nil
            case .unreachable:
                failures += 1
                guard failures >= Self.failureThreshold else { return nil }
                failures = 0
                return .down
            case .identityMismatch: return .unusable(.identityMismatch)
            case .needsPairing: return .unusable(.needsPairing)
            case .relayLimit(let retryAfter): return .unusable(.relayLimit(retryAfter: retryAfter))
            }
        }
    }
}
