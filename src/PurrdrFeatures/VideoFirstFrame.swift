import AVFoundation
import CoreGraphics
import Foundation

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
