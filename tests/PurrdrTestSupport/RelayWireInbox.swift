import Foundation
import PurrdrHTTPS

/// 假中繼線(`FakeRelayWire`、`FakeResumeWire`)的收訊端:包住 `AsyncStream` 的迭代器。
/// 讀取端只有一個(app 的收訊迴圈),依序呼叫,所以不需要額外的鎖。
public final class RelayWireInbox: @unchecked Sendable {
    private var iterator: AsyncStream<RelayWireMessage>.AsyncIterator
    public init(_ stream: AsyncStream<RelayWireMessage>) { iterator = stream.makeAsyncIterator() }
    public func next() async -> RelayWireMessage? { await iterator.next() }
}
