import Foundation

public enum HostReach: Sendable, Equatable {
    case sameNetwork
    case tailscale
    case anywhere

    public init?(host: String) {
        var name = host.trimmingCharacters(in: .whitespaces).lowercased()
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        if name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty else { return nil }
        if name.contains(":") {
            guard let reach = Self.ipv6(name) else { return nil }
            self = reach
        } else if let octets = Self.ipv4(name) {
            self = Self.reach(of: octets)
        } else if let reach = Self.name(name) {
            self = reach
        } else {
            return nil
        }
    }

    static func ipv4(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { part -> Int? in
            guard (1...3).contains(part.count), part.utf8.allSatisfy({ (48...57).contains($0) }), part.count == 1 || part.first != "0",
                let value = Int(part), value <= 255
            else { return nil }
            return value
        }
        return octets.count == 4 ? octets : nil
    }

    static func isIPv6(_ text: String) -> Bool {
        let halves = text.components(separatedBy: "::")
        guard halves.count <= 2 else { return false }
        let groups = halves.map { $0.isEmpty ? [] : $0.components(separatedBy: ":") }
        let isHex = groups.joined().allSatisfy { group in
            (1...4).contains(group.utf8.count) && group.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) }
        }
        let count = groups.joined().count
        return isHex && (halves.count == 2 ? count <= 7 : count == 8)
    }

    private static func reach(of octets: [Int]) -> HostReach {
        switch (octets[0], octets[1]) {
        case (100, 64...127): .tailscale
        case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31): .sameNetwork
        default: .anywhere
        }
    }

    private static func ipv6(_ text: String) -> HostReach? {
        guard isIPv6(text) else { return nil }
        if text.hasPrefix("fd7a:115c:a1e0:") { return .tailscale }
        if text == "::1" { return .sameNetwork }
        guard let first = text.components(separatedBy: ":").first, first.count == 4 else { return nil }
        return ["fc", "fd", "fe8", "fe9", "fea", "feb"].contains(where: first.hasPrefix) ? .sameNetwork : nil
    }

    private static func name(_ text: String) -> HostReach? {
        if text == "localhost" { return .sameNetwork }
        if text.hasSuffix(".ts.net") { return .tailscale }
        guard text.contains(".") else { return nil }
        let local = [".local", ".lan", ".home", ".home.arpa", ".internal", ".corp"]
        if local.contains(where: text.hasSuffix) { return .sameNetwork }
        guard let last = text.split(separator: ".").last, last.contains(where: { !$0.isNumber }) else { return nil }
        return .anywhere
    }
}

/// 使用者自己的主機位址(網域或 IP):家裡的、對外的都可以,Tailscale 的另外處理。會進到主機指令,只收嚴格檢查過的 ASCII。
public struct HostOwnAddress: Sendable, Equatable {
    public enum Problem: Error, Sendable, Equatable {
        case invalid
        case tailscale
    }

    public enum Scope: Sendable, Equatable {
        case sameNetwork
        case anywhere
        /// 沒有網域的單一名稱(`studio-mac`):只在同一個網路認得。
        case singleName
    }

    public let host: String
    public var port: Int?
    public let scope: Scope

    /// 只有從外面連得到的位址才需要路由器轉送。
    public var needsRouter: Bool { scope == .anywhere }

    /// 欄位組出的主機服務位址;Tailscale 或進不了主機指令的寫法回 nil。
    package init?(_ address: HostServiceAddress) {
        let name = address.hostName
        let host = name.contains(":") && !name.hasPrefix("[") ? "[\(name)]" : name
        do {
            try self.init("\(host):\(address.port)")
        } catch {
            return nil
        }
    }

    public init(_ text: String) throws(Problem) {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if rest.hasPrefix("https://") { rest.removeFirst("https://".count) }
        if rest.hasSuffix("/") { rest.removeLast() }

        var portText: String?
        if rest.hasPrefix("[") {
            guard let end = rest.firstIndex(of: "]") else { throw .invalid }
            let tail = rest[rest.index(after: end)...]
            host = String(rest[rest.index(after: rest.startIndex)..<end])
            guard HostReach.isIPv6(host), tail.isEmpty || tail.hasPrefix(":") else { throw .invalid }
            if !tail.isEmpty { portText = String(tail.dropFirst()) }
        } else if HostReach.isIPv6(rest) {
            host = rest
        } else {
            let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
            guard let first = parts.first, parts.count <= 2 else { throw .invalid }
            host = try Self.normalizedName(String(first))
            if parts.count == 2 { portText = String(parts[1]) }
        }
        if let portText {
            guard (1...5).contains(portText.utf8.count), portText.utf8.allSatisfy({ (48...57).contains($0) }),
                let value = Int(portText), (1...65_535).contains(value)
            else { throw .invalid }
            port = value
        } else {
            port = nil
        }
        let reach = HostReach(host: host)
        if reach == .tailscale { throw .tailscale }
        let isAddress = HostReach.isIPv6(host) || HostReach.ipv4(host) != nil || Self.isDomain(host)
        guard isAddress || Self.isSingleName(host) else { throw .invalid }
        scope = reach == .sameNetwork ? .sameNetwork : isAddress ? .anywhere : .singleName
    }

    /// 去掉網域結尾的點;非英文名稱經系統 URL 轉成 punycode,之後照同一套嚴格規則檢查(指令裡只會出現 ASCII)。
    static func normalizedName(_ text: String) throws(Problem) -> String {
        var name = text
        if name.unicodeScalars.contains(where: { !$0.isASCII }) {
            // 這些字元會讓 URL 把一部分當成路徑或帳號而悄悄丟掉,轉換前就擋下。
            guard !name.contains(where: { $0.isWhitespace || "/?#@[]\\%".contains($0) }),
                let encoded = URLComponents(string: "https://\(name)")?.encodedHost
            else { throw .invalid }
            name = encoded.lowercased()
        }
        if name.hasSuffix(".") { name.removeLast() }
        return name
    }

    private static func isDomain(_ text: String) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard text.utf8.count <= 253, labels.count >= 2, labels.last?.contains(where: \.isLetter) == true else { return false }
        return labels.allSatisfy(isLabel)
    }

    private static func isSingleName(_ text: String) -> Bool { isLabel(text[...]) && text.contains(where: \.isLetter) }

    private static func isLabel(_ label: Substring) -> Bool {
        (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
            && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
    }
}

/// 從外面連回主機用的位址:`HostOwnAddress` 裡只收對外的那一種。
public struct HostPublicAddress: Sendable, Equatable {
    public enum Problem: Error, Sendable, Equatable {
        case invalid
        case sameNetwork
        case tailscale
    }

    public let address: HostOwnAddress
    public var host: String { address.host }
    public var port: Int? { address.port }

    package init?(_ address: HostServiceAddress) {
        guard let own = HostOwnAddress(address), own.needsRouter else { return nil }
        self.address = own
    }

    public init(_ text: String) throws(Problem) {
        do {
            address = try HostOwnAddress(text)
        } catch {
            throw error == .tailscale ? .tailscale : .invalid
        }
        switch address.scope {
        case .anywhere: break
        case .sameNetwork: throw .sameNetwork
        case .singleName: throw .invalid
        }
    }
}
