#if os(iOS)
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 引導頁不可因為外層重建它就跟著重畫(#1616)。
///
/// 設定 tab 的 `navigationDestination` 閉包每跑一次就建一個新的 `AddHostGuideScreen`(閉包都是新的)。
/// 引導頁的內容又在裡面宣告下一頁的 `navigationDestination(isPresented:)`:內容一重畫就重登記目的地、
/// 外層的目的地閉包又跑一次,兩邊互相推著走,app 內曾 7 秒重畫一萬多次、通知開關點了沒反應。
/// 這裡量的是維持循環的那一段:外層重建時,引導頁的內容不重新求值。
/// (整個循環需要有 window scene 的 app 行程;沒有 app 宿主時,被蓋住的頁不會收到更新,
/// 所以直接停在完成頁、不往上推頁。)
@Suite(.serialized)
@MainActor
struct AddHostGuideReevaluationTests {
    @Observable final class Parent { var rebuilds = 0 }

    private final class Counter {
        var pushRowBuilds = 0
        var screens = 0
    }

    private final class Store: HostStore {
        var hosts: [HostConfiguration] = []
        func loadHosts() throws -> [HostConfiguration] { hosts }
        func save(_ host: HostConfiguration) throws { hosts.append(host) }
        func delete(_ id: UUID) throws {}
    }

    /// 扮演設定 tab:`rebuilds` 一變就用全新的閉包重建引導。
    private struct ParentView: View {
        let parent: Parent
        let screen: (Int) -> AddHostGuideScreen

        var body: some View {
            screen(parent.rebuilds)
        }
    }

    @Test("完成頁停著時,外層重建引導不會讓頁面內容重新求值", arguments: [
        UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
    ])
    func rebuildingTheScreenDoesNotReevaluateThePage(category: UIContentSizeCategory) async throws {
        let model = try await Self.finishedModel()
        let parent = Parent()
        let finishedPage = model.pages.count - 1
        let counter = Counter()
        let push = PushModel(service: nil, hostID: "h", installer: nil, muted: { [] })
        let windowType: UIView.Type = UIWindow.self
        let window = try #require(windowType.init(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) as? UIWindow)
        window.traitOverrides.preferredContentSizeCategory = category
        window.rootViewController = UIHostingController(rootView: ParentView(parent: parent, screen: { round in
            counter.screens += 1
            // 只有完成頁會向 `hostPush` 要通知列:呼叫次數就是完成頁內容的求值次數。
            var screen = AddHostGuideScreen(make: { model }, onSaved: { _ in }, hostPush: { id in
                // 閉包抓著每次重建都不同的值:SwiftUI 會比閉包抓的內容,抓的東西一樣就當成沒變。
                // app 裡抓的是設定 tab 整個 view(含比不出來的 binding)。
                _ = round
                counter.pushRowBuilds += 1
                return HostPush(
                    host: .host(id), name: "studio-mac", icon: .default, support: .supported,
                    installsViaHostService: false, model: push)
            })
            screen.firstPage = finishedPage
            return screen
        }))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        #expect(await pollUntil { counter.pushRowBuilds > 0 }, "完成頁沒有畫出通知列")
        try await Self.settle(counter)

        func rebuild(_ round: Int) async throws {
            let screensBefore = counter.screens
            parent.rebuilds = round
            #expect(await pollUntil { counter.screens > screensBefore }, "外層沒有重建引導,這條測試量不到東西")
            try await Self.settle(counter)
        }
        // 暖身一次不算:SwiftUI 對每個型別的第一次比較可能還沒準備好比較方式,一律當成改了。
        try await rebuild(1)
        let pageBefore = counter.pushRowBuilds
        for round in 2...4 {
            try await rebuild(round)
        }

        #expect(counter.pushRowBuilds == pageBefore, "外層重建 3 次,完成頁跟著重新求值")
    }

    /// 連續幾次讓出主執行緒後通知列的求值次數都沒再變。
    private static func settle(_ counter: Counter) async throws {
        var last = -1
        var quiet = 0
        #expect(await pollUntil(interval: .milliseconds(100)) {
            quiet = counter.pushRowBuilds == last ? quiet + 1 : 0
            last = counter.pushRowBuilds
            return quiet >= 5
        }, "完成頁的重新求值沒有收斂")
    }

    private static func finishedModel() async throws -> AddHostGuideModel {
        let host = FakeHost()
        let herdr = HerdrInstallation()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await host.expect(HerdrCommand.version(herdr), reply: FakeReply(stdout: Data("herdr 0.9.5\n".utf8)))
        await host.expect(HerdrCommand.bridge(herdr), reply: .recorded("ping.ndjson"))
        await host.expect(HerdrCommand.bridge(herdr), reply: .recorded("session.snapshot.ndjson"))
        await host.expect(HerdrCommand.bridge(herdr), reply: .recorded("integration.list.ndjson"))
        let makeChannel: @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel = { _, _, _ in host }
        let tokens = InMemoryDeviceTokenStore()
        let service = HostServiceAccess(
            tokens: tokens, pairing: HostServicePairing(), deviceName: "iPhone",
            makeConnection: { address, source in HTTPSHostConnection(address: address, deviceToken: { try await source.token() }) },
            gate: OpenDialGate())
        let credentials = HostCredentials()
        let environment = RevocationEnvironment(
            makeChannel: makeChannel, credentials: credentials, hostService: service, pushService: nil,
            trafficMeter: { nil }, diagnostics: .system(category: "hosts"))
        let module = ConnectionCredentials.assemble(
            store: tokens, adapters: .standard(environment: environment),
            executor: TaskRetirementExecutor(sleep: Sleeping.task), policy: .standard)
        let model = AddHostGuideModel(
            store: Store(),
            dependencies: HostConnectionDependencies(
                credentialLifecycle: module, hostService: service.gated(by: module), sshCredentials: credentials,
                makeChannel: makeChannel, leftoverClearers: HostLeftoverClearers.production, flowSleep: Sleeping.task),
            isSignedIn: { true })
        model.choose(.macOS)
        model.choose(.ssh)
        model.choose(.tailscale)
        model.advance()
        model.address = "studio-mac"
        model.username = "ray"
        model.advance()
        await model.testConnection()
        _ = try #require(model.save())
        #expect(model.step == .finished)
        return model
    }
}
#endif
