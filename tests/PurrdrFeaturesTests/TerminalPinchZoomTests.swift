import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 捏合縮放:過程只縮放畫面，放開才設定一次字級。
@MainActor
@Suite("終端機捏合縮放")
struct TerminalPinchZoomTests {
    static func paneModel(store: InMemoryTerminalFontSizeStore = InMemoryTerminalFontSizeStore()) -> PaneTerminalModel {
        PaneTerminalModel(client: PaneTerminalClient(channel: FakeHost()), paneID: "w1:p1", title: "Pane",
                          fontSizeStore: store, calloutFontSize: { 16 })
    }

    @Test("捏合進行中字級不變、不寫偏好，只回報視覺倍率")
    func fontSizeUnchangedWhilePinching() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.paneModel(store: store)
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        let visualScale = zoom.update(scale: 1.5)

        #expect(model.fontSize == 16)
        #expect(store.load() == nil)
        #expect(visualScale == 1.5)
    }

    @Test("結束時字級是起始字級乘倍率取整，並寫入偏好")
    func commitsRoundedSizeOnEnd() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.paneModel(store: store)
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        _ = zoom.update(scale: 1.26)
        zoom.end(scale: 1.26)

        #expect(model.fontSize == 20)
        #expect(store.load() == 20)
    }

    @Test("結束的字級夾在範圍內，視覺倍率也不超出範圍")
    func clampsToRange() {
        let model = Self.paneModel()
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        #expect(zoom.update(scale: 10) == TerminalFontSize.range.upperBound / 16)
        zoom.end(scale: 10)
        #expect(model.fontSize == TerminalFontSize.range.upperBound)

        zoom.begin()
        zoom.end(scale: 0.01)
        #expect(model.fontSize == TerminalFontSize.range.lowerBound)
    }

    @Test("取消的捏合不改字級；沒有開始就結束也不改")
    func cancelAndUnstartedDoNothing() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.paneModel(store: store)
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        zoom.cancel()
        zoom.end(scale: 2)
        #expect(model.fontSize == 16)
        #expect(store.load() == nil)
        #expect(zoom.update(scale: 2) == 1)
    }

    @Test("登入 Shell 行為一致，且與 Pane 終端機共用偏好")
    func loginShellBehavesTheSame() {
        let store = InMemoryTerminalFontSizeStore()
        let shell = LoginShellModel(channel: FakeHost(), title: "Studio Mac", fontSizeStore: store)
        let zoom = TerminalPinchZoom(model: shell)

        zoom.begin()
        _ = zoom.update(scale: 1.5)
        #expect(shell.fontSize == 16)
        zoom.end(scale: 1.5)

        #expect(shell.fontSize == 24)
        #expect(store.load() == 24)
        #expect(Self.paneModel(store: store).fontSize == 24)
    }
}
