import Foundation

/// App 識別(ADR-0035、#1320):所有由 bundle id 衍生的字串(Keychain 服務名、App Group、URL scheme、log subsystem、佇列標籤)集中在這裡。
/// 純值、只用 Foundation,放在無依賴的 `PurrdrNotificationContent`,讓 Core、Features、app 與兩個 extension 共用。
///
/// 正式 App(`com.raychiu.purrdr`)衍生出的字串與重構前寫死的字面值逐一相同(舊使用者的 Keychain 與 App Group 資料不得失效,
/// `AppIdentityTests` 釘住);Beta App(`com.raychiu.purrdr.beta`)的每一項都帶 beta,兩顆 App 資料完全隔離。
public struct AppIdentity: Equatable, Sendable {
    /// 主 App 的 bundle id(已去掉 extension 後綴):`com.raychiu.purrdr` 或 `com.raychiu.purrdr.beta`。
    public let appBundleID: String

    public static let productionBundleID = "com.raychiu.purrdr"
    public static let betaBundleID = "com.raychiu.purrdr.beta"
    /// 通知服務與小工具 extension 的 bundle id 後綴(接在主 App 的 bundle id 後面)。
    private static let extensionSuffixes = [".notification-service", ".widgets"]
    /// 主機端產生的配對 QR code 目前一律是這個 scheme(Beta 頻道改版前,Beta App 也要認得,ADR-0035)。
    private static let productionScheme = "purrdr"

    /// 由 bundle id 建立。extension 的 bundle id 換算成它所屬的主 App;認不得的(測試宿主、沒有 bundle id)一律當正式 App。
    public init(bundleID: String?) {
        var id = bundleID ?? ""
        for suffix in Self.extensionSuffixes where id.hasSuffix(suffix) {
            id.removeLast(suffix.count)
            break
        }
        appBundleID = (id == Self.betaBundleID) ? Self.betaBundleID : Self.productionBundleID
    }

    /// 目前執行中的 App(主 App 或它的 extension)。
    public static var current: AppIdentity { AppIdentity(bundleID: Bundle.main.bundleIdentifier) }

    public var isBeta: Bool { appBundleID == Self.betaBundleID }

    /// Keychain 的 service:沒有 `kind` 是 `<bundle id>`,否則 `<bundle id>.<kind>`(例:`host`、`device-token`)。
    public func keychainService(_ kind: String? = nil) -> String {
        kind.map { "\(appBundleID).\($0)" } ?? appBundleID
    }

    /// 主 App、通知服務與小工具共用的 App Group:`group.<bundle id>`。
    public var appGroup: String { "group.\(appBundleID)" }

    /// 深層連結的 scheme:正式 `purrdr`、Beta `purrdr-beta`。
    public var urlScheme: String { isBeta ? "purrdr-beta" : Self.productionScheme }

    /// 這個 App 解析連結時接受的 scheme:自己的,Beta 另外接受主機端還沒改版的 `purrdr`。
    public var acceptedLinkSchemes: [String] { isBeta ? [urlScheme, Self.productionScheme] : [urlScheme] }

    /// `os.Logger` 的 subsystem(Console 以它篩選)。
    public var logSubsystem: String { appBundleID }

    /// `DispatchQueue` 的標籤:`<bundle id>.<name>`。
    public func queueLabel(_ name: String) -> String { "\(appBundleID).\(name)" }

    /// 重裝時要清掉的 Keychain service(不含重裝標記本身)。`purrdr.offlineQueue` 不帶 bundle id,沿用原名(Keychain 本來就依 App 隔離)。
    public var purgeKeychainServices: [String] {
        [keychainService("host"), keychainService("host-secret"), keychainService("device-key"), keychainService("device-token"),
         keychainService(), "purrdr.offlineQueue"]
    }
}
