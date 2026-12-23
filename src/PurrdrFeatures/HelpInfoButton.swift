import PurrdrDesign
import SwiftUI

/// 列尾或區塊標題尾端的「!」說明鈕(#1153、spec #1152):符號是 HIG 標準資訊鈕 `info.circle`(不用驚嘆號,DESIGN.md)。
/// 點了開單一路徑的說明頁 `HelpSheet`;VoiceOver 名稱含主題(「關於『用量』的說明」),可點範圍至少 44×44 pt,
/// 大字級下圖示跟著放大、不撐壞列。
/// UI 測試識別碼:鈕 `help.<主題>`、說明頁 `help.sheet.<主題>`、完成 `help.done`。
struct HelpInfoButton: View {
    let topic: HelpTopic
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(.palette(.inkSecondary))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressableRow())
        .accessibilityLabel(String(localized: "Help about “\(String(localized: topic.title))”"))
        .accessibilityIdentifier("help.\(topic.rawValue)")
        .sheet(isPresented: $isPresented) {
            HelpSheet(topic: topic)
                .interruptionTask()
        }
    }
}

/// 說明頁:一個主題一頁,不在 sheet 內再推頁或再開 sheet(HIG Sheets／Modality 的單一路徑);右上 ✓「完成」關閉。
struct HelpSheet: View {
    let topic: HelpTopic
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(topic.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle(Text(topic.title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ModalConfirmToolbar(title: "Done", identifier: "help.done") { dismiss() } }
        }
        .appSheet(detents: [.medium, .large])
        .accessibilityIdentifier("help.sheet.\(topic.rawValue)")
    }
}
