import Foundation
import PurrdrCore
import PurrdrSSH

/// 「這個測試用不到主機通道」的占位通道(#776):任何指令與 PTY 都以 `HostServiceError.unsupported` 失敗,不記錄任何東西。
///
/// 只拿來填必填的 `demoChannel:` 之類的參數;要斷言指令或回應的測試用 `InMemoryHostService` 或 `FakeHostConnection`,不要用它。
public struct InertHostChannel: HostChannel {
    public init() {}

    public func execute(_ command: String) async throws -> any ExecSession {
        throw HostServiceError.unsupported("inert channel")
    }

    public func openPTY(_ request: PTYRequest) async throws -> any PTYSession {
        throw HostServiceError.unsupported("inert channel")
    }
}
