#if os(iOS)
import Foundation
import SwiftUI
import PurrdrDesign
import Testing
import UIKit
import PurrdrAgentFeatures
import PurrdrTestSupport
@testable import PurrdrCore
@testable import PurrdrFeatures

/// 卡片一出現就占好最終高度(ADR-0014 更新 2026-12-22):列表在手指拖動時,畫面上的列顯示後才變高補償不了位移,
/// 所以載入、下載、失敗、超過上限只換內容,不改列高。每個狀態量出來的高度都要等於「還沒載入」的高度。
@Suite(.serialized)
@MainActor
struct AgentCardReservedHeightTests {
    static let width: CGFloat = 358

    static func height<V: View>(of view: V, category: DynamicTypeSize) -> CGFloat {
        let controller = UIHostingController(rootView: view.frame(width: width).environment(\.dynamicTypeSize, category).appContainer(.chat))
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    nonisolated static let version = HostFileVersion(checksum: "v1")


    struct Case: CustomStringConvertible, @unchecked Sendable {
        var name: String
        var thumbnail: AgentFileLoads.State?
        var open: AgentFileLoads.OpenState?
        var description: String { name }
    }

    nonisolated static let cases: [Case] = [
        Case(name: "載入中", thumbnail: .loading, open: nil),
        Case(name: "載入完成", thumbnail: .loaded(Data(), version: version), open: nil),
        Case(name: "超過自動載入上限", thumbnail: .overAutomaticLimit(size: 20_000_000), open: nil),
        Case(name: "太大", thumbnail: .tooLarge(size: 90_000_000), open: nil),
        Case(name: "主機上找不到", thumbnail: .missing, open: nil),
        Case(name: "不允許", thumbnail: .denied, open: nil),
        Case(name: "載入失敗", thumbnail: .failed, open: nil),
        Case(name: "下載中(有進度)", thumbnail: nil, open: .downloading(received: 1_000_000, total: 4_000_000)),
        Case(name: "下載中(不定進度)", thumbnail: nil, open: .downloading(received: 1_000_000, total: 0)),
        Case(name: "下載失敗", thumbnail: nil, open: .failed),
        Case(name: "開啟時太大", thumbnail: nil, open: .tooLarge(size: 90_000_000)),
        Case(name: "下載完成", thumbnail: nil, open: .ready(URL(fileURLWithPath: "/tmp/a.pdf"))),
    ]

    @Test("檔案卡片一列:各載入、下載狀態的高度都等於還沒載入時的高度", arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5], cases)
    func fileRowKeepsItsHeight(category: DynamicTypeSize, state: Case) {
        let file = AgentFileReference(origin: .created, path: "/work/report.pdf", byteCount: 20_000_000)
        let card = AgentFileCard(id: "c", file: file, date: nil)
        let baseline = Self.height(
            of: AgentFileRowLabel(card: card, row: AgentFileRowDisplay(file: file, thumbnail: nil, open: nil)), category: category)
        let height = Self.height(
            of: AgentFileRowLabel(card: card, row: AgentFileRowDisplay(file: file, thumbnail: state.thumbnail, open: state.open)),
            category: category)
        #expect(abs(height - baseline) < 0.5, "\(state.name):\(height) 與還沒載入的 \(baseline) 不同(字級 \(category))")
    }

    @Test("使用者送出的主機圖片:載入前就占好最終高度(單張 220pt、格子 124pt),與圖的尺寸無關", arguments: [1, 2], [DynamicTypeSize.large, .accessibility5])
    func sentImageReservesItsBox(count: Int, category: DynamicTypeSize) {
        let layout = BubbleImageLayout(count: count)
        let expected: CGFloat = count > 1 ? BubbleImageLayout.tile : BubbleImageLayout.longEdge
        #expect(layout.reservedSize == CGSize(width: expected, height: expected))
        let height = Self.height(of: HostSentImageView(path: "/tmp/purrdr-uploads/a.png", index: 0, layout: layout, open: {}), category: category)
        #expect(abs(height - expected) < 0.5, "載入中的高度 \(height) 不是最終高度 \(expected)")
    }

