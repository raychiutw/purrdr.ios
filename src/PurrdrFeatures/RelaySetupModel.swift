import Foundation
import Observation
import PurrdrCore

/// 第一台主機的中繼引導(purrdr.ios#1330、purrdr.host#329、purrdr.host#ADR-0032):
/// 選中繼服務 → 主機上安裝 Purrdr(可略過)→ app 產生設定碼(主機中繼金鑰只在這一步短暫持有)→ 使用者在主機上執行 `purrdr relay set` 貼上 →
/// 掃主機顯示的配對 QR → 在主機終端機輸入手機上的驗證碼核准 → 存下主機與這台裝置的 app 金鑰。
///
/// 只管狀態:部署與清單用 `RelayBindingModel`,配對用 `RelayPairingModel`。沒有 Cloudflare 權杖的手機(家人的、備用的)
/// 直接 `scanExistingHost()` 掃已設定好的主機的 QR,不需要中繼服務清單。
@MainActor
@Observable
public final class RelaySetupModel {
    public enum Step: Equatable, Sendable {
        case chooseService
        /// 主機上安裝 Purrdr(#1581):已安裝的直接往下;這一步還沒有設定碼。
        case install
        /// 顯示設定碼與要在主機上執行的指令。
        case showCode
        /// 掃主機的配對 QR、等核准。
        case scanning
    }

    public enum Problem: Equatable, Sendable {
        /// 手機上記的中繼服務網址不合規格:要重新部署。
        case invalidServiceURL
    }

    /// 「在設定碼頁」與「持有設定碼」是同一個狀態:沒有設定碼就不可能在設定碼頁,離開那一頁金鑰一定丟掉。
    private enum State {
        case chooseService
        case install
        case showCode(RelaySetupCode)
        case scanning
    }

    private var state: State = .chooseService
    public var step: Step {
        switch state {
        case .chooseService: .chooseService
        case .install: .install
        case .showCode: .showCode
        case .scanning: .scanning
        }
    }
    public private(set) var problem: Problem?
    /// 目前的設定碼(含主機中繼金鑰);離開顯示頁、開始掃描、完成或離開引導時立刻丟掉,不進 log。
    public var setupCode: RelaySetupCode? {
        if case .showCode(let code) = state { code } else { nil }
    }
    /// 最後選的中繼服務帳號(掃描時按返回要回到它);直接掃已設定好的主機時是 `nil`。
    public private(set) var selectedAccountID: String?
    /// 使用者替這台主機取的名稱;留白用預設名稱。
    public var hostName = ""
    /// 安裝步驟預設顯示哪個系統的指令。
    public var system: HostOperatingSystem = .macOS

    public let binding: RelayBindingModel
    public let pairing: RelayPairingModel

    public init(binding: RelayBindingModel, pairing: RelayPairingModel) {
        self.binding = binding
        self.pairing = pairing
    }

    /// 這支手機上的中繼服務(沒有就由畫面引導貼 Cloudflare 權杖部署)。
    public var services: [RelayService] { binding.services }

    /// 要在主機終端機執行的指令;設定碼從 stdin 貼上,不放在命令列。
    public var hostCommand: String { RelaySetupCode.hostCommand }

    /// 選一個中繼服務,進到安裝步驟。清單裡沒有該帳號、或網址壞掉都停在原地。
    public func select(accountID: String) {
        problem = nil
        guard let service = binding.services.first(where: { $0.accountID == accountID }) else { return }
        guard RelayServiceURL.httpsText(from: service.relayURL) != nil else {
            problem = .invalidServiceURL
            return
        }
        selectedAccountID = accountID
        state = .install
    }

    private func showCode(for accountID: String) {
        guard let service = binding.services.first(where: { $0.accountID == accountID }),
            let code = RelaySetupCode.make(relayURL: service.relayURL)
        else {
            backToServices()
            return
        }
        state = .showCode(code)
    }

    /// 安裝步驟按下一步(已裝好或已經裝過):現在才產生設定碼,金鑰停留時間不因安裝耗時變長。
    public func finishInstall() {
        guard step == .install, let accountID = selectedAccountID else { return }
        showCode(for: accountID)
    }

    /// 回上一步:設定碼丟掉,再選會產生新的(新金鑰、新房間)。
    public func backToServices() {
        problem = nil
        state = .chooseService
    }

    /// 使用者說已在主機上貼好設定碼:丟掉設定碼,記住預期的房間 id(之後掃到別台主機的 QR 不配對),進到掃 QR。
    public func beginScanning() {
        guard let roomID = setupCode?.roomID else { return }
        startScanning(expecting: roomID)
    }

    /// 主機已經設好(例如家人的手機要連已設好的主機):不產生設定碼,直接掃它的配對 QR。
    public func scanExistingHost() {
        selectedAccountID = nil
        startScanning(expecting: nil)
    }

    /// 掃 QR 那一步按返回(實機:原本回不去、只能重開 app):配對中斷,回到顯示設定碼。
    /// 設定碼的金鑰在進掃描時就丟掉了,所以回來是**新的**設定碼(新金鑰、新房間),要在主機重新貼一次;
    /// 直接掃已設定好的主機(沒選中繼服務)則回到選中繼服務。
    public func backFromScanning() {
        pairing.reset()
        if let accountID = selectedAccountID, binding.services.contains(where: { $0.accountID == accountID }) {
            showCode(for: accountID)
        } else {
            backToServices()
        }
    }

    /// 離開引導(系統返回、切分頁、關閉):配對中斷;在設定碼頁的話金鑰丟掉、退回安裝步驟,再進來重新產生。
    public func finish() {
        if case .showCode = state { state = .install }
        pairing.cancel()
    }

    private func startScanning(expecting roomID: String?) {
        let trimmed = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        pairing.reset()
        pairing.expect(roomID: roomID, hostName: trimmed.isEmpty ? nil : trimmed)
        state = .scanning
    }
}

extension RelaySetupModel: Identifiable {
    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}
