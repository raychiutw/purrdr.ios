import Foundation

/// 第三方套件清單的一筆(#802):`licenses.json` 的唯一來源,NOTICE 與 app 的授權頁都由它產生。
public struct ThirdPartyPackage: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let version: String
    /// SPDX 識別字,例如 `BSD-3-Clause`、`MIT`、`Apache-2.0`。
    public let license: String
    public let sourceURL: String
    /// 授權全文的檔案,相對於 `Resources/`(也是 app bundle 內的路徑)。
    public let licenseFile: String
    /// 包進 app 的 `Resources/` 子資料夾(相對於 `Resources/`);由 SwiftPM 解析的套件沒有資源就留空。
    public let resources: [String]
}

/// 清單檔格式錯誤。
public enum ThirdPartyManifestError: Error, Equatable {
    case malformed
    case duplicateID(String)
    case emptyField(id: String, field: String)
    case manifestMissing
    case licenseFileMissing(id: String, path: String)
}

/// 解析後的清單。
public struct ThirdPartyManifest: Equatable, Sendable {
    public let packages: [ThirdPartyPackage]

    public init(jsonData: Data) throws {
        packages = []
    }
}

/// NOTICE 檔內容產生器。
public enum ThirdPartyNotice {
    public static func render(packages: [ThirdPartyPackage], licenseText: (ThirdPartyPackage) -> String) -> String {
        ""
    }
}

/// 授權頁的一筆:套件加授權全文。
public struct ThirdPartyLicenseEntry: Equatable, Sendable, Identifiable {
    public let package: ThirdPartyPackage
    public let text: String
    public var id: String { package.id }
}

/// 從 bundle 讀出清單與授權全文。
public enum ThirdPartyLicenseCatalog {
    public static let manifestPath = "ThirdParty/licenses.json"

    public static func load(readResource: (String) -> Data?) throws -> [ThirdPartyLicenseEntry] {
        []
    }
}
