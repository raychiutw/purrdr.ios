import Foundation
import PurrdrCore

/// 事件日誌(host#123、ADR-0019):`journal.read` 讀對話的事件,給對話副本續讀用。
extension HTTPSHostConnection: JournalReading {
    public func readJournal(path: String, position: HostServiceProtocol.JournalPosition?) async throws -> HostServiceProtocol.JournalReadResult {
        throw HostServiceError.unexpectedResponse
    }

    /// 這台主機的對話副本同步器;主機服務沒回報主機 ID(更舊的版本)時是 `nil`。
    public func replicaSync(store: any ConversationReplicaStore, scope: String) async throws -> ConversationReplicaSync? {
        nil
    }
}
