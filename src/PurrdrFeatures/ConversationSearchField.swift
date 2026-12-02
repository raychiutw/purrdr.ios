import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 對話內搜尋(#781):搜尋欄加上命中訊息的清單;範圍是已載入的訊息(離線時是手機上的副本)。
struct ConversationSearchField: ViewModifier {
    @Bindable var model: ConversationModel

    func body(content: Content) -> some View {
        content
            .modifier(ConversationSearchable(text: $model.searchQuery))
            .overlay {
                if !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ConversationSearchResults(matches: model.searchResults, query: model.searchQuery)
                }
            }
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

    var body: some View {
        List(matches) { match in
            Text(verbatim: match.snippet)
                .font(.callout)
                .lineLimit(3)
        }
            .accessibilityIdentifier("conversation.searchResults")
            .overlay {
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
    }
}
