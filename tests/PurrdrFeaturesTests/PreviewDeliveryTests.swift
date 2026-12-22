import Foundation
import Testing
@testable import PurrdrFeatures

/// 載入完才開預覽的呼叫點(Agent 訊息、檔案卡片、使用者檔案卡片)共用的交付規則:有對話呈現者就只交給它,不寫 cell 的本地狀態。
@MainActor
struct PreviewDeliveryTests {
    private let file = URL(fileURLWithPath: "/tmp/report.pdf")

    private func presenter(_ record: @escaping @MainActor (URL) -> Void) -> ConversationPresenter {
        ConversationPresenter(previewFile: record, viewImage: { _ in }, showSheet: { _ in }, open: { _ in })
    }

    @Test("有對話呈現者:只交給呈現者,不用本地狀態")
    func presenterWins() {
        var presented: [URL] = []
        var local: [URL] = []
        PreviewDelivery.deliver(file, via: presenter { presented.append($0) }, fallback: { local.append($0) })
        #expect(presented == [file])
        #expect(local.isEmpty)
    }

    @Test("沒有對話呈現者(其他畫面):才用本地狀態")
    func fallbackWithoutPresenter() {
        var local: [URL] = []
        PreviewDelivery.deliver(file, via: nil, fallback: { local.append($0) })
        #expect(local == [file])
    }

    @Test("守門:載入完才開預覽的檔案(用 loads.open 且有本地 previewFile)一律經 PreviewDelivery,不直接寫 cell 的 @State")
    func callSitesGoThroughPreviewDelivery() throws {
        let folder = SourceScan.Target.features.folder
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
        var offenders: [String] = []
        var checked = 0
        for name in names {
            let text = try String(contentsOf: folder.appending(path: name), encoding: .utf8)
            guard text.contains("loads.open("), text.contains("previewFile") else { continue }
            checked += 1
            if text.contains("previewFile = file") || !text.contains("PreviewDelivery.deliver") { offenders.append(name) }
        }
        #expect(checked >= 3, "掃到的呼叫點太少(\(checked)),守門可能失效")
        #expect(offenders.isEmpty, "直接寫本地 previewFile、沒經 PreviewDelivery:\(offenders)")
    }
}
