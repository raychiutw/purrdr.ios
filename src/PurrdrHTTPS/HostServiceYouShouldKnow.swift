import Foundation
import PurrdrCore

/// 經主機服務讀寫 You Should Know 註記(`you_should_know.*`,#783;SSH 橋接與 HTTPS 共用)。
///
/// 找 store、compare-and-swap、保留未知內容、安裝紀錄與還原都在主機服務;唯讀裝置的寫入由主機回 `read_only_device`。
/// 協定只有「早就知道」(`knew_it`)會改 store(另有 `add_known`／`remove_known`,app 沒有對應動作):
/// 「略過」與「深入了解」沒有訊息,`supports` 回 false,畫面不提供。
public struct HostServiceYouShouldKnow: YouShouldKnowHosting {
    private static let feature = "you_should_know"
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func read(ifChangedFrom known: String?) async throws -> YouShouldKnowRead {
        let reply = try await connection.exchange(feature: Self.feature) { .youShouldKnowRead(.init(requestId: $0, knownVersion: known)) }
        guard case .youShouldKnowReadResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        guard result.found else { return .notFound }
        if result.unchanged == true { return .unchanged }
        guard let version = result.version, let text = result.store else { throw HostServiceError.unexpectedResponse }
        guard let store = YouShouldKnowStore(data: Data(text.utf8)) else { throw YouShouldKnowError.invalidStore }
        return .store(store, version: version)
    }

    public func supports(_ action: YouShouldKnowAction) -> Bool { action == .knewIt }

    public func perform(_ action: YouShouldKnowAction, on note: YouShouldKnowNote, expectedVersion: String) async throws -> String {
        guard supports(action) else { throw HostServiceError.unsupported(Self.feature) }
        let reply = try await connection.exchange(feature: Self.feature) {
            .youShouldKnowKnewIt(.init(
                requestId: $0, sessionId: note.sessionID, kind: note.kind.rawValue, line: note.line, shownAt: note.shownAt.map { Int($0) },
                expectedVersion: expectedVersion))
        }
        guard case .youShouldKnowKnewItResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.version
    }

    public func restore() async throws {
        let reply = try await connection.exchange(feature: Self.feature) { .youShouldKnowRestore(.init(requestId: $0)) }
        guard case .youShouldKnowRestoreResult = reply else { throw HostServiceError.unexpectedResponse }
    }
}
