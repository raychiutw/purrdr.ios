import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導進行中收到外部連結(F10、#1163、ADR-0029 第三節):已填資料時先問是否放棄,不無聲取代。
@MainActor
@Suite("新增主機引導進行中的外部連結")
struct SettingsFlowGuideLinkTests {
    static let link = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net&code=K7QM-2XPA")!

    static func guide() -> AddHostGuideModel {
        AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
    }

    @Test("沒填任何東西的引導沒有進度;選了電腦種類或填了位址就有")
    func progress() {
        let model = Self.guide()
        #expect(!model.hasProgress)
        model.choose(.macOS)
        model.choose(.https)
        model.advance()
        #expect(model.hasProgress)
        let typed = Self.guide()
        typed.address = "studio.local"
        #expect(typed.hasProgress)
    }

    @Test("引導有進度時,外部連結不取代路徑,留待使用者確認;確認後才換")
    func confirmReplaces() {
        let flow = SettingsFlow()
        let model = Self.guide()
        model.pairAddress = "studio.tail1234.ts.net"
        flow.path = [.addHost]
        flow.activeGuide = model

        flow.openExternalImport([.importGuide(Self.link)])

        #expect(flow.path == [.addHost])
        #expect(flow.pendingExternalEntry == [.importGuide(Self.link)])
        flow.acceptExternalEntry()
        #expect(flow.path == [.importGuide(Self.link)])
        #expect(flow.pendingExternalEntry == nil)
    }

    @Test("選繼續目前引導:路徑不變、連結丟掉")
    func keepKeepsGuide() {
        let flow = SettingsFlow()
        let model = Self.guide()
        model.pairAddress = "studio.tail1234.ts.net"
        flow.path = [.addHost]
        flow.activeGuide = model

        flow.openExternalImport([.importGuide(Self.link)])
        flow.keepGuideAgainstExternalEntry()

        #expect(flow.path == [.addHost])
        #expect(flow.pendingExternalEntry == nil)
    }

    @Test("引導沒有進度或不在引導頁時,照原行為直接換路徑")
    func replacesWithoutProgress() {
        let flow = SettingsFlow()
        flow.path = [.addHost]
        flow.activeGuide = Self.guide()
        flow.openExternalImport([.importGuide(Self.link)])
        #expect(flow.path == [.importGuide(Self.link)])

        let other = SettingsFlow()
        let model = Self.guide()
        model.pairAddress = "x"
        other.path = [.account]
        other.activeGuide = model
        other.openExternalImport([.importGuide(Self.link)])
        #expect(other.path == [.importGuide(Self.link)])
    }
}
