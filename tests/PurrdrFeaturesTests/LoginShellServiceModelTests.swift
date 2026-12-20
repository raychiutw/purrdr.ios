import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 假的主機服務登入 Shell(`LoginShellHosting`):記下開啟、接上、輸入、放開與關閉,事件由測試推進。
final class FakeLoginShells: LoginShellHosting, Sendable {
    struct Size: Equatable, Sendable {
        var columns: Int
        var rows: Int
    }

    struct State: Sendable {
        var supported = true
        var nextNumber = 1
        var opens: [Size] = []
        var attaches: [String] = []
        var sent = Data()
        var resizes: [Size] = []
        var detaches = 0
        var closes = 0
        var openError: (any Error)?
        var attachErrors: [String: LoginShellError] = [:]
        var closeError: (any Error)?
        /// `shell.list` 回的清單與錯誤;`closedByID` 是 `closeLoginShell` 收到的 id。
        var listed: [LoginShellSummary] = []
        var listError: (any Error)?
        var closedByID: [String] = []
        var replay = TerminalReplay(columns: 80, rows: 24, bytes: Data("history$ ".utf8))
        var continuations: [String: AsyncStream<LoginShellEvent>.Continuation] = [:]
    }

    let state = Mutex(State())

    func update(_ change: @Sendable (inout State) -> Void) {
        state.withLock { change(&$0) }
    }

    func read<Value: Sendable>(_ value: @Sendable (State) -> Value) -> Value {
        state.withLock { value($0) }
    }

    func push(_ event: LoginShellEvent, to id: String) {
        let continuation: AsyncStream<LoginShellEvent>.Continuation? = state.withLock { $0.continuations[id] }
        continuation?.yield(event)
    }

    func supportsLoginShell() async throws -> Bool { state.withLock { $0.supported } }

    func openLoginShell(columns: Int, rows: Int) async throws -> LoginShellConnection {
        let failure: (any Error)? = state.withLock { $0.openError }
        if let failure { throw failure }
        let id: String = state.withLock { state in
            let id = "sh\(state.nextNumber)"
            state.nextNumber += 1
            state.opens.append(Size(columns: columns, rows: rows))
            return id
        }
        return connection(id: id, replay: nil)
    }

    func attachLoginShell(id: String, columns: Int, rows: Int) async throws -> LoginShellConnection {
        let failure: LoginShellError? = state.withLock { state in
            state.attaches.append(id)
            return state.attachErrors[id]
        }
        if let failure { throw failure }
        let replay: TerminalReplay = state.withLock { $0.replay }
        return connection(id: id, replay: replay)
    }

    func listLoginShells() async throws -> [LoginShellSummary] {
        let failure: (any Error)? = state.withLock { $0.listError }
        if let failure { throw failure }
        return state.withLock { $0.listed }
    }

    func closeLoginShell(id: String) async throws {
        let failure: (any Error)? = state.withLock { $0.closeError }
        if let failure { throw failure }
        state.withLock { state in
            state.closedByID.append(id)
            state.listed.removeAll { $0.id == id }
        }
    }

    private func connection(id: String, replay: TerminalReplay?) -> LoginShellConnection {
        let (events, continuation) = AsyncStream<LoginShellEvent>.makeStream()
        if let replay { continuation.yield(.replay(replay)) }
        state.withLock { $0.continuations[id] = continuation }
        return LoginShellConnection(id: id, events: events, transport: FakeShellTransport(host: self, id: id))
    }
}

struct FakeShellTransport: LoginShellTransport {
    let host: FakeLoginShells
    let id: String

    func send(bytes: Data) async throws {
        host.update { $0.sent.append(bytes) }
    }

    func resize(columns: Int, rows: Int) async throws {
        host.update { $0.resizes.append(.init(columns: columns, rows: rows)) }
    }

    func detach() async {
        host.update { $0.detaches += 1 }
        let continuation: AsyncStream<LoginShellEvent>.Continuation? = host.state.withLock { $0.continuations[id] }
        continuation?.finish()
    }

    func close() async throws {
        let failure: (any Error)? = host.state.withLock { $0.closeError }
        if let failure { throw failure }
        host.update { $0.closes += 1 }
    }
}

