import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import Synchronization
import Testing

/// 主機頁(ⓘ)的已配對裝置(#291):列出、撤銷前確認、唯讀裝置只能看、這支裝置不在這裡撤銷。
@MainActor
@Suite("已配對裝置")
struct PairedDevicesModelTests {
    static let thisPhone = PairedDeviceRecord(
        id: "3f9a1c0e7b2d4a58", name: "Ray 的 iPhone", isReadOnly: false, pairedAt: Date(timeIntervalSince1970: 1_793_521_800),
        isCurrentDevice: true)
    static let iPad = PairedDeviceRecord(
        id: "a07c55e19d3b6f21", name: "Ray 的 iPad", isReadOnly: true, pairedAt: Date(timeIntervalSince1970: 1_794_312_005),
        isCurrentDevice: false)

    @Test("載入後列出主機回報的裝置")
    func loadListsDevices() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad])
        let model = PairedDevicesModel(host: host)

        await model.load()

        #expect(model.state == .loaded([Self.thisPhone, Self.iPad]))
    }

    @Test("讀不到時顯示原因")
    func loadFailureShowsReason() async {
        let host = FakePairedDevicesHost(devices: [], listError: HostServiceError.hostServiceUpdateRequired(.pairedDevices, installedVersion: "0.6.0"))
        let model = PairedDevicesModel(host: host)

        await model.load()

        guard case .failed(let message) = model.state else {
            Issue.record("沒有失敗：\(model.state)")
            return
        }
        #expect(message.text.contains("0.6.0"))
    }

    @Test("清除別支裝置要先確認;確認才送出，之後重新列出")
    func revokeAfterConfirmation() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad])
        let model = PairedDevicesModel(host: host)
        await model.load()

        model.requestRevocation(of: Self.iPad)
        #expect(model.confirmation == .init(devices: [Self.iPad], origin: .row))
        #expect(host.revoked.isEmpty)

        await model.acceptRevocation()?.value

        #expect(host.revoked == [Self.iPad.id])
        #expect(model.confirmation == nil)
        #expect(model.state == .loaded([Self.thisPhone]))
    }

    @Test("取消確認不送出")
    func cancelDoesNotRevoke() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad])
        let model = PairedDevicesModel(host: host)
        await model.load()

        model.requestRevocation(of: Self.iPad)
        model.cancelRevocation()

        #expect(model.confirmation == nil)
        #expect(model.acceptRevocation() == nil)
        #expect(host.revoked.isEmpty)
    }

    @Test("確認按鈕同步取走對象:對話框接著收起(取消)也照樣清除")
    func acceptTakesTheConfirmationSynchronously() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad])
        let model = PairedDevicesModel(host: host)
        await model.load()

        model.requestRevocation(of: Self.iPad)
        let task = model.acceptRevocation()
        model.cancelRevocation()
        await task?.value

        #expect(host.revoked == [Self.iPad.id])
        #expect(model.state == .loaded([Self.thisPhone]))
    }

    @Test("這支裝置不能在列表清除(沿用移除主機的流程)")
    func currentDeviceCannotBeRevokedHere() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad])
        let model = PairedDevicesModel(host: host)
        await model.load()

        #expect(!model.canRevoke(Self.thisPhone))
        model.requestRevocation(of: Self.thisPhone)

        #expect(model.confirmation == nil)
        #expect(host.revoked.isEmpty)
    }

    @Test("這支裝置那列導到移除主機的流程(POST /v1/revoke),不送 devices.revoke;唯讀裝置也可以")
    func currentDeviceRowOpensHostRemoval() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad], isReadOnly: true)
        let removals = RemovalCounter()
        let model = PairedDevicesModel(host: host) { removals.count += 1 }
        await model.load()

        #expect(model.canRemoveHost(from: Self.thisPhone))
        #expect(!model.canRemoveHost(from: Self.iPad))
        model.requestHostRemoval(from: Self.iPad)
        #expect(model.confirmingHostRemoval == nil)
        model.requestHostRemoval(from: Self.thisPhone)
        #expect(removals.count == 0, "要先在那一列確認,不直接移除(#625)")
        model.cancelHostRemoval()
        model.confirmHostRemoval()
        #expect(removals.count == 0, "取消後確認不該移除")
        model.requestHostRemoval(from: Self.thisPhone)
        model.confirmHostRemoval()

        #expect(removals.count == 1)
        #expect(host.revoked.isEmpty)
    }

    @Test("沒有移除主機的入口(例如新增主機時):這支裝置那列沒有動作")
    func currentDeviceRowWithoutRemovalHasNoAction() async {
        let model = PairedDevicesModel(host: FakePairedDevicesHost(devices: [Self.thisPhone]))
        await model.load()

        #expect(!model.canRemoveHost(from: Self.thisPhone))
    }

    @Test("唯讀裝置只能看：沒有清除入口,不能勾選也不能清除任何裝置")
    func readOnlyDeviceOnlyViews() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad], isReadOnly: true)
        let model = PairedDevicesModel(host: host)
        await model.load()

        #expect(model.isReadOnly)
        #expect(!model.canRevoke(Self.iPad))
        #expect(!model.offersClearing)
        model.requestRevocation(of: Self.iPad)
        model.beginChoosing()

        #expect(model.confirmation == nil)
        #expect(!model.isChoosing)
        #expect(host.revoked.isEmpty)
    }

    @Test("清除失敗：說明是哪一支與原因，列表不變")
    func revokeFailureShowsReason() async {
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad], failing: [Self.iPad.id: HostServiceError.unreachable])
        let model = PairedDevicesModel(host: host)
        await model.load()

        model.requestRevocation(of: Self.iPad)
        await model.acceptRevocation()?.value

        #expect(model.failures.map(\.device) == [Self.iPad])
        #expect(model.failures.first?.error.text.contains("Ray 的 iPad") == true)
        #expect(model.state == .loaded([Self.thisPhone, Self.iPad]))
    }

    static func device(
        _ id: String, transports: [ConnectedTransport]? = [], last: PairedDeviceLastConnection = .unknown
    ) -> PairedDeviceRecord {
        PairedDeviceRecord(
            id: id, name: "iPhone \(id)", isReadOnly: false, pairedAt: Date(timeIntervalSince1970: 1_793_521_800), isCurrentDevice: false,
            connectedTransports: transports, lastConnection: last)
    }

    @Test("打開勾選畫面時一筆都沒勾;這支裝置勾不起來;再點一次取消勾選")
    func choosingStartsEmptyAndExcludesThisDevice() async {
        let (a, b) = (Self.device("a"), Self.device("b"))
        let model = PairedDevicesModel(host: FakePairedDevicesHost(devices: [Self.thisPhone, a, b]))
        await model.load()
        #expect(model.offersClearing)

        model.beginChoosing()
        #expect(model.isChoosing)
        #expect(model.selection.isEmpty)
        model.requestRevocationOfSelection()
        #expect(model.confirmation == nil, "沒勾選不該跳確認")

        model.toggle(Self.thisPhone)
        #expect(model.selection.isEmpty)
        model.toggle(a)
        model.toggle(b)
        model.toggle(a)
        #expect(model.selection == [b.id])
    }

    @Test("勾兩筆、確認後逐筆清除,清單更新並收起勾選畫面")
    func clearsSelectedDevices() async {
        let (a, b, c) = (Self.device("a"), Self.device("b"), Self.device("c"))
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a, b, c])
        let model = PairedDevicesModel(host: host)
        await model.load()

        model.beginChoosing()
        model.toggle(c)
        model.toggle(a)
        model.requestRevocationOfSelection()
        #expect(model.confirmation == .init(devices: [a, c], origin: .selection))
        #expect(host.revoked.isEmpty)
        await model.acceptRevocation()?.value

        #expect(host.revoked == [a.id, c.id])
        #expect(model.state == .loaded([Self.thisPhone, b]))
        #expect(!model.isChoosing)
        #expect(model.selection.isEmpty)
        #expect(model.failures.isEmpty)
    }

    @Test("主機拒絕某一支:其他筆照樣清除,失敗的留著勾選並說明,再送一次只送失敗的")
    func partialFailureKeepsOnlyFailedSelected() async {
        let (a, b, c) = (Self.device("a"), Self.device("b"), Self.device("c"))
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a, b, c], failing: [b.id: HostServiceError.deviceUnknown])
        let model = PairedDevicesModel(host: host)
        await model.load()

        model.beginChoosing()
        [a, b, c].forEach(model.toggle)
        model.requestRevocationOfSelection()
        await model.acceptRevocation()?.value

        #expect(host.revoked == [a.id, c.id])
        #expect(model.state == .loaded([Self.thisPhone, b]))
        #expect(model.isChoosing)
        #expect(model.failures.map(\.device) == [b])
        #expect(model.selection == [b.id])

        host.stopFailing()
        model.requestRevocationOfSelection()
        await model.acceptRevocation()?.value

        #expect(host.revoked == [a.id, c.id, b.id])
        #expect(model.failures.isEmpty)
        #expect(!model.isChoosing)
    }

    @Test("連不上(沒送出去)就停:後面的不再送,說明沒清掉幾筆,維持勾選")
    func stopsWhenHostIsUnreachable() async {
        let (model, host, a, b, c) = await Self.clearingThree(failingSecondWith: HostServiceError.unreachable)

        #expect(host.attempts == [a.id, b.id])
        #expect(model.state == .loaded([Self.thisPhone, b, c]))
        #expect(model.isChoosing)
        #expect(model.selection == [b.id, c.id])
        // 一次說明,不逐支列。
        #expect(model.failures.isEmpty)
        #expect(model.interruption?.error.text.contains("2 authorizations weren’t cleared") == true)

        host.stopFailing()
        model.requestRevocationOfSelection()
        await model.acceptRevocation()?.value

        #expect(host.attempts == [a.id, b.id, b.id, c.id])
        #expect(model.interruption == nil)
        #expect(!model.isChoosing)
    }

    @Test("連線層回報已寫出、結果不明(逾時、送出後斷線或斷網):那一支說不確定有沒有清除,後面沒送的說沒有清除,都維持勾選", arguments: [
        HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost) as any Error & Sendable,
        HostRequestOutcomeUnknown(cause: HerdrError.deadlineExceeded), HostRequestOutcomeUnknown(cause: HostServiceError.unreachable),
        HostRequestOutcomeUnknown(cause: HostServiceError.notOnTailnet),
    ])
    func unknownOutcomeIsNotReportedAsFailed(error: any Error & Sendable) async {
        let (model, host, a, b, c) = await Self.clearingThree(failingSecondWith: error)

        #expect(host.attempts == [a.id, b.id])
        #expect(model.failures.map(\.device) == [b, c])
        #expect(model.failures.first?.error.text.hasPrefix("Not sure whether “iPhone b” was cleared") == true)
        #expect(model.failures.last?.error.text.hasPrefix("“iPhone c” wasn’t cleared") == true)
        #expect(model.selection == [b.id, c.id])
    }

    @Test("沒寫出的錯誤(撥號階段斷線或逾時)照樣說沒有清除", arguments: [
        HostServiceError.connectionLost as any Error & Sendable, HerdrError.deadlineExceeded,
    ])
    func unsentErrorsAreNotCalledUncertain(error: any Error & Sendable) async {
        let (model, _, _, b, c) = await Self.clearingThree(failingSecondWith: error)

        #expect(model.failures.isEmpty)
        #expect(model.interruption?.ids == [b.id, c.id])
    }

    @Test("只剩一支時逾時:只說不確定,不說沒有清除")
    func timeoutOnTheOnlyDevice() async {
        let a = Self.device("a")
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a], failing: [a.id: HostRequestOutcomeUnknown(cause: HerdrError.deadlineExceeded)])
        let model = PairedDevicesModel(host: host)
        await model.load()
        model.beginChoosing()
        model.toggle(a)
        model.requestRevocationOfSelection()
        await model.acceptRevocation()?.value

        #expect(model.failures.map(\.device) == [a])
        #expect(model.failures.first?.error.text.hasPrefix("Not sure whether") == true)
        #expect(model.interruption == nil)
        #expect(model.selection == [a.id])
        #expect(model.isChoosing)
    }

    @Test("逾時但主機其實已清除:連線恢復後重讀,那一支從勾選與說明拿掉")
    func reconnectingDropsDevicesTheHostAlreadyCleared() async {
        let (model, host, _, b, c) = await Self.clearingThree(failingSecondWith: HostRequestOutcomeUnknown(cause: HerdrError.deadlineExceeded))

        host.remove(b.id)
        await model.hostBecameReachable()

        #expect(model.state == .loaded([Self.thisPhone, c]))
        #expect(model.failures.map(\.device) == [c])
        #expect(model.selection == [c.id])
    }

    @Test("沒送出的裝置後來不在清單上:重讀後從說明與勾選拿掉,筆數跟著改")
    func reloadUpdatesTheUnsentExplanation() async {
        let (model, host, _, b, c) = await Self.clearingThree(failingSecondWith: HostServiceError.unreachable)

        host.remove(b.id)
        await model.hostBecameReachable()

        #expect(model.interruption == nil)
        #expect(model.failures.map(\.device) == [c])
        #expect(model.selection == [c.id])
    }

    @Test("沒有未清完的項目時,連線恢復不重讀清單")
    func reconnectingWithoutLeftoversDoesNotReload() async {
        let a = Self.device("a")
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a])
        let model = PairedDevicesModel(host: host)
        await model.load()

        host.remove(a.id)
        await model.hostBecameReachable()

        #expect(model.state == .loaded([Self.thisPhone, a]))
    }

    @Test("清除時主機回唯讀:畫面切成唯讀(寫進同一台主機共用的唯讀狀態),收起勾選")
    func readOnlyRejectionSwitchesToReadOnly() async {
        let (a, b) = (Self.device("a"), Self.device("b"))
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a, b], failing: [a.id: HostServiceError.readOnlyDevice])
        let tracker = ReadOnlyDeviceTracker()
        let model = PairedDevicesModel(host: host, readOnly: tracker)
        await model.load()
        model.beginChoosing()
        [a, b].forEach(model.toggle)
        model.requestRevocationOfSelection()
        await model.acceptRevocation()?.value

        #expect(tracker.isReadOnly)
        #expect(model.isReadOnly)
        #expect(!model.offersClearing)
        #expect(!model.isChoosing)
        #expect(host.attempts == [a.id])
        #expect(model.interruption?.error.text.contains("2 authorizations weren’t cleared") == true)
    }

    @Test("別處偵測到唯讀(共用的唯讀狀態),這裡也跟著唯讀")
    func followsSharedReadOnlyState() async {
        let tracker = ReadOnlyDeviceTracker()
        let model = PairedDevicesModel(host: FakePairedDevicesHost(devices: [Self.thisPhone, Self.iPad]), readOnly: tracker)
        await model.load()

        tracker.observe(.sendRejected)

        #expect(model.isReadOnly)
        #expect(!model.offersClearing)
    }

    @Test("權杖失效:沒有送成,後面的不再送,說沒有清除")
    func revokedTokenStopsAsNotCleared() async {
        let (model, host, a, b, c) = await Self.clearingThree(failingSecondWith: HostServiceError.deviceTokenRevoked)

        #expect(host.attempts == [a.id, b.id])
        #expect(model.failures.isEmpty)
        #expect(model.interruption?.ids == [b.id, c.id])
        #expect(model.interruption?.error.text.contains("2 authorizations weren’t cleared") == true)
        #expect(model.selection == [b.id, c.id])
    }

    /// 勾三支、清除,第二支以 `error` 失敗。
    private static func clearingThree(failingSecondWith error: any Error & Sendable) async -> (
        PairedDevicesModel, FakePairedDevicesHost, PairedDeviceRecord, PairedDeviceRecord, PairedDeviceRecord
    ) {
        let (a, b, c) = (device("a"), device("b"), device("c"))
        let host = FakePairedDevicesHost(devices: [thisPhone, a, b, c], failing: [b.id: error])
        let model = PairedDevicesModel(host: host)
        await model.load()
        model.beginChoosing()
        [a, b, c].forEach(model.toggle)
        model.requestRevocationOfSelection()
        await model.acceptRevocation()?.value
        return (model, host, a, b, c)
    }

    @Test("取消確認或關掉勾選畫面:什麼都沒送出,清單不變,下次打開重新開始")
    func cancellingClearingChangesNothing() async {
        let a = Self.device("a")
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a])
        let model = PairedDevicesModel(host: host)
        await model.load()

        model.beginChoosing()
        model.toggle(a)
        model.requestRevocationOfSelection()
        model.cancelRevocation()
        #expect(model.selection == [a.id], "取消確認後勾選還在,可以再檢查")
        model.endChoosing()

        #expect(host.revoked.isEmpty)
        #expect(model.state == .loaded([Self.thisPhone, a]))
        model.beginChoosing()
        #expect(model.selection.isEmpty)
    }

    @Test("勾選期間清單更新:已經不在的裝置不再算在勾選裡")
    func refreshDropsVanishedDevicesFromSelection() async {
        let (a, b) = (Self.device("a"), Self.device("b"))
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a, b])
        let model = PairedDevicesModel(host: host)
        await model.load()
        model.beginChoosing()
        model.toggle(a)
        model.toggle(b)

        host.remove(a.id)
        await model.load()

        #expect(model.selection == [b.id])
        model.requestRevocationOfSelection()
        #expect(model.confirmation?.devices == [b])
    }

    @Test("清除後重讀清單失敗:已清掉的照樣從清單消失,失敗的留著可重試")
    func refreshFailureAfterClearingKeepsLocalResult() async {
        let (a, b) = (Self.device("a"), Self.device("b"))
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a, b], failing: [b.id: HostServiceError.unreachable])
        let model = PairedDevicesModel(host: host)
        await model.load()
        model.beginChoosing()
        [a, b].forEach(model.toggle)
        model.requestRevocationOfSelection()
        host.failListing(with: HostServiceError.unreachable)
        await model.acceptRevocation()?.value

        #expect(model.state == .loaded([Self.thisPhone, b]))
        #expect(model.failures.map(\.device) == [b])
        #expect(model.selection == [b.id])
    }

    @Test("清除進行中的清單讀取失敗:不影響這次清除的結果,失敗的那支仍留著")
    func listingFailureWhileClearingIsIgnored() async {
        let (a, b) = (Self.device("a"), Self.device("b"))
        let host = FakePairedDevicesHost(devices: [Self.thisPhone, a, b], failing: [b.id: HostServiceError.unreachable])
        let model = PairedDevicesModel(host: host)
        await model.load()
        model.beginChoosing()
        [a, b].forEach(model.toggle)
        model.requestRevocationOfSelection()
        host.failListing(with: HostServiceError.unreachable)
        host.whileRevoking { await model.load() }
        await model.acceptRevocation()?.value

        #expect(model.state == .loaded([Self.thisPhone, b]))
        #expect(model.failures.map(\.device) == [b])
        #expect(model.selection == [b.id])
    }

    @Test("確認內容標出有沒有正在連線的裝置", arguments: [
        ([ConnectedTransport.https], true), ([], false), (nil, false),
    ] as [([ConnectedTransport]?, Bool)])
    func confirmationFlagsConnectedDevices(transports: [ConnectedTransport]?, expected: Bool) {
        let confirmation = PairedDevicesModel.Confirmation(devices: [Self.device("a"), Self.device("b", transports: transports)], origin: .selection)
        #expect(confirmation.includesConnectedDevice == expected)
    }

    @Test("排序:這支裝置、正在連線、最後連線由新到舊、從未連線與不知道;同一類維持主機給的順序")
    func sortsByConnection() async {
        let old = Self.device("old", last: .at(Date(timeIntervalSince1970: 1_000)))
        let recent = Self.device("recent", last: .at(Date(timeIntervalSince1970: 2_000)))
        let never = Self.device("never", last: .never)
        let alsoNever = Self.device("also-never", last: .never)
        let connected = Self.device("connected", transports: [.relay], last: .at(Date(timeIntervalSince1970: 500)))
        let model = PairedDevicesModel(host: FakePairedDevicesHost(devices: [never, old, alsoNever, recent, connected, Self.thisPhone]))
        await model.load()

        #expect(model.devices.map(\.id) == [Self.thisPhone.id, "connected", "recent", "old", "never", "also-never"])
    }

    @Test("主機沒提供最後連線時間時才提示更新主機服務", arguments: [
        (PairedDeviceLastConnection.unknown, true), (.never, false), (.at(.distantPast), false),
    ])
    func updateHintOnlyForOlderHosts(last: PairedDeviceLastConnection, expected: Bool) async {
        let model = PairedDevicesModel(host: FakePairedDevicesHost(devices: [Self.device("a", last: last)]))
        #expect(!model.needsUpdateForLastConnection, "還沒讀到清單不提示")
        await model.load()

        #expect(model.needsUpdateForLastConnection == expected)
        #expect(model.offersClearing, "舊主機照常可以清除")
    }

    @Test("只有這支裝置時沒有清除入口")
    func noClearingWithoutOtherDevices() async {
        let model = PairedDevicesModel(host: FakePairedDevicesHost(devices: [Self.thisPhone]))
        await model.load()

        #expect(!model.offersClearing)
    }
}

