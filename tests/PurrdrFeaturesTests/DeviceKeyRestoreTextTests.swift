import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 還原公鑰的結果與錯誤對應到畫面說明(#869)。
@Suite("還原公鑰的說明")
struct DeviceKeyRestoreTextTests {
    @Test("各種結果有各自的說明,而且彼此不同")
    func outcomesHaveDistinctText() {
        let outcomes: [DeviceKeyRestoreOutcome] = [
            .restored, .restoredAdministratorsPending, .administratorsPending, .notInstalledByPurrdr, .alreadyRemoved, .nothingChanged,
        ]
        let texts = outcomes.map(DeviceKeyRestoreText.message(for:))

        #expect(Set(texts).count == outcomes.count)
        #expect(texts.allSatisfy { !$0.isEmpty })
    }

    @Test("管理員那份還沒處理的說明提到稍後再試")
    func administratorsPendingMentionsRetry() {
        let pending = DeviceKeyRestoreText.message(for: .administratorsPending)

        #expect(pending == String(localized: "The administrator key file on the host isn’t cleaned up yet. Try again once the host service has administrator rights."))
    }

    @Test("錯誤:寫入失敗、公鑰不正確、唯讀裝置、主機服務太舊各自說明")
    func errorsHaveText() {
        let writeFailed = DeviceKeyRestoreText.message(for: DeviceKeyRestoreError.hostWriteFailed("x"))
        let invalid = DeviceKeyRestoreText.message(for: DeviceKeyRestoreError.invalidKey)
        let readOnly = DeviceKeyRestoreText.message(for: HostServiceError.readOnlyDevice)
        let outdated = DeviceKeyRestoreText.message(for: HostServiceError.hostServiceUpdateRequired(.authorizedKeyRestore, installedVersion: "0.55.0"))

        #expect(writeFailed == String(localized: "The host couldn’t write the file, so this device’s key wasn’t removed. Try again later."))
        #expect(invalid == String(localized: "This device’s key isn’t valid, so nothing was changed on the host."))
        #expect(readOnly == String(localized: "This device is paired read-only, so it can’t send anything to this host."))
        #expect(outdated.contains("0.55.0"))
        #expect(Set([writeFailed, invalid, readOnly, outdated]).count == 4)
    }
}
