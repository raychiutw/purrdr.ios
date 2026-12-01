import Foundation
import SwiftMath

/// 數學式排版前的檢查(#770):SwiftMath 認不得的式子回傳原因,畫面改顯示原始碼。
enum MathTypesetting {
    /// 排版失敗的原因;可以排版回傳 nil。
    static func failureReason(for latex: String) -> String? {
        var parseError: NSError?
        let mathList = MTMathListBuilder.build(fromString: latex, error: &parseError)
        if let parseError { return parseError.localizedDescription }
        return mathList == nil ? String(localized: "Empty formula") : nil
    }

    /// 排版失敗時顯示的原始碼(帶回原本的分隔符號)。
    static func source(latex: String, display: Bool) -> String {
        display ? "$$\(latex)$$" : "$\(latex)$"
    }
}
