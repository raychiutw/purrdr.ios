import Foundation
import Observation
import PurrdrCore

/// 檔案 tab 的閘門(#1134、spec #1131 故事 4、26、27):看主機服務有沒有宣告主機檔案管理,不看有沒有 SSH。
/// SSH 橋接、HTTPS、中繼三種連線一致。開關(每台主機一個、預設關、要同意)是 `FileManagementSwitchModel`(`FileManagementSwitch.swift`),由 `HostMember` 以 `isSwitchedOn` 接進來。
@MainActor
@Observable
public final class FileManagementGate {
    public enum State: Equatable, Sendable {
        /// 還在讀主機服務的能力。
        case checking
        /// 可以進檔案管理。
        case available
        /// 主機服務沒宣告:要更新主機服務(帶已安裝的版本,更新指令依它決定;不知道時 `nil`)。
        case needsNewerHostService(installedVersion: String?)
        /// 主機服務有能力,但這台主機的開關沒開:說明如何開啟。
        case switchedOff
        /// 連不上主機:無法連線(不顯示舊資料)。
        case offline
    }

    public private(set) var state: State = .checking

    private let reader: (any FileManagementCapabilityReading)?
    private let isSwitchedOn: @MainActor () -> Bool

    /// - Parameters:
    ///   - reader: 主機服務連線;沒有(還沒確認的主機、沒有傳輸的組合)時視為舊主機。
    ///   - isSwitchedOn: 這台主機的檔案管理開關(正式組合由 `HostMember` 接上 `FileManagementSwitchModel`;預設視為開著,只給不管開關的測試用)。
    public init(reader: (any FileManagementCapabilityReading)?, isSwitchedOn: @escaping @MainActor () -> Bool = { true }) {
        self.reader = reader
        self.isSwitchedOn = isSwitchedOn
    }

    /// 重新判斷。優先序:離線、沒有旗標(要更新)、開關沒開、可用。離線時不留舊結果。
    public func refresh() async {
        guard let reader else {
            state = .needsNewerHostService(installedVersion: nil)
            return
        }
        do {
            switch try await reader.fileManagementCapability() {
            case .available:
                state = isSwitchedOn() ? .available : .switchedOff
            case .needsNewerHostService(let installed):
                state = .needsNewerHostService(installedVersion: installed)
            }
        } catch is CancellationError {
            // 被取消(畫面離開):維持原狀態。
        } catch {
            state = .offline
        }
    }
}
