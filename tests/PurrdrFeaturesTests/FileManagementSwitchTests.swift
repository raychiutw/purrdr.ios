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

    // MARK: 檔案 tab 發現開關沒開時自動要求同意(#1251)

    @Test("第一次進來(沒同意、沒「之後再說」):自動要求同意,同意畫面跳出,開關仍關著")
    func autoRequestsConsentOnFirstVisit() {
        let model = Self.model()
        #expect(model.shouldAutoRequestConsent)
        model.autoRequestConsentIfNeeded()
        #expect(model.isAskingConsent)
        #expect(!model.isOn)
    }

    @Test("取消後本次不再自動彈出;重新進入檔案 tab(resetAutoPrompt)才會再問,且不改任何紀錄")
    func cancelSuppressesAutoPromptForThisVisit() {
        let model = Self.model()
        model.autoRequestConsentIfNeeded()
        model.cancelConsent()
        #expect(!model.shouldAutoRequestConsent)
        model.autoRequestConsentIfNeeded()
        #expect(!model.isAskingConsent)
        #expect(!model.hasConsent && !model.isDeferred)
        model.resetAutoPrompt()
        #expect(model.shouldAutoRequestConsent)
    }

    @Test("「之後再說」被記住:本次與往後都不自動彈出(重新進入也不會)")
    func deferredNeverAutoPrompts() {
        let model = Self.model()
        model.autoRequestConsentIfNeeded()
        model.deferForLater()
        model.resetAutoPrompt()
        #expect(!model.shouldAutoRequestConsent)
        model.autoRequestConsentIfNeeded()
        #expect(!model.isAskingConsent)
    }

    @Test("已同意過、之後在設定關掉:不自動彈;按「開啟」直接打開、不問同意")
    func consentedThenOffOpensDirectly() {
        let model = Self.model()
        model.setOn(true)
        model.confirmConsent()
        model.setOn(false)
        #expect(!model.shouldAutoRequestConsent)
        model.autoRequestConsentIfNeeded()
        #expect(!model.isAskingConsent)
        model.setOn(true)
        #expect(!model.isAskingConsent)
        #expect(model.isOn)
    }

    @Test("已經開著不自動彈")
    func alreadyOnDoesNotPrompt() {
        let model = Self.model(InMemoryFileManagementSettings(on: ["host-a"]))
        #expect(!model.shouldAutoRequestConsent)
    }

    @Test("各主機獨立:A 同意不讓 B 跳過同意,B 照樣自動彈出")
    func autoPromptIsPerHost() {
        let store = InMemoryFileManagementSettings()
        let a = FileManagementSwitchModel(store: store, hostKey: "a")
        let b = FileManagementSwitchModel(store: store, hostKey: "b")
        a.autoRequestConsentIfNeeded()
        a.confirmConsent()
        #expect(b.shouldAutoRequestConsent)
        b.autoRequestConsentIfNeeded()
        #expect(b.isAskingConsent)
    }

    // MARK: Files tab 沒被選中時不自動彈、不呈現(#1254 審查)

    @Test("Files tab 沒被選中:不自動要求同意,也不用掉本次機會;變成選中後補判斷才問")
    func hiddenFilesTabDoesNotAutoRequest() {
        let model = Self.model()
        model.autoRequestConsentIfNeeded(filesTabIsSelected: false)
        #expect(!model.isAskingConsent)
        #expect(model.shouldAutoRequestConsent)
        model.autoRequestConsentIfNeeded(filesTabIsSelected: true)
        #expect(model.isAskingConsent)
    }

    @Test("同意畫面只在 Files tab 選中時由閘門呈現;設定頁撥開關的同意不會同時在隱藏的 Files tab 呈現")
    func gatePresentsConsentOnlyWhenSelected() {
        let model = Self.model()
        model.setOn(true)  // 從設定頁撥開關
        #expect(model.isAskingConsent)
        #expect(!model.presentsConsentInFilesGate(filesTabIsSelected: false))
        #expect(model.presentsConsentInFilesGate(filesTabIsSelected: true))
    }
}

@Suite("檔案管理設定:合併主機", .timeLimit(.minutes(1)))
struct FileManagementSettingsMergeTests {
    @Test("留下的主機沒有任何紀錄:沿用被併入的開關、同意與「之後再說」,被併入的那份不動")
    func adoptsRetiredRecords() {
        let store = InMemoryFileManagementSettings(on: ["old"], consented: ["old"], deferred: ["old"])
        store.merge(from: "old", into: "new")
        #expect(store.isOn(hostKey: "new"))
        #expect(store.hasConsent(hostKey: "new"))
        #expect(store.isDeferred(hostKey: "new"))
        #expect(store.isOn(hostKey: "old"))
        #expect(store.hasConsent(hostKey: "old"))
    }

    @Test("留下的主機自己有任何一項紀錄:以它為準,不蓋掉也不補")
    func keptRecordWins() {
        let store = InMemoryFileManagementSettings(on: ["old"], consented: ["old", "new"])
        store.merge(from: "old", into: "new")
        #expect(!store.isOn(hostKey: "new"))
        #expect(store.hasConsent(hostKey: "new"))
        #expect(!store.isDeferred(hostKey: "new"))
    }

    @Test("被併入的主機沒有紀錄:留下的維持沒有")
    func nothingToAdopt() {
        let store = InMemoryFileManagementSettings()
        store.merge(from: "old", into: "new")
        #expect(!store.isOn(hostKey: "new"))
        #expect(!store.hasConsent(hostKey: "new"))
        #expect(!store.isDeferred(hostKey: "new"))
    }
}
