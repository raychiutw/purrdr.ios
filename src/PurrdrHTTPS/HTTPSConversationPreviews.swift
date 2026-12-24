import Foundation
import PurrdrCore

/// 列表預覽走聊天通道(ADR-0024):先定位路徑(有快取),再送 `conversation.previews`;主機只回算好的文字與進度。
extension HTTPSHostConnection: ConversationPreviewReading {
    /// 路徑與不透明參照分開讀(一個請求不能混用,purrdr.host#446),各自重試;一組失敗時另一組照樣回,
    /// 失敗那組的聊天是 `PreviewReading.failed`。全部失敗才丟錯。
    package func conversationPreviewReadings(of requests: [PreviewRequest]) async throws -> [String: PreviewReading] {
        let groups = [requests.filter { $0.target.location != nil }, requests.filter { $0.target.location == nil }]
        var readings: [String: PreviewReading] = [:]
        var failure: (any Error)?
        var failed: [PreviewRequest] = []
        var succeeded = false
        for group in groups where !group.isEmpty {
            do {
                readings.merge(try await relocatingPreviewReadings(of: group), uniquingKeysWith: { first, _ in first })
                succeeded = true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = failure ?? error
                failed += group
            }
        }
        if !succeeded, let failure { throw failure }
        for request in failed { readings[request.key] = .failed }
        return readings
    }

    private func relocatingPreviewReadings(of requests: [PreviewRequest]) async throws -> [String: PreviewReading] {
        do {
            return try await readConversationPreviewReadings(requests)
        } catch TranscriptReadError.invalidReference {
            previewLocations = [:]
            return try await readConversationPreviewReadings(requests)
        }
    }

    private func readConversationPreviewReadings(_ requests: [PreviewRequest]) async throws -> [String: PreviewReading] {
        var located: [(request: PreviewRequest, location: PreviewLocation)] = []
        for request in requests {
            if let location = try await previewLocation(of: request.target) { located.append((request, location)) }
        }
        let unreadable = PreviewReading(version: nil, change: .whole, preview: nil)
        var readings = Dictionary(requests.map { ($0.key, unreadable) }, uniquingKeysWith: { first, _ in first })
        guard !located.isEmpty else { return readings }
        let entries = located.map {
            HostServiceProtocol.TranscriptPreviewEntry(
                key: $0.request.key, path: $0.location.conversation.transcriptPath, conversation: $0.location.conversation.hostReference,
                knownVersion: $0.request.knownVersion?.value)
        }
        let previews = try await readConversationPreviews(entries)
        let readKeys = Set(previews.map(\.key))
        for (request, _) in located where !readKeys.contains(request.key) {
            if let location = request.target.location { previewLocations[location] = nil }
        }
        for preview in previews where readings[preview.key] != nil {
            readings[preview.key] = preview.reading
        }
        return readings
    }
}
