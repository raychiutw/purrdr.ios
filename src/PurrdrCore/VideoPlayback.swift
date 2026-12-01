import Foundation

/// AVPlayer 能播的影片容器(#773)。
public enum VideoContainer: Sendable, Equatable {
    case mp4, quickTime, m4v

    /// 看檔案開頭的 ftyp 品牌(不看副檔名);不是可播的容器回 `nil`。
    public static func detect(_ header: Data) -> VideoContainer? { nil }

    /// 副檔名是否可能是可播的容器(下載前的粗篩;下載後以 `detect` 為準)。
    public static func isPlayable(fileExtension: String) -> Bool { false }
}

/// 一支影片要怎麼處理:大小與格式的決定(#773)。
public enum VideoPlaybackPlan: Sendable, Equatable {
    case tapToPlay(size: Int?)
    case unsupportedFormat
    case tooLarge(size: Int)

    public static func make(fileExtension: String, size: Int?) -> VideoPlaybackPlan { .unsupportedFormat }
}

/// 影片讀不到或播不了時,畫面要說明的原因(#773)。
public enum VideoFailure: Sendable, Equatable {
    case tooLarge(size: Int)
    case missing
    case denied
    case unsupportedHost
    case unsupportedFormat
    case failed

    public init?(_ problem: HostFileProblem) { self = .failed }

    /// 點一下可以再試。
    public var canRetry: Bool { false }
}

/// 影片卡片的播放狀態與事件(#773):純邏輯,AVPlayer 只套用 `VideoPlaybackEffect`。
public struct VideoPlaybackState: Sendable, Equatable {
    public enum PauseReason: Sendable, Equatable { case partlyVisible, background }
    public enum Phase: Sendable, Equatable {
        case idle, loading, playing, paused(PauseReason), failed(VideoFailure)
    }

    /// 可見比例到這個值以上才播放。
    public static let playThreshold = 0.5

    public var phase: Phase = .idle
    public var visibleFraction: Double = 0

    public init() {}
}

public enum VideoPlaybackEvent: Sendable, Equatable {
    case tapPlay
    case downloaded(header: Data)
    case downloadFailed(HostFileProblem)
    case visibility(Double)
    case appBackgrounded
}

public enum VideoPlaybackEffect: Sendable, Equatable {
    case startDownload, cancelDownload, play, pause, releasePlayer
}

public enum VideoPlaybackReducer {
    public static func reduce(_ state: inout VideoPlaybackState, _ event: VideoPlaybackEvent) -> [VideoPlaybackEffect] { [] }
}

/// 卡片高度在所有狀態都一樣,載入完成換上播放器時列表不跳(#773)。
public enum VideoCardLayout {
    public static func height(forWidth width: Double, phase: VideoPlaybackState.Phase) -> Double { 0 }
}
