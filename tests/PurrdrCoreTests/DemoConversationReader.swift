import Foundation
import PurrdrCore
@testable import PurrdrDemo
import PurrdrHTTPS
import PurrdrTestSupport

/// Demo 主機的對話經聊天通道(`conversation.*`,ADR-0024)讀出來,和 app 讀真主機服務的方式相同。
/// Demo 的對話本來就是已解析的訊息(`DemoTranscripts`),測試不再逐行解析對話紀錄。
/// 期限與心跳不走真實時間：CI 平行跑滿時 20 秒的期限會在 Demo 回應前到期。
struct DemoConversationReader {
    let host: DemoHost
    let connection: HTTPSHostConnection

    init(host: DemoHost = DemoHost(sleep: { _ in })) {
        self.host = host
        connection = HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" }, sleep: RecordingSleeper().sleep)
    }

    /// 定位對話(Demo 的 Claude Code session)。
    func locate(sessionID: String, cwd: String) async throws -> TranscriptFile {
        try await connection.locateTranscript(TranscriptLocation(locator: .claude, reference: .id(sessionID), cwd: cwd))
    }

    /// 開啟對話的快照,訊息依序解碼。
    func open(path: String, limit: Int = 1000, cursor: String? = nil) async throws -> ConversationStream {
        try await connection.openConversation(path: path, limit: limit, maxBytes: nil, cursor: cursor)
    }

    /// 目前的全部訊息(開啟後立刻關閉追蹤)。
    func messages(path: String, limit: Int = 1000) async throws -> [TranscriptMessage] {
        let stream = try await open(path: path, limit: limit)
        await connection.closeConversation(streamID: stream.streamID)
        return ConversationPageDecoding.messages(in: stream.page)
    }

    /// 定位後讀目前的全部訊息。
    func messages(sessionID: String, cwd: String) async throws -> [TranscriptMessage] {
        try await messages(path: try await locate(sessionID: sessionID, cwd: cwd).path)
    }
}
