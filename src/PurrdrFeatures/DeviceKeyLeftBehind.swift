import Foundation

/// 刪除主機時沒能從主機還原掉的裝置公鑰:要告訴使用者還留在哪台主機,並附手動清除的指令。
public struct DeviceKeyLeftBehind: Equatable, Sendable {
    public let hostName: String
    /// 使用者在那台主機的終端機執行的清除指令(給拷貝,不顯示在說明裡)。
    public let command: String

    public init(hostName: String, command: String) {
        self.hostName = hostName
        self.command = command
    }
}
