import PurrdrAgentFeatures
import SwiftUI

/// 控制項停用原因的白話說明(只寫在這一份):三個控制項共用同一組原因(`AgentControls.ControlLock`),
/// 只有句子裡的主詞(模式、模型、Ultracode)不同。
enum ControlLockSubject {
    case permissionMode
    case model
    case ultracode
}

extension AgentControls.ControlLock {
    func explanation(for subject: ControlLockSubject) -> LocalizedStringKey {
        switch (self, subject) {
        case (.readOnlyDevice, .permissionMode): "This device is paired read-only, so it can’t change the mode."
        case (.readOnlyDevice, .model): "This device is paired read-only, so it can’t change the model."
        case (.readOnlyDevice, .ultracode): "This device is paired read-only, so it can’t change Ultracode."
        case (.offline, .permissionMode): "Can’t reach the host, so the mode can’t be changed."
        case (.offline, .model): "Can’t reach the host, so the model can’t be changed."
        case (.offline, .ultracode): "Can’t reach the host, so Ultracode can’t be changed."
        case (.waitingForYou, .permissionMode): "The agent is waiting for your reply. Answer first, then change the mode."
        case (.waitingForYou, .model): "The agent is waiting for your reply. Answer first, then change the model."
        case (.waitingForYou, .ultracode): "The agent is waiting for your reply. Answer first, then change Ultracode."
        case (.working, .permissionMode): "The agent is working. Change the mode once it’s done."
        case (.working, .model): "The agent is working. Change the model once it’s done."
        case (.working, .ultracode): "The agent is working. Change Ultracode once it’s done."
        case (.hostServiceOutdated, .permissionMode): "Update the host service to see and change the mode."
        case (.hostServiceOutdated, .model): "Update the host service to see and change the model."
        case (.hostServiceOutdated, .ultracode): "Update the host service to change Ultracode."
        case (.agentLacksFeature, _): "This agent doesn’t support changing the model from Purrdr. Change it in its terminal."
        case (.unreadable, _): "Couldn’t tell whether Ultracode is on. Try again in a moment."
        }
    }
}
