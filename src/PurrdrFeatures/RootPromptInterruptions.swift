import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

package struct RootPromptState: Equatable {
    package var welcome: Bool
    package var addAsConnectionMethod: PendingHostMerge?
    package var addAsConnectionMethodError: String?
    package var leftBehind: DeviceKeyLeftBehind?
    package var pushedChatIsGone: Bool

    package init(
        welcome: Bool, addAsConnectionMethod: PendingHostMerge?, addAsConnectionMethodError: String?, leftBehind: DeviceKeyLeftBehind?,
        pushedChatIsGone: Bool = false
    ) {
        self.pushedChatIsGone = pushedChatIsGone
        self.welcome = welcome
        self.addAsConnectionMethod = addAsConnectionMethod
        self.addAsConnectionMethodError = addAsConnectionMethodError
        self.leftBehind = leftBehind
    }
}

@MainActor
package struct RootPromptActions {
    let startDemo: @MainActor () -> Void
    let addHost: @MainActor () -> Void
    let rate: @MainActor () -> Void
    let closeWelcome: @MainActor () -> Void
    let confirmAddAsConnectionMethod: @MainActor () -> Void
    let declineAddAsConnectionMethod: @MainActor () -> Void
    let copyLeftBehindCommand: @MainActor (String) -> Void
    let dismissLeftBehind: @MainActor () -> Void
    let dismissPushedChatGone: @MainActor () -> Void

    package init(
        startDemo: @escaping @MainActor () -> Void, addHost: @escaping @MainActor () -> Void, rate: @escaping @MainActor () -> Void,
        closeWelcome: @escaping @MainActor () -> Void, confirmAddAsConnectionMethod: @escaping @MainActor () -> Void,
        declineAddAsConnectionMethod: @escaping @MainActor () -> Void, copyLeftBehindCommand: @escaping @MainActor (String) -> Void,
        dismissLeftBehind: @escaping @MainActor () -> Void, dismissPushedChatGone: @escaping @MainActor () -> Void
    ) {
        self.dismissPushedChatGone = dismissPushedChatGone
        self.startDemo = startDemo
        self.addHost = addHost
        self.rate = rate
        self.closeWelcome = closeWelcome
        self.confirmAddAsConnectionMethod = confirmAddAsConnectionMethod
        self.declineAddAsConnectionMethod = declineAddAsConnectionMethod
        self.copyLeftBehindCommand = copyLeftBehindCommand
        self.dismissLeftBehind = dismissLeftBehind
    }
}

