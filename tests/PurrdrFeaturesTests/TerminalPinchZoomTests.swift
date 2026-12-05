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
                          fontSizeStore: store, systemFontSize: { 14 })
    }

    @Test("捏合進行中字級不變、不寫偏好，只回報視覺倍率")
    func fontSizeUnchangedWhilePinching() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.paneModel(store: store)
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        let visualScale = zoom.update(scale: 1.5)

        #expect(model.fontSize == 14)
        #expect(store.load() == nil)
        #expect(visualScale == 1.5)
    }

    @Test("結束時字級是起始字級乘倍率取整，並寫入偏好")
    func commitsRoundedSizeOnEnd() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.paneModel(store: store)
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        _ = zoom.update(scale: 1.5)
        zoom.end(scale: 1.5)

        #expect(model.fontSize == 21)
        #expect(store.load() == 21)
    }

    @Test("結束的字級夾在範圍內，視覺倍率也不超出範圍")
    func clampsToRange() {
        let model = Self.paneModel()
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        #expect(zoom.update(scale: 10) == TerminalFontSize.range.upperBound / 14)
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
        #expect(model.fontSize == 14)
        #expect(store.load() == nil)
        #expect(zoom.update(scale: 2) == 1)
    }

    @Test("字級每次從 store 讀:別處改了偏好,這個 model 立刻跟上")
    func fontSizeFollowsStore() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.paneModel(store: store)
        #expect(model.fontSize == 14)

        store.save(22)

        #expect(model.fontSize == 22)
    }

    @Test("捏合結束的目標字級等於起始字級:不寫偏好")
    func unchangedTargetDoesNotWritePreference() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.paneModel(store: store)
        let zoom = TerminalPinchZoom(model: model)

        zoom.begin()
        zoom.end(scale: 1.02)

        #expect(store.load() == nil)
        #expect(model.fontSize == 14)
    }

    @Test("登入 Shell 行為一致，且與 Pane 終端機共用偏好")
    func loginShellBehavesTheSame() {
        let store = InMemoryTerminalFontSizeStore()
        let shell = LoginShellModel(channel: FakeHost(), title: "Studio Mac", fontSizeStore: store, systemFontSize: { 14 })
        let zoom = TerminalPinchZoom(model: shell)

        zoom.begin()
        _ = zoom.update(scale: 1.5)
        #expect(shell.fontSize == 14)
        zoom.end(scale: 1.5)

        #expect(shell.fontSize == 21)
        #expect(store.load() == 21)
        #expect(Self.paneModel(store: store).fontSize == 21)
    }
}

/// 捏合 transform 的原始碼守門:套在終端機視圖本身,不碰 SwiftUI 管理 frame 的容器;過程中裁切。
@Suite("終端機捏合 view 守門")
struct TerminalPinchViewSourceTests {
    @Test("pinch 的 transform 設在手勢的 view,不設在 superview 容器")
    func transformIsAppliedToGestureView() throws {
        let file = try SourceScan.file("PaneTerminalView.swift")
        let pinch = try #require(file.declaration("func", "pinch"))

        #expect(!pinch.contains("superview"), "不要把 transform 套在 SwiftUI 管理 frame 的容器")
        #expect(pinch.contains("layer.transform"))
        #expect(pinch.contains("clipsToBounds"), "捏合期間要裁切")
    }
}
