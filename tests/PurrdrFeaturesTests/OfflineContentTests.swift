import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import SQLite3
import Synchronization
import Testing

/// 查看用量、清除與關閉離線內容(#1724)。
@Suite("離線內容")
struct OfflineContentTests {
    static func conversation(_ session: String = "s1") -> CachedConversation {
        SQLiteConversationCacheTests.conversation(session: session)
    }

    // MARK: - SQLite

    @Test("用量：聊天數與大小；沒有資料庫檔案是零，不建立檔案")
    func usage() async {
        let file = SQLiteConversationCacheTests.temporaryFile()
        let cache = SQLiteConversationCache(file: file)
        #expect(await cache.usage() == ConversationCacheUsage(chats: 0, bytes: 0))
        #expect(!FileManager.default.fileExists(atPath: file.path))

        await cache.save(Self.conversation(), chatKey: "a")
        await cache.save(Self.conversation(), chatKey: "b")

        let usage = await cache.usage()
        #expect(usage?.chats == 2)
        #expect((usage?.bytes ?? 0) > 0)
    }

    @Test("全部清除：刪掉資料庫檔案，之後照常可以存")
    func eraseAllDeletesFile() async {
        let file = SQLiteConversationCacheTests.temporaryFile()
        let cache = SQLiteConversationCache(file: file)
        await cache.save(Self.conversation(), chatKey: "a")

        #expect(await cache.eraseAll())

        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(await cache.load(chatKey: "a") == nil)
        await cache.save(Self.conversation(), chatKey: "b")
        #expect(await cache.load(chatKey: "b") != nil)
    }

    @Test("檔案刪不掉就回報失敗")
    func eraseAllReportsFailure() async throws {
        let file = SQLiteConversationCacheTests.temporaryFile()
        let directory = file.deletingLastPathComponent()
        let cache = SQLiteConversationCache(file: file)
        await cache.save(Self.conversation(), chatKey: "a")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }

        #expect(await cache.eraseAll() == false)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: - 開關

    @Test("預設開；關閉的選擇存在這支裝置")
    func settingDefaultsToOn() throws {
        let defaults = try #require(UserDefaults(suiteName: "offline-\(UUID().uuidString)"))
        #expect(UserDefaultsOfflineContentSettings(defaults: defaults).isEnabled)

        UserDefaultsOfflineContentSettings(defaults: defaults).isEnabled = false

        #expect(!UserDefaultsOfflineContentSettings(defaults: defaults).isEnabled)
    }

    @Test("關閉後不寫到裝置也不從裝置讀；記憶體層照舊可以讀這次開啟讀過的")
    func disabledDoesNotTouchDevice() async {
        let device = InMemoryConversationCache()
        let settings = InMemoryOfflineContentSettings()
        let cache = MemoryFrontedConversationCache(base: OfflineContentCache(base: device, settings: settings))
        settings.isEnabled = false

        await cache.save(Self.conversation(), chatKey: "a")

        #expect(await device.load(chatKey: "a") == nil)
        #expect(cache.cachedConversation(chatKey: "a") != nil)
        await device.save(Self.conversation(), chatKey: "left-over")
        #expect(await cache.load(chatKey: "left-over") == nil)
    }

    @Test("清除時記憶體層也清掉")
    func eraseAllClearsMemory() async {
        let device = InMemoryConversationCache()
        let cache = MemoryFrontedConversationCache(base: OfflineContentCache(base: device, settings: InMemoryOfflineContentSettings()))
        await cache.save(Self.conversation(), chatKey: "a")

        #expect(await cache.eraseAll())

        #expect(cache.cachedConversation(chatKey: "a") == nil)
        #expect(await cache.load(chatKey: "a") == nil)
    }

    @Test("清除前已經送出、還沒寫完的寫入，不會在清除後復活")
    func pendingWriteDoesNotSurviveErase() async {
        let device = HeldStorage()
        let cache = OfflineContentCache(base: device, settings: InMemoryOfflineContentSettings())

        let write = cache.submitSave(Self.conversation(), chatKey: "a")
        let erase = cache.submitEraseAll()
        // 寫入卡在裝置上時清除已經送出;等寫入開始了才放行。
        await device.saveStarted()
        _ = await device.operations
        device.release()
        await write.value
        _ = await erase.value

        #expect(await device.operations == ["save a", "eraseAll"])
        #expect(await device.usage()?.chats == 0)
    }

