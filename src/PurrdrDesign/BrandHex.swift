/// 給**不是畫面**的字串用的品牌綠(`#RRGGBB`):推給後台的主機圖示色、Demo 預覽頁的 CSS、UI 測試的假後台。
/// 模組唯一公開的色值;畫面不得用它組顏色。值取自 `BrandColor`。
public enum BrandHex {
    public static let light = BrandColor.light.hex
    public static let dark = BrandColor.dark.hex
}
