import Foundation
import Testing

/// 狀態列區的模糊交給系統頂端 scroll edge effect(#1186,DESIGN.md「可讀性」,HIG status-bars:
/// "Prefer using a scroll edge effect to place a blurred view behind the status bar")。
/// 所以 app 不關它、不自畫:各頁什麼都不寫就吃到系統預設(automatic);這裡守住「沒有人把它關掉或自己畫一條」。
@Suite("頂端 scroll edge effect 交給系統")
struct TopEdgeEffectUsageTests {
    /// 所有出貨程式碼(Features 與 app 本體)。
    static var files: [SourceFile] { SourceScan.files(.features) }

    @Test("不關閉頂端 scroll edge effect")
    func nobodyHidesTheTopEdgeEffect() {
        for file in Self.files {
            #expect(!file.contains("*scrollEdgeEffectHidden*"), "\(file.name) 不要關 scroll edge effect(#1186:狀態列模糊交給系統)")
            #expect(!file.contains("*topEdgeEffect*"), "\(file.name) 不要設定 UIScrollView.topEdgeEffect(#1186)")
        }
    }

    @Test("不自畫狀態列模糊:沒有 TopFadeView、狀態列高度量測、statusBarFrame")
    func nobodyDrawsStatusBarBlur() {
        for file in Self.files {
            #expect(!file.contains("*TopFadeView*"), "\(file.name) 不要自畫頂端淡模糊")
            #expect(!file.contains("*StatusBarHeight*"), "\(file.name) 不要自己量狀態列高度")
            #expect(!file.contains("*statusBarFrame*"), "\(file.name) 不要讀 statusBarFrame")
            #expect(!file.contains("*statusBarManager*"), "\(file.name) 不要讀 statusBarManager")
            #expect(!file.contains("*appPageTopEdge*") && !file.contains("*appScrollTopEdge*") && !file.contains("*hidesTopEdgeEffect*"),
                    "\(file.name) 用到已刪除的頂端設定修飾")
        }
    }
}
