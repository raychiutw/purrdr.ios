import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

extension InMemoryHostService {
    /// 以這個記憶體主機為傳輸的 HTTPS 連線(上層功能測試用,取代 `FakeHostConnection`)。
    public func connection() -> HTTPSHostConnection {
        HTTPSHostConnection(transport: self, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    /// 每個請求都立刻回 `herdr_error`(連得上但讀不到;herdr 還沒準備好是另一個狀態,用 `setHerdrState`。取代「沒有 stub 就即時失敗」的空連線)。
    public static func unreachable() -> InMemoryHostService {
        InMemoryHostService { message in
            [.errorMessage(.init(requestId: message.requestID, code: .herdrError, message: "unreachable"))]
        }
    }

    /// `serving` 的預設:沒人處理的請求立刻回 `invalid_message`(舊版主機服務不認得訊息的做法,app 轉成 unsupported)。
    /// 不回應會讓請求一路等到期限(預覽、對話等 20 秒的 `HostCommandDeadline`),測試白白閒置;
    /// 真的要模擬「主機不回應」的測試明確傳 `{ _ in [] }`。
    public static let rejectsUnhandled: Handler = { message in
        [.errorMessage(.init(requestId: message.requestID, code: .invalidMessage, message: "unhandled in test"))]
    }

    /// 每次 `agents.list` 依序(握手回報的 herdr 版本取第一個 snapshot 的版本)回一個 snapshot,用完後一直回最後一個(不會讓請求等不到回應)。
    /// 其他請求交給 `otherwise`(預設立刻回 `invalid_message`)。
    public static func serving(
        snapshots: [HostSnapshot], readOnly: Bool = false,
        otherwise: @escaping Handler = InMemoryHostService.rejectsUnhandled, hostIdentity: (@Sendable (String?) -> HostServiceProtocol.HostIdentity?)? = nil
    ) -> InMemoryHostService {
        let remaining = SnapshotQueue(snapshots)
        return InMemoryHostService(herdrVersion: snapshots[0].version, readOnly: readOnly, handler: { message in  // index:exempt 呼叫端至少給一份快照
            guard case .agentsList(let request) = message else { return otherwise(message) }
            let snapshot = remaining.next()
            return [.agentsListResult(.init(requestId: request.requestId, snapshot: snapshot))]
        }, hostIdentity: hostIdentity)
    }

    /// 錄製的 herdr 回應行(`Fixtures.data(...)`)先由 SSH 解析層判讀成 snapshot,再由記憶體主機以 `agents.list` 回出(錯誤 envelope 不適用,判讀失敗直接中止)。
    public static func serving(
        recordedSnapshots wires: [Data], readOnly: Bool = false,
        otherwise: @escaping Handler = InMemoryHostService.rejectsUnhandled, hostIdentity: (@Sendable (String?) -> HostServiceProtocol.HostIdentity?)? = nil
    ) async -> InMemoryHostService {
        var snapshots: [HostSnapshot] = []
        for wire in wires {
            do {
                snapshots.append(try await HerdrWireClient(wire: SnapshotReplayWire(reply: wire)).snapshot())
            } catch {
                fatalError("錄製的 snapshot 回應無法判讀:\(error)")
            }
        }
        return serving(snapshots: snapshots, readOnly: readOnly, otherwise: otherwise, hostIdentity: hostIdentity)
    }
}

extension HostServiceProtocol.AgentsListResult {
    /// 由領域的 `HostSnapshot` 反向組出主機服務的 `agents.list` 回應(與 `HTTPSHostConnection.snapshot(from:)` 互逆)。
    public init(requestId: String, snapshot: HostSnapshot) {
        let agentStatusByPane = Dictionary(snapshot.agents.map { ($0.paneID, $0.status) }, uniquingKeysWith: { first, _ in first })
        self.init(
            requestId: requestId,
            workspaces: snapshot.workspaces.map { .init(workspaceId: $0.id, label: $0.label ?? "") },
            tabs: snapshot.tabs.map { .init(tabId: $0.id, workspaceId: $0.workspaceID, label: $0.label ?? "") },
            panes: snapshot.panes.map { pane in
                .init(
                    paneId: pane.id, workspaceId: pane.workspaceID, tabId: pane.tabID, focused: false, cwd: pane.cwd, agent: pane.agentKind,
                    agentStatus: agentStatusByPane[pane.id].flatMap { HostServiceProtocol.AgentStatus(rawValue: $0.rawValue) } ?? .unknown,
                    terminalTitleStripped: pane.terminalTitle,
                    shellActivity: pane.shellActivity.map { $0 == .working ? HostServiceProtocol.ShellActivity.working : .idle })
            },
            layouts: snapshot.layouts?.map { layout in
                .init(
                    workspaceId: layout.workspaceID, tabId: layout.tabID, zoomed: layout.zoomed,
                    area: .init(x: 0, y: 0, width: 0, height: 0), focusedPaneId: layout.focusedPaneID,
                    panes: layout.panes.map {
                        .init(paneId: $0.paneID, focused: false, rect: .init(x: $0.rect.x, y: $0.rect.y, width: $0.rect.width, height: $0.rect.height))
                    },
                    splits: [])
            },
            agents: snapshot.agents.map { agent in
                .init(
                    paneId: agent.paneID, workspaceId: agent.workspaceID ?? "", tabId: agent.tabID ?? "", agent: agent.kind,
                    status: HostServiceProtocol.AgentStatus(rawValue: agent.status.rawValue) ?? .unknown,
                    title: agent.terminalTitle, titleIsDefault: agent.titleIsDefault, sessionTitle: agent.userTitle, cwd: agent.cwd,
                    session: agent.session.map { .init(source: "herdr", agent: agent.kind, kind: $0.kind, value: $0.value) },
                    source: agent.source?.name, sourceName: agent.source?.name,
                    capabilities: agent.source?.capabilities.compactMap { HostServiceProtocol.AgentCapability(rawValue: $0.rawValue) },
                    chatKind: agent.botKind.map { $0 == .bot ? .bot : .botGroup }, groupName: agent.source?.groupName,
                    conversation: agent.conversationReference)
            },
            agentSources: snapshot.agentSources.isEmpty ? nil : snapshot.agentSources.map { source in
                let state: HostServiceProtocol.AgentSourceState = switch source.state {
                case .available: .available
                case .notRunning: .notRunning
                case .reconnectRequired: .reconnectRequired
                case .unsupportedVersion: .unsupportedVersion
                case .unknown: .unrecognized
                }
                return .init(id: source.id, name: source.name, state: state)
            },
            herdrState: snapshot.herdrUnreadiness.flatMap { unreadiness in
                [HostServiceProtocol.HerdrReadiness.notInstalled, .notRunning, .unknown].first { HerdrUnreadiness($0) == unreadiness }
            })
    }
}

/// 依序吐出 snapshot,剩最後一個時一直回它。
private final class SnapshotQueue: Sendable {
    private let state: Mutex<[HostSnapshot]>

    init(_ snapshots: [HostSnapshot]) {
        precondition(!snapshots.isEmpty, "至少要有一個 snapshot")
        state = Mutex(snapshots)
    }

    func next() -> HostSnapshot {
        state.withLock { queue in queue.count > 1 ? queue.removeFirst() : queue[0] }  // index:exempt 佇列至少一筆,removeFirst 只在多於一筆時
    }
}

/// 只回一行固定回應的 herdr wire(把錄製的 snapshot 回應交給 `HerdrWireClient` 判讀用)。
private struct SnapshotReplayWire: HerdrWire {
    let reply: Data

    func herdrRequest(_ request: Data, deadline: Duration) async throws -> Data {
        reply.firstIndex(of: 0x0A).map { reply[reply.startIndex..<$0] } ?? reply
    }

    func herdrEvents(_ request: Data) async throws -> AsyncThrowingStream<Data, any Error> { throw FakeHostConnectionError.unsupported }
    func checksSendExpectations() async -> Bool { false }
}
