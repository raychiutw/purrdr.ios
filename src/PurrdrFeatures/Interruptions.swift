import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

package enum AppInterruptionID: Hashable, Sendable, Identifiable {
    case deviceApproval(DeviceApprovalPromptKey)
    case deviceApprovalEnded(HostSelection)
    case welcome
    case addAsConnectionMethod
    case deviceKeyLeftBehind
    case pushedChatGone
    case hostServiceUpgrade(UUID)

    package var id: Self { self }

    package var isDeviceApproval: Bool {
        switch self {
        case .deviceApproval, .deviceApprovalEnded: true
        default: false
        }
    }

    package var isRootPrompt: Bool {
        switch self {
        case .welcome, .addAsConnectionMethod, .deviceKeyLeftBehind, .pushedChatGone: true
        default: false
        }
    }

    package var isHostServiceUpgrade: Bool {
        if case .hostServiceUpgrade = self { true } else { false }
    }
}

@MainActor
package struct InterruptionAlert {
    package struct Action: Identifiable {
        package let title: String
        package let role: ButtonRole?
        package let identifier: String
        package let perform: @MainActor () -> Void

        package var id: String { identifier }

        package init(_ title: String, role: ButtonRole? = nil, identifier: String, perform: @escaping @MainActor () -> Void) {
            self.title = title
            self.role = role
            self.identifier = identifier
            self.perform = perform
        }
    }

    package let title: String
    package let message: String
    package let actions: [Action]

    package init(title: String, message: String, actions: [Action]) {
        self.title = title
        self.message = message
        self.actions = actions
    }
}

@MainActor
package struct InterruptionContent {
    package let kind: InterruptionPriority
    package let summary: String
    package let view: @MainActor () -> AnyView
    package let alert: InterruptionAlert?
    package let dismissed: @MainActor () -> Void

    package init(kind: InterruptionPriority, summary: String, view: @escaping @MainActor () -> AnyView, dismissed: @escaping @MainActor () -> Void) {
        self.kind = kind
        self.summary = summary
        self.view = view
        self.alert = nil
        self.dismissed = dismissed
    }

    package init(kind: InterruptionPriority, summary: String, alert: InterruptionAlert, dismissed: @escaping @MainActor () -> Void) {
        self.kind = kind
        self.summary = summary
        self.view = { AnyView(EmptyView()) }
        self.alert = alert
        self.dismissed = dismissed
    }
}

@MainActor
@Observable
public final class InterruptionCenter {
    package struct Waiting: Identifiable {
        package let id: AppInterruptionID
        package let summary: String
    }

    package struct WaitingCard: Equatable {
        package let id: AppInterruptionID
        package let summary: String
        package let count: Int

        package init(id: AppInterruptionID, summary: String, count: Int) {
            self.id = id
            self.summary = summary
            self.count = count
        }
    }

    private var arbiter = InterruptionArbiter<AppInterruptionID>()
    private var contents: [AppInterruptionID: InterruptionContent] = [:]
    private var hosts: [InterruptionTask] = []
    private var additionTasks: Set<InterruptionTask> = []

    public init() {}

    package var presented: AppInterruptionID? { arbiter.presented?.id }

    package var waiting: [Waiting] {
        arbiter.waiting.compactMap { entry in contents[entry.id].map { Waiting(id: entry.id, summary: $0.summary) } }
    }

    package var hasTask: Bool { arbiter.hasTask }

    package var host: InterruptionTask? { hosts.last }

    package var waitingCard: WaitingCard? {
        guard hasTask, presented == nil else { return nil }
        let waiting = waiting
        guard let first = waiting.first else { return nil }
        return WaitingCard(id: first.id, summary: first.summary, count: waiting.count)
    }

    package func content(for id: AppInterruptionID) -> InterruptionContent? { contents[id] }

    package func submit(_ id: AppInterruptionID, content: InterruptionContent) {
        contents[id] = content
        arbiter.submit(id, kind: content.kind)
    }

    package func withdraw(_ id: AppInterruptionID) {
        contents[id] = nil
        arbiter.withdraw(id)
    }

    package func withdraw(where matches: (AppInterruptionID) -> Bool) {
        for id in contents.keys where matches(id) {
            withdraw(id)
        }
    }

    package func reconcile(_ desired: [(AppInterruptionID, InterruptionContent)], owned: (AppInterruptionID) -> Bool) {
        let keep = Set(desired.map(\.0))
        for id in contents.keys where owned(id) && !keep.contains(id) {
            withdraw(id)
        }
        for (id, content) in desired {
            submit(id, content: content)
        }
    }

    package func resolve(_ id: AppInterruptionID) {
        contents[id] = nil
        arbiter.resolve(id)
    }

    package func postpone(_ id: AppInterruptionID) {
        arbiter.postpone(id)
    }

    package func open(_ id: AppInterruptionID) {
        arbiter.open(id)
    }

    package func recall(where matches: (AppInterruptionID) -> Bool) {
        arbiter.recall(where: matches)
    }

    package func recallDeviceApprovals(host: HostSelection) {
        recall { if case .deviceApproval(let key) = $0 { key.host == host } else { false } }
    }

