import Foundation
import PurrdrCore
import Synchronization

/// 經主機服務讀寫 You Should Know 註記(`you_should_know.*`,#783;SSH 橋接與 HTTPS 共用)。
///
/// 找 store、compare-and-swap、保留未知內容、安裝紀錄與還原都在主機服務;唯讀裝置的寫入由主機回 `read_only_device`。
/// 「早就知道」(`knew_it`)一直有;「略過」(`dismiss`)與「深入了解」(`learn_more`)要主機服務宣告
/// `you_should_know_actions`(purrdr.host#172)。能力在讀 store 時由 `welcome.features` 得知,讀過之前與舊版主機服務都不提供。
public final class HostServiceYouShouldKnow: YouShouldKnowHosting {
    private static let feature = "you_should_know"
    private static let actionsFeature = "you_should_know_actions"
    private let connection: HTTPSHostConnection
    private let offersDismissAndLearnMore = Mutex(false)

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func read(ifChangedFrom known: String?) async throws -> YouShouldKnowRead {
        if let features = try? await connection.hostServiceInfo().features {
            offersDismissAndLearnMore.withLock { $0 = features.contains(Self.actionsFeature) }
        }
        let reply = try await connection.exchange(feature: Self.feature) { .youShouldKnowRead(.init(requestId: $0, knownVersion: known)) }
        guard case .youShouldKnowReadResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        guard result.found else { return .notFound }
        if result.unchanged == true { return .unchanged }
        guard let version = result.version, let text = result.store else { throw HostServiceError.unexpectedResponse }
        guard let store = YouShouldKnowStore(data: Data(text.utf8)) else { throw YouShouldKnowError.invalidStore }
        return .store(store, version: version)
    }

    public func supports(_ action: YouShouldKnowAction) -> Bool {
        switch action {
        case .knewIt: true
        case .dismiss, .learnMore: offersDismissAndLearnMore.withLock { $0 }
        }
    }

    public func perform(_ action: YouShouldKnowAction, on note: YouShouldKnowNote, expectedVersion: String) async throws -> String {
        guard supports(action) else { throw HostServiceError.unsupported(Self.feature) }
        let shownAt = note.shownAt.map { Int($0) }
        let reply = try await connection.exchange(feature: Self.feature) {
            switch action {
            case .knewIt:
                .youShouldKnowKnewIt(.init(
                    requestId: $0, sessionId: note.sessionID, kind: note.kind.rawValue, line: note.line, shownAt: shownAt,
                    expectedVersion: expectedVersion))
            case .dismiss:
                .youShouldKnowDismiss(.init(
                    requestId: $0, sessionId: note.sessionID, kind: note.kind.rawValue, line: note.line, shownAt: shownAt,
                    expectedVersion: expectedVersion))
            case .learnMore:
                .youShouldKnowLearnMore(.init(
                    requestId: $0, sessionId: note.sessionID, kind: note.kind.rawValue, line: note.line, shownAt: shownAt,
                    expectedVersion: expectedVersion))
            }
        }
        switch reply {
        case .youShouldKnowKnewItResult(let result): return result.version
        case .youShouldKnowDismissResult(let result): return result.version
        case .youShouldKnowLearnMoreResult(let result): return result.version
        default: throw HostServiceError.unexpectedResponse
        }
    }

    public func restore() async throws {
        let reply = try await connection.exchange(feature: Self.feature) { .youShouldKnowRestore(.init(requestId: $0)) }
        guard case .youShouldKnowRestoreResult = reply else { throw HostServiceError.unexpectedResponse }
    }
}
