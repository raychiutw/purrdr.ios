import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI
import Synchronization
#if os(iOS)
import AVFoundation
import UIKit
import VisionKit
#endif

/// 配對碼掃描的來源(#250)。UI 測試以 launch 旗標換成模擬，不依賴真相機。
public enum PairingCodeScanSource: Sendable, Equatable {
    /// VisionKit 資料掃描器;裝置不支援(模擬器、沒有相機)時不顯示掃描鈕，只能手動輸入。
    case camera
    /// 開掃描畫面後送出這段內容，像掃到一樣。
    case simulated(payload: String)
    /// 模擬沒有相機權限。
    case simulatedCameraDenied
    /// 同 `simulated`,但每開一次掃描送下一段內容(主機上的配對碼每次都是新的);用完後重複最後一段。
    case simulatedSequence(SimulatedScans)

    /// 這台裝置能不能開掃描。
    @MainActor
    var isAvailable: Bool {
        switch self {
        case .simulated, .simulatedSequence, .simulatedCameraDenied: return true
        case .camera:
            #if os(iOS)
            return DataScannerViewController.isSupported
            #else
            return false
            #endif
        }
    }
}

/// 依序給出的模擬掃描內容。
public final class SimulatedScans: Sendable, Equatable {
    private let payloads: [String]
    private let count = Mutex(0)

    public init(_ payloads: [String]) {
        self.payloads = payloads
    }

    func next() -> String {
        let index = count.withLock { count in
            defer { count += 1 }
            return count
        }
        return payloads[min(index, payloads.count - 1)]
    }

    public static func == (lhs: SimulatedScans, rhs: SimulatedScans) -> Bool { lhs === rhs }
}

extension EnvironmentValues {
    /// 加入主機頁配對碼掃描的來源。
    @Entry public var pairingCodeScanSource: PairingCodeScanSource = .camera
}

/// 掃描畫面的備案動作(#1352):由呼叫端依流程有沒有手動輸入決定,文字與辨識碼集中在這裡。
enum PairingScanFallback: Sendable, Equatable {
    /// 有手動輸入配對碼的流程(HTTPS、SSH):回到手動輸入。
    case manualEntry
    /// 沒有手動輸入的流程(中繼模式):只提供關閉。
    case close

    var offersManualEntry: Bool { self == .manualEntry }

    var deniedDescription: LocalizedStringKey {
        switch self {
        case .manualEntry:
            "Allow camera access for Purrdr in Settings to scan the pairing QR code, or enter the address and pairing code yourself."
        case .close:
            "Allow camera access for Purrdr in Settings to scan the pairing QR code."
        }
    }

    var buttonTitle: LocalizedStringKey {
        switch self {
        case .manualEntry: "Enter Manually"
        case .close: "Close"
        }
    }

    var buttonIdentifier: String {
        switch self {
        case .manualEntry: "scanner.manual"
        case .close: "scanner.dismiss"
        }
    }
}

