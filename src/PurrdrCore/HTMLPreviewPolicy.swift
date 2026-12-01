import Foundation

/// 聊天內 HTML 預覽的請求放行判斷(#772、ADR-0021):只放行允許清單 CDN 的 https。純邏輯。
public enum HTMLPreviewPolicy {
    public enum Decision: Sendable, Equatable {
        case allow
        case block(BlockReason)
    }

    public enum BlockReason: Sendable, Equatable {
        case insecureScheme
        case schemeNotAllowed
        case hostNotAllowed
        case mainFrameNavigation
    }

    /// jsDelivr、cdnjs、unpkg、Google Fonts 的實際主機;完全比對,不放行子網域。
    public static let allowedHosts: [String] = [
        "cdn.jsdelivr.net", "fastly.jsdelivr.net", "cdnjs.cloudflare.com", "unpkg.com",
        "fonts.googleapis.com", "fonts.gstatic.com",
    ]

    /// 判斷子資源請求(含重新導向後的網址)能不能放行。
    public static func decide(_ url: URL) -> Decision {
        guard let scheme = url.scheme?.lowercased() else { return .block(.schemeNotAllowed) }
        switch scheme {
        case "data", "blob":
            return .allow
        case "about":
            return url.absoluteString.lowercased() == "about:blank" ? .allow : .block(.schemeNotAllowed)
        case "http":
            return .block(.insecureScheme)
        case "https":
            return isAllowedHttpsHost(url) ? .allow : .block(.hostNotAllowed)
        default:
            return .block(.schemeNotAllowed)
        }
    }

    /// 重新導向的目標要重新判斷,不因來源在允許清單就放行。
    public static func decideRedirect(from source: URL, to target: URL) -> Decision {
        decide(target)
    }

    /// 主框架導覽:只有初次載入(about:blank)可過,點連結跳走一律擋。
    public static func decideMainFrameNavigation(_ url: URL) -> Decision {
        url.absoluteString.lowercased() == "about:blank" ? .allow : .block(.mainFrameNavigation)
    }

    /// `WKContentRuleList` 規則:先擋全部,再逐一放行允許清單與頁面內 scheme。
    public static var contentRuleListJSON: String {
        var allowFilters = allowedHosts.map { host in
            let escapedHost = host.replacingOccurrences(of: ".", with: #"\."#)
            return "^https://\(escapedHost)/"
        }
        allowFilters.append(contentsOf: ["^data:", "^blob:"])
        var rules: [[String: Any]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        for filter in allowFilters {
            rules.append(["trigger": ["url-filter": filter], "action": ["type": "ignore-previous-rules"]])
        }
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func isAllowedHttpsHost(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil,
              components.port == nil || components.port == 443,
              var host = components.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        return allowedHosts.contains(host)
    }
}
