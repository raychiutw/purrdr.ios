import Foundation

/// 中繼服務在 WebSocket 上送的控制通知(JSON 文字,#1068):
/// `{"type":"peer","state":"up"|"down"}`、`{"type":"dropped","reason":"host_offline"}`。
/// 以 JSON 解析、比對欄位值,不拿字串 `contains` 比對(欄位值或其他欄位剛好含 "down" 也不會誤判)。
package enum RelayControlNotice: Equatable, Sendable {
    case peerUp
    case peerDown
    /// 中繼把這條連線丟掉(例如主機離線)。
    case dropped(reason: String?)
    /// 不是 JSON、不是物件或不認得的種類:略過。
    case unknown

    package init(parsing text: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let type = object["type"] as? String
        else {
            self = .unknown
            return
        }
        switch type {
        case "peer":
            switch object["state"] as? String {
            case "up": self = .peerUp
            case "down": self = .peerDown
            default: self = .unknown
            }
        case "dropped":
            self = .dropped(reason: object["reason"] as? String)
        default:
            self = .unknown
        }
    }

    /// 主機這一端不在線:這條線等不到東西。
    package var meansHostUnreachable: Bool {
        switch self {
        case .peerDown, .dropped: true
        case .peerUp, .unknown: false
        }
    }
}
