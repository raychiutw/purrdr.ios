import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 使用者送出、手機上沒有副本的圖片(#428):經主機取檔從上傳資料夾讀回縮圖。規則與快取同 Agent 圖片卡片
/// (自動載入 8 MiB、版本沒變只查狀態);超過上限顯示大小等點擊,被主機清掉顯示「主機上已找不到」,
/// 主機服務太舊(0.13.0 之前，`HostServiceFeature.userUploadFetch`)顯示「更新主機服務」說明,讀取失敗顯示說明加「Try Again」(`SentImageDisplay`)。
/// 沒有本機副本也沒有主機路徑的圖片是 `UnavailableImageView`(#1066)。縮圖點開是共用的圖片檢視器。
struct HostSentImageView: View {
    let path: String
    /// 這是同一則訊息的第幾張(VoiceOver 念「Image N」)。
    let index: Int
    /// 單張依比例、多張方塊格子(#465)。
    var layout = BubbleImageLayout(count: 1)
    /// 點縮圖:交給泡泡打開圖片檢視器(同一則訊息的圖片一起放進去,#426)。
    let open: () -> Void
    @Environment(\.agentImages) private var context
    /// 解碼完成時加一,讓畫面重讀快取(縮圖與尺寸在 `AgentFileLoads.thumbnails`,不放在列內)。
    @State private var decodeRevision = 0
    @State private var decodeFailed = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var state: AgentFileLoads.State? { context.loads?.states[path] }
    private var display: SentImageDisplay { SentImageDisplay(state: state, decodeFailed: decodeFailed) }
    private var loadedVersion: HostFileVersion? { if case .loaded(_, let version) = state { version } else { nil } }
    private var thumbnail: AgentImageDecoder.Decoded? {
        _ = decodeRevision
        return AgentImageDecoder.cachedThumbnail(path: path, state: state, maxPixels: AgentImageDecoder.thumbnailPixels, in: context.loads)
    }
    private var isLoading: Bool { display.isLoading }
    /// 這張圖占的框:載入前就是最終高度,載入完只換內容、不改列高(ADR-0014 更新 2026-12-22:手指拖動時畫面上的列顯示後才變高補償不了位移)。
    /// 不看解碼後才知道的尺寸(那會讓列在顯示後才變高),一律是固定框(單張 220pt 方塊、多張 124pt 方塊格子),
    /// 載入後的圖在框內等比縮放。
    private var box: CGSize { layout.reservedSize }

    var body: some View {
        content
            .task(id: path) { await load(userRequested: false) }
            .task(id: loadedVersion) { await decodeThumbnail() }
    }

    @ViewBuilder
    private var content: some View {
        if let thumbnail {
            Button(action: open) {
                Image(decorative: thumbnail.image, scale: 1)
                    .resizable()
                    .modifier(SentImageFit(isGrid: layout.isGrid))
                    .frame(width: box.width, height: box.height)
                    .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: BubbleImageLayout.cornerRadius))
                    .clipShape(RoundedRectangle(cornerRadius: BubbleImageLayout.cornerRadius))
            }
            .buttonStyle(.pressableThumbnail(cornerRadius: BubbleImageLayout.cornerRadius))
            .accessibilityLabel(Text("Sent image \(index + 1)"))
            .accessibilityHint(Text("Opens the sent image full screen."))
            .accessibilityIdentifier("conversation.sentImage.thumbnail")
        } else if let note = display.note {
            noteContent(note)
                .frame(width: box.width, height: box.height)
                .accessibilityElement(children: .contain)
        } else if isLoading {
            ProgressView()
                .frame(width: box.width, height: box.height)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: BubbleImageLayout.cornerRadius))
                .accessibilityLabel(Text("Loading image"))
                .accessibilityIdentifier("conversation.sentImage.loading")
        } else {
            UnavailableImageView()
        }
    }

    /// 失敗、超過上限等說明:與載入中、載入完成同一個固定框(列高不變)。文字照 Dynamic Type 放大、不縮字;
    /// 一般字級說明最多三行、尾端截斷(完整文字在 VoiceOver);輔助使用字級放不下時框內可捲動,按鈕仍點得到。
    @ViewBuilder
    private func noteContent(_ note: String) -> some View {
        let body = VStack(alignment: .trailing, spacing: 4) {
            Label("Image", systemImage: "photo")
                .font(.caption)
                .foregroundStyle(.secondaryText)
                .keepsIconColor()
            Text(note)
                .font(.caption2)
                .foregroundStyle(.secondaryText)
                .multilineTextAlignment(.trailing)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                .truncationMode(.tail)
                .accessibilityIdentifier("conversation.sentImage.note")
            if display.offersLoad {
                Button { Task { await load(userRequested: true) } } label: { HitTarget("Load Image") }
                    .accessibilityIdentifier("conversation.sentImage.load")
            }
            if display.offersRetry {
                Button { Task { await retry() } } label: { HitTarget("Try Again") }
                    .accessibilityIdentifier("conversation.sentImage.retry")
            }
        }
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView(.vertical, showsIndicators: false) { body.frame(maxWidth: .infinity, alignment: .trailing) }
        } else {
            body.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    private func load(userRequested: Bool) async {
        guard let loads = context.loads else { return }
        await loads.load(path, scope: context.scope(), userRequested: userRequested)
    }

    private func retry() async {
        decodeFailed = false
        await load(userRequested: true)
        await decodeThumbnail()
    }

    private func decodeThumbnail() async {
        let isDecoded = await AgentImageDecoder.decodeIntoCache(
            path: path, state: state, kind: .image, maxPixels: AgentImageDecoder.thumbnailPixels, in: context.loads
        )
        guard !Task.isCancelled else { return }
        decodeFailed = !isDecoded
        decodeRevision += 1
    }
}

/// 沒有本機副本、也沒有主機路徑(或載入狀態用盡)的圖片(#1066):白話說明,不只留「Image」字樣。沒有路徑就沒有東西可重試,所以沒有按鈕。
struct UnavailableImageView: View {
    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Label("Image", systemImage: "photo")
                .font(.caption)
                .foregroundStyle(.secondaryText)
                .keepsIconColor()
            Text(UnavailableImageNote.text)
                .font(.caption2)
                .foregroundStyle(.secondaryText)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("conversation.image.unavailable")
    }
}

/// 載入後的圖在固定框內:格子填滿(裁切)、單張等比縮放(留邊)。
private struct SentImageFit: ViewModifier {
    let isGrid: Bool

    func body(content: Content) -> some View {
        if isGrid { content.scaledToFill() } else { content.scaledToFit() }
    }
}
