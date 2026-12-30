import PurrdrCore

/// 在其他對話來源新增專案對話、Bot、Bot 群組(`agent_source.*`,raychiutw/purrdr.host#524、#544):SSH 橋接、中繼與 HTTPS 共用。
/// 協定的值在這裡轉成 app 的型別,不認得的值與缺少的欄位也只在這裡決定。
extension HTTPSHostConnection: SourceCreating {
    /// 主機端讀模型清單最多 90 秒、建工作區 120 秒、啟動 Agent 90 秒;app 端期限要比它長。
    private static let creationReadDeadline: Duration = .seconds(150)
    private static let creationDeadline: Duration = .seconds(330)

    public func creationCatalog() async throws -> CreationCatalog? {
        let reply = try await withinDeadline(HostCommandDeadline.standard) { connection -> HostServiceProtocol.ServerMessage? in
            guard HostServiceFeature.agentSourceCreate.isAdvertised(in: try await connection.hostServiceInfo().features) else {
                return nil
            }
            return try await connection.send { .adeStatus(.init(requestId: $0)) }
        }
        guard let reply else { return nil }
        guard case .adeStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return CreationCatalog(sources: result.ades.compactMap { ade in
            guard ade.state == .available else { return nil }
            let offers = (ade.creates ?? []).compactMap { CreationKind($0).map { CreationOffer(kind: $0) } }
                + (ade.cannotCreate ?? []).compactMap { entry in
                    CreationKind(entry.kind).map { CreationOffer(kind: $0, unavailable: .init(entry.reason)) }
                }
            return offers.isEmpty ? nil : CreationSource(id: ade.id, name: ade.name, offers: offers)
        })
    }

    public func creationProjects(sourceID: String) async throws -> [CreationProject] {
        let reply = try await creationRead { .agentSourceProjects(.init(requestId: $0, source: sourceID)) }
        guard case .agentSourceProjectsResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.projects.map { project in
            CreationProject(
                id: project.id, name: project.name, path: project.path, canAddWorkspace: project.canAddWorkspace,
                workspaces: project.workspaces.map { .init(id: $0.id, name: $0.name) })
        }
    }

    public func creationOptions(_ query: CreationOptionsQuery) async throws -> CreationOptions {
        let kind: HostServiceProtocol.AdeCreatableKind = switch query.kind {
        case .project: .project
        case .bot: .bot
        case .botGroup: .botGroup
        }
        let reply = try await creationRead {
            .agentSourceCreateOptions(.init(
                requestId: $0, source: query.sourceID, kind: kind, agent: query.agent, workspaceId: query.workspaceID))
        }
        guard case .agentSourceCreateOptionsResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return CreationOptions(
            agents: (result.agents ?? []).map { agent in
                CreationAgent(id: agent.agent, opens: agent.opens.compactMap(CreationOpening.init))
            },
            defaultAgent: result.defaultAgent,
            choices: result.choices.map { choices in
                CreationAgentChoices(
                    models: choices.models.map { $0.map(CreationModel.init) }, permissionModes: choices.permissionModes)
            },
            bots: (result.bots ?? []).map { .init(id: $0.id, name: $0.name) })
    }

    public func addCreationProject(sourceID: String, path: String) async throws -> CreationProjectAddition {
        let reply = try await creationRead { .agentSourceAddProject(.init(requestId: $0, source: sourceID, path: path)) }
        guard case .agentSourceAddProjectResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return switch result.outcome {
        case .created: result.projectId.map { .added(projectID: $0) } ?? .unconfirmed
        case .refused: .refused(.init(result.reason))
        case .workspaceOnly, .unconfirmed, .unrecognized: .unconfirmed
        }
    }

    private func creationRead(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        try await withinDeadline(Self.creationReadDeadline) { try await $0.send(make) }
    }

