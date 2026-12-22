#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures

/// 卡片一出現就占好最終高度(ADR-0014 更新 2026-12-22):列表在手指拖動時,畫面上的列顯示後才變高補償不了位移,
/// 所以載入、下載、失敗、超過上限只換內容,不改列高。每個狀態量出來的高度都要等於「還沒載入」的高度。
@Suite(.serialized)
@MainActor
struct AgentCardReservedHeightTests {
    static let width: CGFloat = 358

    static func height<V: View>(of view: V, category: DynamicTypeSize) -> CGFloat {
        let controller = UIHostingController(rootView: view.frame(width: width).environment(\.dynamicTypeSize, category))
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
}
#endif
