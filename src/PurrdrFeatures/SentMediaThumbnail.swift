import AVFoundation
import CoreGraphics
import Foundation
import PurrdrAgentFeatures

/// 使用者送出的圖片(手機沒有副本、經主機讀回)在縮圖區的顯示決定(#937)。
/// 不再無聲退回「Image」標籤:主機服務太舊要說明更新後才看得到,讀取或解碼失敗要有重試入口。
struct SentImageDisplay {
    let state: AgentFileLoads.State?
    /// 載入成功但解不出圖。
    var decodeFailed = false

    /// 縮圖區的說明;縮圖或載入中時 `nil`。
    var note: String? {
        switch state {
        case .unsupported: String(localized: "Update the host service to see thumbnails.")
        case .loaded: decodeFailed ? String(localized: "Couldn’t load the image.") : nil
        case .loading, nil: nil
        default: AgentImageCardDisplay(state: state).note
        }
    }

    var offersLoad: Bool { AgentImageCardDisplay(state: state).offersLoad }
    var offersRetry: Bool { state == .failed || (decodeFailed && isLoaded) }
    var isLoading: Bool {
        switch state {
        case nil, .loading: true
        case .loaded: !decodeFailed
        default: false
        }
    }

    private var isLoaded: Bool { if case .loaded = state { true } else { false } }
}

/// 影片的第一格畫面(#937):使用者送出的影片以它當縮圖。
enum VideoFirstFrame {
    /// 取第一格,長邊不超過 `maxPixels`;讀不出(壞檔、沒有影像軌)回 `nil`。
    static func extract(from url: URL, maxPixels: Int) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
        return try? await generator.image(at: .zero).image
    }
}
