import Foundation

/// 聊天通道頁面(`conversation.open`／`update`／`older`,ADR-0024)換成 app 的訊息、metadata 與進度。純函式。
public enum ConversationPageDecoding {
    /// 頁面的訊息依序解碼;看不懂的那一則略過。
    public static func messages(in page: HostServiceProtocol.ConversationPage) -> [TranscriptMessage] {
        page.messages.compactMap(JournalMessageDecoder.decode)
    }

    /// 增量併進已知訊息的結果。
    public struct Merge: Sendable, Equatable {
        public var merged: [TranscriptMessage]
        /// 原本沒有、接在後面的訊息。
        public var added: [TranscriptMessage]
        /// 有沒有取代已存在的訊息(同 id 以新的為準)。
        public var replacedExisting: Bool
    }

    /// 增量依 id 加入或取代:同 id 原地換成新的,新 id 接在後面。
    public static func merge(_ incoming: [TranscriptMessage], into known: [TranscriptMessage]) -> Merge {
        var merged = known
        var indexByID: [String: Int] = [:]
        for (index, message) in known.enumerated() { indexByID[message.id] = index }
        var added: [TranscriptMessage] = []
        var replacedExisting = false
        for message in incoming {
            if let index = indexByID[message.id] {
                merged[index] = message
                if let addedIndex = added.firstIndex(where: { $0.id == message.id }) { added[addedIndex] = message } else { replacedExisting = true }
            } else {
                indexByID[message.id] = merged.count
                merged.append(message)
                added.append(message)
            }
        }
        return Merge(merged: merged, added: added, replacedExisting: replacedExisting)
    }

    /// 頁面帶的 metadata 與權限模式、context 換進 `previous`:快照整份換上,增量沒帶的區塊沿用,帶了就整份換掉。
    public static func metadata(applying page: HostServiceProtocol.ConversationPage, to previous: TranscriptMetadata) -> TranscriptMetadata {
        var metadata = page.reset ? TranscriptMetadata() : previous
        if let host = page.metadata {
            metadata.model = host.model
            metadata.effort = host.effort
            metadata.approvalPolicy = host.approvalPolicy
        }
        if let progress = page.progress {
            metadata.permissionMode = progress.permissionMode
            metadata.contextTokens = progress.context?.tokens
        }
        return metadata
    }

    /// 頁面帶的進度(context、待辦);快照沒帶就是空的,增量沒帶就沿用。
    public static func progress(applying page: HostServiceProtocol.ConversationPage, to previous: AgentProgress) -> AgentProgress {
        if let host = page.progress { return AgentProgress(host: host) }
        return page.reset ? AgentProgress() : previous
    }

    /// 頁面告知的權限模式:曾出現的依序,再加上目前的(給 Shift+Tab 輪替的觀察)。
    public static func observedPermissionModes(in page: HostServiceProtocol.ConversationPage) -> [String] {
        guard let progress = page.progress else { return [] }
        return (progress.observedPermissionModes ?? []) + [progress.permissionMode].compactMap { $0 }
    }
}
