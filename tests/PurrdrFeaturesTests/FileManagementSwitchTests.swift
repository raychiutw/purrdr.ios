import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 檔案管理開關的同意狀態機(#1136、spec #1131 故事 2~4、23):預設關、第一次開啟要同意、「之後再說」被記住、關閉不收回同意、刪除主機清掉紀錄。
@MainActor
@Suite("檔案管理開關:同意", .timeLimit(.minutes(1)))
struct FileManagementSwitchTests {
    private static func model(
        _ store: InMemoryFileManagementSettings = InMemoryFileManagementSettings(), readOnly: Bool = false,
        didChange: @escaping @MainActor () -> Void = {}
    ) -> FileManagementSwitchModel {
        FileManagementSwitchModel(store: store, hostKey: "host-a", isReadOnly: { readOnly }, didChange: didChange)
    }

    @Test("預設是關閉,沒有同意也沒有「之後再說」")
    func defaultsOff() {
        let model = Self.model()
        #expect(!model.isOn)
        #expect(!model.hasConsent)
        #expect(!model.isDeferred)
        #expect(!model.isAskingConsent)
    }

    @Test("第一次開啟:先請使用者同意,同意前維持關閉")
    func firstTurnOnAsksConsent() {
        let model = Self.model()
        model.setOn(true)
        #expect(model.isAskingConsent)
        #expect(!model.isOn)
    }

    @Test("同意後打開並記住同意")
    func confirmTurnsOn() {
        let model = Self.model()
        model.setOn(true)
        model.confirmConsent()
        #expect(model.isOn)
        #expect(model.hasConsent)
        #expect(!model.isAskingConsent)
    }

    @Test("取消:什麼都沒改,下次還會問")
    func cancelKeepsAsking() {
        let model = Self.model()
        model.setOn(true)
        model.cancelConsent()
        #expect(!model.isOn)
        #expect(!model.hasConsent)
        model.setOn(true)
        #expect(model.isAskingConsent)
    }

    @Test("「之後再說」被記住,開關維持關閉")
    func deferIsRemembered() {
        let store = InMemoryFileManagementSettings()
        let model = Self.model(store)
        model.setOn(true)
        model.deferForLater()
        #expect(!model.isAskingConsent)
        #expect(!model.isOn)
        #expect(model.isDeferred)
        #expect(Self.model(store).isDeferred)
    }

    @Test("同意後關閉再打開:不再詢問;同意也清掉「之後再說」")
    func consentOnlyOnce() {
        let model = Self.model()
        model.setOn(true)
        model.deferForLater()
        model.setOn(true)
        model.confirmConsent()
        #expect(!model.isDeferred)
        model.setOn(false)
        #expect(!model.isOn)
        #expect(model.hasConsent)
        model.setOn(true)
        #expect(model.isOn)
        #expect(!model.isAskingConsent)
    }

    @Test("沒有在問時按同意不會打開")
    func confirmWithoutAskingDoesNothing() {
        let model = Self.model()
        model.confirmConsent()
        #expect(!model.isOn)
        #expect(!model.hasConsent)
    }

    @Test("唯讀裝置也能開(只瀏覽與下載),同意畫面能得知唯讀")
    func readOnlyDeviceCanTurnOn() {
        let model = Self.model(readOnly: true)
        #expect(model.isReadOnly)
        model.setOn(true)
        model.confirmConsent()
        #expect(model.isOn)
    }

    @Test("開關每台主機各自一份,刪除主機(forget)清掉開關、同意與「之後再說」")
    func perHostAndForget() {
        let store = InMemoryFileManagementSettings()
        let a = FileManagementSwitchModel(store: store, hostKey: "a")
        let b = FileManagementSwitchModel(store: store, hostKey: "b")
        a.setOn(true)
        a.confirmConsent()
        #expect(a.isOn)
        #expect(!b.isOn)
        store.forget(hostKey: "a")
        #expect(!a.isOn)
        #expect(!a.hasConsent)
        #expect(!a.isDeferred)
    }

    @Test("開關改變時通知(檔案 tab 的閘門重新判斷);取消不通知")
    func notifiesOnChange() {
        var count = 0
        let model = Self.model(didChange: { count += 1 })
        model.setOn(true)
        model.cancelConsent()
        #expect(count == 0)
        model.setOn(true)
        model.confirmConsent()
        #expect(count == 1)
        model.setOn(false)
        #expect(count == 2)
    }

    @Test("接上檔案 tab 的閘門:開關關著顯示 switchedOff,打開後 available")
    func drivesTheGate() async {
        let store = InMemoryFileManagementSettings()
        let gate = FileManagementGate(
            reader: InMemoryHostService(features: ["file_management"]).connection(),
            isSwitchedOn: { store.isOn(hostKey: "host-a") })
        await gate.refresh()
        #expect(gate.state == .switchedOff)
        store.setOn(true, hostKey: "host-a")
        await gate.refresh()
        #expect(gate.state == .available)
    }
}
