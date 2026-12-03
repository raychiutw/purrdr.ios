import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 對話內搜尋(#781):搜尋欄加上命中訊息的清單;範圍是已載入的訊息(離線時是手機上的副本)。
struct ConversationSearchField: ViewModifier {
    @Bindable var model: ConversationModel

    func body(content: Content) -> some View {
        content
            .overlay {
                if !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ConversationSearchResults(matches: model.searchResults, query: model.searchQuery) { model.reveal(messageID: $0) }
                }
            }
            .modifier(ConversationSearchable(text: $model.searchQuery))
            .onChange(of: model.searchQuery) { _, _ in model.prepareSearch() }
    }
}

private struct ConversationSearchable: ViewModifier {
    @Binding var text: String

    func body(content: Content) -> some View {
        #if os(iOS)
        content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Text("Search Conversation"))
        #else
        content.searchable(text: $text, prompt: Text("Search Conversation"))
        #endif
    }
}

private struct ConversationSearchResults: View {
    let matches: [ConversationSearch.Match]
    let query: String
    let onSelect: (String) -> Void
    @Environment(\.dismissSearch) private var dismissSearch

    var body: some View {
        List(matches) { match in
            Button {
                onSelect(match.messageID)
                dismissSearch()
            } label: { // listAction:exempt 搜尋結果列自畫文字,不是動作列
                Text(verbatim: match.snippet)
                    .font(.callout)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
                .buttonStyle(.plain)
        }
            .appScrollTopEdge()
            .accessibilityIdentifier("conversation.searchResults")
            .overlay {
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
    }
}

/// 搜尋命中後短暫標示那一列(讀 model 的 `highlightedRowID`,變了只重畫標示)。
struct SearchHighlight: ViewModifier {
    let model: ConversationModel
    let rowID: String

    func body(content: Content) -> some View {
        let isHighlighted = model.highlightedRowID == rowID
        content
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.softAccentFill(opacity: isHighlighted ? 0.18 : 0))
                    .animation(.easeOut(duration: 0.3), value: isHighlighted)
            }
    }
}