    @Test("啟動時已經關閉：清掉上次沒刪完的內容")
    func disabledAtLaunchErasesLeftovers() async {
        let device = InMemoryConversationCache()
        await device.save(Self.conversation(), chatKey: "a")
        let settings = InMemoryOfflineContentSettings()
        settings.isEnabled = false

        let cache = OfflineContentCache(base: device, settings: settings)

        #expect(await cache.usage() == ConversationCacheUsage(chats: 0, bytes: 0))
    }

    // MARK: - 畫面 model

    @Test("清除：先確認，成功後用量歸零")
    @MainActor func clearing() async {
        let device = InMemoryConversationCache()
        await device.save(Self.conversation(), chatKey: "a")
        let model = OfflineContentModel(storage: device, settings: InMemoryOfflineContentSettings())
        await model.load()
        #expect(model.usage?.chats == 1)

        model.requestClear()
        #expect(model.confirmation == .clear)
        #expect(await device.load(chatKey: "a") != nil)
        await model.acceptConfirmation(.clear).value

        #expect(model.usage?.chats == 0)
        #expect(!model.deletionFailed)
    }

    @Test("刪除失敗：說明失敗，用量照實顯示")
    @MainActor func clearingFails() async {
        let device = HeldStorage(failsErase: true)
        device.release()
        await device.save(Self.conversation(), chatKey: "a")
        let model = OfflineContentModel(storage: device, settings: InMemoryOfflineContentSettings())

        await model.acceptConfirmation(.clear).value

        #expect(model.deletionFailed)
        #expect(model.usage?.chats == 1)
    }

    @Test("關閉狀態下重開 app,上次沒刪完的內容還在:畫面說明刪除失敗")
    @MainActor func leftoversAfterRelaunchAreReported() async {
        let device = HeldStorage(failsErase: true)
        device.release()
        await device.save(Self.conversation(), chatKey: "a")
        let settings = InMemoryOfflineContentSettings()
        settings.isEnabled = false
        let model = OfflineContentModel(storage: OfflineContentCache(base: device, settings: settings), settings: settings)

        await model.load()

        #expect(model.deletionFailed)
    }

    @Test("移除主機時刪除失敗:記診斷,下次啟動再刪")
    func failedHostRemovalIsReportedAndRetried() async {
        let device = HeldStorage(failsErase: true)
        device.release()
        await device.save(Self.conversation(), chatKey: "host-1/a")
        let settings = InMemoryOfflineContentSettings()
        let reports = Mutex<[String]>([])
        let cache = OfflineContentCache(base: device, settings: settings, report: { message in reports.withLock { $0.append(message) } })

        await cache.removeAll(chatKeyPrefix: "host-1/")

        #expect(reports.withLock { $0.count } == 1)
        #expect(settings.pendingRemovalPrefixes == ["host-1/"])

        let healthy = InMemoryConversationCache()
        await healthy.save(Self.conversation(), chatKey: "host-1/a")
        let relaunched = OfflineContentCache(base: healthy, settings: settings)
        _ = await relaunched.usage()
        #expect(await healthy.load(chatKey: "host-1/a") == nil)
        #expect(settings.pendingRemovalPrefixes.isEmpty)
    }

    private static func storage(_ layers: String) -> any ConversationStorage {
        let memory = InMemoryConversationCache()
        return switch layers {
        case "memory": memory
        case "sqlite": SQLiteConversationCache(file: SQLiteConversationCacheTests.temporaryFile())
        case "offline": OfflineContentCache(base: memory, settings: InMemoryOfflineContentSettings())
        case "fronted(offline)": MemoryFrontedConversationCache(base: OfflineContentCache(base: memory, settings: InMemoryOfflineContentSettings()))
        default: OfflineContentCache(base: MemoryFrontedConversationCache(base: memory), settings: InMemoryOfflineContentSettings())
        }
    }

    @Test("清除次數不靠包裝順序:每一種包法清除後都增加;移除主機不算",
          arguments: ["memory", "sqlite", "offline", "fronted(offline)", "offline(fronted)"])
    func eraseGenerationForwards(layers: String) async {
        let cache = Self.storage(layers)
        let before = cache.eraseGeneration

        _ = await cache.removeAll(chatKeyPrefix: "host-1/")
        #expect(cache.eraseGeneration == before)

        _ = await cache.eraseAll()
        #expect(cache.eraseGeneration > before)
    }

