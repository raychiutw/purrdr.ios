import Foundation
@testable import PurrdrFeatures
import Testing

/// 引導頁不跟著外層重建重新求值的結構守門(#1616)。行為測試在 `tests/PurrdrIOSTests`(CI 不跑),這裡 CI 會跑。
///
/// SwiftUI 比新舊值的欄位比對表還沒建好時整塊比位元組,所以外層與引導頁之間的 `AddHostGuidePage`
/// 只能放逐位元穩定的東西:參照與 `Int`,沒有填充位元組。
@MainActor
@Suite("新增主機引導:頁面隔層守門")
struct AddHostGuidePageGuardTests {
    private static func model() -> AddHostGuideModel {
        AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
    }

    private static func actions() -> AddHostGuideActions {
        AddHostGuideActions(onSaved: { _ in }, onAdded: { _ in }, hostPush: { _ in nil }, onPair: { _ in })
    }

    @Test("AddHostGuidePage 只放參照與 Int,沒有填充位元組")
    func pageHoldsOnlyReferencesAndIntegers() {
        let page = AddHostGuidePage(model: Self.model(), page: 0, actions: Self.actions())
        let children = Array(Mirror(reflecting: page).children)
        for child in children {
            let type = Swift.type(of: child.value)
            #expect(type is AnyClass || type == Int.self, "\(child.label ?? "?"):\(type) 不是參照也不是 Int")
        }
        #expect(MemoryLayout<AddHostGuidePage>.size == children.count * MemoryLayout<Int>.size, "有填充位元組或不是單一字組的屬性")
    }

    @Test("AddHostGuideView 沒有函式型別的屬性(回呼放在 AddHostGuideActions)")
    func viewHasNoFunctionProperties() {
        let view = AddHostGuideView(model: Self.model(), actions: Self.actions())
        for child in Mirror(reflecting: view).children {
            let type = String(describing: Swift.type(of: child.value))
            #expect(!type.contains("->"), "\(child.label ?? "?") 是函式型別:\(type)")
        }
    }

    @Test("畫面只經 AddHostGuidePage 建立 AddHostGuideView")
    func viewIsBuiltOnlyByThePage() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "src")
        var constructions: [String] = []
        let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") where line.contains("AddHostGuideView(") {
                if !line.drop(while: { $0 == " " }).hasPrefix("//") { constructions.append(url.lastPathComponent) }
            }
        }
        #expect(constructions == ["AddHostGuideView.swift"], "只能在 AddHostGuidePage.body 建立一次:\(constructions)")
    }
}
