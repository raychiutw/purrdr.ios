import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

typealias SourceCreationWire = HostServiceProtocol

@Suite("HTTPS:在其他來源新增專案、Bot、Bot 群組")
struct HTTPSSourceCreationTests {
    private static let features = ["ade_status", "ade_creates", "agent_source_create"]

    private static func service(
        features: [String] = features, readOnly: Bool = false,
        _ handler: @escaping InMemoryHostService.Handler = InMemoryHostService.rejectsUnhandled
    ) -> InMemoryHostService {
        InMemoryHostService(readOnly: readOnly, features: features, handler: handler)
    }

    /// `agent_source.create` 回 `request.accepted` 加指定的結果。
    private static func creating(
        outcome: SourceCreationWire.AgentSourceCreateOutcome, reason: SourceCreationWire.AgentSourceCreateReason? = nil, conversation: String? = nil,
        workspaceID: String? = nil, firstMessage: SourceCreationWire.AgentSourceFirstMessage? = nil, chatNotOpened: Bool? = nil
    ) -> InMemoryHostService {
        service { message in
            guard case .agentSourceCreate(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [
                .requestAccepted(.init(requestId: request.requestId, idempotencyKey: request.idempotencyKey, repeated: false)),
                .agentSourceCreateResult(.init(
                    requestId: request.requestId, outcome: outcome, reason: reason, conversation: conversation,
                    chatNotOpened: chatNotOpened, workspaceId: workspaceID, firstMessage: firstMessage)),
            ]
        }
    }

    private static let chat = CreationRequest(
        requestID: "key-1", sourceID: "nimbus",
        item: .project(.init(
            projectID: "p1", workspace: .new(name: "beds"), agent: "claude", opening: .terminal, model: "opus", effort: "high",
            firstMessage: "Water.")))

    @Test("沒宣告能力:回報沒有這項能力,不送任何請求")
    func noCapability() async throws {
        let service = Self.service(features: ["ade_status", "ade_creates"])
        let connection = service.connection()

        #expect(try await connection.creationCatalog() == nil)
        await #expect(throws: CreationNotSent.self) { try await connection.create(Self.chat) }
        #expect(service.requests.isEmpty)
    }

    @Test("能新增什麼看 ade.status:可用的來源照順序列出,不認得與聊天的種類略過,用不了的附原因")
    func catalog() async throws {
        let service = Self.service { message in
            guard case .adeStatus(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.adeStatusResult(.init(requestId: request.requestId, ades: [
                .init(id: "herdr", name: "herdr", state: .available, creates: [.chat]),
                .init(
                    id: "nimbus", name: "Nimbus", state: .available, creates: [.bot, .unrecognized, .project],
                    cannotCreate: [.init(kind: .botGroup, reason: .turnedOff)]),
                .init(
                    id: "old", name: "Old", state: .available, creates: [],
                    cannotCreate: [.init(kind: .project, reason: .outdated), .init(kind: .bot, reason: .unknown)]),
                .init(id: "idle", name: "Idle", state: .notRunning, cannotCreate: [.init(kind: .bot, reason: .unknown)]),
            ]))]
        }

        #expect(try await service.connection().creationCatalog() == CreationCatalog(sources: [
            .init(id: "nimbus", name: "Nimbus", offers: [
                .init(kind: .bot), .init(kind: .project), .init(kind: .botGroup, unavailable: .featureDisabled),
            ]),
            .init(id: "old", name: "Old", offers: [
                .init(kind: .project, unavailable: .outdated), .init(kind: .bot, unavailable: .other),
            ]),
        ]))
    }

    @Test("專案與工作區照主機給的")
    func projects() async throws {
        let service = Self.service { message in
            guard case .agentSourceProjects(let request) = message, request.source == "nimbus" else {
                return InMemoryHostService.rejectsUnhandled(message)
            }
            return [.agentSourceProjectsResult(.init(requestId: request.requestId, projects: [
                .init(id: "p1", name: "garden", path: "/srv/garden", canAddWorkspace: false,
                    workspaces: [.init(id: "w1", name: "main", path: "/srv/garden")]),
            ]))]
        }

        #expect(try await service.connection().creationProjects(sourceID: "nimbus") == [
            .init(id: "p1", name: "garden", path: "/srv/garden", canAddWorkspace: false, workspaces: [.init(id: "w1", name: "main")]),
        ])
    }

    @Test("選項:依種類、Agent、工作區問;不認得的打開方式略過")
    func options() async throws {
        let service = Self.service { message in
            guard case .agentSourceCreateOptions(let request) = message else { return InMemoryHostService.rejectsUnhandled(message) }
            return [.agentSourceCreateOptionsResult(.init(
                requestId: request.requestId,
                agents: [.init(agent: "claude", opens: [.chat, .unrecognized, .terminal])], defaultAgent: "claude",
                choices: .init(
                    models: [.init(
                        value: "opus", display: "Opus", isDefault: true, defaultEffort: "low", effortOptions: ["low"],
                        chatEffortOptions: ["max"], unavailablePermissionModes: ["plan"])],
                    permissionModes: ["plan"]),
                bots: [.init(id: "docs", name: "Docs")]))]
        }

        let options = try await service.connection().creationOptions(
            .init(sourceID: "nimbus", kind: .project, agent: "claude", workspaceID: "w1"))

        #expect(options == CreationOptions(
            agents: [.init(id: "claude", opens: [.chat, .terminal])], defaultAgent: "claude",
            choices: .init(
                models: [.init(
                    value: "opus", display: "Opus", isDefault: true, defaultEffort: "low", efforts: ["low"], chatEfforts: ["max"],
                    unavailablePermissionModes: ["plan"])],
                permissionModes: ["plan"]),
            bots: [.init(id: "docs", name: "Docs")]))
        guard case .agentSourceCreateOptions(let sent)? = service.requests.last else { Issue.record("沒有送出"); return }
        #expect(sent.source == "nimbus" && sent.kind == .project && sent.agent == "claude" && sent.workspaceId == "w1")
    }

    @Test("聊天畫面另外能選的推理強度,命令列不列")
    func chatOnlyEfforts() {
        let choices = CreationAgentChoices(models: [
            .init(value: "opus", display: "Opus", isDefault: true, efforts: ["low"], chatEfforts: ["max"]),
        ])

        #expect(choices.launchOptions(agent: "claude", opening: .chat).models.first?.efforts.map(\.value) == ["low", "max"])
        #expect(choices.launchOptions(agent: "claude", opening: .terminal).models.first?.efforts.map(\.value) == ["low"])
    }

    @Test("加入專案的結果", arguments: [
        (SourceCreationWire.AgentSourceCreateOutcome.created, SourceCreationWire.AgentSourceCreateReason?.none, "p9" as String?,
            CreationProjectAddition.added(projectID: "p9")),
        (.created, nil, nil, .unconfirmed),
        (.refused, .folderNotAllowed, nil, .refused(.folderNotAllowed)),
        (.refused, .folderNotFound, nil, .refused(.folderNotFound)),
        (.refused, .unrecognized, nil, .refused(.refused)),
        (.unconfirmed, nil, nil, .unconfirmed),
        (.unrecognized, nil, nil, .unconfirmed),
    ])
    func addProject(
        _ outcome: SourceCreationWire.AgentSourceCreateOutcome, _ reason: SourceCreationWire.AgentSourceCreateReason?, _ project: String?,
        _ expected: CreationProjectAddition
    ) async throws {
        let service = Self.service { message in
            guard case .agentSourceAddProject(let request) = message, request.path == "/srv/beds" else {
                return InMemoryHostService.rejectsUnhandled(message)
            }
            return [.agentSourceAddProjectResult(.init(requestId: request.requestId, outcome: outcome, reason: reason, projectId: project))]
        }

        #expect(try await service.connection().addCreationProject(sourceID: "nimbus", path: "/srv/beds") == expected)
    }

    @Test("專案對話:欄位照協定送出,新工作區帶名稱")
    func projectFields() async throws {
        let service = Self.creating(outcome: .created, conversation: "nimbus:1", firstMessage: .delivered)

        #expect(try await service.connection().create(Self.chat) == .created(paneID: "nimbus:1", firstMessage: .delivered))

        guard case .agentSourceCreate(let sent)? = service.requests.last else { Issue.record("沒有送出"); return }
        #expect(sent.source == "nimbus" && sent.idempotencyKey == "key-1" && sent.bot == nil && sent.botGroup == nil)
        #expect(sent.project == .init(
            projectId: "p1", newWorkspaceName: "beds", agent: "claude", opening: .terminal, model: "opus", effort: "high",
            firstMessage: "Water."))
    }

    @Test("現有工作區、Bot、Bot 群組的欄位")
    func otherFields() async throws {
        let service = Self.creating(outcome: .created)
        let connection = service.connection()

        _ = try await connection.create(.init(requestID: "a", sourceID: "nimbus", item: .project(.init(
            projectID: "p1", workspace: .existing(id: "w1"), agent: "claude"))))
        _ = try await connection.create(.init(requestID: "b", sourceID: "nimbus", item: .bot(.init(
            name: "Keeper", projectID: "p1", agent: "claude", permissionMode: "plan"))))
        _ = try await connection.create(.init(requestID: "c", sourceID: "nimbus", item: .botGroup(.init(name: "Crew", botIDs: ["docs"]))))

        let sent = service.requests.compactMap { message -> SourceCreationWire.AgentSourceCreate? in
            if case .agentSourceCreate(let request) = message { request } else { nil }
        }
        #expect(sent.map(\.project) == [.init(projectId: "p1", workspaceId: "w1", agent: "claude", opening: .chat), nil, nil])
        #expect(sent.map(\.bot) == [nil, .init(name: "Keeper", projectId: "p1", agent: "claude", permissionMode: "plan"), nil])
        #expect(sent.map(\.botGroup) == [nil, nil, .init(name: "Crew", botIds: ["docs"])])
    }

    @Test("每種原因", arguments: [
        (SourceCreationWire.AgentSourceCreateReason.nameTaken, CreationRefusal.nameTaken), (.invalidName, .invalidName), (.turnedOff, .turnedOff),
        (.agentNotInstalled, .agentNotInstalled), (.chatUnavailable, .chatUnavailable), (.optionUnavailable, .optionUnavailable),
        (.projectNotFound, .projectNotFound), (.workspaceNotFound, .workspaceNotFound), (.botNotFound, .botNotFound),
        (.workspaceNameTaken, .workspaceNameTaken), (.folderNotAllowed, .folderNotAllowed), (.folderNotFound, .folderNotFound),
        (.setupChoiceRequired, .setupChoiceRequired), (.refused, .refused), (.unrecognized, .refused),
    ])
    func reasons(_ wire: SourceCreationWire.AgentSourceCreateReason, _ expected: CreationRefusal) async throws {
        let result = try await Self.creating(outcome: .refused, reason: wire).connection().create(Self.chat)

        #expect(result == .refused(expected))
    }

    @Test("每種結果與第一則訊息", arguments: [
        (SourceCreationWire.AgentSourceCreateOutcome.created, String?.some("nimbus:1"), String?.none, SourceCreationWire.AgentSourceFirstMessage?.some(.notDelivered), Bool?.none,
            CreationResult.created(paneID: "nimbus:1", firstMessage: .notDelivered)),
        (.created, "nimbus:1", nil, .unknown, nil, .created(paneID: "nimbus:1", firstMessage: .unknown)),
        (.created, "nimbus:1", nil, .unrecognized, nil, .created(paneID: "nimbus:1", firstMessage: .unknown)),
        (.created, nil, nil, nil, nil, .created(paneID: nil)),
        (.created, nil, nil, nil, true, .created(paneID: nil, chatNotOpened: true)),
        (.workspaceOnly, nil, "w9", nil, nil, .workspaceOnly(workspaceID: "w9", reason: .refused)),
        (.workspaceOnly, nil, nil, nil, nil, .unconfirmed),
        (.unconfirmed, nil, nil, nil, nil, .unconfirmed),
        (.unrecognized, nil, nil, nil, nil, .unconfirmed),
    ])
    func outcomes(
        _ outcome: SourceCreationWire.AgentSourceCreateOutcome, _ conversation: String?, _ workspaceID: String?,
        _ firstMessage: SourceCreationWire.AgentSourceFirstMessage?, _ chatNotOpened: Bool?, _ expected: CreationResult
    ) async throws {
        let service = Self.creating(
            outcome: outcome, conversation: conversation, workspaceID: workspaceID, firstMessage: firstMessage,
            chatNotOpened: chatNotOpened)

        #expect(try await service.connection().create(Self.chat) == expected)
    }

    @Test("主機收下後斷線:不知道;用同一個識別碼與相同內容重送,拿到結果")
    func resendAfterDrop() async throws {
        let service = Self.creating(outcome: .created, conversation: "nimbus:1", firstMessage: .delivered)
        service.dropAfterAccepting("agent_source.create")
        let connection = service.connection()

        let first = await #expect(throws: (any Error).self) { try await connection.create(Self.chat) }
        #expect(first is HostRequestOutcomeUnknown)
        #expect(try await connection.create(Self.chat) == .created(paneID: "nimbus:1", firstMessage: .delivered))

        let sent = service.requests.compactMap { message -> SourceCreationWire.AgentSourceCreate? in
            if case .agentSourceCreate(var request) = message { request.requestId = ""; return request } else { return nil }
        }
        #expect(sent.count == 2 && sent.first == sent.last)
    }

    @Test("連不上主機:確定沒送出")
    func unreachable() async {
        let service = Self.creating(outcome: .created)
        service.setOpenFailure(HostServiceError.unreachable)

        let error = await #expect(throws: CreationNotSent.self) { try await service.connection().create(Self.chat) }

        #expect(error?.cause == .unreachable)
    }

    @Test("主機明確拒收:什麼都沒建立", arguments: [SourceCreationWire.ErrorCode.invalidMessage, .agentSourceUnavailable, .agentActionUnsupported])
    func definiteError(_ code: SourceCreationWire.ErrorCode) async {
        let service = Self.creating(outcome: .created)
        service.fail("agent_source.create", code: code)

        await #expect(throws: CreationNotSent.self) { try await service.connection().create(Self.chat) }
    }

    @Test("主機內部錯誤:分不出建了沒,當成不知道")
    func internalError() async {
        let service = Self.creating(outcome: .created)
        service.fail("agent_source.create", code: .internalError)

        let error = await #expect(throws: (any Error).self) { try await service.connection().create(Self.chat) }

        #expect(error is HostRequestOutcomeUnknown)
    }

    @Test("主機服務在做完前重啟(request_interrupted):可能已經建立,是明確的「不知道結果」,不沿用識別碼重送")
    func interrupted() async throws {
        let service = Self.creating(outcome: .created)
        service.fail("agent_source.create", code: .requestInterrupted)

        #expect(try await service.connection().create(Self.chat) == .unconfirmed)
    }

    @Test("唯讀裝置")
    func readOnly() async {
        let service = Self.creating(outcome: .created)
        service.fail("agent_source.create", code: .readOnlyDevice)

        await #expect(throws: HostServiceError.readOnlyDevice) { try await service.connection().create(Self.chat) }
    }
}