    public func create(_ request: CreationRequest) async throws -> CreationResult {
        do {
            try await requireAdvertised(.agentSourceCreate)
        } catch {
            throw CreationNotSent(error as? HostServiceError ?? .unreachable)
        }
        let reply: HostServiceProtocol.ServerMessage
        do {
            reply = try await sendConfirmingOutcomeKeepingErrors(deadline: Self.creationDeadline) { [request] in
                .agentSourceCreate(Self.message(request, requestID: $0))
            }
        } catch let error as HostRequestOutcomeUnknown {
            throw error
        } catch {
            // 沒寫出,或權杖被拒:主機沒有執行。
            throw CreationNotSent(error as? HostServiceError ?? .unreachable)
        }
        if case .errorMessage(let message) = reply {
            switch message.code {
            case .readOnlyDevice: throw HostServiceError.readOnlyDevice
            // 主機在做完前重啟:同一個識別碼 24 小時內只會回這個,可能已經建立。當成「不知道結果」,不沿用識別碼。
            case .requestInterrupted: return .unconfirmed
            case .invalidMessage, .agentSourceUnavailable, .agentActionUnsupported:
                throw CreationNotSent(Self.error(for: message) as? HostServiceError ?? .unexpectedResponse)
            default: throw HostRequestOutcomeUnknown(cause: Self.error(for: message))
            }
        }
        guard case .agentSourceCreateResult(let result) = reply else {
            throw HostRequestOutcomeUnknown(cause: HostServiceError.unexpectedResponse)
        }
        return switch result.outcome {
        case .created:
            .created(
                paneID: result.conversation,
                firstMessage: result.firstMessage.map {
                    switch $0 {
                    case .delivered: .delivered
                    case .notDelivered: .notDelivered
                    case .unknown, .unrecognized: .unknown
                    }
                },
                chatNotOpened: result.chatNotOpened == true)
        case .workspaceOnly:
            result.workspaceId.map { .workspaceOnly(workspaceID: $0, reason: .init(result.reason)) } ?? .unconfirmed
        case .refused: .refused(.init(result.reason))
        case .unconfirmed, .unrecognized: .unconfirmed
        }
    }

    private static func message(_ request: CreationRequest, requestID: String) -> HostServiceProtocol.AgentSourceCreate {
        var message = HostServiceProtocol.AgentSourceCreate(
            requestId: requestID, source: request.sourceID, idempotencyKey: request.requestID)
        switch request.item {
        case .project(let chat):
            var project = HostServiceProtocol.AgentSourceNewChat(
                projectId: chat.projectID, agent: chat.agent, opening: chat.opening == .chat ? .chat : .terminal, model: chat.model,
                effort: chat.effort, firstMessage: chat.firstMessage)
            switch chat.workspace {
            case .new(let name): project.newWorkspaceName = name
            case .existing(let id): project.workspaceId = id
            }
            message.project = project
        case .bot(let bot):
            message.bot = .init(
                name: bot.name, projectId: bot.projectID, agent: bot.agent, model: bot.model, effort: bot.effort,
                permissionMode: bot.permissionMode)
        case .botGroup(let group):
            message.botGroup = .init(name: group.name, botIds: group.botIDs)
        }
        return message
    }
}

extension CreationKind {
    /// 聊天(原本的新增聊天)與不認得的種類是 `nil`。
    fileprivate init?(_ wire: HostServiceProtocol.AdeCreatableKind) {
        switch wire {
        case .project: self = .project
        case .bot: self = .bot
        case .botGroup: self = .botGroup
        case .chat, .unrecognized: return nil
        }
    }
}

extension CreationUnavailableReason {
    fileprivate init(_ wire: HostServiceProtocol.AdeCannotCreateReason) {
        self = switch wire {
        case .turnedOff: .featureDisabled
        case .outdated: .outdated
        case .unknown, .unrecognized: .other
        }
    }
}

extension CreationOpening {
    fileprivate init?(_ wire: HostServiceProtocol.AgentSourceOpening) {
        switch wire {
        case .chat: self = .chat
        case .terminal: self = .terminal
        case .unrecognized: return nil
        }
    }
}

extension CreationModel {
    fileprivate init(_ wire: HostServiceProtocol.AgentSourceModel) {
        self.init(
            value: wire.value, display: wire.display, isDefault: wire.isDefault, defaultEffort: wire.defaultEffort,
            efforts: wire.effortOptions, chatEfforts: wire.chatEffortOptions ?? [],
            unavailablePermissionModes: wire.unavailablePermissionModes ?? [])
    }
}

extension CreationRefusal {
    /// 沒給或不認得的原因當成沒有更多說明。
    fileprivate init(_ wire: HostServiceProtocol.AgentSourceCreateReason?) {
        self = switch wire {
        case .nameTaken: .nameTaken
        case .invalidName: .invalidName
        case .turnedOff: .turnedOff
        case .agentNotInstalled: .agentNotInstalled
        case .chatUnavailable: .chatUnavailable
        case .optionUnavailable: .optionUnavailable
        case .projectNotFound: .projectNotFound
        case .workspaceNotFound: .workspaceNotFound
        case .botNotFound: .botNotFound
        case .workspaceNameTaken: .workspaceNameTaken
        case .folderNotAllowed: .folderNotAllowed
        case .folderNotFound: .folderNotFound
        case .setupChoiceRequired: .setupChoiceRequired
        case .refused, .unrecognized, nil: .refused
        }
    }
}
