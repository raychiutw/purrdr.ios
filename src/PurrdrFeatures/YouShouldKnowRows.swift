import PurrdrAgentFeatures
import SwiftUI

/// 主機首頁「進階」裡的 You Should Know 還原列(#742):Purrdr 改過 Claude Code 的筆記檔才有。
struct YouShouldKnowRows: View {
    let model: YouShouldKnowModel
    var isReadOnly = false

    var body: some View {
        if model.isGranted {
            Button("Undo Purrdr’s Changes to Notes", systemImage: "arrow.uturn.backward") {
                Task { await model.undoChanges() }
            }
            .listAction()
            .disabled(model.isWorking || isReadOnly)
            .accessibilityIdentifier("settings.youShouldKnow.undo")
        }
    }
}
