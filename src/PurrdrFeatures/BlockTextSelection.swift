#if canImport(UIKit)
import PurrdrCore
import PurrdrDesign
import SwiftUI
import UIKit

/// 非文字區塊(程式碼、表格、Mermaid、數學式)的文字登記點(#1524):區塊把自己的純文字掛在一個背景 UIView 上,
/// 訊息選單的「選擇」依長按位置找到它,選取整個區塊的文字(使用者決定 2026-12-20)。
final class BlockTextAnchorView: UIView {
    var blockText = ""
    /// 等寬(程式碼、Mermaid)或一般字型。
    var usesMonospace = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isAccessibilityElement = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

private struct BlockTextAnchor: UIViewRepresentable {
    let text: String
    let monospaced: Bool

    func makeUIView(context: Context) -> BlockTextAnchorView { BlockTextAnchorView() }

    func updateUIView(_ view: BlockTextAnchorView, context: Context) {
        view.blockText = text
        view.usesMonospace = monospaced
    }
}

extension View {
    /// 讓訊息選單的「選擇」找得到這個區塊的文字。
    func blockTextAnchor(_ text: String, monospaced: Bool = true) -> some View {
        background(BlockTextAnchor(text: text, monospaced: monospaced))
    }
}

/// 蓋在區塊上、全選的唯讀文字:出現選取把手與文字選單,放開焦點就移除。
/// 為什麼不讓區塊本身是系統文字元件:程式碼是 SwiftUI `Text`(上色、橫向捲動、不換行),表格是一格一個 `Text` 的格線,
/// SwiftUI 的 `Text` 無法程式選取,改成 UITextView 會動到上色、橫捲、表格版面與列高量測(風險遠大於這個功能)。
/// 所以只在要選的當下,於區塊所在的 cell 內放一個全選的系統文字元件(綁 cell:重用、套用內容、捲動、失去焦點都移除)。
final class BlockSelectionOverlay: UITextView {
    private let menu = SelectionMenuPresenter()
    func presentSelectionMenu() { menu.present(for: self) }

    /// 選取當下區塊在 cell 內容座標的位置與它的登記點;cell 排版後兩者與現況不同(旋轉、字級、列高變化、inset 位移…)就失效。
    var recordedFrame: CGRect = .zero
    weak var anchor: BlockTextAnchorView?

    /// 這個 overlay 還對得上區塊嗎:登記點還在、位置大小沒變。判斷只在這裡,由 cell 排版時呼叫。
    func isAligned(in contentView: UIView) -> Bool {
        guard let anchor, anchor.window != nil else { return false }
        return anchor.convert(anchor.bounds, to: contentView) == recordedFrame
    }

    /// 成為不了 first responder(不在 window 等)就不留 overlay,回傳 nil。
    static func show(text: String, monospaced: Bool, over frame: CGRect, in container: UIView, anchor: BlockTextAnchorView? = nil) -> BlockSelectionOverlay? {
        let overlay = BlockSelectionOverlay(frame: frame, textContainer: nil)
        overlay.recordedFrame = frame
        overlay.anchor = anchor
        overlay.isEditable = false
        overlay.isSelectable = true
        overlay.backgroundColor = UIColor.app(.well)
        overlay.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        overlay.font = monospaced ? UIFont.preferredFont(forTextStyle: .callout).purrdrMonospaced : .preferredFont(forTextStyle: .body)
        overlay.textColor = PaletteColor.ink.uiColor
        overlay.text = text
        overlay.tintColor = PaletteColor.accentText.uiColor
        // 這是區塊文字的選取替身:VoiceOver 照原本的區塊讀,不讀第二次。
        overlay.isAccessibilityElement = false
        overlay.accessibilityElementsHidden = true
        container.addSubview(overlay)
        guard overlay.becomeFirstResponder() else {
            overlay.removeFromSuperview()
            return nil
        }
        overlay.selectAll(nil)
        overlay.presentSelectionMenu()
        return overlay
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { removeFromSuperview() }
        return result
    }
}

/// 程式選取(「選擇」)後要自己叫出文字選單:系統只有手勢選取才會自動出現(實測:只設 `selectedTextRange` 不會跳選單)。
/// 選單內容走 `textView(_:editMenuForTextIn:suggestedActions:)`,與點兩下的選單同一份。互動與代理由文字元件各自持有,不用全域狀態。
@MainActor
final class SelectionMenuPresenter: NSObject, @preconcurrency UIEditMenuInteractionDelegate {
    private weak var textView: UITextView?
    private lazy var interaction = UIEditMenuInteraction(delegate: self)
    private var isInstalled = false

    func present(for textView: UITextView) {
        self.textView = textView
        if !isInstalled {
            textView.addInteraction(interaction)
            isInstalled = true
        }
        guard let range = textView.selectedTextRange else { return }
        let rects = textView.selectionRects(for: range).map(\.rect).filter { !$0.isEmpty }
        let union = rects.dropFirst().reduce(rects.first ?? textView.bounds) { $0.union($1) }
        interaction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: union.midX, y: union.minY)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let textView, let selected = textView.selectedTextRange else { return UIMenu(children: suggestedActions) }
        let range = NSRange(
            location: textView.offset(from: textView.beginningOfDocument, to: selected.start),
            length: textView.offset(from: selected.start, to: selected.end))
        return textView.delegate?.textView?(textView, editMenuForTextIn: range, suggestedActions: suggestedActions) ?? UIMenu(children: suggestedActions)
    }
}

extension UIView {
    var enclosingCell: UICollectionViewCell? {
        var view: UIView? = superview
        while let current = view {
            if let cell = current as? UICollectionViewCell { return cell }
            view = current.superview
        }
        return nil
    }
}
#endif
