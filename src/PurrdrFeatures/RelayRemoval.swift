import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 刪除中繼主機的收尾(#1216、purrdr.host#ADR-0032):不經後台。先做主機這一端(推播配對、這支裝置的權杖,
/// 要經中繼連線,所以 app 金鑰還要在),最後清掉這台裝置在該主機上的 app 金鑰。任何一步失敗都不往外丟、不擋刪除。
struct RelayRemovalCleanup: Sendable {
    /// 清掉 app 金鑰(最後一步,一定會做)。
    var clearAppKey: @Sendable () -> Void
    /// 主機這一端每步的期限:卡住也不能讓 app 金鑰一直留著。
    var hostStepsDeadline: Duration = .seconds(30)

    func run(hostSteps: (@Sendable () async -> Void)?) async {
        if let hostSteps { _ = try? await Self.withDeadline(hostStepsDeadline, hostSteps) }
        clearAppKey()
    }

    private struct DeadlineExceeded: Error {}

    private static func withDeadline(_ limit: Duration, _ work: @escaping @Sendable () async -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw DeadlineExceeded()
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }
}
