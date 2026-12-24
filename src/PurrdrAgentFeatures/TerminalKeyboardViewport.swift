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

    /// 游標要保持可見的區域高度:容器高度扣掉蓋在底部的按鍵列(#921;#991 起常駐,鍵盤收起時也扣)。
    public static func visibleHeight(containerHeight: Double, obscuredBottom: Double) -> Double {
        max(0, containerHeight - obscuredBottom)
    }

    /// 終端機視圖相對容器上緣的位移:游標底緣被鍵盤擋住時往上移到剛好看到,最多移到終端機底。
    ///
    /// 帶 `rowHeight` 時上移量向上取整到列高的倍數(#471),頂列不會被切半;
    /// 取整只會多移不到一列,游標列仍完整可見,且仍不超過終端機底。
    ///
    /// `hiddenBottom`(#1378)是最底要藏起來的高度(隱藏 CLI 狀態列):視圖先整個下移這麼多,
    /// 讓那幾列落在容器底下被裁掉、輸入框貼在按鍵列上方;游標仍要在可見區域內,上移不超過終端機底(不含藏起來的列)。
    /// 沒藏(0)時就是原本的位移(≤ 0)。游標以下的空間不夠藏時,少藏(游標底緣 + 隱藏高度 ≤ 終端機高度),游標一定在可見區域內。
    public static func offset(
        caretBottom: Double, visibleHeight: Double, terminalHeight: Double, rowHeight: Double? = nil, hiddenBottom: Double = 0
    ) -> Double {
        // 只能藏游標以下的空間:再多游標就被推出可見區(鍵盤升起時尤其),所以少藏幾列。
        let hiddenBottom = min(hiddenBottom, max(terminalHeight - caretBottom, 0))
        let needed = caretBottom + hiddenBottom - visibleHeight
        guard terminalHeight > visibleHeight, needed > 0 else { return hiddenBottom }
        let limit = terminalHeight - visibleHeight
        var shift = needed
        if let rowHeight, rowHeight > 0 {
            // 容許浮點誤差,避免剛好整除時多移一列
            shift = (shift / rowHeight - 1e-9).rounded(.up) * rowHeight
        }
        return hiddenBottom - min(shift, limit)
    }
}
