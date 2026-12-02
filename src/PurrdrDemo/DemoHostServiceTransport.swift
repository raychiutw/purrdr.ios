import Foundation
import PurrdrCore
import PurrdrHTTPS

/// Demo 的主機服務傳輸 adapter(#775):對 app 說主機服務協定，不連網。
///
/// 背後仍是 `DemoHost` 的範例狀態(像真的主機服務背後是 herdr);協定沒涵蓋的操作回 `demo_unsupported`，不退回別條路。
public struct DemoHostServiceTransport: HostServiceTransport {
    private let host: DemoHost

    public init(host: DemoHost) {
        self.host = host
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        DemoHostServiceSession(host: host)
    }
}

/// 一條 Demo 主機服務連線:收協定訊息、回協定訊息。
actor DemoHostServiceSession: WebSocketSession {
    private static let hostServiceVersion = "0.19.0"
    private static let homeDirectory = "/Users/demo"

    private let host: DemoHost
    private nonisolated let inbox: AsyncStream<WebSocketMessage>
    private let outbox: AsyncStream<WebSocketMessage>.Continuation
    private var eventStreams: [String: EventStream] = [:]
    private var isClosed = false

    /// 開著的事件訂閱:herdr 的訂閱通道與轉送它的工作。
    private struct EventStream {
        var bridge: any ExecSession
        var forwarding: Task<Void, Never>
    }

    init(host: DemoHost) {
        self.host = host
        (inbox, outbox) = AsyncStream<WebSocketMessage>.makeStream()
    }

    func send(_ text: String) async throws {
        guard !isClosed else { throw HostServiceError.connectionLost }
        guard let message = try? JSONDecoder().decode(HostServiceProtocol.ClientMessage.self, from: Data(text.utf8)) else {
            return reply(.errorMessage(.init(code: .invalidMessage, message: "invalid message")))
        }
        await handle(message)
    }

    nonisolated func receive() async throws -> WebSocketMessage {
        var iterator = inbox.makeAsyncIterator()
        return await iterator.next() ?? .closed(code: nil)
    }

    func sendPing() async throws {}

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        for stream in eventStreams.values {
            stream.forwarding.cancel()
            await stream.bridge.close()
        }
        eventStreams = [:]
        outbox.yield(.closed(code: 1000))
        outbox.finish()
    }

    // MARK: - 訊息

    private func handle(_ message: HostServiceProtocol.ClientMessage) async {
        switch message {
        case .hello(let hello):
            reply(.welcome(Self.welcome(for: hello)))
        case .agentsList(let request):
            await answer(request.requestId, method: "session.snapshot", params: [:]) { result in
                guard let snapshot = result["snapshot"] as? [String: Any] else { return nil }
                return .agentsListResult(Self.agentsList(from: snapshot, requestID: request.requestId))
            }
        case .paneSendKeys(let request):
            await answer(request.requestId, method: "pane.send_keys", params: ["pane_id": request.paneId, "keys": request.keys]) { _ in
                .paneSendKeysResult(.init(requestId: request.requestId))
            }
        case .paneSendText(let request):
            await answer(request.requestId, method: "pane.send_text", params: ["pane_id": request.paneId, "text": request.text]) { _ in
                .paneSendTextResult(.init(requestId: request.requestId))
            }
        case .agentPrompt(let request):
            await answer(request.requestId, method: "agent.prompt", params: ["target": request.paneId, "text": request.text]) { _ in
                .agentPromptResult(.init(requestId: request.requestId))
            }
        case .eventsSubscribe(let request):
            await subscribe(request)
        case .eventsUnsubscribe(let request):
            await unsubscribe(request)
        default:
            replyUnsupported(requestID: Self.requestID(of: message))
        }
    }

    private static func welcome(for hello: HostServiceProtocol.Hello) -> HostServiceProtocol.Welcome {
        HostServiceProtocol.Welcome(
            requestId: hello.requestId, protocolVersion: HostServiceProtocol.version, hostServiceVersion: hostServiceVersion,
            herdr: .init(version: "0.9.5", protocol: 22, capabilities: []), readOnly: false, homeDirectory: homeDirectory,
            hostId: "demo-host", features: [])
    }

    /// 對 `DemoHost` 的 herdr 通道送一個請求，結果交給 `makeReply`;herdr 回錯誤時照實轉成協定錯誤。
    private func answer(
        _ requestID: String, method: String, params: [String: Any],
        makeReply: ([String: Any]) -> HostServiceProtocol.ServerMessage?
    ) async {
        do {
            let response = try await herdrRequest(method: method, params: params)
            if let error = response["error"] as? [String: Any] {
                return replyHerdrError(requestID: requestID, error: error)
            }
            guard let result = response["result"] as? [String: Any], let message = makeReply(result) else {
                return reply(.errorMessage(.init(requestId: requestID, code: .internalError, message: "unexpected demo response")))
            }
            reply(message)
        } catch {
            reply(.errorMessage(.init(requestId: requestID, code: .herdrUnavailable, message: "demo host unavailable")))
        }
    }

    private func herdrRequest(method: String, params: [String: Any]) async throws -> [String: Any] {
        let bridge = try await host.execute(HerdrCommand.bridge())
        let request: [String: Any] = ["id": "demo", "method": method, "params": params]
        try await bridge.write(try JSONSerialization.data(withJSONObject: request) + [0x0A])
        for try await output in bridge.output {
            guard case .stdout(let line) = output else { continue }
            await bridge.close()
            return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] ?? [:]
        }
        return [:]
    }

    // MARK: - 事件

    private func subscribe(_ request: HostServiceProtocol.EventsSubscribe) async {
        let wanted = request.subscriptions
        do {
            let bridge = try await host.execute(HerdrCommand.bridge())
            let subscriptions = wanted.map { entry -> [String: Any] in
                var subscription: [String: Any] = ["type": entry.event]
                if let paneID = entry.paneId { subscription["pane_id"] = paneID }
                return subscription
            }
            let line: [String: Any] = ["id": "demo", "method": "events.subscribe", "params": ["subscriptions": subscriptions]]
            try await bridge.write(try JSONSerialization.data(withJSONObject: line) + [0x0A])
            let streamID = request.streamId
            let forwarding = Task { [weak self] in
                var isFirstLine = true
                do {
                    for try await output in bridge.output {
                        guard case .stdout(let data) = output else { continue }
                        if isFirstLine {
                            isFirstLine = false
                            await self?.acceptSubscription(request)
                            continue
                        }
                        await self?.forward(data, streamID: streamID, wanted: wanted)
                    }
                } catch {
                    await self?.endStream(streamID)
                }
            }
            eventStreams[streamID] = EventStream(bridge: bridge, forwarding: forwarding)
        } catch {
            reply(.errorMessage(.init(requestId: request.requestId, code: .herdrUnavailable, message: "demo host unavailable")))
        }
    }

    private func acceptSubscription(_ request: HostServiceProtocol.EventsSubscribe) {
        reply(.eventsSubscribeResult(.init(requestId: request.requestId, streamId: request.streamId)))
    }

    /// herdr 的事件行(`{"event":…,"data":{"pane_id":…}}`)依訂閱過濾後轉成協定事件。
    private func forward(_ data: Data, streamID: String, wanted: [HostServiceProtocol.EventSubscription]) {
        guard eventStreams[streamID] != nil,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = object["event"] as? String else { return }
        let paneID = (object["data"] as? [String: Any])?["pane_id"] as? String
        guard wanted.contains(where: { $0.event == name && ($0.paneId == nil || $0.paneId == paneID) }) else { return }
        reply(.subscribedEvent(.init(streamId: streamID, event: name, paneId: paneID)))
    }

    private func endStream(_ streamID: String) {
        eventStreams[streamID] = nil
    }

    private func unsubscribe(_ request: HostServiceProtocol.EventsUnsubscribe) async {
        if let stream = eventStreams.removeValue(forKey: request.streamId) {
            stream.forwarding.cancel()
            await stream.bridge.close()
        }
        reply(.eventsUnsubscribeResult(.init(requestId: request.requestId)))
    }

    // MARK: - 回覆

    private func reply(_ message: HostServiceProtocol.ServerMessage) {
        guard !isClosed, let data = try? JSONEncoder().encode(message) else { return }
        outbox.yield(.text(String(decoding: data, as: UTF8.self)))
    }

    private func replyUnsupported(requestID: String?) {
        reply(.errorMessage(.init(
            requestId: requestID, code: .herdrError, message: DemoHost.unsupportedMessage, herdrCode: "demo_unsupported")))
    }

    private func replyHerdrError(requestID: String, error: [String: Any]) {
        reply(.errorMessage(.init(
            requestId: requestID, code: .herdrError, message: error["message"] as? String ?? "", herdrCode: error["code"] as? String)))
    }

    private static func requestID(of message: HostServiceProtocol.ClientMessage) -> String? {
        guard let data = try? JSONEncoder().encode(message) else { return nil }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["request_id"] as? String
    }

    // MARK: - herdr snapshot → Agent 列表

    private static func agentsList(from snapshot: [String: Any], requestID: String) -> HostServiceProtocol.AgentsListResult {
        func decode<T: Decodable>(_ key: String, as type: T.Type) -> [T]? {
            guard let value = snapshot[key], let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? JSONDecoder().decode([T].self, from: data)
        }
        let agents = (snapshot["agents"] as? [[String: Any]] ?? []).map { entry in
            HostServiceProtocol.Agent(
                paneId: entry["pane_id"] as? String ?? "", workspaceId: entry["workspace_id"] as? String ?? "",
                tabId: entry["tab_id"] as? String ?? "", agent: entry["agent"] as? String,
                status: HostServiceProtocol.AgentStatus(rawValue: entry["agent_status"] as? String ?? "") ?? .unknown,
                title: entry["terminal_title_stripped"] as? String, cwd: entry["cwd"] as? String,
                session: (entry["agent_session"] as? [String: Any]).flatMap(session(from:)))
        }
        return HostServiceProtocol.AgentsListResult(
            requestId: requestID, workspaces: decode("workspaces", as: HostServiceProtocol.Workspace.self) ?? [],
            tabs: decode("tabs", as: HostServiceProtocol.Tab.self), panes: decode("panes", as: HostServiceProtocol.Pane.self),
            layouts: decode("layouts", as: HostServiceProtocol.Layout.self), agents: agents)
    }

    private static func session(from entry: [String: Any]) -> HostServiceProtocol.AgentSession? {
        guard let source = entry["source"] as? String, let agent = entry["agent"] as? String,
              let kind = entry["kind"] as? String, let value = entry["value"] as? String else { return nil }
        return .init(source: source, agent: agent, kind: kind, value: value)
    }
}