    @Test("SQLite:刪某台主機的內容刪不掉就回報失敗")
    func purgeReportsFailure() async throws {
        let file = SQLiteConversationCacheTests.temporaryFile()
        let cache = SQLiteConversationCache(file: file)
        await cache.save(Self.conversation(), chatKey: "host-1/a")
        // 別的連線鎖住資料庫,刪除寫不進去。
        var other: OpaquePointer?
        #expect(sqlite3_open(file.path, &other) == SQLITE_OK)
        defer { sqlite3_close(other) }
        #expect(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)

        #expect(await cache.removeAll(chatKeyPrefix: "host-1/") == false)

        #expect(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        #expect(await cache.removeAll(chatKeyPrefix: "host-1/"))
        #expect(await cache.usage()?.chats == 0)
    }

    @Test("關閉：先確認，刪掉已經存的內容；重新開啟不需確認")
    @MainActor func disabling() async {
        let device = InMemoryConversationCache()
        await device.save(Self.conversation(), chatKey: "a")
        let settings = InMemoryOfflineContentSettings()
        let model = OfflineContentModel(storage: device, settings: settings)

        model.setEnabled(false)
        #expect(model.confirmation == .disable)
        #expect(model.isEnabled)
        #expect(settings.isEnabled)
        await model.acceptConfirmation(.disable).value

        #expect(!model.isEnabled)
        #expect(!settings.isEnabled)
        #expect(await device.load(chatKey: "a") == nil)

        model.setEnabled(true)
        #expect(model.confirmation == nil)
        #expect(settings.isEnabled)
    }

    @Test("清除離線內容不影響還沒送出的訊息")
    @MainActor func offlineQueueSurvives() async {
        let device = InMemoryConversationCache()
        let hosts = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), conversationCache: device, makeChannel: ChannelFactory().make)
        hosts.load()
        hosts.offlineQueue(for: .demo).enqueue(OutgoingPrompt(
            text: "還沒送出", paneID: "w1:p1", expectedSession: "s1", createdAt: Date(timeIntervalSince1970: 0), workspaceID: "w1"))
        let model = OfflineContentModel(storage: device, settings: InMemoryOfflineContentSettings())

        await model.acceptConfirmation(.clear).value

        #expect(hosts.offlineQueue(for: .demo).entries.map(\.text) == ["還沒送出"])
    }
}

/// 寫入要等 `release()` 才完成的裝置儲存(決定性的交錯)。
private final class HeldStorage: ConversationStorage {
    private actor State {
        var chats: [String: CachedConversation] = [:]
        var operations: [String] = []
        func save(_ conversation: CachedConversation, _ key: String) { chats[key] = conversation; operations.append("save \(key)") }
        func remove(_ key: String) { chats[key] = nil }
        func erase(_ fails: Bool) -> Bool {
            operations.append("eraseAll")
            if !fails { chats = [:] }
            return !fails
        }
    }

    private let state = State()
    private let failsErase: Bool
    private let released: AsyncStream<Void>
    private let releasing: AsyncStream<Void>.Continuation
    private let started: AsyncStream<Void>
    private let starting: AsyncStream<Void>.Continuation

    init(failsErase: Bool = false) {
        self.failsErase = failsErase
        (released, releasing) = AsyncStream.makeStream()
        (started, starting) = AsyncStream.makeStream()
    }

    func release() { releasing.finish() }
    func saveStarted() async { for await _ in started {} }
    var operations: [String] { get async { await state.operations } }

    func load(chatKey: String) async -> CachedConversation? { await state.chats[chatKey] }
    func save(_ conversation: CachedConversation, chatKey: String) async {
        starting.finish()
        for await _ in released {}
        await state.save(conversation, chatKey)
    }
    func remove(chatKey: String) async { await state.remove(chatKey) }
    func removeAll(chatKeyPrefix prefix: String) async -> Bool { !failsErase }
    var eraseGeneration: Int { 0 }
    func usage() async -> ConversationCacheUsage? { ConversationCacheUsage(chats: await state.chats.count, bytes: 0) }
    func eraseAll() async -> Bool { await state.erase(failsErase) }
}
