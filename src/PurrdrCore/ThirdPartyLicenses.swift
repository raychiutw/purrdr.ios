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
    /// 這筆涵蓋的 SwiftPM 套件識別字(`Package.resolved` 的 `identity`,小寫);不是 SwiftPM 相依就留空。
    public let pins: [String]

    private enum CodingKeys: String, CodingKey {
        case id, name, version, license, sourceURL, licenseFile, resources, pins
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        version = try container.decode(String.self, forKey: .version)
        license = try container.decode(String.self, forKey: .license)
        sourceURL = try container.decode(String.self, forKey: .sourceURL)
        licenseFile = try container.decode(String.self, forKey: .licenseFile)
        resources = try container.decode([String].self, forKey: .resources)
        pins = try container.decodeIfPresent([String].self, forKey: .pins) ?? []
    }
}

/// 明確排除的 SwiftPM 套件:解析得到、但不會編進 app(例如只給命令列工具用的相依)。
public struct ThirdPartyExcludedPin: Codable, Equatable, Sendable {
    public let identity: String
    public let reason: String

    public init(identity: String, reason: String) {
        self.identity = identity
        self.reason = reason
    }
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
    /// 明確排除的 SwiftPM 套件(要寫理由)。
    public let excludedPins: [ThirdPartyExcludedPin]

    private struct Document: Decodable {
        let packages: [ThirdPartyPackage]
        let excludedPins: [ThirdPartyExcludedPin]?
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
        for excluded in document.excludedPins ?? [] where excluded.identity.isEmpty || excluded.reason.trimmingCharacters(in: .whitespaces).isEmpty {
            throw ThirdPartyManifestError.emptyField(id: excluded.identity, field: "excludedPins.reason")
        }
        packages = document.packages
        excludedPins = document.excludedPins ?? []
    }

    /// 清單涵蓋的 SwiftPM 識別字(登記的加上明確排除的)。
    public var coveredPinIdentities: Set<String> {
        Set(packages.flatMap(\.pins)).union(excludedPins.map(\.identity))
    }

    /// `identities` 之中沒被清單涵蓋的(排序後)。
    public func uncoveredPins(_ identities: [String]) -> [String] {
        let covered = coveredPinIdentities
        return Set(identities).subtracting(covered).sorted()
    }
}

/// 讀 SwiftPM 的相依資訊,給守門測試用。
public enum SwiftPMPins {
    /// `Package.resolved`(v1 的 `package`、v2/v3 的 `identity`)裡每個 pin 的識別字。
    public static func identities(inResolved data: Data) throws -> [String] {
        struct Pin: Decodable {
            let identity: String?
            let package: String?
            let repositoryURL: String?
        }
        struct Pins: Decodable {
            let pins: [Pin]
        }
        struct Resolved: Decodable {
            let pins: [Pin]?
            let object: Pins?
        }
        let resolved = try JSONDecoder().decode(Resolved.self, from: data)
        return (resolved.pins ?? resolved.object?.pins ?? []).compactMap { pin in
            if let identity = pin.identity { return identity.lowercased() }
            // v1 沒有 identity:用網址最後一段(`package` 是顯示名稱,不可靠)。
            return pin.repositoryURL.flatMap(identity(fromURL:))
        }
    }

    private static func identity(fromURL url: String) -> String? {
        guard let last = url.split(separator: "/").last else { return nil }
        let name = last.hasSuffix(".git") ? String(last.dropLast(4)) : String(last)
        return name.isEmpty ? nil : name.lowercased()
    }

    /// `Package.swift` 裡 `.package(url:` 宣告的直接相依識別字(網址最後一段、去掉 `.git`、小寫)。
    public static func declaredIdentities(inPackageSwift source: String) -> [String] {
        source.split(separator: "\n").compactMap { line in
            let code = line.trimmingCharacters(in: .whitespaces)
            guard code.hasPrefix(".package(url:") else { return nil }
            let parts = code.split(separator: "\"", omittingEmptySubsequences: false)
            guard parts.count > 1 else { return nil }
            return identity(fromURL: String(parts[1]))
        }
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
