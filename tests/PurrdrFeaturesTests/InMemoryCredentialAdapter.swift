import Foundation
import PurrdrCore
import Synchronization

@testable import PurrdrFeatures

/// 測試用的記憶體 adapter(#1383):可設定互斥鍵、舊權杖是否沿用、撤銷的行為(成功、丟錯、卡住直到取消或放行、沒有管道);
/// 所有呼叫依序記在 `log`。撤銷工作在背景跑,所以紀錄用鎖保護。
@MainActor
final class InMemoryCredentialAdapter: CredentialAdapter {
    enum Behavior: Sendable {
        case succeed
        case fail
        /// 卡住直到被取消(取消時記 `wasCancelled`)或 `release()`。
        case hang
        case unavailable(OrphanReason)
    }

    struct Failure: Error {}

    let log = CallLog()
    var behavior: Behavior = .succeed
    var isExclusive: Bool
    var survives = true
    var stageFails = false
    /// 附屬憑證(中繼 app 金鑰)的記憶體存放;補償會還原它。
    var attachments: [ConnectionSlot: String] = [:]
    private(set) var revocations: [RetiringCredential] = []

    init(exclusive: Bool = false) { isExclusive = exclusive }

    func exclusivityKey(for slot: ConnectionSlot) -> ExclusivityKey? { isExclusive ? .appKey(host: slot.host) : nil }

    func credentialSurvives(from old: HostConfiguration.Connection, to new: HostConfiguration.Connection) -> Bool { survives }

    func stageAttachments(_ new: CredentialAttachments, at slot: ConnectionSlot) throws -> Compensation {
        log.append("stage")
        if stageFails { throw Failure() }
        let previous = attachments[slot]
        attachments[slot] = new.relayAppKey
        return Compensation { [weak self] in
            self?.attachments[slot] = previous
            self?.log.append("undo")
        }
    }

    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan {
        revocations.append(credential)
        let log = log
        let gate = log.gate
        let token = credential.token
        switch behavior {
        case .succeed: return .attempt { log.append("revoke:\(token)") }
        case .fail:
            return .attempt {
                log.append("revoke:\(token)")
                throw Failure()
            }
        case .hang:
            return .attempt {
                log.append("revoke:\(token)")
                try await withTaskCancellationHandler {
                    for await _ in gate.stream { return }
                    try Task.checkCancellation()
                } onCancel: {
                    log.append("cancelled:\(token)")
                    gate.release()
                }
            }
        case .unavailable(let reason): return .unavailable(reason)
        }
    }

    /// 放行卡住的撤銷(讓它成功返回)。
    func release() { log.gate.release() }
}

final class CallLog: Sendable {
    private let entries = Mutex<[String]>([])
    let gate = Gate()

    func append(_ entry: String) { entries.withLock { $0.append(entry) } }
    var all: [String] { entries.withLock { $0 } }
}

final class Gate: Sendable {
    let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() { (stream, continuation) = AsyncStream<Void>.makeStream() }

    func release() { continuation.yield(()) }
}
