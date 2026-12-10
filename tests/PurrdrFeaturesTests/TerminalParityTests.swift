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

    @Test("按鍵列有 Shift 鍵:view 的修飾鍵由規則產生,不手寫")
    func keyBarHasShift() throws {
        let shift = TerminalKeyBarRules.modifierKeys.first { $0.id == "shift" }
        #expect(shift?.modifier == .shift)
        #expect(TerminalKeyBarRules.modifierKeys.map(\.id) == ["ctrl", "alt", "shift"])
        // 按鍵列(iOS 專用)的修飾鍵必須從規則產生:刪掉規則裡的 Shift,按鍵列也跟著少。
        let view = try SourceScan.file("PaneTerminalView.swift")
        #expect(view.contains("TerminalKeyBarRules.modifierKeys"), "按鍵列要從規則產生修飾鍵")
        #expect(!view.contains("id: \"shift\""), "view 不再手寫 Shift 鍵")
    }

    @Test("軟體鍵盤 Shift 鎖定後按 Tab 送 CSI Z(Shift+Tab)")
    func softShiftTab() async {
        let shells = FakeLoginShells()
        let (model, _) = await LoginShellServiceModelTests.connected(shells)

        model.toggle(.shift)
        model.type(Data("\t".utf8))
        let expected = Data("\u{1B}[Z".utf8)
        await LoginShellModelTests.eventually { shells.read { $0.sent }.count >= expected.count }

        #expect(shells.read { $0.sent } == expected)
        #expect(model.modifiers.isEmpty)
    }

    @Test("軟體鍵盤 Shift 鎖定後按字母:照舊送字,Kitty 全鍵模式送 CSI u,送完放開 Shift")
    func softShiftLetter() async {
        let shells = FakeLoginShells()
        let (model, _) = await LoginShellServiceModelTests.connected(shells)

        model.toggle(.shift)
        model.type(Data("a".utf8))
        await LoginShellModelTests.eventually { !shells.read { $0.sent }.isEmpty }
        #expect(shells.read { $0.sent } == Data("a".utf8))
        #expect(model.modifiers.isEmpty)

        shells.push(.inputModes(LoginShellInputModes(kittyKeyboardFlags: 9)), to: "sh1")
        await LoginShellModelTests.eventually { model.reportedInputModes?.kittyKeyboardFlags == 9 }
        shells.update { $0.sent = Data() }
        model.toggle(.shift)
        model.type(Data("a".utf8))
        let expected = Data("\u{1B}[97;2u".utf8)
        await LoginShellModelTests.eventually { shells.read { $0.sent }.count >= expected.count }
        #expect(shells.read { $0.sent } == expected)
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

    @Test("按鍵列的 Enter 鍵(經 press,不帶實體修飾鍵)套用黏著 Shift:Kitty 模式送 CSI 13;2 u,送完放開(#1121)")
    func keyBarEnterAppliesStickyShift() async {
        let shells = FakeLoginShells()
        let (model, _) = await LoginShellServiceModelTests.connected(shells)
        shells.push(.inputModes(LoginShellInputModes(kittyKeyboardFlags: 1)), to: "sh1")
        await LoginShellModelTests.eventually { model.reportedInputModes?.kittyKeyboardFlags == 1 }

        model.toggle(.shift)
        model.press(.enter, adding: [], applicationCursor: false)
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

    /// 等到「變異後也成立」的條件(接回在等退避,或已經停在連線中斷),再立刻斷言:
    /// 沒有接回的實作會在秒級轉紅,不必等 `eventually` 的 120 秒上限。
    private static func settleAfterDetach(_ model: LoginShellModel, _ sleeper: RecordingSleeper) async {
        await LoginShellModelTests.eventually {
            if model.status == .disconnected { return true }
            return await sleeper.requested.contains { $0 >= .seconds(1) }
        }
    }

    /// 退避等待(1 秒以上、30 秒以下;30 秒以上是「穩定連線」計時)的次數。
    private static func backoffWaits(_ sleeper: RecordingSleeper) async -> Int {
        await sleeper.requested.filter { $0 >= .seconds(1) && $0 < .seconds(30) }.count
    }

    @Test("主機以 too_slow 放開:退避後自動接回同一個 shell,不需要手動重新連線")
    func reattachesAfterTooSlow() async {
        let shells = FakeLoginShells()
        let sleeper = RecordingSleeper(fires: { $0 >= .seconds(1) && $0 < .seconds(30) })
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await Self.settleAfterDetach(model, sleeper)
        let waits = await Self.backoffWaits(sleeper)
        #expect(waits >= 1, "too_slow 要先退避再接回")
        guard waits >= 1 else { return }

        await LoginShellModelTests.eventually { model.status == .connected }
        #expect(shells.read { $0.attaches } == ["sh1"])
        #expect(model.status == .connected)
        #expect(model.notice == nil, "shell 還在,不顯示「原本的終端機已結束」(#1113)")
    }

    @Test("其他放開原因:不自動接回")
    func otherDetachDoesNotReattach() async {
        let shells = FakeLoginShells()
        let sleeper = RecordingSleeper(fires: { $0 >= .seconds(1) && $0 < .seconds(30) })
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        shells.push(.detached(reason: "other"), to: "sh1")
        await Self.settleAfterDetach(model, sleeper)
        // 變異(把所有放開都當 too_slow)後這裡會看到退避等待,立刻轉紅。
        #expect(await Self.backoffWaits(sleeper) == 0)
        #expect(model.status == .disconnected)
        #expect(shells.read { $0.attaches }.isEmpty)
    }

    @Test("連續 too_slow 超過上限:不再自動接回,停在連線中斷,可以手動重新連線")
    func repeatedTooSlowGivesUp() async {
        let shells = FakeLoginShells()
        // 退避等待立刻過,但「穩定 30 秒」的計時不會到:持續過慢的連線不能一直重連。
        let sleeper = RecordingSleeper(fires: { $0 >= .seconds(1) && $0 < .seconds(30) })
        let (model, _) = await Self.connected(shells, sleeper: sleeper)
        let limit = LoginShellReattachPolicy.maximumAttempts

        for round in 1...(limit + 1) {
            shells.push(.detached(reason: "too_slow"), to: "sh1")
            if round <= limit {
                await LoginShellModelTests.eventually { shells.read { $0.attaches.count } == round && model.status == .connected }
                shells.push(.replay(TerminalReplay(columns: 80, rows: 24, bytes: Data("x".utf8))), to: "sh1")
            }
        }
        await LoginShellModelTests.eventually { model.status == .disconnected || shells.read { $0.attaches.count } > limit }

        #expect(model.status == .disconnected)
        #expect(shells.read { $0.attaches.count } == limit)
        #expect(model.canReconnect)
        model.reconnect()
        await LoginShellModelTests.eventually { shells.read { $0.attaches.count } == limit + 1 }
        #expect(shells.read { $0.attaches.count } == limit + 1)
    }

    @Test("接回後穩定連線超過門檻:退避次數從頭算")
    func backoffResetsAfterStableConnection() async {
        let shells = FakeLoginShells()
        let sleeper = RecordingSleeper(fires: { $0 >= .seconds(1) })  // 穩定計時也立刻到
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { shells.read { $0.attaches.count } == 1 && model.status == .connected }
        shells.push(.replay(TerminalReplay(columns: 80, rows: 24, bytes: Data("x".utf8))), to: "sh1")
        // 重播後穩定計時(30 秒)被排上並到點。
        await LoginShellModelTests.eventually { await sleeper.requested.contains { $0 >= .seconds(30) } }
        // 計時被請求不等於歸零已套用(sleep 返回後還要回到 main actor):等效果本身,不靠排程碰運氣。
        await LoginShellModelTests.eventually { model.reattachFailures == 0 }
        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { shells.read { $0.attaches.count } == 2 }
        let delays = await sleeper.requested.filter { $0 >= .seconds(1) && $0 < .seconds(30) }

        #expect(delays == [.seconds(1), .seconds(1)], "穩定過後退避從頭算")
    }

    @Test("接回一直沒成功:退避 1、2、4…秒,最多重試 5 次,之後停下等使用者手動重新連線")
    func backoffGrowsThenGivesUp() {
        #expect(LoginShellReattachPolicy.delay(afterFailures: 0) == .seconds(1))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 1) == .seconds(2))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 2) == .seconds(4))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 4) == .seconds(16))
        #expect(LoginShellReattachPolicy.delay(afterFailures: 5) == nil)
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

    @Test("退避等待期間可以手動重新連線:取消等待、立即接上")
    func manualReconnectDuringBackoff() async {
        let shells = FakeLoginShells()
        let sleeper = RecordingSleeper()  // 退避一直在等
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { await sleeper.requested.contains { $0 >= .seconds(1) } }
        #expect(model.canReconnect, "等退避時使用者不必乾等")
        guard model.canReconnect else { return }
        model.reconnect()
        await LoginShellModelTests.eventually { shells.read { $0.attaches } == ["sh1"] }

        #expect(shells.read { $0.attaches } == ["sh1"])
    }

    @Test("掛斷後的普通失敗不誤觸自動接回(掛斷清掉失敗次數)")
    func hangUpResetsFailureCount() async {
        let shells = FakeLoginShells()
        let sleeper = RecordingSleeper(fires: { $0 >= .seconds(1) && $0 < .seconds(30) })
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        // 一次 too_slow 接回(失敗次數 > 0、還沒穩定)後離開畫面再回來,這時接不上是普通失敗。
        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { shells.read { $0.attaches.count } == 1 && model.status == .connected }
        model.hangUp()
        await model.released()
        shells.update { $0.attachErrors["sh1"] = .limitReached }
        model.resume()
        await LoginShellModelTests.eventually { model.status == .disconnected }

        #expect(model.status == .disconnected)
        #expect(await Self.backoffWaits(sleeper) == 1, "掛斷後的一般失敗不再排退避(只有最初那次 too_slow)")
    }

    @Test("too_slow 記號不殘留:被取消的接回之後,普通斷線不會被當成 too_slow")
    func tooSlowFlagDoesNotLinger() async {
        let shells = FakeLoginShells()
        let sleeper = RecordingSleeper()  // 退避一直在等,等到被掛斷取消
        let (model, _) = await Self.connected(shells, sleeper: sleeper)

        shells.push(.detached(reason: "too_slow"), to: "sh1")
        await LoginShellModelTests.eventually { await sleeper.requested.contains { $0 >= .seconds(1) } }
        model.hangUp()
        await model.released()
        let before = await Self.backoffWaits(sleeper)
        model.resume()
        await LoginShellModelTests.eventually { model.status == .connected }
        shells.push(.disconnected, to: "sh1")
        await LoginShellModelTests.eventually { model.status == .disconnected }

        #expect(model.status == .disconnected)
        #expect(await Self.backoffWaits(sleeper) == before, "普通斷線不該排出新的退避")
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
