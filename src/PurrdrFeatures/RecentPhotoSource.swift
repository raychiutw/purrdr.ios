import PurrdrNotificationContent
import Foundation
import SwiftUI
#if canImport(Photos)
import Photos
#endif
#if canImport(UIKit)
import UIKit
#endif

/// 「＋附加」面板上方最近照片的來源(#352)。
///
/// 正式用系統相簿(PhotoKit,要相簿權限,支援系統的有限存取);UI 測試用替身:不碰相簿、不跳權限對話框。
public enum RecentPhotoSource: Sendable, Equatable {
    case system
    /// UI 測試:`count` 張純色圖。
    case simulated(count: Int)
    /// UI 測試:沒有相簿權限，面板只顯示按鈕。
    case simulatedDenied
}

extension EnvironmentValues {
    @Entry public var recentPhotoSource: RecentPhotoSource = .system
}

/// 面板上的一張最近照片:縮圖是 JPEG bytes(不依賴 UIKit)。
struct RecentPhoto: Identifiable, Equatable, Sendable {
    let id: String
    let thumbnail: Data
}

extension RecentPhotoSource {
    /// 最近的照片(新的在前);沒有權限(或相簿空的)回空陣列，面板只顯示四顆按鈕。
    func recent(limit: Int) async -> [RecentPhoto] {
        await recent(offset: 0, limit: limit)
    }

    /// 分頁讀取(#475):從第 `offset` 張起最多 `limit` 張。
    func recent(offset: Int, limit: Int) async -> [RecentPhoto] {
        switch self {
        case .simulatedDenied:
            return []
        case .simulated(let count):
            return (min(offset, count)..<min(count, offset + limit)).compactMap { index in
                Self.simulatedImage(index, size: 120).map { RecentPhoto(id: "sim-\(index)", thumbnail: $0) }
            }
        case .system:
            return await Self.systemRecent(offset: offset, limit: limit)
        }
    }

    /// 選取的照片原圖 bytes(交給 `ConversationModel.addImages`)。
    func imageData(for ids: [String]) async -> [Data] {
        switch self {
        case .simulatedDenied:
            return []
        case .simulated:
            return ids.compactMap { id in Int(id.dropFirst("sim-".count)).flatMap { Self.simulatedImage($0, size: 400) } }
        case .system:
            return await Self.systemImageData(ids)
        }
    }

    private static func simulatedImage(_ index: Int, size: CGFloat) -> Data? {
        #if canImport(UIKit)
        // 模擬照片只要彼此分得出,用色票的頭像色。
        let colors = AgentAvatarSlot.allCases.map { WhiteTextFill.avatar(slot: $0).token.uiColor }
        // 第 2、5 張直幅、第 3、6 張橫幅:面板的格子不能被非正方形的照片撐開(#386)。
        let pixelSize: CGSize =
            switch index % 3 {
            case 1: CGSize(width: size * 0.6, height: size * 1.6)
            case 2: CGSize(width: size * 1.6, height: size * 0.6)
            default: CGSize(width: size, height: size)
            }
        let renderer = UIGraphicsImageRenderer(size: pixelSize)
        return renderer.jpegData(withCompressionQuality: 0.8) { context in
            colors[index % colors.count].setFill()
            context.fill(CGRect(origin: .zero, size: pixelSize))
        }
        #else
        return nil
        #endif
    }

    #if canImport(Photos) && canImport(UIKit)
    private static func systemRecent(offset: Int, limit: Int) async -> [RecentPhoto] {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        // PHFetchResult 只在取用時才載入資產:取全部的結果、只讀這一頁的縮圖。
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var photos: [RecentPhoto] = []
        for index in min(offset, assets.count)..<min(assets.count, offset + limit) {
            let asset = assets.object(at: index)
            if let data = await thumbnail(of: asset) { photos.append(RecentPhoto(id: asset.localIdentifier, thumbnail: data)) }
        }
        return photos
    }

    private static func thumbnail(of asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 240, height: 240), contentMode: .aspectFill, options: options
            ) { image, _ in
                continuation.resume(returning: image?.jpegData(compressionQuality: 0.7))
            }
        }
    }

    private static func systemImageData(_ ids: [String]) async -> [Data] {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var byID: [String: PHAsset] = [:]
        assets.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        var result: [Data] = []
        for id in ids {
            guard let asset = byID[id] else { continue }
            let data: Data? = await withCheckedContinuation { continuation in
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = true
                options.version = .current
                PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                    continuation.resume(returning: data)
                }
            }
            if let data { result.append(data) }
        }
        return result
    }
    #else
    private static func systemRecent(offset: Int, limit: Int) async -> [RecentPhoto] { [] }
    private static func systemImageData(_ ids: [String]) async -> [Data] { [] }
    #endif
}
