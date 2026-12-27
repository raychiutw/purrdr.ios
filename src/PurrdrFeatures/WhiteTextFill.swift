import PurrdrDesign
import PurrdrNotificationContent
import SwiftUI

/// 白字底(`whiteTextFill` 用途:徽章、頭像)與它上面的字色。只有這裡列出的 token 拿得到白字,
/// 所以白字配到別的底色上會編不過;對比由 `TokenContrastTests` 以白字計算。
struct WhiteTextFill: Equatable, Sendable {
    let token: PaletteColor

    private init(_ token: PaletteColor) {
        self.token = token
    }

    static let badge = WhiteTextFill(.badge)
    static let avatar1 = WhiteTextFill(.avatar1)
    static let avatar2 = WhiteTextFill(.avatar2)
    static let avatar3 = WhiteTextFill(.avatar3)
    static let avatar4 = WhiteTextFill(.avatar4)
    static let avatar5 = WhiteTextFill(.avatar5)
    static let avatar6 = WhiteTextFill(.avatar6)
    static let all = [badge, avatar1, avatar2, avatar3, avatar4, avatar5, avatar6]

    /// 頭像底色 `avatar-1…6`。
    static func avatar(slot: AgentAvatarSlot) -> WhiteTextFill {
        switch slot {
        case .slot1: avatar1
        case .slot2: avatar2
        case .slot3: avatar3
        case .slot4: avatar4
        case .slot5: avatar5
        case .slot6: avatar6
        }
    }

    var color: Color { token.color }
    var textColor: Color { PaletteColor.onFill.color }
}
