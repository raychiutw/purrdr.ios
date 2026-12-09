import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 刪除中繼主機時,後台中繼配對撤銷的結果(#1216)。固定代碼,給診斷事件用,不含任何個資。
public enum RelayRemovalOutcome: String, Sendable, Equatable {
    /// 後台已撤銷(冪等:後台本來就沒有也算)。
    case revoked
    /// 連不上、被拒、逾時:已進待撤銷清單,之後重送。
    case failed
    /// 沒登入會員(沒有憑證可撤銷):略過,不阻擋刪除;記進待撤銷清單,下次登入後補撤銷。
    case skippedSignedOut
}

/// 還沒撤銷成功的中繼配對雜湊(只有雜湊,不是金鑰)。存在本機,下次有登入時重送。
public final class PendingRelayRevocations: @unchecked Sendable {  // UserDefaults 本身執行緒安全
    private let defaults: UserDefaults?
    private let key: String
    private let memory = Mutex<[String]>([])

    /// - Parameter defaults: `nil` 只放記憶體(測試與沒有後台的組合)。
    public init(defaults: UserDefaults? = nil, key: String = "relayPendingRevocations") {
        self.defaults = defaults
        self.key = key
    }

    public var keyHashes: [String] {
        if let defaults { return defaults.stringArray(forKey: key) ?? [] }
        return memory.withLock { $0 }
    }

    public func add(_ keyHash: String) {
        update { if !$0.contains(keyHash) { $0.append(keyHash) } }
    }

    public func remove(_ keyHash: String) {
        update { $0.removeAll { $0 == keyHash } }
    }

    private func update(_ change: (inout [String]) -> Void) {
        if let defaults {
            var current = defaults.stringArray(forKey: key) ?? []
            change(&current)
            defaults.set(current, forKey: key)
        } else {
            memory.withLock { change(&$0) }
        }
    }
}

/// 刪除中繼主機的收尾(#1216):先做主機這一端(推播配對、裝置權杖,需要中繼配對還在),最後撤銷後台中繼配對。
/// 任何一步失敗都不往外丟、不擋刪除;後台撤銷失敗進待撤銷清單。
struct RelayRemovalCleanup: Sendable {
    var revoke: @Sendable (String) async throws -> Void
    var pending: PendingRelayRevocations
    var report: @Sendable (RelayRemovalOutcome) -> Void
    /// 主機這一端每步的期限。
    var hostStepsDeadline: Duration = .seconds(30)

    @discardableResult
    func run(keyHash: String, hostSteps: (@Sendable () async -> Void)?) async -> RelayRemovalOutcome {
        if let hostSteps { _ = try? await Self.withDeadline(hostStepsDeadline, hostSteps) }
        let outcome = await revokePairing(keyHash)
        report(outcome)
        return outcome
    }

    /// 重送待撤銷清單(登入後呼叫);成功的從清單拿掉。
    func retryPending() async {
        for keyHash in pending.keyHashes {
            if await revokePairing(keyHash) == .revoked { pending.remove(keyHash) }
        }
    }

    private func revokePairing(_ keyHash: String) async -> RelayRemovalOutcome {
        do {
            try await revoke(keyHash)
            pending.remove(keyHash)
            return .revoked
        } catch BackendError.signedOut {
            pending.add(keyHash)
            return .skippedSignedOut
        } catch {
            pending.add(keyHash)
            return .failed
        }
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
