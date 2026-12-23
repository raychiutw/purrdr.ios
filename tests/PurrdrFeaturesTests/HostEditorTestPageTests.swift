import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

/// HTTPS 掃碼後的等待頁(#1632):掃到就開始連線並開獨立一頁,離開就停止、欄位留著,核准後自動離開。
@MainActor
@Suite("連線方式表單:HTTPS 的等待頁")
struct HostEditorTestPageTests {
    typealias Base = HTTPSConnectionAdditionTests
    static let link = "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net%3A8443&code=K7QM-2XPA"

    let host = Base().host

    func scanned(statuses: [String]) async throws -> (Base.Rig, ConnectionAddition, HostEditorModel, Task<Void, Never>) {
        let rig = try await Base.Rig(host: host, statuses: statuses)
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let form = try #require(addition.httpsForm)
        #expect(form.applyScannedCode(Self.link))
        #expect(!form.showsTestPage, "掃描畫面還沒收起就推頁會卡住")
        let testing = Task { await form.scannerClosed() }
        await pollWhile(interval: .milliseconds(5)) { !form.phase.isAwaitingApproval }
        return (rig, addition, form, testing)
    }

    @Test("掃到配對碼、掃描畫面收起後自動連線,驗證碼在獨立一頁")
    func scanningOpensThePage() async throws {
        let (rig, addition, form, testing) = try await scanned(statuses: [HostConnectionFlowApprovalTests.pending])
        #expect(form.showsTestPage)
        #expect(form.phase == .awaitingApproval(code: "482913"))
        addition.cancel()
        await rig.gate.open()
        await testing.value
    }

    @Test("沒掃到東西就關掉掃描:不連線、不開頁")
    func closingTheScannerWithoutACode() async throws {
        let rig = try await Base.Rig(host: host, statuses: [Base.approved])
        let form = try #require(rig.model.connectionAdditions.begin(.https, on: host)?.httpsForm)
        Base.fill(form)
        await form.scannerClosed()
        #expect(!form.showsTestPage)
        #expect(form.phase == .editing)
    }

    @Test("離開等待頁:停止等待、回到表單、欄位都在,再掃一次可以接著配對並完成")
    func leavingKeepsTheFieldsAndAllowsScanningAgain() async throws {
        let (rig, addition, form, first) = try await scanned(statuses: [Base.approved])
        form.leaveTestPage()
        #expect(!form.showsTestPage)
        #expect(form.phase == .editing)
        #expect(form.address == "studio.tail1234.ts.net")
        #expect(form.port == "8443")
        #expect(form.pairingCode == "K7QM-2XPA")
        #expect(addition.phase == .settingUp)
        await rig.gate.open()
        await first.value
        #expect(form.phase == .editing, "離開後舊的等待結果不能再改畫面")

        #expect(form.applyScannedCode(Self.link))
        await form.scannerClosed()
        guard case .connected = form.phase else { Issue.record("沒有連上:\(form.phase)"); return }
        #expect(!form.showsTestPage, "核准後要自動離開等待頁")
        #expect(addition.save() != nil)
    }

    @Test("被拒絕:留在這一頁說明,要重新掃描;離開後表單仍看得到原因,再掃同一個碼會重新配對")
    func deniedStaysOnThePage() async throws {
        let (rig, _, form, testing) = try await scanned(statuses: [#"{"status":"denied"}"#])
        await rig.gate.open()
        await testing.value
        #expect(form.showsTestPage)
        #expect(form.failureNeedsNewCode)
        guard case .failed = form.phase else { Issue.record("沒有失敗:\(form.phase)"); return }
        form.leaveTestPage()
        #expect(!form.showsTestPage)
        guard case .failed = form.phase else { Issue.record("離開後看不到原因:\(form.phase)"); return }
        let pairs = rig.http.pairCount
        await form.test()
        #expect(rig.http.pairCount == pairs + 1, "被拒絕的權杖不能再用")
    }

    @Test("連不上:留在這一頁說明,可以直接再試一次")
    func unreachableCanRetry() async throws {
        let rig = try await Base.Rig(host: host, statuses: [Base.approved])
        let form = try #require(rig.model.connectionAdditions.begin(.https, on: host)?.httpsForm)
        rig.http.failsToConnect = true
        Base.fill(form)
        await form.test()
        #expect(form.showsTestPage)
        #expect(!form.failureNeedsNewCode)
    }

    @Test("SSH 的測試照舊在表單裡,不開等待頁")
    func sshStaysInTheForm() async throws {
        let rig = try await Base.Rig(host: host, statuses: [Base.approved])
        let form = try #require(rig.model.connectionAdditions.begin(.tailscaleSSH, on: host)?.sshForm)
        form.address = "studio-mac"
        form.username = "ray"
        await form.test()
        #expect(!form.showsTestPage)
    }

    func untrustedForm() async throws -> (HostEditorModel, PresentingHTTP) {
        let http = PresentingHTTP(.untrusted(HostConnectionFlowTLSConfirmTests.presented))
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let access = HostServiceAccess.ungated(pairing: HostServicePairing(http: http), deviceName: "iPhone") { _, _ in service.connection() }
        let form = HostEditorModel(store: MemoryHostStore(), hostService: access, makeChannel: ChannelFactory().make)
        form.connectionMethod = .https
        form.name = "Studio"
        form.address = "203.0.113.5"
        form.port = "47821"
        form.pairingCode = "K7QM-2XPA"
        await form.test()
        return (form, http)
    }

    @Test("要確認 TLS 指紋:停在驗證碼那一頁確認,不收頁再彈另一個畫面;確認後連上才離開")
    func tlsConfirmationStaysOnThePage() async throws {
        let (form, http) = try await untrustedForm()
        #expect(form.phase == .confirmTLSFingerprint(HostConnectionFlowTLSConfirmTests.presented))
        #expect(form.showsTestPage)
        #expect(http.pairPins.isEmpty, "確認前不能送配對碼")
        await form.trustPresentedTLSFingerprint()
        guard case .connected = form.phase else { Issue.record("沒有連上:\(form.phase)"); return }
        #expect(!form.showsTestPage)
        #expect(http.pairPins == [HostConnectionFlowTLSConfirmTests.presented])
        #expect(form.save()?.hostService?.tlsPin == HostConnectionFlowTLSConfirmTests.presented)
    }

    @Test("在指紋確認時離開那一頁:回到表單,不配對")
    func leavingTheTLSConfirmation() async throws {
        let (form, http) = try await untrustedForm()
        form.leaveTestPage()
        #expect(!form.showsTestPage)
        #expect(form.phase == .editing)
        #expect(http.pairPins.isEmpty)
    }

}