    /// 失敗類狀態(說明文字加按鈕)的主機圖片:高度要等於固定框,不能因說明太長或字級放大而變高(單張 220、格子 124)。
    struct FailureCase: CustomStringConvertible, @unchecked Sendable {
        var name: String
        var make: @Sendable () -> FakeHostFileFetcher
        var description: String { name }
    }

    struct SizeCombo: CustomStringConvertible, Sendable {
        var count: Int
        var category: DynamicTypeSize
        var description: String { "\(count) 張、\(category)" }
    }

    nonisolated static let sizeCombos: [SizeCombo] = [1, 2].flatMap { count in
        [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5].map { SizeCombo(count: count, category: $0) }
    }

    nonisolated static let failureCases: [FailureCase] = [
        FailureCase(name: "主機上找不到") { FakeHostFileFetcher() },
        FailureCase(name: "不允許") { FakeHostFileFetcher(files: ["/work/a.png": Data(count: 10)]) },
        FailureCase(name: "主機服務太舊") { FakeHostFileFetcher(isSupported: false) },
        FailureCase(name: "超過自動載入上限") { FakeHostFileFetcher(files: ["/work/a.png": Data(count: 8_500_000)]) },
        FailureCase(name: "太大") { FakeHostFileFetcher(files: ["/work/a.png": Data(count: 600)], maximumSize: 500) },
    ]

    @Test("使用者送出的主機圖片:失敗類狀態的高度等於固定框", arguments: sizeCombos, failureCases)
    func sentImageFailureKeepsItsBox(combo: SizeCombo, failure: FailureCase) async {
        let (count, category) = (combo.count, combo.category)
        let fetcher = failure.make()
        if failure.name == "不允許" { await fetcher.deny("/work/a.png") }
        let loads = AgentFileLoads(fetcher: fetcher)
        let scope = HostFileAccessScope(workingDirectories: ["/work"], mentionedPaths: ["/work/a.png"])
        await loads.load("/work/a.png", scope: scope)
        #expect(loads.states["/work/a.png"] != nil && loads.states["/work/a.png"] != .loading, "\(failure.name) 沒有進入失敗類狀態")
        var context = AgentImageContext()
        context.loads = loads
        context.scope = { scope }
        let layout = BubbleImageLayout(count: count)
        let expected: CGFloat = count > 1 ? BubbleImageLayout.tile : BubbleImageLayout.longEdge
        let height = Self.height(
            of: HostSentImageView(path: "/work/a.png", index: 0, layout: layout, open: {}).environment(\.agentImages, context), category: category)
        #expect(abs(height - expected) < 0.5, "\(failure.name):高度 \(height) 不是固定框 \(expected)(字級 \(category))")
    }

    @Test("檔案卡片縮圖框:各載入狀態(含還沒載入)的大小都是固定的 46×56", arguments: [DynamicTypeSize.large, .accessibility5], failureCases)
    func fileThumbnailKeepsItsFrame(category: DynamicTypeSize, failure: FailureCase) async {
        let fetcher = failure.make()
        let loads = AgentFileLoads(fetcher: fetcher)
        let scope = HostFileAccessScope(workingDirectories: ["/work"], mentionedPaths: ["/work/a.png"])
        let file = AgentFileReference(origin: .created, path: "/work/a.png", byteCount: 600)
        let card = AgentFileCard(id: "c", file: file, date: nil)
        var context = AgentImageContext()
        context.loads = loads
        context.scope = { scope }
        let baseline = Self.size(of: AgentFileThumbnailView(card: card), category: category)
        await loads.load("/work/a.png", scope: scope)
        let size = Self.size(of: AgentFileThumbnailView(card: card).environment(\.agentImages, context), category: category)
        #expect(baseline == AgentFileThumbnailView.size, "還沒載入的縮圖框不是 46×56(\(baseline))")
        #expect(size == AgentFileThumbnailView.size, "\(failure.name):縮圖框 \(size) 不是 46×56(字級 \(category))")
    }

    static func size<V: View>(of view: V, category: DynamicTypeSize) -> CGSize {
        let controller = UIHostingController(rootView: view.environment(\.dynamicTypeSize, category).appContainer(.chat))
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}
#endif
