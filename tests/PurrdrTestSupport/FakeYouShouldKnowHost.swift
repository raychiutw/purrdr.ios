import Foundation
import PurrdrCore
import Synchronization

/// 假的 You Should Know 主機端(#783):照主機服務的規則在記憶體裡演出 store——版本是不透明字串、
/// 寫入帶 `expected_version`(compare-and-swap)、plugin 在兩次讀寫之間改過就回 `conflict`、
/// 第一次寫入前的內容留著給還原。畫面 model 的測試用它,不經任何傳輸。
public final class FakeYouShouldKnowHost: YouShouldKnowHosting {
    private struct State {
        var text: String?
        var original: String?
        var revision = 0
        var readVersions: [String?] = []
        var performed: [Performed] = []
        var restores = 0
        /// 下一次寫入前 plugin 先改 store(模擬同時寫入):改完版本就跟 app 讀到的不同。
        var pluginEditBeforeNextWrite: String?
        var failure: (any Error)?
        var forcedConflicts = 0
        var readFailure: (any Error)?
    }

    public struct Performed: Equatable, Sendable {
        public var action: YouShouldKnowAction
        public var sessionID: String
        public var expectedVersion: String

        public init(action: YouShouldKnowAction, sessionID: String, expectedVersion: String) {
            self.action = action
            self.sessionID = sessionID
            self.expectedVersion = expectedVersion
        }
    }

    private let state: Mutex<State>
    private let supported: Set<YouShouldKnowAction>

    /// - Parameters:
    ///   - store: store 原文;`nil` 表示主機上沒有 store。
    ///   - supported: 這台主機的協定能做的動作(真的主機服務只有 `.knewIt`)。
    public init(store: String?, supported: Set<YouShouldKnowAction> = [.knewIt, .dismiss, .learnMore]) {
        state = Mutex(State(text: store))
        self.supported = supported
    }

    public var text: String? { state.withLock { $0.text } }
    public var original: String? { state.withLock { $0.original } }
    public var version: String? { state.withLock { $0.text == nil ? nil : "v\($0.revision)" } }
    /// 每次讀帶的已知版本。
    public var readVersions: [String?] { state.withLock { $0.readVersions } }
    public var performed: [Performed] { state.withLock { $0.performed } }
    public var restores: Int { state.withLock { $0.restores } }

    /// 下一次寫入前 plugin 先把 store 改成 `text`(版本因此變了)。
    public func editFromPluginBeforeNextWrite(_ text: String) { state.withLock { $0.pluginEditBeforeNextWrite = text } }
    /// 接下來 `count` 次寫入都衝突(每次 plugin 都又寫了一次,版本跟著變)。
    public func conflictNextWrites(_ count: Int) { state.withLock { $0.forcedConflicts = count } }
    public func failNextWrite(with error: any Error) { state.withLock { $0.failure = error } }
    public func failReads(with error: (any Error)?) { state.withLock { $0.readFailure = error } }

    public func read(ifChangedFrom known: String?) async throws -> YouShouldKnowRead {
        try state.withLock { state in
            state.readVersions.append(known)
            if let failure = state.readFailure { throw failure }
            guard let text = state.text else { return .notFound }
            let version = "v\(state.revision)"
            if known == version { return .unchanged }
            guard let store = YouShouldKnowStore(data: Data(text.utf8)) else { throw YouShouldKnowError.invalidStore }
            return .store(store, version: version)
        }
    }

    public func supports(_ action: YouShouldKnowAction) -> Bool { supported.contains(action) }

    public func perform(_ action: YouShouldKnowAction, on note: YouShouldKnowNote, expectedVersion: String) async throws -> String {
        try state.withLock { state in
            state.performed.append(Performed(action: action, sessionID: note.sessionID, expectedVersion: expectedVersion))
            if let failure = state.failure {
                state.failure = nil
                throw failure
            }
            if state.forcedConflicts > 0 {
                state.forcedConflicts -= 1
                state.revision += 1
                throw YouShouldKnowError.conflict
            }
            if let edit = state.pluginEditBeforeNextWrite {
                state.pluginEditBeforeNextWrite = nil
                state.text = edit
                state.revision += 1
            }
            guard let text = state.text else { throw YouShouldKnowError.storeNotFound }
            guard expectedVersion == "v\(state.revision)" else { throw YouShouldKnowError.conflict }
            guard let store = YouShouldKnowStore(data: Data(text.utf8)) else { throw YouShouldKnowError.invalidStore }
            let updated = try store.applying(action, to: note, now: Date(timeIntervalSince1970: 1_763_400_000))
            state.original = state.original ?? text
            state.text = String(decoding: updated, as: UTF8.self)
            state.revision += 1
            return "v\(state.revision)"
        }
    }

    public func restore() async throws {
        state.withLock { state in
            state.restores += 1
            if let original = state.original {
                state.text = original
                state.original = nil
                state.revision += 1
            }
        }
    }
}