/// 主機服務的已配對裝置替身：撤銷後從列表拿掉。
private final class FakePairedDevicesHost: PairedDevicesManaging {
    private struct State {
        var devices: [PairedDeviceRecord]
        var revoked: [String] = []
        var attempts: [String] = []
        var listError: (any Error & Sendable)?
        var failing: [String: any Error & Sendable]
    }

    private let state: Mutex<State>
    private let duringRevoke = Mutex<(@Sendable () async -> Void)?>(nil)
    private let readOnly: Bool

    init(
        devices: [PairedDeviceRecord], isReadOnly: Bool = false, listError: (any Error & Sendable)? = nil,
        failing: [String: any Error & Sendable] = [:]
    ) {
        state = Mutex(State(devices: devices, listError: listError, failing: failing))
        readOnly = isReadOnly
    }

    var revoked: [String] { state.withLock { $0.revoked } }

    var attempts: [String] { state.withLock { $0.attempts } }

    func stopFailing() { state.withLock { $0.failing = [:] } }
    func failListing(with error: any Error & Sendable) { state.withLock { $0.listError = error } }
    func remove(_ id: String) { state.withLock { $0.devices.removeAll { $0.id == id } } }

    func pairedDevices() async throws -> [PairedDeviceRecord] {
        try state.withLock {
            if let error = $0.listError { throw error }
            return $0.devices
        }
    }

    func whileRevoking(_ action: @escaping @Sendable () async -> Void) { duringRevoke.withLock { $0 = action } }

    func revokePairedDevice(_ id: String) async throws {
        await duringRevoke.withLock { $0 }?()
        try state.withLock {
            $0.attempts.append(id)
            if let error = $0.failing[id] { throw error }
            $0.revoked.append(id)
            $0.devices.removeAll { $0.id == id }
        }
    }

    func isReadOnlyDevice() async throws -> Bool { readOnly }
}

/// 移除主機入口被叫了幾次。
@MainActor
final class RemovalCounter {
    var count = 0
}
