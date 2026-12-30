import Foundation
import PurrdrCore

/// Demo 主機的「新增專案、Bot、Bot 群組」(#1712):與示範的對話來源一起出現,建出來的聊天只在記憶體。
public struct DemoSourceCreator: SourceCreating {
    let host: DemoHost

    public init(host: DemoHost) {
        self.host = host
    }

    public func creationCatalog() async throws -> CreationCatalog? {
        await host.creationCatalog()
    }

    public func create(_ request: CreationRequest) async throws -> CreationResult {
        await host.create(request)
    }
}

/// Demo 建出來的東西。
struct DemoCreations {
    struct Chat {
        var number: Int
        var title: String
        var agent: String
        var groupName: String?
        /// 打開方式選了命令列:只有終端機,讀不了對話。
        var opensTerminal = false
        var isWorking = false
    }

    var chats: [Chat] = []
    var bots: [CreationChoice] = [
        .init(id: "docs", name: "Docs Helper"), .init(id: "release", name: "Release Keeper"), .init(id: "watch", name: "Night Watch"),
    ]
    /// 冪等識別碼 → 結果:重送回同一個,不多建。
    var replies: [String: CreationResult] = [:]

    static let paneIDPrefix = "orca:new-"
    static let lostMessageMarker = "lose this"
    static let referencePrefix = "demo-new-"
    static let cwd = "/Users/demo/garden"

    static func session(_ number: Int) -> DemoTranscripts.Session {
        DemoTranscripts.Session(
            sessionID: "d3m0d3m0-0000-4000-8000-1\(String(format: "%011d", number))", cwd: cwd, paneID: paneIDPrefix + String(number),
            messages: [])
    }

    static func session(reference: String) -> DemoTranscripts.Session? {
        guard reference.hasPrefix(referencePrefix), let number = Int(reference.dropFirst(referencePrefix.count)) else { return nil }
        return session(number)
    }
}

extension DemoHost {
    func creationCatalog() -> CreationCatalog? {
        guard agentSource == .available else { return nil }
        let efforts = [AgentLaunchOptions.Effort(value: "low", display: "Low"), .init(value: "high", display: "High")]
        return CreationCatalog(sources: [
            CreationSource(
                id: "orca", name: "Orca",
                offers: CreationKind.allCases.map { CreationOffer(kind: $0.rawValue) },
                projects: [
                    .init(id: "garden", name: "garden", workspaces: [.init(id: "main", name: "main")]),
                    .init(id: "ledger", name: "ledger", workspaces: [.init(id: "main", name: "main")]),
                ],
                agents: [
                    .init(
                        id: "claude", name: "Claude Code",
                        options: AgentLaunchOptions(
                            kind: "claude",
                            models: [.init(value: "opus", display: "Opus", defaultEffort: "low", efforts: efforts), .init(value: "haiku", display: "Haiku")],
                            defaultModel: "opus")),
                    .init(id: "codex", name: "Codex"),
                ],
                bots: creations.bots,
                permissionModes: [.init(id: "manual", name: "Ask Every Time"), .init(id: "acceptEdits", name: "Accept Edits")],
                openModes: [.chat, .terminal]),
        ])
    }

    /// 名稱含「/」不合規則;與既有 Bot 同名是重複;資料夾要在示範的家目錄裡。
    func create(_ request: CreationRequest) async -> CreationResult {
        if let reply = creations.replies[request.requestID] { return reply }
        let reply: CreationResult
        switch request.item {
        case .project(let project):
            if case .folder(let path) = project.location, !path.hasPrefix("/Users/demo") {
                reply = .folderNotAllowed
            } else {
                let title = project.firstMessage ?? "New chat"
                reply = await addChat(
                    title: title, agent: project.agent, firstMessage: project.firstMessage,
                    opensTerminal: project.openMode == .terminal)
            }
        case .bot(let bot):
            if bot.name.contains("/") {
                reply = .invalidName
            } else if creations.bots.contains(where: { $0.name.caseInsensitiveCompare(bot.name) == .orderedSame }) {
                reply = .nameTaken
            } else {
                creations.bots.append(.init(id: "bot-\(creations.bots.count + 1)", name: bot.name))
                reply = await addChat(title: bot.name, agent: bot.agent)
            }
        case .botGroup(let group):
            if group.name.contains("/") {
                reply = .invalidName
            } else if creations.chats.contains(where: { $0.groupName == group.name }) {
                reply = .nameTaken
            } else {
                reply = await addChat(title: group.name, agent: "claude", groupName: group.name)
            }
        }
        creations.replies[request.requestID] = reply
        return reply
    }

    /// 示範「第一則訊息沒送到」:訊息裡有 `DemoCreations.lostMessageMarker`。
    private func addChat(
        title: String, agent: String, groupName: String? = nil, firstMessage: String? = nil, opensTerminal: Bool = false
    ) async -> CreationResult {
        let number = creations.chats.count + 1
        creations.chats.append(.init(number: number, title: title, agent: agent, groupName: groupName, opensTerminal: opensTerminal))
        let session = DemoCreations.session(number)
        var isDelivered = true
        if let firstMessage {
            isDelivered = !firstMessage.localizedCaseInsensitiveContains(DemoCreations.lostMessageMarker)
            if isDelivered, !opensTerminal {
                appended[session.sessionID, default: []] += DemoTranscripts.createdReply(to: firstMessage, number: number, at: Date())
                creations.chats[number - 1].isWorking = true
            }
        }
        await notifyAgentSourcesChanged()
        return .created(paneID: session.paneID, firstMessageDelivered: isDelivered)
    }

    /// 停掉新建的聊天;不是新建的回 `false`。
    func stopCreated(paneID: String) async -> Bool {
        guard agentSource == .available,
              let index = creations.chats.firstIndex(where: { DemoCreations.session($0.number).paneID == paneID })
        else { return false }
        creations.chats[index].isWorking = false
        await notifyAgentSourcesChanged()
        return true
    }

    /// 對建出來的聊天送訊息。
    func promptCreated(_ text: String, paneID: String) async -> Bool {
        guard agentSource == .available,
              let index = creations.chats.firstIndex(where: { DemoCreations.session($0.number).paneID == paneID })
        else { return false }
        let session = DemoCreations.session(creations.chats[index].number)
        creations.chats[index].isWorking = true
        prompts += 1
        appended[session.sessionID, default: []] += DemoTranscripts.createdReply(to: text, number: prompts, at: Date())
        await notifyAgentSourcesChanged()
        return true
    }
}
