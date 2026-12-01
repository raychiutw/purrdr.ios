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

/// 清單或授權檔有問題。
public enum ThirdPartyManifestError: Error, Equatable {
    case malformed
    case duplicateID(String)
    case emptyField(id: String, field: String)
    case manifestMissing
    case licenseFileMissing(id: String, path: String)
}

/// 解析並驗證後的清單。
public struct ThirdPartyManifest: Equatable, Sendable {
    public let packages: [ThirdPartyPackage]

    private struct Document: Decodable {
        let packages: [ThirdPartyPackage]
    }

    /// 解析 `licenses.json`;id 重複或必填欄位是空字串就丟錯。
    public init(jsonData: Data) throws {
        guard let document = try? JSONDecoder().decode(Document.self, from: jsonData) else {
            throw ThirdPartyManifestError.malformed
        }
        var seenIDs = Set<String>()
        for package in document.packages {
            let requiredFields = [
                ("id", package.id), ("name", package.name), ("version", package.version),
                ("license", package.license), ("sourceURL", package.sourceURL), ("licenseFile", package.licenseFile),
            ]
            if let empty = requiredFields.first(where: { $0.1.trimmingCharacters(in: .whitespaces).isEmpty }) {
                throw ThirdPartyManifestError.emptyField(id: package.id, field: empty.0)
            }
            guard seenIDs.insert(package.id).inserted else {
                throw ThirdPartyManifestError.duplicateID(package.id)
            }
        }
        packages = document.packages
    }
}

/// NOTICE 檔內容產生器。
public enum ThirdPartyNotice {
    private static let header = """
    Purrdr 包含下列第三方軟體。各套件的授權全文附在後面。
    This product includes the third-party software listed below. Each license is reproduced in full.
    """

    private static let separator = String(repeating: "=", count: 72)

    /// 依清單順序產生 NOTICE;同樣的輸入一定得到同樣的輸出(守門測試逐字比對)。
    public static func render(packages: [ThirdPartyPackage], licenseText: (ThirdPartyPackage) -> String) -> String {
        var sections = [header]
        for package in packages {
            let text = licenseText(package).trimmingCharacters(in: .whitespacesAndNewlines)
            sections.append("""
            \(separator)
            \(package.name) \(package.version)
            License: \(package.license)
            Source: \(package.sourceURL)
            \(separator)

            \(text)
            """)
        }
        return sections.joined(separator: "\n\n") + "\n"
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
    /// 清單在 `Resources/` 底下的路徑(也是 bundle 內的路徑)。
    public static let manifestPath = "ThirdParty/licenses.json"

    /// `readResource` 以 bundle 內的相對路徑讀檔,讀不到回 `nil`。授權全文缺檔就丟錯,不顯示空白授權。
    public static func load(readResource: (String) -> Data?) throws -> [ThirdPartyLicenseEntry] {
        guard let manifestData = readResource(manifestPath) else {
            throw ThirdPartyManifestError.manifestMissing
        }
        let manifest = try ThirdPartyManifest(jsonData: manifestData)
        return try manifest.packages.map { package in
            guard let data = readResource(package.licenseFile), let text = String(data: data, encoding: .utf8) else {
                throw ThirdPartyManifestError.licenseFileMissing(id: package.id, path: package.licenseFile)
            }
            return ThirdPartyLicenseEntry(package: package, text: text)
        }
    }
}