@MainActor
package enum RootPrompts {
    package static func interruptions(
        _ state: RootPromptState, actions: RootPromptActions, center: InterruptionCenter
    ) -> [(AppInterruptionID, InterruptionContent)] {
        var result: [(AppInterruptionID, InterruptionContent)] = []
        if state.welcome {
            let id = AppInterruptionID.welcome
            let leaving: (@escaping @MainActor () -> Void) -> @MainActor () -> Void = { action in
                {
                    center.resolve(id)
                    action()
                }
            }
            result.append((id, InterruptionContent(
                kind: .notice, summary: String(localized: "Welcome"),
                view: {
                    AnyView(WelcomeView(
                        startDemo: { leaving(actions.startDemo)() }, addHost: { leaving(actions.addHost)() }, rate: { actions.rate() },
                        done: { leaving(actions.closeWelcome)() }))
                },
                dismissed: leaving(actions.closeWelcome))))
        }
        if let pending = state.addAsConnectionMethod {
            let id = AppInterruptionID.addAsConnectionMethod
            result.append((id, InterruptionContent(
                kind: .decision, summary: String(localized: "Add as another connection?"),
                alert: InterruptionAlert(
                    title: String(localized: "Add as another connection?"),
                    message: addAsConnectionMethodMessage(for: pending, error: state.addAsConnectionMethodError),
                    actions: [
                        .init(String(localized: "Add Connection"), identifier: "hosts.merge.confirm") {
                            center.resolve(id)
                            actions.confirmAddAsConnectionMethod()
                        },
                        .init(String(localized: "Keep Separate"), role: .cancel, identifier: "hosts.merge.decline") {
                            center.resolve(id)
                            actions.declineAddAsConnectionMethod()
                        },
                    ]),
                dismissed: {})))
        }
        if let leftBehind = state.leftBehind {
            let id = AppInterruptionID.deviceKeyLeftBehind
            let finish: @MainActor () -> Void = {
                center.resolve(id)
                actions.dismissLeftBehind()
            }
            result.append((id, InterruptionContent(
                kind: .notice, summary: String(localized: "Key left on the host"),
                alert: InterruptionAlert(
                    title: String(localized: "Key left on the host"),
                    message: String(localized: "This device’s key may still be on “\(leftBehind.hostName)”. To remove it yourself, copy the command and run it in a terminal on that host (as administrator on Windows)."),
                    actions: [
                        .init(String(localized: "Copy Command"), identifier: "hosts.deviceKeyLeftBehind.copy") {
                            actions.copyLeftBehindCommand(leftBehind.command)
                            finish()
                        },
                        .init(String(localized: "OK"), role: .cancel, identifier: "hosts.deviceKeyLeftBehind.ok", perform: finish),
                    ]),
                dismissed: finish)))
        }
        if state.pushedChatIsGone {
            let id = AppInterruptionID.pushedChatGone
            let finish: @MainActor () -> Void = {
                center.resolve(id)
                actions.dismissPushedChatGone()
            }
            result.append((id, InterruptionContent(
                kind: .notice, summary: String(localized: "Chat Not Found"),
                alert: InterruptionAlert(
                    title: String(localized: "Chat Not Found"),
                    message: String(localized: "It ended or was removed on the host."),
                    actions: [.init(String(localized: "OK"), role: .cancel, identifier: "chats.pushedChatGone.ok", perform: finish)]),
                dismissed: finish)))
        }
        return result
    }

    static func addAsConnectionMethodMessage(for pending: PendingHostMerge, error: String?) -> String {
        let base = String(localized: "“\(pending.addedName)” looks like the same host as “\(pending.keptName)”. Add it as another way to connect to “\(pending.keptName)”? Both ways of connecting are kept.")
        guard let error else { return base }
        return base + "\n\n" + error
    }
}

struct RootPromptInterruptions: ViewModifier {
    let navigation: TopNavigationModel
    let hosts: HostsModel
    let settings: SettingsModel

    private var state: RootPromptState {
        RootPromptState(
            welcome: navigation.sheet == .welcome, addAsConnectionMethod: hosts.pendingMerge, addAsConnectionMethodError: hosts.mergeError?.text,
            leftBehind: hosts.deviceKeyLeftBehind,
            pushedChatIsGone: navigation.pushedChatIsGone)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: state, initial: true) { _, state in
                let center = navigation.interruptions
                center.reconcile(RootPrompts.interruptions(state, actions: actions, center: center), owned: \.isRootPrompt)
            }
            .onChange(of: hosts.connectionAdditions.interruptionTasks, initial: true) { _, tasks in
                navigation.interruptions.reconcileAdditionTasks(tasks)
            }
            .reportsErrorDisplay(hosts.mergeError, area: "hosts.merge")
    }

    private var actions: RootPromptActions {
        let navigation = navigation, hosts = hosts, settings = settings
        return RootPromptActions(
            startDemo: { navigation.startDemoMode(hosts: hosts) },
            addHost: { navigation.welcomeAddHost() },
            rate: { settings.rateApp() },
            closeWelcome: { navigation.sheet = nil },
            confirmAddAsConnectionMethod: { Task { try? await hosts.confirmPendingMerge() } },
            declineAddAsConnectionMethod: { try? hosts.declinePendingMerge() },
            copyLeftBehindCommand: { Clipboard.copy($0) },
            dismissLeftBehind: { hosts.dismissDeviceKeyLeftBehind() },
            dismissPushedChatGone: { navigation.pushedChatIsGone = false })
    }
}

extension View {
    func rootPromptInterruptions(navigation: TopNavigationModel, hosts: HostsModel, settings: SettingsModel) -> some View {
        modifier(RootPromptInterruptions(navigation: navigation, hosts: hosts, settings: settings))
    }
}