    package func beginTask(_ task: InterruptionTask, hosting: Bool = false) {
        if hosting, !hosts.contains(task) { hosts.append(task) }
        arbiter.beginTask(task)
    }

    package func endTask(_ task: InterruptionTask) {
        hosts.removeAll { $0 == task }
        arbiter.endTask(task)
    }

    package func reconcileAdditionTasks(_ desired: Set<InterruptionTask>) {
        for task in additionTasks.subtracting(desired) {
            endTask(task)
        }
        for task in desired.subtracting(additionTasks) {
            beginTask(task)
        }
        additionTasks = desired
    }

    package func dismissedByUser(_ id: AppInterruptionID, from host: InterruptionTask?) {
        guard presented == id, self.host == host else { return }
        contents[id]?.dismissed()
    }
}

@MainActor
package struct InterruptionTaskSheet<Item: Identifiable> {
    package private(set) var item: Item?
    package private(set) var task: InterruptionTask?

    package init() {}

    package mutating func present(_ item: Item, in center: InterruptionCenter?) {
        if let task { center?.endTask(task) }
        let task = InterruptionTask("sheet.\(UUID().uuidString)")
        center?.beginTask(task, hosting: true)
        self.task = task
        self.item = item
    }

    package mutating func close(in center: InterruptionCenter?) {
        if let task { center?.endTask(task) }
        task = nil
        item = nil
    }
}

struct InterruptionOutlet: ViewModifier {
    let center: InterruptionCenter
    var host: InterruptionTask?
    @State private var shown: AppInterruptionID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tailscaleCheckHosts) private var tailscaleCheckHosts

    private var isHosting: Bool { center.host == host }

    func body(content: Content) -> some View {
        let presentedAlert = center.presented.flatMap { id in center.content(for: id)?.alert.map { (id, $0) } }
        content
            // Tailscale 登入提示不擋畫面,只跟著打斷的呈現位置畫(任務 sheet 開著時也看得到)。
            .tailscaleCheckPrompt(isHosting ? tailscaleCheckHosts : nil)
            .safeAreaInset(edge: .bottom) {
                if isHosting, let card = center.waitingCard {
                    InterruptionWaitingCard(card: card) { center.open(card.id) }
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.default, value: isHosting ? center.waitingCard : nil)
            .sheet(item: Binding(get: { isHosting ? center.presented.flatMap { center.content(for: $0)?.alert == nil ? $0 : nil } : nil }, set: { if $0 == nil { dismissShown() } })) { id in
                if let interruption = center.content(for: id) {
                    interruption.view()
                        .id(id)
                        .onAppear { shown = id }
                }
            }
            .alert(
                presentedAlert?.1.title ?? "",
                isPresented: Binding(get: { isHosting && presentedAlert != nil }, set: { if !$0, let id = presentedAlert?.0 { center.dismissedByUser(id, from: host) } }),
                presenting: presentedAlert?.1
            ) { alert in
                ForEach(alert.actions) { action in
                    Button(action.title, role: action.role, action: action.perform)
                        .accessibilityIdentifier(action.identifier)
                }
            } message: { alert in
                Text(verbatim: alert.message)
            }
    }

    private func dismissShown() {
        if let shown { center.dismissedByUser(shown, from: host) }
        shown = nil
    }
}

struct InterruptionTaskModifier: ViewModifier {
    @Environment(\.interruptionCenter) private var center
    @State private var ownTask = InterruptionTask(UUID().uuidString)
    let presetTask: InterruptionTask?

    init(presetTask: InterruptionTask? = nil) {
        self.presetTask = presetTask
    }

    private var task: InterruptionTask { presetTask ?? ownTask }

    func body(content: Content) -> some View {
        // sheet 是新的容器:不沿用叫出它的地方(玻璃、清單)的底色規則(#1596)。
        let sheet = content.appContainer(.sheet)
        if let center {
            sheet
                .modifier(InterruptionOutlet(center: center, host: task))
                .onAppear { center.beginTask(task, hosting: true) }
                .onDisappear { center.endTask(task) }
        } else {
            sheet
        }
    }
}

struct InterruptionWaitingCard: View {
    let card: InterruptionCenter.WaitingCard
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.badge")
                    .font(.title3)
                    .foregroundStyle(.palette(.accentText))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Something Needs You")
                        .font(.headline)
                    Text(verbatim: card.summary)
                        .font(.subheadline)
                        .foregroundStyle(.palette(.inkSecondary))
                        .lineLimit(3)
                    if card.count > 1 {
                        Text("\(card.count) waiting")
                            .font(.footnote)
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityHidden(true)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(.rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.pressableCard(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it.")
        .accessibilityIdentifier("interruptions.waitingCard")
    }
}

extension EnvironmentValues {
    @Entry var interruptionCenter: InterruptionCenter?
}

extension View {
    func interruptionOutlet(_ center: InterruptionCenter) -> some View {
        modifier(InterruptionOutlet(center: center))
    }

    func interruptionTask(_ task: InterruptionTask? = nil) -> some View {
        modifier(InterruptionTaskModifier(presetTask: task))
    }
}
