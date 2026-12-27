import Foundation
import PurrdrCore
import PurrdrTestSupport
import Synchronization

@testable import PurrdrFeatures

/// 測試用的記憶體 adapter(#1383):可設定家族、互斥鍵、舊權杖是否沿用、撤銷的行為(成功、丟錯、沒有管道);
/// 所有呼叫依序記在 `log`。撤銷工作由 `ManualRetirementExecutor` 驅動,所以紀錄用鎖保護(工作在非 main actor 上跑)。
@MainActor
final class InMemoryCredentialAdapter: CredentialAdapter {
    enum Behavior: Sendable {
        case succeed
        case fail
        /// 撤銷卡住,直到工作被取消。
        case hang
        case unavailable(OrphanReason)
        /// 這種連線方式不需要撤銷(結算為指定的結果)。
        case notNeeded(RetirementOutcome)
    }

    struct Failure: Error {}

    let family: CredentialFamily
    let log = CallLog()
    var behavior: Behavior = .succeed
    var isExclusive: Bool
    var survives = true
    var stageFails = false
    /// 刪除主機時 adapter 收到通知的主機。
    private(set) var removedHosts: [UUID] = []
    /// 附屬憑證(中繼 app 金鑰)的記憶體存放;補償會還原它。
    var attachments: [ConnectionSlot: String] = [:]
    private(set) var revocations: [RetiringCredential] = []
    /// 撤銷工作寫進 sink 的值(測試要模擬「還原公鑰沒做完」時設定)。
    var leftBehind: DeviceKeyLeftBehind?

    init(family: CredentialFamily, exclusive: Bool = false) {
        self.family = family
        isExclusive = exclusive
    }

    /// 主連線的鍵是 "main";撤銷時帶了別把 app 金鑰就是那把的標籤。
    func exclusivityKey(for slot: ConnectionSlot, revoking: RetiringCredential?) -> ExclusivityKey? {
        isExclusive ? .testKey(host: slot.host, label: revoking?.attachments.relayAppKey ?? "main") : nil
    }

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

    func hostRemoved(_ host: UUID) { removedHosts.append(host) }

    func revocation(for credential: RetiringCredential, reason: RetirementReason) -> RevocationPlan {
        revocations.append(credential)
        let log = log
        let token = credential.token ?? "-"
        switch behavior {
        case .succeed:
            return .attempt({ _ in log.append("revoke:\(token)") }, sink: RevocationSink(deviceKeyLeftBehind: leftBehind))
        case .hang:
            return .attempt({ _ in
                log.append("revoke:\(token)")
                do { try await suspendUntilCancelled() } catch {
                    log.append("cancelled:\(token)")
                    throw error
                }
            }, sink: RevocationSink(deviceKeyLeftBehind: leftBehind))
        case .fail:
            return .attempt({ _ in
                log.append("revoke:\(token)")
                throw Failure()
            })
        case .unavailable(let reason): return .unavailable(reason)
        case .notNeeded(let outcome): return .notNeeded(outcome)
        }
    }
}

final class CallLog: Sendable {
    private let entries = Mutex<[String]>([])

    func append(_ entry: String) { entries.withLock { $0.append(entry) } }
    var all: [String] { entries.withLock { $0 } }
}

extension ExclusivityKey {
    /// 測試用的鍵(不經 app 金鑰雜湊):`label` 不同就是不同的鍵。
    static func testKey(host: UUID, label: String = "main") -> ExclusivityKey {
        .relayAppKey(host: host, fingerprint: KeyFingerprint(rawValue: label))
    }
}
