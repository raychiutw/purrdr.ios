import Foundation

/// 畫面按鍵列長按重複的節奏(#897):按住 `initialDelay` 後開始,之後每 `interval` 送一次(同實體鍵盤的重複,
/// `TerminalTextInputView`)。純值,UIKit／SwiftUI 只負責接手勢、放開時取消 task。
public struct KeyRepeatPolicy: Sendable, Equatable {
    public var initialDelay: Duration
    public var interval: Duration

    public init(initialDelay: Duration, interval: Duration) {
        self.initialDelay = initialDelay
        self.interval = interval
    }

    public static let standard = KeyRepeatPolicy(initialDelay: .milliseconds(400), interval: .milliseconds(100))
}

public enum KeyRepeat {
    /// 等 `initialDelay` 送一次,之後每 `interval` 送一次,直到 task 被取消(放開)。時鐘由 `sleep` 注入。
    /// `isActive` 每次送出前再問一次(#1121):變成 false(唯讀、斷線、進背景)就結束,不靠呼叫端剛好取消。
    public static func run(
        policy: KeyRepeatPolicy, sleep: Sleep, isActive: @MainActor @Sendable () -> Bool = { true },
        send: @MainActor @Sendable () -> Void
    ) async {
        var wait = policy.initialDelay
        while !Task.isCancelled {
            do { try await sleep(wait) } catch { return }
            if Task.isCancelled { return }
            guard await isActive() else { return }
            await send()
            wait = policy.interval
        }
    }
}

/// Pane 終端機 frame 的 `seq` 斷號偵測(#897):每條連線從 1 起算、逐一遞增。
/// 連線的第一個 frame 當基準(不假設從 1 起算,重播或測試替身的起點可能不同);只有「比預期大」才算斷號,
/// 重複或倒退不算。純邏輯;debug build 的 assert 在 `PaneTerminalModel` 的薄層。
public struct TerminalFrameSequence: Sendable, Equatable {
    public enum Observation: Sendable, Equatable {
        case ok
        case gap(expected: UInt64, received: UInt64)
    }

    private var last: UInt64?

    public init() {}

    /// 新的一條連線。
    public mutating func reset() { last = nil }

    public mutating func observe(_ seq: UInt64) -> Observation {
        defer { last = seq }
        guard let last else { return .ok }
        let expected = last &+ 1
        return seq > expected ? .gap(expected: expected, received: seq) : .ok
    }
}
