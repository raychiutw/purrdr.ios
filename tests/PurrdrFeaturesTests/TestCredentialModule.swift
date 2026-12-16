import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

@testable import PurrdrFeatures

/// 測試用的憑證模組組裝(#1383、ADR-0036):正式程式的 `HostsModel`、畫面 model 與連線流程都**必填**憑證模組、沒有預設值或自建;
/// 測試經這裡的 helper 依 `ConnectionCredentials.assemble(store:adapters:executor:policy:)` 建好模組再傳入,不在 src/ 留任何退路。
@MainActor
enum TestCredentialModule {
    struct Wired {
        let credentials: ConnectionCredentials
        /// 已換上這個模組撥號閘門的主機服務存取。
        let hostService: HostServiceAccess
    }

    /// 撤銷用的依賴與 `HostsModel` 內的一致(同一份 `RevocationEnvironment`,不回呼畫面 model;流量計沒有)。
    static func wire(
        hostService: HostServiceAccess,
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel,
        credentials: HostCredentials = HostCredentials(), pushService: PushService? = nil,
        diagnostics: DiagnosticLog = .system(category: "hosts"),
        adapters: CredentialAdapters? = nil, executor: (any RetirementExecuting)? = nil, policy: RetirementPolicy = .standard,
        sleep: @escaping Sleep = Sleeping.task
    ) -> Wired {
        let environment = RevocationEnvironment(
            makeChannel: makeChannel, credentials: credentials, hostService: hostService, pushService: pushService,
            trafficMeter: { nil }, diagnostics: diagnostics)
        let module = ConnectionCredentials.assemble(
            store: hostService.tokens, adapters: adapters ?? .standard(environment: environment),
            executor: executor ?? TaskRetirementExecutor(sleep: sleep), policy: policy)
        return Wired(credentials: module, hostService: hostService.gated(by: module))
    }
}

extension HostServiceAccess {
    /// 測試用:明確沒有撥號閘門(`OpenDialGate`)的主機服務存取。src/ 的 `HostServiceAccess.init` 的 `gate` 是必填;
    /// 要驗閘門行為的測試直接帶自己的閘門(`TransportUsesGateTests`),其餘用這個。
    static func ungated(
        tokens: any DeviceTokenStore = InMemoryDeviceTokenStore(), pairing: HostServicePairing = HostServicePairing(),
        deviceName: String = "iPhone",
        makeConnection: @escaping @MainActor (HostServiceAddress, DeviceTokenSource) -> any HostConnection = { address, source in
            HTTPSHostConnection(address: address, deviceToken: { try await source.token() })
        },
        makeBridgeConnection: (@MainActor (HostConfiguration, any HostChannel) -> any HostConnection)? = nil,
        makeRelayConnection: (@MainActor (RelayAddress, DeviceTokenSource) -> any HostConnection)? = nil,
        relayPairingClient: RelayPairingClient? = nil, relayRuntime: RelayRuntime? = nil,
        appVersion: String? = nil, usesRelayFakes: Bool = false, relayAppKeys: (any RelayAppKeyStore)? = nil
    ) -> HostServiceAccess {
        HostServiceAccess(
            tokens: tokens, pairing: pairing, deviceName: deviceName, makeConnection: makeConnection,
            makeBridgeConnection: makeBridgeConnection, makeRelayConnection: makeRelayConnection,
            relayPairingClient: relayPairingClient, relayRuntime: relayRuntime, appVersion: appVersion,
            usesRelayFakes: usesRelayFakes, relayAppKeys: relayAppKeys, gate: OpenDialGate())
    }
}