/// 只記下開過哪些 PTY、開好後送出一段輸出的通道(不執行指令):驗證「主機沒有 login_shell 時才開 SSH 的 PTY」。
private final class PTYOpeningRecorder: HostChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var opened: [PTYRequest] = []
    private let output: Data

    init(output: Data) {
        self.output = output
    }

    var requests: [PTYRequest] {
        lock.withLock { opened }
    }

    func execute(_ command: String) async throws -> any ExecSession {
        throw HostServiceError.unsupported("recorder channel")
    }

    func openPTY(_ request: PTYRequest) async throws -> any PTYSession {
        lock.withLock { opened.append(request) }
        let initial: Data = output
        let stream = AsyncThrowingStream<Data, any Error> { continuation in
            continuation.yield(initial)
        }
        return RecordedPTYSession(output: stream)
    }
}

private struct RecordedPTYSession: PTYSession {
    let output: AsyncThrowingStream<Data, any Error>
    func write(_ data: Data) async throws {}
    func resize(columns: Int, rows: Int) async throws {}
    func close() async {}
}

/// 登入 Shell 經主機服務(purrdr.host#208):離開與斷線只放開、回來重播、手動關閉才結束;主機沒有能力時維持 SSH 的 PTY。
@MainActor
@Suite("登入 Shell(主機服務)")
struct LoginShellServiceModelTests {
    final class Rendered {
        var data = Data()
        var text: String { String(decoding: data, as: UTF8.self) }
    }

    static func model(
        _ shells: FakeLoginShells, slot: LoginShellSlot = LoginShellSlot(), channel: any HostChannel = InertHostChannel()
    ) -> (LoginShellModel, Rendered) {
        let model = LoginShellModel(
            channel: channel, title: "Build Box", shells: shells, slot: slot, resizeDebounce: .milliseconds(30),
            sleep: RecordingSleeper().sleep)
        let rendered = Rendered()
        model.attach { rendered.data += $0 }
        return (model, rendered)
    }

