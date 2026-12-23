import SwiftUI

/// 小工具與即時動態看得到的顏色角色:和 App 是同一張表(值與四種外觀都在 `TokenTable`)。
/// 型別化的列舉:打錯名稱編不過,不在執行時查字串。
public enum WidgetColor: CaseIterable, Sendable {
    case ink, inkSecondary, statusNeedsYou, statusWorking, statusIdle, onFill, avatarDotRing
    case avatar1, avatar2, avatar3, avatar4, avatar5, avatar6

    var token: Token {
        switch self {
        case .ink: .ink
        case .inkSecondary: .inkSecondary
        case .statusNeedsYou: .statusNeedsYou
        case .statusWorking: .statusWorking
        case .statusIdle: .statusIdle
        case .onFill: .onFill
        case .avatarDotRing: .avatarDotRing
        case .avatar1: .avatar1
        case .avatar2: .avatar2
        case .avatar3: .avatar3
        case .avatar4: .avatar4
        case .avatar5: .avatar5
        case .avatar6: .avatar6
        }
    }

    public var color: Color { token.color }
}
