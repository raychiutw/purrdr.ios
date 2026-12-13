import Foundation

/// 建立 Cloudflare API 權杖的網頁連結,預先勾好部署需要的權限(`Workers Scripts: Edit`、`Account Settings: Read`)。
public enum CloudflareTokenLink {
    public static var url: URL {
        var components = URLComponents(string: "https://dash.cloudflare.com/profile/api-tokens")!
        components.queryItems = [
            URLQueryItem(name: "permissionGroupKeys", value: #"[{"key":"workers_scripts","type":"edit"},{"key":"account_settings","type":"read"}]"#),
            URLQueryItem(name: "name", value: "Purrdr"),
        ]
        return components.url!
    }
}