    static func connected(_ shells: FakeLoginShells, slot: LoginShellSlot = LoginShellSlot()) async -> (LoginShellModel, Rendered) {
        let (model, rendered) = Self.model(shells, slot: slot)
        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.status == .connected }
        return (model, rendered)
    }

    @Test("主機有 login_shell:以主機服務開(帶格數),不開 SSH 的 PTY;輸出畫到畫面、記下 shellID")
    func opensThroughHostService() async throws {
        let shells = FakeLoginShells()
        let channel = InertHostChannel()
        let slot = LoginShellSlot()
        let (model, rendered) = Self.model(shells, slot: slot, channel: channel)

        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.status == .connected }
        shells.push(.output(Data("hello".utf8)), to: "sh1")
        await LoginShellModelTests.eventually { rendered.text.contains("hello") }

        #expect(shells.read { $0.opens } == [.init(columns: 80, rows: 24)])
        // `InertHostChannel` 開 PTY 一律失敗:model 能連上就代表沒有去開 SSH 的 PTY。
        #expect(rendered.text.contains("hello"))
        #expect(slot.shellID == "sh1")
        #expect(model.canCloseSession)
    }

    @Test("主機沒有 login_shell:維持 SSH 的 PTY,不能手動關閉")
    func fallsBackToPTY() async throws {
        let shells = FakeLoginShells()
        shells.update { $0.supported = false }
        let channel = PTYOpeningRecorder(output: Data("sh$ ".utf8))
        let (model, _) = Self.model(shells, channel: channel)

        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.status == .connected }

        #expect(channel.requests == [PTYRequest(columns: 80, rows: 24)])
        #expect(shells.read { $0.opens }.isEmpty)
        #expect(!model.canCloseSession)
    }

    @Test("輸入寫進主機服務的 shell")
    func input() async throws {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells)

        model.type(Data("ls\r".utf8))
        await LoginShellModelTests.eventually { shells.read { $0.sent } == Data("ls\r".utf8) }

        #expect(shells.read { $0.sent } == Data("ls\r".utf8))
    }

    @Test("主機回報 application cursor:方向鍵寫 SS3,關掉後回 CSI(#907)")
    func hostReportedApplicationCursor() async throws {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells)

        shells.push(.inputModes(LoginShellInputModes(applicationCursor: true)), to: "sh1")
        await LoginShellModelTests.eventually { model.reportedInputModes?.applicationCursor == true }
        model.press(.up, adding: [], applicationCursor: false)
        shells.push(.inputModes(LoginShellInputModes(applicationCursor: false)), to: "sh1")
        await LoginShellModelTests.eventually { model.reportedInputModes?.applicationCursor == false }
        model.press(.up, adding: [], applicationCursor: true)
        let expected = Data("\u{1B}OA\u{1B}[A".utf8)
        await LoginShellModelTests.eventually { shells.read { $0.sent }.count >= expected.count }

        #expect(shells.read { $0.sent } == expected)
    }

    @Test("主機回報 Kitty 旗標:Shift+Enter 寫 CSI 13;2 u;旗標關掉後不再編碼(#907)")
    func hostReportedKitty() async throws {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells)

        shells.push(.inputModes(LoginShellInputModes(kittyKeyboardFlags: 1)), to: "sh1")
        await LoginShellModelTests.eventually { model.reportedInputModes?.kittyKeyboardFlags == 1 }
        model.press(.enter, adding: .shift, applicationCursor: false)
        shells.push(.inputModes(LoginShellInputModes(kittyKeyboardFlags: 0)), to: "sh1")
        await LoginShellModelTests.eventually { model.reportedInputModes?.kittyKeyboardFlags == 0 }
        model.press(.enter, adding: .shift, applicationCursor: false)
        let expected = Data("\u{1B}[13;2u\r".utf8)
        await LoginShellModelTests.eventually { shells.read { $0.sent }.count >= expected.count }

        #expect(shells.read { $0.sent } == expected)
    }

    @Test("沒有 shell.input_modes 事件(舊主機服務):維持畫面傳來的編碼,沒有 Kitty")
    func withoutReportedModesKeepsLegacyEncoding() async throws {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells)

        #expect(model.reportedInputModes == nil)
        model.press(.up, adding: [], applicationCursor: true)
        model.press(.enter, adding: .shift, applicationCursor: false)
        let expected = Data("\u{1B}OA\r".utf8)
        await LoginShellModelTests.eventually { shells.read { $0.sent }.count >= expected.count }

        #expect(shells.read { $0.sent } == expected)
    }

    @Test("離開畫面(掛斷):只放開,不關閉;shellID 留著")
    func hangUpDetaches() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)

        model.hangUp()
        await model.released()

        #expect(shells.read { $0.detaches } == 1)
        #expect(shells.read { $0.closes } == 0)
        #expect(model.status == .disconnected)
        #expect(slot.shellID == "sh1")
    }

    @Test("回到畫面(resume):重新接上同一個 shell,重播畫到畫面,不開新的")
    func resumeAttachesAndReplays() async throws {
        let shells = FakeLoginShells()
        let (model, rendered) = await Self.connected(shells)
        model.hangUp()
        await model.released()

        model.resume()
        await LoginShellModelTests.eventually { model.status == .connected && rendered.text.contains("history$ ") }

        #expect(shells.read { $0.attaches } == ["sh1"])
        #expect(shells.read { $0.opens }.count == 1)
        #expect(rendered.text.contains("history$ "))
        #expect(model.status == .connected)
    }

    @Test("重新進入畫面(新 model、同一個 slot):接上原本的 shell")
    func reenteringAttachesSavedShell() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (first, _) = await Self.connected(shells, slot: slot)
        first.hangUp()
        await first.released()

        let (second, _) = await Self.connected(shells, slot: slot)

        #expect(shells.read { $0.attaches } == ["sh1"])
        #expect(shells.read { $0.opens }.count == 1)
        #expect(second.status == .connected)
        #expect(second.notice == nil)
    }

    @Test("接上時主機說 shell 已不在(notFound):開一個新的")
    func notFoundOpensNew() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)
        model.hangUp()
        await model.released()
        shells.update { $0.attachErrors["sh1"] = .notFound }

        model.resume()
        await LoginShellModelTests.eventually { model.status == .connected }

        #expect(shells.read { $0.opens }.count == 2)
        #expect(slot.shellID == "sh2")
        #expect(model.status == .connected)
        // 舊 shell 已經不在、畫面被清掉:要用一句話告訴使用者這是新的終端機。
        #expect(model.notice?.text == String(localized: "The previous terminal has ended. This is a new one."))
    }

    @Test("連線斷了(disconnected):shell 還在主機上,可重新連線並接回原本的")
    func disconnectedKeepsShell() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)

        shells.push(.disconnected, to: "sh1")
        await LoginShellModelTests.eventually { model.status == .disconnected }
        #expect(model.canReconnect)
        #expect(slot.shellID == "sh1")

        model.reconnect()
        await LoginShellModelTests.eventually { model.status == .connected }
        #expect(shells.read { $0.attaches } == ["sh1"])
    }

    @Test("主機放開這條連線(detached,非 too_slow):也只是中斷,shell 留著;too_slow 會自動接回(見 TerminalParityTests)")
    func detachedKeepsShell() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)

        shells.push(.detached(reason: "other"), to: "sh1")
        await LoginShellModelTests.eventually { model.status == .disconnected }

        #expect(slot.shellID == "sh1")
        #expect(model.canReconnect)
    }

    @Test("shell 結束(closed):已結束、忘掉 shellID;重新連線開新的")
    func closedEventEnds() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)

        shells.push(.closed(reason: "exited", exitCode: 0), to: "sh1")
        await LoginShellModelTests.eventually { model.status == .ended }
        #expect(slot.shellID == nil)
        #expect(model.bannerText != nil)

        model.reconnect()
        await LoginShellModelTests.eventually { model.status == .connected }
        #expect(shells.read { $0.opens }.count == 2)
    }

    @Test("手動關閉:通知主機終止 shell,已結束、忘掉 shellID")
    func closeSessionTerminatesShell() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)

        model.closeSession()
        await LoginShellModelTests.eventually { model.status == .ended }

        #expect(shells.read { $0.closes } == 1)
        #expect(slot.shellID == nil)
        #expect(!model.canCloseSession)
    }

    @Test("關閉失敗:shell 還在,保留 shellID、顯示提示、可重新連線")
    func closeFailureKeepsShell() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)
        shells.update { $0.closeError = LoginShellError.limitReached }

        model.closeSession()
        await LoginShellModelTests.eventually { model.notice != nil }

        #expect(model.notice != nil)
        #expect(slot.shellID == "sh1")
        #expect(model.canReconnect)
    }

    @Test("已經有 3 個(limitReached):連線中斷,說明要先關掉一個")
    func limitReached() async throws {
        let shells = FakeLoginShells()
        shells.update { $0.openError = LoginShellError.limitReached }
        let (model, _) = Self.model(shells)

        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.status == .disconnected }

        #expect(model.bannerText?.contains("3") == true)
    }

    @Test("唯讀裝置被主機拒絕:不是連線錯誤,專屬說明、不提供重新連線(#1110)")
    func readOnlyDeviceRejected() async throws {
        let shells = FakeLoginShells()
        shells.update { $0.openError = HostServiceError.readOnlyDevice }
        let (model, _) = Self.model(shells)

        model.viewDidResize(columns: 80, rows: 24)
        // 等的是正式的結果狀態:舊版等 `.disconnected`(#1110 之前的行為),永遠等不到、白等 120 秒期限後斷言才碰巧過。
        await LoginShellModelTests.eventually { model.status == .unavailable(LoginShellReadOnlyText.message) }

        #expect(model.status == .unavailable(LoginShellReadOnlyText.message))
        #expect(model.bannerText == LoginShellReadOnlyText.message)
        #expect(!model.canReconnect)
    }

    // MARK: - #1071

    @Test("app 重開(沒有記著的 id):接回主機上最近一個沒人接著的 shell,不另開新的")
    func recoversOrphanAfterRestart() async throws {
        let shells = FakeLoginShells()
        shells.update {
            $0.listed = [
                LoginShellSummary(id: "old", openedAt: "2026-12-01T10:00:00Z", attached: false),
                LoginShellSummary(id: "newer", openedAt: "2026-12-02T10:00:00Z", attached: false),
                LoginShellSummary(id: "busy", openedAt: "2026-12-03T10:00:00Z", attached: true),
            ]
        }
        let slot = LoginShellSlot()
        let (model, _) = await Self.connected(shells, slot: slot)

        #expect(shells.read { $0.attaches } == ["newer"])
        #expect(shells.read { $0.opens.isEmpty })
        #expect(slot.shellID == "newer")
        #expect(model.status == .connected)
    }

    @Test("讀不到清單(舊主機服務、錯誤):照舊開新的")
    func listFailureOpensNew() async throws {
        let shells = FakeLoginShells()
        shells.update { $0.listError = HostServiceError.unsupported("shell.list") }
        let (model, _) = await Self.connected(shells)

        #expect(shells.read { $0.opens.count } == 1)
        #expect(model.status == .connected)
    }

    @Test("撞到上限:列出主機上還開著的 shell;關掉一個後自動重新連線")
    func limitReachedOffersClosing() async throws {
        let shells = FakeLoginShells()
        shells.update {
            $0.openError = LoginShellError.limitReached
            $0.listed = [
                LoginShellSummary(id: "a", openedAt: "2026-12-01T10:00:00Z", attached: true),
                LoginShellSummary(id: "b", openedAt: "2026-12-02T10:00:00Z", attached: true),
                LoginShellSummary(id: "c", openedAt: "2026-12-03T10:00:00Z", attached: true),
            ]
        }
        let (model, _) = Self.model(shells)
        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.openShells.count == 3 }

        shells.update { $0.openError = nil }
        model.closeOpenShell(id: "a")
        await LoginShellModelTests.eventually { model.status == .connected }

        #expect(shells.read { $0.closedByID } == ["a"])
        #expect(model.openShells.isEmpty)
    }

    @Test("關閉清單裡的 shell 失敗:留著清單、提示")
    func closingOpenShellFailure() async throws {
        let shells = FakeLoginShells()
        shells.update {
            $0.openError = LoginShellError.limitReached
            $0.listed = [LoginShellSummary(id: "a", openedAt: "2026-12-01T10:00:00Z", attached: true)]
        }
        let (model, _) = Self.model(shells)
        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.openShells.count == 1 }

        shells.update { $0.closeError = HostServiceError.unexpectedResponse }
        model.closeOpenShell(id: "a")
        await LoginShellModelTests.eventually { model.notice != nil }

        #expect(model.openShells.count == 1)
    }

    @Test("本機 scrollback 與 Pane 終端機一致")
    func scrollbackMatchesPane() {
        let (model, _) = Self.model(FakeLoginShells())
        #expect(model.scrollbackLines == PaneTerminalModel.scrollbackLines)
    }

    @Test("重播:畫面登記了重播的畫法就整份交給它(由它先 resize 再還原),不再送重設加 bytes")
    func replayGoesToRenderer() async throws {
        let shells = FakeLoginShells()
        let slot = LoginShellSlot(shellID: "sh9")
        let (model, rendered) = Self.model(shells, slot: slot)
        var replays: [TerminalReplay] = []
        model.attachReplayRenderer { replays.append($0) }

        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.status == .connected }
        // 重播是連上之後從事件串流才處理的,要等它到。
        await LoginShellModelTests.eventually { !replays.isEmpty }

        #expect(replays.count == 1)
        #expect(replays.first?.columns == 80)
        #expect(!rendered.text.contains("history$ "))
    }

    @Test("連線中斷但 shell 還在:說明是接回去,不是重新開始")
    func disconnectedExplainsShellSurvives() async throws {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells)

        shells.push(.disconnected, to: "sh1")
        await LoginShellModelTests.eventually { model.status == .disconnected }

        #expect(model.bannerText?.contains("still running") == true)
    }

    @Test("關閉失敗後 shell 還在:回到畫面會接回去")
    func closeFailureResumes() async throws {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells)
        shells.update { $0.closeError = HostServiceError.unexpectedResponse }

        model.closeSession()
        await LoginShellModelTests.eventually { model.notice != nil }
        shells.update { $0.closeError = nil }
        model.resume()
        await LoginShellModelTests.eventually { model.status == .connected }

        #expect(shells.read { $0.attaches } == ["sh1"])
    }
}
