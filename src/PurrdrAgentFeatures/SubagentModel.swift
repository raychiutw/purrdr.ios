import Foundation
import Observation
import PurrdrCore

/// Subagent 畫面(唯讀)的 model(行為規格 F10「Subagent 畫面」)。
///
/// - 依呼叫 id 向主機問 subagent 的對話紀錄路徑(`conversation.subagent`),**絕不用最新檔**(R-W02);執行中找不到每 2 秒再找。
/// - 找到後以聊天通道開啟(`conversation.open`,視窗 300 則),之後每 2 秒帶游標讀增量;結束後再讀一次就停止。
/// - 結束偵測：執行中每 3 秒向主機問父對話紀錄裡指名此呼叫／agent 的訊息，用和卡片相同的規則判斷(R-W04:父聊天被蓋住時
///   停止輪詢，卡片學不到結束)。
/// - 內容如主對話，但 subagent 的訊息都是 sidechain,一律顯示。主機沒有聊天通道能力時顯示需要更新主機服務。
@MainActor
@Observable
public final class SubagentModel {
    public enum Phase: Equatable {
        /// 執行中、還找不到檔案。
        case starting
        /// 已結束卻找不到檔案(例如在別台主機跑的)。
        case notOnHost
        /// 讀不了(HTTPS 主機的主機服務太舊);說明怎麼處理。
        case unavailable(String)
        case ready
    }

    public private(set) var phase: Phase = .starting
    public private(set) var items: [ConversationItem] = []
    public private(set) var status: DelegationStatus
    public let title: String
    public let subtitle: String?

    private enum Source {
        /// 從父對話紀錄的呼叫找(subagent 卡)。
        case call(parentTranscript: String, callID: String, agentID: String?)
        /// 已知路徑(workflow 裡的 agent)。
        case path(String)
    }

    private let transcripts: TranscriptReader
    private let source: Source
    private let openLines: Int
    /// 對話紀錄的路徑與主機給的游標(原樣帶回、不解讀)。
    private var path: String?
    private var cursor: String?
    private var messages: [TranscriptMessage] = []
    private var endChecksum: String?
    /// 結束後做過最後一次補讀。
    private var finishedReading = false

    /// Subagent 卡的畫面。卡片沒有呼叫 id 時不該建立(箭頭停用)。
    public init(transcripts: TranscriptReader, parentTranscript: String, card: SubagentCard, openLines: Int = 300) {
        self.transcripts = transcripts
        source = .call(parentTranscript: parentTranscript, callID: card.callID ?? "", agentID: card.agentID)
        status = card.status
        title = card.title
        subtitle = DelegationText.subtitle(of: card)
        self.openLines = openLines
    }

    /// Workflow 裡 agent 的畫面：路徑由 run id 與 agent id 組出。
    public init(transcripts: TranscriptReader, transcriptPath: String, title: String, subtitle: String?, status: DelegationStatus, openLines: Int = 300) {
        self.transcripts = transcripts
        source = .path(transcriptPath)
        self.status = status
        self.title = title
        self.subtitle = subtitle
        self.openLines = openLines
    }

    /// 畫面可見時執行，直到所在的 task 被取消。還沒找到檔案時每 2 秒找一次,找到後每 2 秒讀增量;
    /// 結束時補讀最後一次並停止。
    public func run(sleep: @escaping Sleep = Sleeping.task) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                while !Task.isCancelled {
                    await self.poll()
                    if await MainActor.run(body: { self.finishedReading }) { return }
                    do { try await sleep(.seconds(2)) } catch { return }
                }
            }
            group.addTask {
                while !Task.isCancelled, await MainActor.run(body: { self.status == .running }) {
                    do { try await sleep(.seconds(3)) } catch { return }
                    await self.checkEnd()
                }
            }
        }
    }

    /// 一次讀取：還沒找到檔案就找;找到後帶游標讀增量(主機游標失效時回快照整份換上)。
    public func poll() async {
        let ended = status != .running
        do {
            let transcriptPath: String
            if let path {
                transcriptPath = path
            } else {
                switch source {
                case .call(let parent, let callID, let agentID):
                    transcriptPath = try await locateCall(parent: parent, callID: callID, agentID: agentID)
                case .path(let known):
                    transcriptPath = known
                }
            }
            try await read(path: transcriptPath)
            phase = .ready
        } catch TranscriptReadError.absent {
            if path == nil { phase = ended ? .notOnHost : .starting }
        } catch HostServiceError.hostServiceUpdateRequired(let feature, let installedVersion) {
            phase = .unavailable(HostErrorText.hostServiceMessage(.hostServiceUpdateRequired(feature, installedVersion: installedVersion)))
            finishedReading = true
            return
        } catch {
            if path == nil, ended { phase = .notOnHost }
        }
        if ended { finishedReading = true }
    }

    /// 開啟對話(第一次是快照、之後帶游標只拿增量)並立刻關掉串流:這個畫面自己輪詢,不留長駐串流。
    private func read(path transcriptPath: String) async throws {
        let channel = try await transcripts.requireConversationChannel()
        let stream = try await channel.openConversation(.transcript(path: transcriptPath), limit: openLines, maxBytes: nil, cursor: cursor)
        if stream.ended == nil { await channel.closeConversation(streamID: stream.streamID) }
        path = transcriptPath
        if let next = stream.page.cursor { cursor = next }
        let incoming = ConversationPageDecoding.messages(in: stream.page)
        messages = ConversationPageDecoding.merge(incoming, into: stream.page.reset ? [] : messages).merged
        rebuild()
    }

    /// 找 subagent 的路徑:主機一次回路徑與父紀錄的委派訊息(順便更新狀態)。
    private func locateCall(parent: String, callID: String, agentID: String?) async throws -> String {
        let read = try await transcripts.subagent(parentTranscript: parent, callID: callID, agentID: agentID, knownChecksum: endChecksum)
        apply(read, callID: callID)
        guard let found = read.path else { throw TranscriptReadError.absent }
        return found
    }

    /// 父紀錄的委派訊息換成卡片狀態(同卡片的規則);沒變(沒有訊息)時不動。
    private func apply(_ read: SubagentRead, callID: String) {
        endChecksum = read.checksum
        guard let messages = read.messages else { return }
        for case .subagent(let card) in Conversation.items(from: messages) where card.callID == callID {
            status = card.status
        }
    }

    /// 向主機問父對話紀錄裡指名此呼叫／agent 的訊息，用和卡片相同的規則判斷狀態;內容沒變時主機只回 checksum。
    public func checkEnd() async {
        guard status == .running, case .call(let parent, let callID, let agentID) = source, !callID.isEmpty else { return }
        if case .unavailable = phase { return }
        guard let read = try? await transcripts.subagent(
            parentTranscript: parent, callID: callID, agentID: agentID, knownChecksum: endChecksum) else { return }
        apply(read, callID: callID)
    }

    private func rebuild() {
        items = Conversation.items(from: messages, showSidechain: true)
    }
}
