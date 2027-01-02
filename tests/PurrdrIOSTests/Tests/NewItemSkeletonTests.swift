#if os(iOS)
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import SwiftUI
import Testing
import UIKit

@testable import PurrdrFeatures

/// 新增表單的骨架(#1749):載入中整張表單只有骨架,讀完一次換上;失敗或主機不能用時換成主機、原因與重試。
/// 真的把表單畫出來,量清單每一區幾列。
@Suite(.serialized)
@MainActor
struct NewItemSkeletonTests {
    /// 讀取停在選項、資料夾瀏覽能力上,由測試放行。
    private actor HeldCreator: SourceCreating {
        private var held: [CheckedContinuation<Void, Never>] = []
        private var failure: HostServiceError?
        var isHeld: Bool { !held.isEmpty }
        func fail(_ error: HostServiceError?) { failure = error }
        func creationCatalog() async throws -> CreationCatalog? { nil }
        func creationProjects(sourceID: String) async throws -> [CreationProject] {
            [.init(id: "p1", name: "garden", path: "/srv/garden", workspaces: [.init(id: "w1", name: "main")])]
        }
        func creationOptions(_ query: CreationOptionsQuery) async throws -> CreationOptions {
            // 只擋清單那一次;選好 Agent 之後問模型清單的照常回。
            if query.agent == nil { await withCheckedContinuation { held.append($0) } }
            if let failure { throw failure }
            return .init(agents: [.init(id: "helper", opens: [.chat])], defaultAgent: "helper", choices: nil, bots: [.init(id: "b1", name: "Keeper")])
        }
        func release() {
            held.forEach { $0.resume() }
            held = []
        }
        func addCreationProject(sourceID: String, path: String) async throws -> CreationProjectAddition { .unconfirmed }
        func create(_ request: CreationRequest) async throws -> CreationResult { throw HostServiceError.unreachable }
    }

    private actor HeldBrowsing: NewChatFolderBrowsing {
        private var held: [CheckedContinuation<Void, Never>] = []
        nonisolated var canBrowse: Bool { true }
        var isHeld: Bool { !held.isEmpty }
        func browsingAvailability() async -> NewChatFolderBrowsingAvailability {
            await withCheckedContinuation { held.append($0) }
            return .available
        }
        func release() {
            held.forEach { $0.resume() }
            held = []
        }
        func list(_ path: String?) async throws -> NewChatFolderListing { .init(path: "/srv", folders: []) }
        func resolve(_ path: String) async throws -> String { path }
    }

    private static func list(in view: UIView) -> UICollectionView? {
        (view as? UICollectionView) ?? view.subviews.lazy.compactMap { list(in: $0) }.first
    }

    private static func rows(in window: UIView) -> [Int] {
        window.layoutIfNeeded()
        guard let list = list(in: window) else { return [] }
        return (0..<list.numberOfSections).map { list.numberOfItems(inSection: $0) }
    }

    /// 等到清單符合條件(等不到也回傳當下的內容,讓斷言印得出來)。
    private static func rows(in window: UIView, until done: ([Int]) -> Bool) async -> [Int] {
        _ = await pollUntil(limit: .seconds(10)) { done(rows(in: window)) }
        return rows(in: window)
    }

    private static func window(_ view: some View) throws -> UIWindow {
        let windowType: UIView.Type = UIWindow.self
        let window = try #require(windowType.init(frame: CGRect(x: 0, y: 0, width: 402, height: 1600)) as? UIWindow)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { view }.environment(\.skeletonAnimationsEnabled, false).appAppearance())
        window.makeKeyAndVisible()
        return window
    }

    private static func choice(_ support: NewItemSupport = .available) -> NewItemHostChoice {
        let host = HostOption(id: .demo, name: "studio-mac")
        return NewItemHostChoice(list: .init([(host, support)]), selection: .demo, preferred: .demo, select: { _ in })
    }

    private static func source(_ kind: CreationKind) -> CreationSource {
        CreationSource(id: "nimbus", name: "Nimbus", offers: [.init(kind: kind)])
    }

    private static func form(_ model: SourceCreationModel, _ support: NewItemSupport = .available) -> SourceCreationView {
        SourceCreationView(
            model: model, source: source(model.kind), hostChoice: choice(support), onLeave: {}, onCreated: { _ in })
    }

    private static func model(_ kind: CreationKind, _ creator: HeldCreator) -> SourceCreationModel {
        SourceCreationModel(kind: kind, source: source(kind), creator: creator, isReadOnlyDevice: { false })
    }

    @Test("專案、Bot、Bot 群組:載入中只有骨架,讀完一次換上", arguments: [CreationKind.project, .bot, .botGroup])
    func sourceSkeleton(_ kind: CreationKind) async throws {
        let creator = HeldCreator()
        let model = Self.model(kind, creator)
        let window = try Self.window(Self.form(model))
        defer { window.isHidden = true }
        try await waitUntil { await creator.isHeld }

        #expect(await Self.rows(in: window) { $0 == [1] } == [1], "載入中只該有一區骨架(沒有主機、欄位、「先建立 Bot」)")

        await creator.release()
        try await waitUntil { !model.isLoading }
        #expect(await Self.rows(in: window) { $0.count > 2 }.count > 2, "讀完換上整張表單")
    }

    @Test("聊天:載入中只有骨架,讀完一次換上")
    func chatSkeleton() async throws {
        let folders = HeldBrowsing()
        let model = NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(connection: FakeHostConnection()), folders: folders), folders: folders)
        let window = try Self.window(NewChatView(model: model, hostChoice: Self.choice(), onLeave: {}, onStarted: { _, _ in }))
        defer { window.isHidden = true }
        try await waitUntil { await folders.isHeld }

        #expect(await Self.rows(in: window) { $0 == [1] } == [1])

        await folders.release()
        #expect(await Self.rows(in: window) { $0.count > 2 }.count > 2)
    }

    @Test("還沒有表單、主機還在讀:只有骨架")
    func waitingForHost() async throws {
        let window = try Self.window(NewItemHostsOnlyView(title: "New Bot", choice: Self.choice(.reading), isLoading: true))
        defer { window.isHidden = true }

        #expect(await Self.rows(in: window) { $0 == [1] } == [1])
    }

    @Test("讀取失敗:收掉骨架,顯示主機、原因與重試;重試讀到後換上表單", arguments: [CreationKind.project, .bot, .botGroup])
    func loadFailure(_ kind: CreationKind) async throws {
        let creator = HeldCreator()
        await creator.fail(.unreachable)
        let model = Self.model(kind, creator)
        let window = try Self.window(Self.form(model))
        defer { window.isHidden = true }
        try await waitUntil { await creator.isHeld }
        await creator.release()
        try await waitUntil { !model.isLoading }

        #expect(await Self.rows(in: window) { $0 == [1, 2] } == [1, 2], "主機一區;原因與重試一區")
    }

    @Test("載入中主機變成不能用:收掉骨架,顯示主機與重試")
    func hostBlockedWhileLoading() async throws {
        let creator = HeldCreator()
        let model = Self.model(.bot, creator)
        let window = try Self.window(Self.form(model, .unavailable(.offline)))
        defer { window.isHidden = true }
        try await waitUntil { await creator.isHeld }

        #expect(await Self.rows(in: window) { $0 == [1, 1] } == [1, 1], "主機一區、重試一區")
        await creator.release()
    }
}
#endif
