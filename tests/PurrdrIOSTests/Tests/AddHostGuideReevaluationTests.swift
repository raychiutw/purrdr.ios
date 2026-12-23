#if os(iOS)
import PurrdrCore
import PurrdrDesign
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
        /// 外層這一輪的更新套用完了(`onChange` 回報的重建次數)。
        var applied = 0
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
        let applied: (Int) -> Void

        var body: some View {
            screen(parent.rebuilds)
                .onChange(of: parent.rebuilds) { _, rebuilds in applied(rebuilds) }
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
        }, applied: { counter.applied = $0 }).appAppearance())
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        // 通知列畫出來、完成頁自己的非同步讀取(通知開關)也回來了,之後的求值只會來自重建。
        #expect(await pollUntil { counter.pushRowBuilds > 0 && model.notificationOffer != nil }, "完成頁沒有畫出通知列")

        /// 換一次閉包,等到 SwiftUI 回報這一輪更新已套用,再把版面排完。
        func rebuild(_ round: Int) async {
            parent.rebuilds = round
            #expect(await pollUntil { counter.applied == round }, "外層的更新沒有套用,這條測試量不到東西")
            window.layoutIfNeeded()
        }
        // SwiftUI 在背景準備各型別的比較方式,還沒備好前一律當成改了,頭幾次重建不算。
        // 要等到的是:出現一次「外層重建了引導、完成頁沒有重新求值」。閉包直接放進頁面屬性時永遠等不到。
        var round = 0
        let settled = await pollUntil(interval: .milliseconds(50)) {
            round += 1
            let pageBefore = counter.pushRowBuilds
            let screensBefore = counter.screens
            await rebuild(round)
            return counter.screens > screensBefore && counter.pushRowBuilds == pageBefore
        }

        #expect(settled, "外層重建引導,完成頁跟著重新求值")
    }

    /// 走 HTTPS 路徑到完成頁:配對與連線是 UI 測試用的替身,不連網路。
    private static func finishedModel() async throws -> AddHostGuideModel {
        let base = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")]).connection()
        let service = HostServiceAccess.uiTesting(base: base)
        let credentials = HostCredentials()
        let environment = RevocationEnvironment(
            makeChannel: { _, _, _ in InertHostChannel() }, credentials: credentials, hostService: service, pushService: nil,
            trafficMeter: { nil }, diagnostics: .system(category: "hosts"))
        let module = ConnectionCredentials.assemble(
            store: service.tokens, adapters: .standard(environment: environment),
            executor: TaskRetirementExecutor(sleep: Sleeping.task), policy: .standard)
        let model = AddHostGuideModel(
            store: Store(),
            dependencies: HostConnectionDependencies(
                credentialLifecycle: module, hostService: service.gated(by: module), sshCredentials: credentials,
                makeChannel: { _, _, _ in InertHostChannel() }, leftoverClearers: HostLeftoverClearers.production,
                flowSleep: Sleeping.task),
            isSignedIn: { true })
        model.choose(.macOS)
        model.choose(.https)
        model.advance()
        model.advance()
        model.pairAddress = "studio.tail1234.ts.net"
        model.pairingCode = "K7QM-2XPA"
        model.advance()
        await model.testConnection()
        _ = try #require(model.save(), "沒有存到主機:\(model.phase)")
        #expect(model.step == .finished)
        return model
    }
}
#endif
