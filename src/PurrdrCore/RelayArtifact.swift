import Foundation

/// 打包進 app 的中繼產物(`scripts/sync-purrdr-relay.sh` 從 purrdr.server 的 `npm run build:relay` 同步來):程式本體與上傳 metadata。
public struct RelayArtifact: Sendable, Equatable {
    public let version: String
    public let mainModule: String
    public let module: Data
    private let initialMetadata: RelayMetadataValue
    private let updateMetadata: RelayMetadataValue

    /// - Parameter manifestData: `manifest.json` 的內容。
    /// - Parameter module: `index.js` 的內容。
    public init(manifestData: Data, module: Data) throws {
        guard let manifest = try? JSONDecoder().decode(Manifest.self, from: manifestData) else { throw RelayArtifactError.malformedManifest }
        version = manifest.version
        mainModule = manifest.mainModule
        initialMetadata = manifest.initialMetadata
        updateMetadata = manifest.updateMetadata
        self.module = module
    }

    /// 上傳用的 `metadata` JSON:首次部署帶 DO migration,更新不帶。
    public func metadata(initial: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(initial ? initialMetadata : updateMetadata)
    }

    private struct Manifest: Decodable {
        var version: String
        var mainModule: String
        var initialMetadata: RelayMetadataValue
        var updateMetadata: RelayMetadataValue
    }
}

public enum RelayArtifactError: Error, Equatable {
    case malformedManifest
}

/// manifest 內 metadata 的 JSON 值(原樣帶回上傳)。
enum RelayMetadataValue: Codable, Sendable, Equatable {
    case object([String: RelayMetadataValue])
    case array([RelayMetadataValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([RelayMetadataValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: RelayMetadataValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}
