import Foundation
import Testing

/// 停用的填色主要按鈕(#726):深色模式下強制的字色與填色不會跟著停用變淡,會變成看不見的一塊黑。
/// 原始碼守門,prior art:`ProminentFillUsageTests`。
@Suite("停用的填色主要按鈕")
struct DisabledProminentButtonTests {
    private static func source(_ name: String) throws -> String {
        let folder = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "src/PurrdrFeatures")
        return try String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    @Test("填色主要按鈕的樣式停用時不套強制字色與填色(交給系統停用外觀)")
    func modifierFallsBackToSystemWhenDisabled() throws {
        let style = try Self.source("FilledProminentButtonStyle.swift")
        #expect(style.contains("@Environment(\\.isEnabled)"), "FilledProminentModifier 要讀 isEnabled,停用時不套 .foregroundStyle(.onProminentFill)")
        #expect(style.contains("if !isEnabled"))
    }

    @Test("新增主機引導連線中的底部面板不放停用的主要按鈕")
    func connectingPanelHasNoDisabledPrimary() throws {
        let guide = try Self.source("AddHostGuideView.swift")
        #expect(!guide.contains("enabled: false"), "連線中不要放停用的主要按鈕(空的長條);只放可以按的取消")
        #expect(!guide.contains("guide.connecting\""), "guide.connecting 停用按鈕已拿掉")
        #expect(guide.contains("guide.connectingCancel"))
    }

    /// `FilledProminentModifier` 停用分支的原始碼(`if !isEnabled {` 到 `} else if isGlass {`)。
    private static func disabledBranch() throws -> String {
        let style = try source("FilledProminentButtonStyle.swift")
        let start = try #require(style.range(of: "if !isEnabled {"))
        let end = try #require(style.range(of: "} else if isGlass {", range: start.upperBound..<style.endIndex))
        return String(style[start.upperBound..<end.lowerBound])
    }

    @Test("停用時不退回系統 prominent 停用外觀(深色模式在玻璃上是黑底看不見,#812)", .timeLimit(.minutes(1)))
    func disabledBranchDoesNotUseSystemProminent() throws {
        let branch = try Self.disabledBranch()
        #expect(!branch.contains(".borderedProminent"), "停用分支:\(branch)")
        #expect(!branch.contains(".glassProminent"), "停用分支:\(branch)")
        #expect(branch.contains("DisabledProminentButtonStyle()"), "停用要用自畫的中性樣式:\(branch)")
    }

    @Test("中性停用樣式:次要文字色加淡填色,形狀跟 buttonBorderShape", .timeLimit(.minutes(1)))
    func neutralStyleUsesReadableTextAndFill() throws {
        let style = try Self.source("FilledProminentButtonStyle.swift")
        #expect(style.contains("struct DisabledProminentButtonStyle: ButtonStyle"))
        #expect(style.contains(".foregroundStyle(.secondaryText)"), "停用字色用已驗對比的次要文字色")
        #expect(style.contains("DisabledProminentFill"), "填色取自有對比測試的常數")
        #expect(style.contains("@Environment(\\.buttonBorderShape)"), "形狀要跟呼叫端的 buttonBorderShape(膠囊、圓)")
    }

    @Test("停用的玻璃按鈕(Use What I Typed)用同一組中性停用外觀", .timeLimit(.minutes(1)))
    func disabledGlassButtonUsesNeutralStyle() throws {
        let guide = try Self.source("AddHostGuideView.swift")
        let label = try #require(guide.range(of: "Text(\"Use What I Typed\")"))
        let tail = String(guide[label.upperBound...].prefix(400))
        #expect(tail.contains(".glassOrNeutralDisabledButtonStyle()"), "停用時不用系統 .glass 的停用外觀")
        #expect(!tail.contains(".buttonStyle(.glass)"))
        let style = try Self.source("FilledProminentButtonStyle.swift")
        #expect(style.contains("func glassOrNeutralDisabledButtonStyle()"))
    }

    @Test("新增主機引導:輸入欄位聚焦(鍵盤升起)時收起底部面板,不蓋住欄位也不和「完成」重疊", .timeLimit(.minutes(1)))
    func guideHidesBottomPanelWhileEditing() throws {
        let guide = try Self.source("AddHostGuideView.swift")
        #expect(guide.contains("AddHostGuideModel.showsBottomPanel(editing: focus)"), "底部面板的顯示規則取自 model")
        #expect(guide.contains(".safeAreaInset(edge: .bottom) { bottomPanel }"))
        let keyboardAdvance = try #require(guide.range(of: "private var keyboardAdvance"))
        let body = String(guide[keyboardAdvance.upperBound...].prefix(700))
        #expect(body.contains("guide.next"), "面板收起後,鍵盤上方要有往下一步的「Next」(識別碼沿用 guide.next,UI 測試才點得到)")
    }
}
