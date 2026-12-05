import PurrdrCore

/// 合併同一台主機時,被併入的 SSH 主機留下的裝置權杖(#887、B9)。
///
/// SSH 主機沒有主機服務位址可直接撤銷(`POST /v1/revoke` 需要位址),也不能對自己 `devices.revoke`。
/// 做法:用被併入主機的權杖經臨時連線問 `devices.list`,取標了 `current` 的那筆(它自己的 device_id);
/// 再用留下主機的連線 `devices.revoke` 撤掉它(兩邊是同一台主機的主機服務,所以清單與撤銷都對得上)。
/// 任何一步失敗都只回結果,不丟錯、不影響合併;呼叫端依結果決定要不要在留下主機標出「可能有孤兒裝置」。
package enum RetiredDeviceRevocation {
    package enum Outcome: Equatable, Sendable {
        case revoked
        /// 連不上、被拒、逾時、找不到 id 或撤銷失敗:留下的主機可能多一筆沒人用的已配對裝置。
        case failed
    }

    static let timeLimit: Duration = .seconds(30)

    package static func run(
        retired: any PairedDevicesManaging, kept: any PairedDevicesManaging,
        timeLimit: Duration = RetiredDeviceRevocation.timeLimit
    ) async -> Outcome {
        do {
            return try await withThrowingTaskGroup(of: Outcome.self) { group in
                group.addTask {
                    let devices = try await retired.pairedDevices()
                    guard let own = devices.first(where: \.isCurrentDevice) else { return .failed }
                    try await kept.revokePairedDevice(own.id)
                    return .revoked
                }
                group.addTask {
                    try await Task.sleep(for: timeLimit)
                    return .failed
                }
                defer { group.cancelAll() }
                return try await group.next() ?? .failed
            }
        } catch {
            return .failed
        }
    }
}

/// 另開的臨時主機服務連線(只用來列出與撤銷已配對裝置),用完呼叫 `close`。
struct TemporaryPairedDevices: Sendable {
    let devices: any PairedDevicesManaging
    let close: @Sendable () async -> Void
}
