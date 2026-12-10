import Foundation
import Observation
import PurrdrCore

/// 一台主機的「You should know」註記(#23,#37 故事 49–50,行為規格 F17)。每台主機各一份(`HostMember`)。
///
/// - 讀：約每 10 秒(列表與對話可見時)經主機服務讀主機上 plugin 的 store(帶上次的版本，沒變只回 unchanged)。
///   讀取失敗不打擾使用者，保留上次的註記。
/// - 動作(目前主機服務只有「早就知道」會改 store;「在聊天中討論」= 把草稿放進輸入框 + 早就知道)會寫回主機上的 store,
///   這是 ADR-0002 的寫入例外：每台主機第一次動作前先說明並徵得同意;可在設定撤掉 Purrdr 的修改。
///   寫入帶讀到的版本(compare-and-swap):衝突時重讀、確認註記還是同一則、再送一次，第二次衝突就放棄。
@MainActor
@Observable
public final class YouShouldKnowModel {
    /// 等使用者同意的動作。
    public struct PendingConsent: Equatable {
        public var action: YouShouldKnowAction
        public var note: YouShouldKnowNote
    }

    /// 顯示中的註記，新→舊。
    public private(set) var notes: [YouShouldKnowNote] = []
    public private(set) var pendingConsent: PendingConsent?
    public private(set) var message: String?
    /// 這台主機已同意寫回(設定頁提供「撤掉 Purrdr 的修改」)。
    public private(set) var isGranted: Bool
    public private(set) var isWorking = false

    package static let pollInterval: Duration = .seconds(10)

    /// 定期讀取：列表與聊天輸入列都 `attach()`,同一台主機只跑一份。
    @ObservationIgnored public private(set) lazy var liveUpdates = SharedRun { [weak self] in await self?.run() }

    private let host: any YouShouldKnowHosting
    private let hostID: String
    private let consent: any HostWriteConsentStore
    private let sleep: Sleep
    /// 上次讀到的 store 版本(下次讀取沒變就不傳內容;寫入時當 `expected_version`)。
    private var storeVersion: String?

    public init(host: any YouShouldKnowHosting, hostID: String, consent: any HostWriteConsentStore,
                sleep: @escaping Sleep = Sleeping.task) {
        self.host = host
        self.hostID = hostID
        self.consent = consent
        self.sleep = sleep
        isGranted = consent.isGranted(YouShouldKnowFeature.id, host: hostID)
    }

    public func note(forSession id: String) -> YouShouldKnowNote? { notes.first { $0.sessionID == id } }

    /// 列表上「N 則註記」:只算列表裡有的聊天(以完整 session id 配對)。
    public func count(inSessions ids: Set<String>) -> Int { notes.filter { ids.contains($0.sessionID) }.count }

    /// 這台主機的協定能不能做這個動作(不能的動作畫面不提供)。
    public func canPerform(_ action: YouShouldKnowAction) -> Bool { host.supports(action) }

    /// 讀一次 store。
    public func refresh() async {
        do {
            apply(try await host.read(ifChangedFrom: storeVersion))
        } catch {
            // 註記只是提示：讀不到不打擾使用者，下次再讀。
        }
    }

    private func apply(_ read: YouShouldKnowRead) {
        switch read {
        case .unchanged:
            break
        case .store(let store, let version):
            notes = store.notes
            storeVersion = version
        case .notFound:
            storeVersion = nil
            notes = []
        }
    }

    public func run() async {
        while !Task.isCancelled {
            await refresh()
            do { try await sleep(Self.pollInterval) } catch { return }
        }
    }

    /// 對註記做動作。這台主機還沒同意時先問(`pendingConsent`)。
    public func perform(_ action: YouShouldKnowAction, on note: YouShouldKnowNote) async {
        message = nil
        guard isGranted else {
            pendingConsent = PendingConsent(action: action, note: note)
            return
        }
        await write(action, on: note)
    }

    /// 按鈕要呼叫這個:**同步**取走確認狀態(清掉 `pendingConsent`、記下同意),再開 Task 寫入(#1002)。
    @discardableResult
    public func acceptConsent() -> Task<Void, Never>? {
        guard let pending = pendingConsent else { return nil }
        pendingConsent = nil
        consent.grant(YouShouldKnowFeature.id, host: hostID)
        isGranted = true
        return Task { await write(pending.action, on: pending.note) }
    }

    /// 同 `acceptConsent()`,等寫入做完才返回(測試用)。
    public func confirmConsent() async {
        await acceptConsent()?.value
    }

    public func cancelConsent() { pendingConsent = nil }

    /// 撤掉 Purrdr 對 store 的修改、撤銷同意。失敗時維持同意並說明。
    public func undoChanges() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await host.restore()
            consent.revoke(YouShouldKnowFeature.id, host: hostID)
            isGranted = false
            message = nil
        } catch {
            message = Self.describe(error)
        }
        await refresh()
    }

    private func write(_ action: YouShouldKnowAction, on note: YouShouldKnowNote) async {
        isWorking = true
        defer { isWorking = false }
        do {
            guard host.supports(action) else { throw HostServiceError.unsupported("you_should_know") }
            do {
                _ = try await host.perform(action, on: note, expectedVersion: try currentVersion())
            } catch YouShouldKnowError.conflict {
                // plugin 剛好同時寫入:重讀,註記還是同一則才再送一次;第二次衝突就放棄。
                try await reread(matching: note)
                _ = try await host.perform(action, on: note, expectedVersion: try currentVersion())
            }
            // 寫入後的版本與 store 內容不是同一回事(沒有內容):忘掉版本,下面的 refresh 重讀。
            storeVersion = nil
        } catch {
            message = Self.describe(error)
        }
        await refresh()
    }

    private func currentVersion() throws -> String {
        guard let storeVersion else { throw YouShouldKnowError.storeNotFound }
        return storeVersion
    }

    /// 無條件重讀 store;該 session 的註記已不是 `note` 那則時丟 `noteChanged`(沒有東西可重套)。
    private func reread(matching note: YouShouldKnowNote) async throws {
        let read = try await host.read(ifChangedFrom: nil)
        apply(read)
        guard case .store(let store, _) = read else { throw YouShouldKnowError.storeNotFound }
        guard let current = store.note(forSession: note.sessionID), current.kind == note.kind, current.line == note.line,
            current.shownAt == note.shownAt
        else { throw YouShouldKnowError.noteChanged }
    }

    package static func describe(_ error: any Error) -> String {
        switch error {
        case YouShouldKnowError.noteChanged:
            String(localized: "This note changed on the host. Showing the latest one.")
        case YouShouldKnowError.storeNotFound, YouShouldKnowError.invalidStore:
            String(localized: "Purrdr can’t safely update the notes file on this host.")
        case YouShouldKnowError.conflict:
            String(localized: "Claude Code was updating the notes at the same time. Nothing was changed; try again.")
        default:
            String(localized: "Couldn’t update the host: \(error.localizedDescription)")
        }
    }
}