extension HostsModel {
    /// 測試用建構式:依傳入的 `hostService` 組一個憑證模組(可指定 adapter、執行器與期限)再交給必填的建構式。
    convenience init(
        store: any HostStore, demoChannel: any HostChannel, demoFiles: any HostFileFetching = UnsupportedHostFileFetcher(),
        demoCompanions: [DemoCompanionHost] = [], demoReset: (@Sendable () async -> Void)? = nil,
        demoHostService: (any HostServiceTransport)? = nil,
        conversationCache: any ConversationCache = InMemoryConversationCache(),
        preferences: any HostChatPreferencesStore = InMemoryHostChatPreferencesStore(),
        hostIcons: any HostIconStore = InMemoryHostIconStore(),
        selectionStore: any HostSelectionStore = InMemoryHostSelectionStore(),
        currentHost currentHostStore: any CurrentHostStore = InMemoryCurrentHostStore(),
        chatSort chatSortStore: any ChatSortStore = InMemoryChatSortStore(),
        planUsageSelection: any PlanUsageSelectionStore = InMemoryPlanUsageSelectionStore(),
        usageDisplay: UsageDisplaySetting = UsageDisplaySetting(),
        hostPicker hostPickerStore: any HostPickerStore = InMemoryHostPickerStore(),
        demoConsent: any HostWriteConsentStore = InMemoryHostWriteConsentStore(),
        hostConsent: any HostWriteConsentStore = InMemoryHostWriteConsentStore(), credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = .ungated(),
        hostServiceUpdates: HostServiceUpdates = HostServiceUpdates(store: InMemoryHostServiceUpdateStore()),
        push pushService: PushService? = nil, tailscaleCheck: TailscaleCheckModel? = nil,
        attachmentStore: any AttachmentStore = FileAttachmentStore.app(),
        skeletonRowCounts: any SkeletonRowCountStore = InMemorySkeletonRowCountStore(),
        offlineQueues: any OfflineQueueStore = InMemoryOfflineQueueStore(),
        agentIntegrationConsent: any AgentIntegrationConsentStoring = InMemoryAgentIntegrationConsent(),
        fileManagementSettings: any FileManagementSettingsStoring = InMemoryFileManagementSettings(),
        chatModes: any ChatModeStoring = InMemoryChatModes(),
        questionDraftsDirectory: URL? = nil,
        diagnostics: DiagnosticLog = .system(category: "hosts"),
        publicModelCatalog: (any PublicModelCatalogFetching)? = nil, sleep: @escaping Sleep = Sleeping.task,
        deviceApprovalModels: (@MainActor (UUID) -> DeviceApprovalsModel?)? = nil,
        credentialAdapters: CredentialAdapters? = nil, retirementExecutor: (any RetirementExecuting)? = nil,
        retirementPolicy: RetirementPolicy = .standard,
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        let wired = TestCredentialModule.wire(
            hostService: hostService, makeChannel: makeChannel, credentials: credentials, pushService: pushService,
            diagnostics: diagnostics, adapters: credentialAdapters, executor: retirementExecutor, policy: retirementPolicy, sleep: sleep)
        self.init(
            store: store,
            demoChannel: demoChannel,
            demoFiles: demoFiles,
            demoCompanions: demoCompanions,
            demoReset: demoReset,
            demoHostService: demoHostService,
            conversationCache: conversationCache,
            preferences: preferences,
            hostIcons: hostIcons,
            selectionStore: selectionStore,
            currentHost: currentHostStore,
            chatSort: chatSortStore,
            planUsageSelection: planUsageSelection,
            usageDisplay: usageDisplay,
            hostPicker: hostPickerStore,
            demoConsent: demoConsent,
            hostConsent: hostConsent,
            credentials: credentials,
            hostService: wired.hostService,
            hostServiceUpdates: hostServiceUpdates,
            push: pushService,
            tailscaleCheck: tailscaleCheck,
            attachmentStore: attachmentStore,
            skeletonRowCounts: skeletonRowCounts,
            offlineQueues: offlineQueues,
            agentIntegrationConsent: agentIntegrationConsent,
            fileManagementSettings: fileManagementSettings,
            chatModes: chatModes,
            questionDraftsDirectory: questionDraftsDirectory,
            diagnostics: diagnostics,
            publicModelCatalog: publicModelCatalog,
            sleep: sleep,
            deviceApprovalModels: deviceApprovalModels,
            connectionCredentials: wired.credentials,
            makeChannel: makeChannel)
    }
}

