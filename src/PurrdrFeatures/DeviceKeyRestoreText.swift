import Foundation
import PurrdrAgentFeatures
import PurrdrCore

/// 還原這支裝置的公鑰:結果與錯誤的說明。
enum DeviceKeyRestoreText {
    static func message(for outcome: DeviceKeyRestoreOutcome) -> String {
        switch outcome {
        case .restored:
            String(localized: "Removed this device’s key from the host.")
        case .restoredAdministratorsPending:
            String(localized: "Removed this device’s key from the host. The administrator key file is still waiting; try again once the host service has administrator rights.")
        case .administratorsPending:
            String(localized: "The administrator key file on the host isn’t cleaned up yet. Try again once the host service has administrator rights.")
        case .notInstalledByPurrdr:
            String(localized: "This device’s key wasn’t added by Purrdr, so nothing was changed.")
        case .alreadyRemoved:
            String(localized: "This device’s key was already removed from the host.")
        case .nothingChanged:
            String(localized: "Nothing needed to change on the host.")
        }
    }

    static func message(for error: any Error) -> String {
        switch error {
        case DeviceKeyRestoreError.hostWriteFailed:
            String(localized: "The host couldn’t write the file, so this device’s key wasn’t removed. Try again later.")
        case DeviceKeyRestoreError.invalidKey:
            String(localized: "This device’s key isn’t valid, so nothing was changed on the host.")
        case let hostServiceError as HostServiceError:
            HostErrorText.hostServiceMessage(hostServiceError)
        default:
            String(describing: error)
        }
    }
}
