import Foundation
import PurrdrCore

/// Demo 主機的「新增專案、Bot、Bot 群組」(#1712):與示範的對話來源一起出現,以同一套主機服務訊息回應,建出來的聊天只在記憶體。
struct DemoCreations {
    struct Chat {
        var number: Int
        var title: String
        var agent: String
        var groupName: String?
        /// Bot、Bot 群組建的聊天;專案的是 `nil`。
        var kind: HostServiceProtocol.AgentChatKind?
        /// 打開方式選了命令列:只有終端機,讀不了對話。
        var opensTerminal = false
        var isWorking = false
    }

    var chats: [Chat] = []
    var bots: [HostServiceProtocol.AgentSourceBot] = [
        .init(id: "docs", name: "Docs Helper"), .init(id: "release", name: "Release Keeper"), .init(id: "watch", name: "Night Watch"),
    ]
    var projects: [HostServiceProtocol.AgentSourceProject] = ["garden", "ledger"].map { DemoCreations.project($0) }
    /// 冪等識別碼 → 結果:重送回同一個,不多建。
    var replies: [String: HostServiceProtocol.AgentSourceCreateResult] = [:]

    static let paneIDPrefix = "orca:new-"
    static let lostMessageMarker = "lose this"
    static let referencePrefix = "demo-new-"
    static let cwd = "/Users/demo/garden"
    static let sourceID = "orca"

    static func project(_ name: String) -> HostServiceProtocol.AgentSourceProject {
        let path = "/Users/demo/" + name
        return .init(
            id: name, name: name, path: path, canAddWorkspace: true,
            workspaces: [.init(id: name + "-main", name: "main", path: path, branch: "main")])
    }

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
    func creationProjects() -> [HostServiceProtocol.AgentSourceProject] { creations.projects }

    func creationOptions(_ request: HostServiceProtocol.AgentSourceCreateOptions) -> HostServiceProtocol.AgentSourceCreateOptionsResult {
        if request.kind == .botGroup { return .init(requestId: request.requestId, bots: creations.bots) }
        let chats: [HostServiceProtocol.AgentSourceOpening] = request.kind == .bot ? [.chat] : [.chat, .terminal]
        let choices = request.agent.map { agent in
            HostServiceProtocol.AgentSourceAgentChoices(
                models: AgentID(herdrName: agent) == .claude
                    ? [
                        .init(value: "opus", display: "Opus", isDefault: true, defaultEffort: "low", effortOptions: ["low", "high"]),
                        .init(value: "haiku", display: "Haiku", isDefault: false, effortOptions: []),
                    ]
                    : [],
                permissionModes: request.kind == .bot ? ["manual", "acceptEdits"] : [])
        }
        return .init(
            requestId: request.requestId, agents: ["claude", "codex"].map { .init(agent: $0, opens: chats) }, defaultAgent: "claude",
            choices: choices)
    }

    /// 資料夾要在示範的家目錄裡;已經是專案的回原本那個。
    func addCreationProject(_ request: HostServiceProtocol.AgentSourceAddProject) -> HostServiceProtocol.AgentSourceAddProjectResult {
        guard request.path.hasPrefix("/Users/demo/") else {
            return .init(requestId: request.requestId, outcome: .refused, reason: .folderNotAllowed)
        }
        if let existing = creations.projects.first(where: { $0.path == request.path }) {
            return .init(requestId: request.requestId, outcome: .created, projectId: existing.id)
        }
        var added = DemoCreations.project(String(request.path.split(separator: "/").last ?? ""))
        added.path = request.path
        added.workspaces[0].path = request.path
        if creations.projects.contains(where: { $0.id == added.id }) { added.id = request.path }
        creations.projects.append(added)
        return .init(requestId: request.requestId, outcome: .created, projectId: added.id)
    }

    /// 名稱含「/」不合規則;與既有 Bot 同名、工作區叫 main 是重複。
    func create(_ request: HostServiceProtocol.AgentSourceCreate) async -> HostServiceProtocol.AgentSourceCreateResult {
        if var reply = creations.replies[request.idempotencyKey] {
            reply.requestId = request.requestId
            return reply
        }
        var reply = HostServiceProtocol.AgentSourceCreateResult(requestId: request.requestId, outcome: .refused)
        if let chat = request.project {
            if !creations.projects.contains(where: { $0.id == chat.projectId }) {
                reply.reason = .projectNotFound
            } else if chat.newWorkspaceName?.caseInsensitiveCompare("main") == .orderedSame {
                reply.reason = .workspaceNameTaken
            } else {
                reply = await addChat(
                    request.requestId, title: chat.firstMessage ?? "New chat", agent: chat.agent, firstMessage: chat.firstMessage,
                    opensTerminal: chat.opening == .terminal)
            }
        } else if let bot = request.bot {
            if bot.name.contains("/") {
                reply.reason = .invalidName
            } else if creations.bots.contains(where: { $0.name.caseInsensitiveCompare(bot.name) == .orderedSame }) {
                reply.reason = .nameTaken
            } else {
                creations.bots.append(.init(id: "bot-\(creations.bots.count + 1)", name: bot.name))
                reply = await addChat(request.requestId, title: bot.name, agent: bot.agent, kind: .bot)
            }
        } else if let group = request.botGroup {
            if group.name.contains("/") {
                reply.reason = .invalidName
            } else {
                reply = await addChat(
                    request.requestId, title: group.name, agent: "claude", groupName: group.name, kind: .botGroup)
            }
        }
        creations.replies[request.idempotencyKey] = reply
        return reply
    }

    /// 示範「第一則訊息沒送到」:訊息裡有 `DemoCreations.lostMessageMarker`。
    private func addChat(
        _ requestID: String, title: String, agent: String, groupName: String? = nil, kind: HostServiceProtocol.AgentChatKind? = nil,
        firstMessage: String? = nil,
        opensTerminal: Bool = false
    ) async -> HostServiceProtocol.AgentSourceCreateResult {
        let number = creations.chats.count + 1
        creations.chats.append(.init(number: number, title: title, agent: agent, groupName: groupName, kind: kind, opensTerminal: opensTerminal))
        let session = DemoCreations.session(number)
        var delivery: HostServiceProtocol.AgentSourceFirstMessage?
        if let firstMessage {
            delivery = firstMessage.localizedCaseInsensitiveContains(DemoCreations.lostMessageMarker) ? .notDelivered : .delivered
            if delivery == .delivered, !opensTerminal {
                appended[session.sessionID, default: []] += DemoTranscripts.createdReply(to: firstMessage, number: number, at: Date())
                creations.chats[number - 1].isWorking = true
            }
        }
        await notifyAgentSourcesChanged()
        return .init(requestId: requestID, outcome: .created, conversation: session.paneID, firstMessage: delivery)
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
