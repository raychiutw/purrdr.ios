import Observation
import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

package enum AppInterruptionID: Hashable, Sendable, Identifiable {
    case deviceApproval(DeviceApprovalPromptKey)
    case deviceApprovalEnded(HostSelection)
    case welcome
    case connectionAddition
    case deviceKeyLeftBehind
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
        case .welcome, .connectionAddition, .deviceKeyLeftBehind: true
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

    private var arbiter = InterruptionArbiter<AppInterruptionID>()
    private var contents: [AppInterruptionID: InterruptionContent] = [:]

    public init() {}

    package var presented: AppInterruptionID? { arbiter.presented?.id }

    package var waiting: [Waiting] {
        arbiter.waiting.compactMap { entry in contents[entry.id].map { Waiting(id: entry.id, summary: $0.summary) } }
    }

    package var hasTask: Bool { arbiter.hasTask }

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

    package func beginTask(_ task: InterruptionTask) {
        arbiter.beginTask(task)
    }

    package func endTask(_ task: InterruptionTask) {
        arbiter.endTask(task)
    }

    package func dismissedByUser(_ id: AppInterruptionID) {
        guard presented == id else { return }
        contents[id]?.dismissed()
    }
}

struct InterruptionOutlet: ViewModifier {
    let center: InterruptionCenter
    @State private var shown: AppInterruptionID?

    func body(content: Content) -> some View {
        let presentedAlert = center.presented.flatMap { id in center.content(for: id)?.alert.map { (id, $0) } }
        content
            .sheet(item: Binding(get: { center.presented.flatMap { center.content(for: $0)?.alert == nil ? $0 : nil } }, set: { if $0 == nil { dismissShown() } })) { id in
                if let interruption = center.content(for: id) {
                    interruption.view()
                        .id(id)
                        .onAppear { shown = id }
                }
            }
            .alert(
                presentedAlert?.1.title ?? "",
                isPresented: Binding(get: { presentedAlert != nil }, set: { if !$0, let id = presentedAlert?.0 { center.dismissedByUser(id) } }),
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
        if let shown { center.dismissedByUser(shown) }
        shown = nil
    }
}

extension View {
    func interruptionOutlet(_ center: InterruptionCenter) -> some View {
        modifier(InterruptionOutlet(center: center))
    }
}
