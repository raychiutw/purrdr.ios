# ADR-0021:聊天內的 HTML 預覽可連網,但只限允許清單的 CDN

日期:2026-12-01
狀態:已決定，尚未實作。

Agent 產生的 HTML 常引用 CDN 上的圖表與字型,完全離線會顯示不出來;放行任何網域則等於讓不可信的內容在使用者開啟預覽時對外送資料。所以以 `WKContentRuleList` 只放行 jsDelivr、cdnjs、unpkg 與 Google Fonts,其餘網路請求一律封鎖。

## 考慮過但不採用

- **完全離線**:多數圖表頁面空白。
- **任何公開網域**:頁面內的 script 可把內容送到任意主機。

## Consequences

- 允許清單仍會洩漏 IP 與請求路徑給 CDN，不是零外洩;隱私說明要寫明。
- 公開 CDN 可放任意程式碼，所以預覽還要與 app 的資料隔離(不共用 cookie 與儲存空間、沒有 native bridge)。