/// 全螢幕掃描配對 QR code(VisionKit 資料掃描器，只認 QR code):對準框、手電筒、取消、改手動輸入。
///
/// `onScan` 回 `true` 表示採用(是配對連結),這時震動回饋並關閉;否則說明原因(`PairingScanProblem`)並繼續掃。
struct PairingCodeScannerView: View {
    let source: PairingCodeScanSource
    var fallback: PairingScanFallback = .manualEntry
    let onScan: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var permission: CameraPermission = .checking
    @State private var torchOn = false
    @State private var feedback = PairingScanFeedback()

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Scan Pairing QR Code")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { SheetCloseToolbar(identifier: "scanner.close") }
        }
        .task { permission = await CameraPermission.current(for: source) }
    }

    @ViewBuilder
    private var content: some View {
        switch permission {
        case .checking:
            PageSkeleton(identifier: "scanner.loading")
        case .denied:
            deniedView
        case .granted:
            VStack(spacing: 0) {
                viewfinder
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Group {
                    if let problem = feedback.problem {
                        ErrorLabel(problem.text, area: "PairingCodeScanner", error: problem.descriptor)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("scanner.problem")
                    } else {
                        Text("Point the camera at the QR code shown by purrdr pair --wait, and leave that screen open.")
                            .multilineTextAlignment(.center)
                    }
                }
                .font(.subheadline)
                .padding()
                HStack(spacing: 16) {
                    if hasTorch {
                        Button {
                            torchOn.toggle()
                            setTorch(torchOn)
                        } label: {
                            if torchOn {
                                Label("Turn Off Flashlight", systemImage: "flashlight.on.fill")
                            } else {
                                Label("Turn On Flashlight", systemImage: "flashlight.off.fill")
                            }
                        }
                        .secondaryInlineButton()
                        .accessibilityIdentifier("scanner.torch")
                    }
                    if fallback.offersManualEntry {
                        Button(fallback.buttonTitle) { dismiss() }
                            .secondaryInlineButton()
                            .accessibilityIdentifier(fallback.buttonIdentifier)
                    }
                }
                .padding(.bottom)
            }
            .onDisappear { setTorch(false) }
        }
    }

    private var deniedView: some View {
        ContentUnavailableView {
            Label("Camera Access Is Off", systemImage: "camera.fill")
        } description: {
            Text(fallback.deniedDescription)
        } actions: {
            #if os(iOS)
            if let settings = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: settings)
            }
            #endif
            Button(fallback.buttonTitle) { dismiss() }
                .accessibilityIdentifier(fallback.buttonIdentifier)
        }
        .emptyStateLabels()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scanner.denied")
        .scrollableEmptyState()
    }

    @ViewBuilder
    private var viewfinder: some View {
        switch source {
        case .simulated(let payload):
            simulatedViewfinder { payload }
        case .simulatedSequence(let scans):
            simulatedViewfinder { scans.next() }
        case .camera:
            #if os(iOS)
            DataScannerRepresentable { deliver($0) }
                .ignoresSafeArea(edges: .horizontal)
                .accessibilityIdentifier("scanner.viewfinder")
            #else
            EmptyView()
            #endif
        case .simulatedCameraDenied:
            EmptyView()
        }
    }

    /// 相機畫面的替身:固定黑底白框,不隨外觀變。
    private func simulatedViewfinder(_ payload: @escaping () -> String) -> some View {
        PaletteColor.mediaBackdrop.color
            .overlay { RoundedRectangle(cornerRadius: 28).stroke(.palette(.onMedia), lineWidth: 4).frame(width: 230, height: 230) }
            .accessibilityIdentifier("scanner.viewfinder")
            .task {
                // UI 測試的 waitForExistence 約 1 秒輪詢一次，停 2 秒才看得到掃描畫面。
                try? await Task.sleep(for: .seconds(2))
                deliver(payload())
            }
    }

    /// 是配對連結才採用：震動回饋後關閉;不能用的說明原因、繼續掃。
    private func deliver(_ payload: String) {
        switch feedback.receive(payload, fallback: fallback, onScan: onScan) {
        case .unchanged: break
        case .problem(let problem): AccessibilityNotification.Announcement(problem.text).post()
        case .accepted:
            #if os(iOS)
            SystemHaptics().play(.success)
            #endif
            dismiss()
        }
    }

    private var hasTorch: Bool {
        #if os(iOS)
        guard source == .camera else { return false }
        return AVCaptureDevice.default(for: .video)?.hasTorch == true
        #else
        return false
        #endif
    }

    private func setTorch(_ on: Bool) {
        #if os(iOS)
        guard source == .camera, let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
        #endif
    }
}

/// 相機權限。
enum CameraPermission: Equatable {
    case checking
    case granted
    case denied

    /// 還沒問過時請求權限。
    @MainActor
    static func current(for source: PairingCodeScanSource) async -> CameraPermission {
        switch source {
        case .simulated, .simulatedSequence: return .granted
        case .simulatedCameraDenied: return .denied
        case .camera:
            #if os(iOS)
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return .granted
            case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
            default: return .denied
            }
            #else
            return .denied
            #endif
        }
    }
}

#if os(iOS)
/// VisionKit 資料掃描器(只認 QR code)。以 `recognizedItems` 串流讀結果，不實作 delegate。
private struct DataScannerRepresentable: UIViewControllerRepresentable {
    let onPayload: @MainActor (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true, isGuidanceEnabled: true, isHighlightingEnabled: true)
        context.coordinator.start(scanner, onPayload: onPayload)
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        coordinator.stop(scanner)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        private var reading: Task<Void, Never>?

        func start(_ scanner: DataScannerViewController, onPayload: @escaping @MainActor (String) -> Void) {
            try? scanner.startScanning()
            reading = Task { @MainActor in
                for await items in scanner.recognizedItems {
                    for item in items {
                        if case .barcode(let barcode) = item, let payload = barcode.payloadStringValue { onPayload(payload) }
                    }
                }
            }
        }

        func stop(_ scanner: DataScannerViewController) {
            reading?.cancel()
            scanner.stopScanning()
        }
    }
}
#endif
