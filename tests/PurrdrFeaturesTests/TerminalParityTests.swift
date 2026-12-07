import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 終端機對齊(#1110):登入 Shell 與 Pane 終端機一致的頂列與「回到最新」、軟體鍵盤 Shift、
/// 唯讀裝置的登入 Shell 說明、`too_slow` 後自動接回。
@MainActor
@Suite("終端機對齊(#1110)")
struct TerminalParityTests {
    // MARK: 1. 登入 Shell 的頂列與回到最新

    @Test("登入 Shell:本機捲離最底就隱藏頂列並出現「回到最新」,捲回最底恢復")
    func loginShellChromeFollowsLocalScroll() async {
        let (model, _) = await LoginShellServiceModelTests.connected(FakeLoginShells())

        model.setLocalScrollOffset(rows: 8)
        #expect(model.isAwayFromLatest)
        #expect(model.hidesNavigationBar)

        model.revealNavigationBar()
        #expect(!model.hidesNavigationBar, "點一下恢復頂列")
        #expect(model.isAwayFromLatest, "但還沒回到最新")

        model.setLocalScrollOffset(rows: 0)
        #expect(!model.isAwayFromLatest)
    }

    @Test("登入 Shell:「回到最新」請畫面捲到最底,打字也回到最新")
    func loginShellJumpsToLatest() async {
        let (model, _) = await LoginShellServiceModelTests.connected(FakeLoginShells())
        var scrolled = 0
        model.attachLocalScroller { scrolled += 1 }
        model.setLocalScrollOffset(rows: 8)

        model.jumpToLatest()
        #expect(scrolled == 1)
        #expect(!model.isAwayFromLatest)

        model.setLocalScrollOffset(rows: 5)
        model.type(Data("l".utf8))
        #expect(!model.isAwayFromLatest, "輸入後回到最新")
    }

    @Test("登入 Shell:實體鍵盤 Page 鍵捲本機緩衝")
    func loginShellPagesLocally() async {
        let (model, _) = await LoginShellServiceModelTests.connected(FakeLoginShells())
        #expect(model.scrollsPagesLocally)
    }

    // MARK: 2. 軟體鍵盤 Shift

    @Test("按鍵列有 Shift 鍵(黏著修飾鍵)")
    func keyBarHasShift() {
        let shift = TerminalKeyBarRules.modifierKeys.first { $0.id == "shift" }
        #expect(shift?.modifier == .shift)
        #expect(TerminalKeyBarRules.modifierKeys.map(\.id) == ["ctrl", "alt", "shift"])
    }

    @Test("軟體鍵盤 Shift 鎖定後按 Return:Kitty 模式送 CSI 13;2 u,送完放開 Shift")
    func softShiftReturnSendsKittyEncoding() async {
        let shells = FakeLoginShells()
        let (model, _) = await LoginShellServiceModelTests.connected(shells)
        shells.push(.inputModes(LoginShellInputModes(kittyKeyboardFlags: 1)), to: "sh1")
        await LoginShellModelTests.eventually { model.reportedInputModes?.kittyKeyboardFlags == 1 }

        model.toggle(.shift)
        model.type(Data("\r".utf8))
        let expected = Data("\u{1B}[13;2u".utf8)
        await LoginShellModelTests.eventually { shells.read { $0.sent }.count >= expected.count }

        #expect(shells.read { $0.sent } == expected)
        #expect(model.modifiers.isEmpty)
    }

    @Test("沒有 Kitty 的程式:Shift+Return 照舊送 Enter")
    func softShiftReturnWithoutKitty() async {
        let shells = FakeLoginShells()
        let (model, _) = await LoginShellServiceModelTests.connected(shells)

        model.toggle(.shift)
        model.type(Data("\r".utf8))
        await LoginShellModelTests.eventually { !shells.read { $0.sent }.isEmpty }

        #expect(shells.read { $0.sent } == Data("\r".utf8))
    }

    // MARK: 3. 唯讀裝置的登入 Shell

    @Test("唯讀裝置:登入 Shell 入口留著(畫面顯示說明,不是整個藏起來)")
    func readOnlyDeviceStillListsLoginShell() {
        let state = HostState()
        state.setHasLoginShell(true)
        state.readOnly.replace(isReadOnly: true)
        let host = HostConfiguration(name: "Build Box", hostService: HostServiceAddress("buildbox.tail1234.ts.net")!)

        #expect(HostsModel.showsLoginShell(host, isReady: true, state: state))
    }

    @Test("開登入 Shell 被主機以唯讀拒絕:顯示專屬說明,不是連線錯誤")
    func openRejectedAsReadOnly() async {
        let shells = FakeLoginShells()
        shells.update { $0.openError = HostServiceError.readOnlyDevice }
        let (model, _) = LoginShellServiceModelTests.model(shells)

        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.status != .connecting && model.status != .waitingForSize }

        #expect(model.status == .unavailable(LoginShellReadOnlyText.message))
        #expect(!model.canReconnect)
    }

    // MARK: 4. too_slow 自動接回

    @Test("主機以 too_slow 放開:退避後自動接回同一個 shell,不需要手動重新連線")
    func reattachesAfterTooSlow() async {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells, sleeper: RecordingSleeper(fires: { $0 >= .seconds(1) }))

        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { shells.read { $0.attaches } == ["sh1"] }

        #expect(shells.read { $0.attaches } == ["sh1"])
        await LoginShellModelTests.eventually { model.status == .connected }
        #expect(model.status == .connected)
        #expect(model.notice == nil, "shell 還在,不顯示「原本的終端機已結束」(#1113)")
    }

    @Test("連續 too_slow 時,接回成功(收到重播)後退避從頭算")
    func backoffResetsAfterReplay() async {
        let sleeper = RecordingSleeper(fires: { $0 >= .seconds(1) })
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { shells.read { $0.attaches.count } == 1 }
        await LoginShellModelTests.eventually { model.status == .connected }
        shells.push(.replay(TerminalReplay(columns: 80, rows: 24, bytes: Data("x".utf8))), to: "sh1")
        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { shells.read { $0.attaches.count } == 2 }
        let delays = await sleeper.requested.filter { $0 >= .seconds(1) }

        #expect(delays == [.seconds(1), .seconds(1)], "每次接回都有收到重播,退避從頭算")
    }

    @Test("接回一直沒成功:退避 1、2、4…秒,最多重試 5 次,之後停下等使用者手動重新連線")
    func backoffGrowsThenGivesUp() {
        #expect(LoginShellReattachPolicy.delay(afterFailures: 0) == .seconds(1))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 1) == .seconds(2))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 2) == .seconds(4))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 4) == .seconds(16))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 5) == nil)
    }

    @Test("其他放開原因:不自動接回")
    func otherDetachDoesNotReattach() async {
        let shells = FakeLoginShells()
        let (model, _) = await Self.connected(shells, sleeper: RecordingSleeper(fires: { $0 >= .seconds(1) }))

        shells.push(.detached(reason: "other"), to: "sh1")
        await LoginShellModelTests.eventually { model.status == .disconnected }

        #expect(model.status == .disconnected)
        #expect(shells.read { $0.attaches }.isEmpty)
    }

    @Test("離開畫面(掛斷)取消等待中的接回")
    func hangUpCancelsPendingReattach() async {
        let shells = FakeLoginShells()
        let sleeper = RecordingSleeper()  // 不觸發:接回一直在等
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { await sleeper.requested.contains { $0 >= .seconds(1) } }
        model.hangUp()
        await model.released()

        #expect(shells.read { $0.attaches }.isEmpty)
    }

    static func connected(_ shells: FakeLoginShells, sleeper: RecordingSleeper) async -> (LoginShellModel, LoginShellServiceModelTests.Rendered) {
        let model = LoginShellModel(
            channel: InertHostChannel(), title: "Build Box", shells: shells, slot: LoginShellSlot(),
            resizeDebounce: .milliseconds(30), sleep: sleeper.sleep)
        let rendered = LoginShellServiceModelTests.Rendered()
        model.attach { rendered.data += $0 }
        model.viewDidResize(columns: 80, rows: 24)
        await LoginShellModelTests.eventually { model.status == .connected }
        return (model, rendered)
    }
}
