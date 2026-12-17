import Observation
import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

package enum AppInterruptionID: Hashable, Sendable, Identifiable {
    case deviceApproval(DeviceApprovalPromptKey)
    case deviceApprovalEnded(HostSelection)

    package var id: Self { self }

    package var isDeviceApproval: Bool {
        switch self {
        case .deviceApproval, .deviceApprovalEnded: true
        }
    }
}

@MainActor
package struct InterruptionContent {
    package let kind: InterruptionPriority
    package let summary: String
    package let view: @MainActor () -> AnyView
    package let dismissed: @MainActor () -> Void

    package init(kind: InterruptionPriority, summary: String, view: @escaping @MainActor () -> AnyView, dismissed: @escaping @MainActor () -> Void) {
        self.kind = kind
        self.summary = summary
        self.view = view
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
        content
            .sheet(item: Binding(get: { center.presented }, set: { if $0 == nil { dismissShown() } })) { id in
                if let interruption = center.content(for: id) {
                    interruption.view()
                        .id(id)
                        .onAppear { shown = id }
                }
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
