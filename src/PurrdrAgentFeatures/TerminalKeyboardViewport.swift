import Foundation

/// 鍵盤升降時終端機視圖要用的高度(#357)。
///
/// Pane 終端機的欄列數會變成 Pane 在電腦上的尺寸,所以鍵盤升降不能改欄列數:容器因鍵盤變矮時,
/// 終端機視圖維持原高度、只上移到游標可見(`offset`);旋轉與字級才重新算格數。純邏輯，不依賴 UIKit。
public struct TerminalKeyboardViewport: Equatable, Sendable {
    public struct Size: Equatable, Sendable {
        public var width: Double
        public var height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    /// 鍵盤升起前的容器大小(沒有鍵盤時是目前的容器大小)。
    private var baseline: Size?
    /// 鍵盤擋住容器時，終端機維持的高度(升起前的容器高度);沒有就是沒釘住。
    private var pinnedHeight: Double?

    public init() {}

    /// 依目前容器大小與鍵盤狀態回傳終端機視圖該用的高度。
    ///
    /// - 沒有鍵盤:照容器高度。
    /// - 鍵盤升起且容器寬度不變、變矮了:維持升起前的高度(列數不變)。
    /// - 容器寬度變了(旋轉):旋轉本來就要重新算格數，以新的容器大小為準。
    /// - 實體鍵盤(容器沒變矮):照容器高度。
    public mutating func terminalHeight(container: Size, keyboardVisible: Bool) -> Double {
        guard keyboardVisible else {
            baseline = container
            pinnedHeight = nil
            return container.height
        }
        if let pinnedHeight {
            guard baseline?.width == container.width else {
                baseline = container
                self.pinnedHeight = nil
                return container.height
            }
            return max(pinnedHeight, container.height)
        }
        if let baseline, baseline.width == container.width, container.height < baseline.height {
            pinnedHeight = baseline.height
            return baseline.height
        }
        baseline = baseline?.width == container.width ? baseline : container
        return container.height
    }

    /// 游標要保持可見的區域高度:容器高度扣掉蓋在底部的控制(按鍵列、鍵盤鈕,#921)。
    ///
    /// `obscuredTrailingWidth` 為 `nil` 表示遮擋橫跨整列;有值時只擋右側那麼寬,游標右緣在那塊左邊就不算被擋。
    public static func visibleHeight(
        containerHeight: Double, obscuredBottom: Double,
        obscuredTrailingWidth: Double? = nil, containerWidth: Double = 0, caretMaxX: Double = 0
    ) -> Double {
        if let obscuredTrailingWidth, caretMaxX <= containerWidth - obscuredTrailingWidth { return containerHeight }
        return max(0, containerHeight - obscuredBottom)
    }

    /// 終端機視圖相對容器上緣的位移(≤ 0):游標底緣被鍵盤擋住時往上移到剛好看到,最多移到終端機底。
    ///
    /// 帶 `rowHeight` 時上移量向上取整到列高的倍數(#471),頂列不會被切半;
    /// 取整只會多移不到一列,游標列仍完整可見,且仍不超過終端機底。
    public static func offset(
        caretBottom: Double, visibleHeight: Double, terminalHeight: Double, rowHeight: Double? = nil
    ) -> Double {
        guard terminalHeight > visibleHeight, caretBottom > visibleHeight else { return 0 }
        let limit = terminalHeight - visibleHeight
        var shift = caretBottom - visibleHeight
        if let rowHeight, rowHeight > 0 {
            // 容許浮點誤差,避免剛好整除時多移一列
            shift = (shift / rowHeight - 1e-9).rounded(.up) * rowHeight
        }
        return -min(shift, limit)
    }
}
