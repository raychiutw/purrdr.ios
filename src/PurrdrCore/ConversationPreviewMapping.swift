import Foundation

extension HostServiceProtocol.ConversationPreview {
    /// 主機算好的預覽換成列表用的讀取結果;沒變、沒有文字或不認得的 change 沒有預覽(沿用上次的)。
    package var reading: PreviewReading {
        let readChange = PreviewReading.Change(rawValue: change.rawValue) ?? .unchanged
        guard readChange != .unchanged, let text else {
            return PreviewReading(version: PreviewVersion(version), change: readChange, preview: nil)
        }
        let readProgress = progress.map(AgentProgress.init(host:))
        let preview = MessagePreview(
            text: text, date: date.flatMap(ConversationTimestamp.date(from:)), isFromUser: isFromUser ?? false,
            progress: readProgress?.isEmpty == false ? readProgress : nil)
        return PreviewReading(version: PreviewVersion(version), change: readChange, preview: preview)
    }
}

/// 離開期間的輪數與工作分鐘(主機算好)。
public struct AwayDigest: Sendable, Equatable {
    public var turns: Int
    public var workMinutes: Int

    public init(turns: Int, workMinutes: Int) {
        self.turns = turns
        self.workMinutes = workMinutes
    }
}

extension HostServiceProtocol.ConversationAwayResult {
    package var digest: AwayDigest { AwayDigest(turns: turns, workMinutes: workMinutes) }
}
