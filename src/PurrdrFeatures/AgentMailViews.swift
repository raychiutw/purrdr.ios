import PurrdrCore
import SwiftUI

/// 卡片與全文 sheet 要顯示的文字(#1727)。
struct AgentMailDisplay {
    let card: AgentMailCard

    /// 寄件者;寄出的是「交給 某某」。多則列出名稱,沒有名稱的寫「另一個 Agent」。
    var title: String {
        var names = card.names
        if card.entries.contains(where: { $0.mail.name == nil }) { names.append(Self.anotherAgent) }
        return directed(names.formatted(.list(type: .and, width: .narrow)))
    }

    /// 一則是主旨(沒有就用內文第一行);多則是則數。
    var summary: String? {
        guard card.entries.count == 1, let mail = card.entries.first?.mail else {
            return String(localized: "\(card.entries.count) messages")
        }
        if let subject = mail.subject, !subject.isEmpty { return subject }
        return mail.body.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }

    /// 最新一則的時間。
    var date: Date? { card.entries.compactMap(\.date).last }

    /// 全文 sheet 裡一則的寄件者。
    func sender(of mail: AgentMail) -> String {
        directed(mail.name ?? Self.anotherAgent)
    }

    var copyText: String {
        card.entries.map { entry in
            var lines = card.entries.count > 1 ? [sender(of: entry.mail)] : []
            lines += [entry.mail.subject, entry.mail.body].compactMap(\.self).filter { !$0.isEmpty }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// 只通知有信、沒有主旨與內文的那種沒有東西可拷貝。
    var canCopy: Bool { !copyText.isEmpty }

    private static var anotherAgent: String { String(localized: "Another Agent") }

    private func directed(_ name: String) -> String {
        card.direction == .sent ? String(localized: "To \(name)") : name
    }
}

/// Agent 之間的訊息卡片:左側灰底整寬,點了從下方滑出全文。
struct AgentMailCardView: View {
    let card: AgentMailCard
    @State private var showsFullText = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var display: AgentMailDisplay { AgentMailDisplay(card: card) }

    var body: some View {
        // 最大字級圖示放在文字上方(DESIGN:連線方式標示同一做法),名稱與主旨用整寬。
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        Button { showsFullText = true } label: {
            layout {
                AgentMailIcon(symbol: card.entries.count > 1 ? "person.2" : "person")
                    // 圖示和聊天列頭像一樣有放大上限。
                    .dynamicTypeSize(...AgentStatusAvatar.largestTypeSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: display.title)
                        .font(.subheadline.weight(.semibold))
                    if let summary = display.summary {
                        Text(verbatim: summary)
                            .font(.footnote)
                            .foregroundStyle(.palette(.inkSecondary))
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                    // 最大字級時時間移到下面,名稱與主旨用整寬。
                    if dynamicTypeSize.isAccessibilitySize { time }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !dynamicTypeSize.isAccessibilitySize { time }
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card(cornerRadius: 18)
        .accessibilityHint(Text("Shows the full message"))
        .accessibilityIdentifier("conversation.agentMail")
        .presentedSheet(isPresented: $showsFullText) { AgentMailSheet(card: card) }
    }

    @ViewBuilder private var time: some View {
        if let date = display.date {
            Text(date, format: .dateTime.hour().minute())
                .font(.caption)
                .foregroundStyle(.palette(.inkSecondary))
        }
    }
}

/// 訊息卡的圖示:圖示與淡主色圓底一起跟著字級縮放(和主機圖示同一組色)。
private struct AgentMailIcon: View {
    let symbol: String
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: diameter * 0.45))
            .foregroundStyle(.palette(.ink))
            .frame(width: diameter, height: diameter)
            .background(.palette(.accentWashStrong), in: Circle())
            .accessibilityHidden(true)
    }
}

/// 訊息全文:可選取、可拷貝。
struct AgentMailSheet: View {
    let card: AgentMailCard

    private var display: AgentMailDisplay { AgentMailDisplay(card: card) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(card.entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            // 只有一封時標題也是寄件者,但最大字級的標題會被截掉,內文區照樣放一份。
                            Text(verbatim: display.sender(of: entry.mail))
                                .font(.subheadline.weight(.semibold))
                                .accessibilityIdentifier("agentMail.sender")
                            if let date = entry.date {
                                Text(date, format: .dateTime.month().day().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.palette(.inkSecondary))
                            }
                            if let subject = entry.mail.subject, !subject.isEmpty {
                                Text(verbatim: subject).font(.headline)
                            }
                            if !entry.mail.body.isEmpty {
                                Text(verbatim: entry.mail.body)
                                    .textSelection(.enabled)
                                    .accessibilityIdentifier("agentMail.body")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .navigationTitle(Text(verbatim: card.entries.count > 1 ? display.summary ?? display.title : display.title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar()
                ToolbarItem(placement: .primaryAction) {
                    Button("Copy", systemImage: "document.on.document") { Clipboard.copy(display.copyText) }
                        .iconMonochrome()
                        .disabled(!display.canCopy)
                        .accessibilityIdentifier("agentMail.copy")
                }
            }
        }
        .appSheet(detents: [.medium, .large])
    }
}

/// 淡色一行:那一輪只回了「沒有要回報的事」。
struct QuietNoteView: View {
    var body: some View {
        Text("Nothing to report")
            .font(.footnote)
            .foregroundStyle(.palette(.inkSecondary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("conversation.quiet")
    }
}
