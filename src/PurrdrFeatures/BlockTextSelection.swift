#if canImport(UIKit)
import PurrdrCore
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
final class BlockSelectionOverlay: UITextView {
    static func show(text: String, monospaced: Bool, over frame: CGRect, in container: UIView) -> BlockSelectionOverlay {
        let overlay = BlockSelectionOverlay(frame: frame, textContainer: nil)
        overlay.isEditable = false
        overlay.isSelectable = true
        overlay.backgroundColor = .secondarySystemBackground
        overlay.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        overlay.font = monospaced ? UIFont.preferredFont(forTextStyle: .callout).purrdrMonospaced : .preferredFont(forTextStyle: .body)
        overlay.textColor = .label
        overlay.text = text
        overlay.tintColor = UIColor.appAccent
        container.addSubview(overlay)
        _ = overlay.becomeFirstResponder()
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

/// 程式選取後自己叫出文字選單(系統的點兩下是文字互動做的;程式選取不會自動出現)。
extension UITextView {
    @MainActor
    func presentSelectionMenu() {
        let interaction = (interactions.compactMap { $0 as? UIEditMenuInteraction }.first { $0.delegate is SelectionMenuDelegate })
            ?? {
                let delegate = SelectionMenuDelegate()
                let created = UIEditMenuInteraction(delegate: delegate)
                objc_setAssociatedObject(self, &SelectionMenuDelegate.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                addInteraction(created)
                return created
            }()
        guard let range = selectedTextRange else { return }
        let rects = selectionRects(for: range).map(\.rect).filter { !$0.isEmpty }
        let union = rects.dropFirst().reduce(rects.first ?? bounds) { $0.union($1) }
        let source = CGPoint(x: union.midX, y: union.minY)
        interaction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: source))
    }
}

@MainActor
private final class SelectionMenuDelegate: NSObject, @preconcurrency UIEditMenuInteractionDelegate {
    nonisolated(unsafe) static var key: UInt8 = 0

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let textView = interaction.view as? UITextView, let selected = textView.selectedTextRange else { return UIMenu(children: suggestedActions) }
        let range = NSRange(location: textView.offset(from: textView.beginningOfDocument, to: selected.start),
                            length: textView.offset(from: selected.start, to: selected.end))
        return textView.delegate?.textView?(textView, editMenuForTextIn: range, suggestedActions: suggestedActions) ?? UIMenu(children: suggestedActions)
    }
}
#endif