extension HostConnectionFlow {
    convenience init(
        store: any HostStore, existing: HostConfiguration? = nil, credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = .ungated(), target: HostConnectionTarget? = nil,
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel,
        sleep: @escaping Sleep = Sleeping.task
    ) {
        let wired = TestCredentialModule.wire(hostService: hostService, makeChannel: makeChannel, credentials: credentials, sleep: sleep)
        self.init(
            store: store, existing: existing, credentials: credentials, hostService: hostService,
            connectionCredentials: wired.credentials, target: target, makeChannel: makeChannel, sleep: sleep)
    }
}

extension HostEditorModel {
    convenience init(
        store: any HostStore, editing: HostConfiguration? = nil, credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = .ungated(),
        icon: HostIcon = .default, saveIcon: @escaping @MainActor (HostIcon, UUID) -> Void = { _, _ in },
        renameHost: @escaping @MainActor (UUID, String) throws -> Void = { _, _ in },
        connectionTarget: HostConnectionTarget? = nil,
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        let wired = TestCredentialModule.wire(hostService: hostService, makeChannel: makeChannel, credentials: credentials)
        self.init(
            store: store, editing: editing, credentials: credentials, hostService: hostService,
            connectionCredentials: wired.credentials, icon: icon, saveIcon: saveIcon, renameHost: renameHost,
            connectionTarget: connectionTarget, makeChannel: makeChannel)
    }

    convenience init(
        store: any HostStore, importing shared: SharedHost, credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = .ungated(),
        saveIcon: @escaping @MainActor (HostIcon, UUID) -> Void = { _, _ in },
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        let wired = TestCredentialModule.wire(hostService: hostService, makeChannel: makeChannel, credentials: credentials)
        self.init(
            store: store, importing: shared, credentials: credentials, hostService: hostService,
            connectionCredentials: wired.credentials, saveIcon: saveIcon, makeChannel: makeChannel)
    }

    convenience init(
        store: any HostStore, pairing link: HostServicePairingLink, credentials: HostCredentials = HostCredentials(),
        hostService: HostServiceAccess = .ungated(),
        saveIcon: @escaping @MainActor (HostIcon, UUID) -> Void = { _, _ in },
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        let wired = TestCredentialModule.wire(hostService: hostService, makeChannel: makeChannel, credentials: credentials)
        self.init(
            store: store, pairing: link, credentials: credentials, hostService: hostService,
            connectionCredentials: wired.credentials, saveIcon: saveIcon, makeChannel: makeChannel)
    }
}

extension AddHostGuideModel {
    convenience init(
        store: any HostStore, credentials: HostCredentials = HostCredentials(), hostService: HostServiceAccess = .ungated(),
        existing: HostConfiguration? = nil, isSignedIn: @escaping @MainActor () async -> Bool = { false },
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    ) {
        let wired = TestCredentialModule.wire(hostService: hostService, makeChannel: makeChannel, credentials: credentials)
        self.init(
            store: store, credentials: credentials, hostService: hostService, connectionCredentials: wired.credentials,
            existing: existing, isSignedIn: isSignedIn, makeChannel: makeChannel)
    }

    convenience init(
        store: any HostStore, credentials: HostCredentials = HostCredentials(), hostService: HostServiceAccess = .ungated(),
        isSignedIn: @escaping @MainActor () async -> Bool = { false },
        makeChannel: @escaping @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel,
        shortcut: Shortcut, addressPolicy: HostServiceAddress.Policy = .current
    ) throws {
        let wired = TestCredentialModule.wire(hostService: hostService, makeChannel: makeChannel, credentials: credentials)
        try self.init(
            store: store, credentials: credentials, hostService: hostService, connectionCredentials: wired.credentials,
            isSignedIn: isSignedIn, makeChannel: makeChannel, shortcut: shortcut, addressPolicy: addressPolicy)
    }
}
