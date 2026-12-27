#if os(iOS)
import PurrdrCore
import SwiftUI
import Testing
import UIKit

@testable import PurrdrFeatures

/// 新增聊天的勾選列與資料夾列(#1555):輔助使用字級完整換行、不截斷;一般字級維持行數上限,列高不被長文字撐開。
/// 量真的視圖高度:以同一段文字不限行數時需要的高度為準。
@Suite(.serialized)
@MainActor
struct NewChatRowLabelTests {
    private static let width: CGFloat = 280
    private static let summary = "Tidy the monthly budget notes, split them by category, and list everything that still needs a receipt before Friday"
    private static let path = "/Users/demo/projects/2026/clients/garden-center/website/landing-page-experiments"

    private static func height(of view: some View, _ size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: view.dynamicTypeSize(size))
        return host.sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }

    private static func row(titleLines: Int) -> NewChatRowLabel {
        NewChatRowLabel(title: Text(verbatim: summary), titleLines: titleLines, detail: .init(text: path, font: .footnote))
    }

    private static var unlimitedRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: summary)
            Text(verbatim: path).font(.footnote)
        }
    }

    @Test("輔助使用字級:標題與說明都完整換行", arguments: [DynamicTypeSize.accessibility1, .accessibility5], [1, 2])
    func accessibilitySizesShowAllText(size: DynamicTypeSize, titleLines: Int) {
        let height = Self.height(of: Self.row(titleLines: titleLines), size)
        let full = Self.height(of: Self.unlimitedRow, size)
        #expect(abs(height - full) < 0.5, "文字被截斷:列高 \(height),完整需要 \(full)")
    }

    @Test("一般字級:維持行數上限,說明只有一行", arguments: [DynamicTypeSize.large, .xxxLarge], [1, 2])
    func regularSizesKeepLineLimits(size: DynamicTypeSize, titleLines: Int) {
        let limited = VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: Self.summary).lineLimit(titleLines)
            Text(verbatim: Self.path).font(.footnote).lineLimit(1)
        }
        #expect(abs(Self.height(of: Self.row(titleLines: titleLines), size) - Self.height(of: limited, size)) < 0.5)
    }

    @Test("資料夾列:輔助使用字級的長名稱完整換行;一般字級最多兩行")
    func folderNames() {
        let long = "website-landing-page-experiments-for-the-garden-center-spring-campaign-with-archived-drafts"
        let longer = long + "-" + long
        func height(_ name: String, _ size: DynamicTypeSize) -> CGFloat {
            Self.height(of: FolderEntryLabel(entry: FolderEntry(name: name, kind: .folder, size: 0)), size)
        }
        #expect(height(longer, .accessibility5) > height(long, .accessibility5) + 1, "輔助使用字級的名稱被截斷")
        #expect(abs(height(longer, .large) - height(long, .large)) < 0.5, "一般字級的名稱超過兩行")
    }
}
#endif
