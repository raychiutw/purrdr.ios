# 中繼啟用連線測試:整條重連輪詢(#1195 現行解法)vs. 留在房間等 `peer up`

> 2026-12-09。只讀研究,未改任何程式碼。評估 PR #1196(`RelayVerifyRetryPolicy`)是否為好的解法,並以 Paseo 為參考。
> 來源標示:**程式碼**＝讀原始碼確認;**文件**＝README／ADR 宣稱;**推論**＝本文判斷。
> 讀的版本:purrdr.server `relay/src/room.ts`(master,2026-12-09 讀取);purrdr.host `49b8cd61`;Paseo `getpaseo/paseo@61361219`、`getpaseo/paseo-relay@74de39d0`;purrdr.ios `hotfix/1195-relay-verify-retry`(`0678c7a6`)。

## 結論先行

1. **現行 A(整條重連輪詢)作為熱修夠用**:改動只在 `RelayActivationModel`,不動協定、不動主機服務,確定性失敗不重試,最差等 20 秒。但它是「治標」:每次重試重領憑證、重建 WebSocket,且仍靠猜時間。
2. **方案 B 的前提成立,而且不用改中繼**:`room.ts` 在主機缺席時**不會關閉 app 連線**,只送 `{"type":"peer","state":"down"}`,主機進房時再送 `{"type":"peer","state":"up"}`(程式碼 `room.ts:139-146`)。實測 app 只活 277ms 是 **app 自己**看到 `peer down` 就放棄(`RelayHostServiceTransport.nextBinary` 把 `peerDown` 當 `unreachable` 丟出,並在 catch 裡關線)。
3. **推薦長期做法是 B**:同一條連線、同一張憑證、等到 `peer up` 才送握手的第一則訊息,整段仍受既有 30 秒握手逾時約束。改動在 `RelayHostServiceTransport.establish/negotiate`(app 單邊)。若要同時改善舊流程,C(主機 `relay.install` 等連上才回)是互補、不是替代。
4. **Paseo 的做法與 B 同方向但手段不同**:它的 Durable Object 把 client 早到的訊息**暫存在記憶體**(最多 200 則)直到 daemon 的資料連線出現,client 連線保持開著。purrdr 的 ADR-0019 刻意不暫存,所以對應的做法是「等 `peer up`」而不是「relay 暫存」。
5. 建議:**熱修先上 A(已在 PR #1196),另開票做 B**,B 上線後可拿掉 A 的重試迴圈(或留 A 當保險,見下)。需要使用者決定的事項在最後一節。

## 事實與來源

### 問題時序(給定事實,stage,2026-12-09 UTC)

`04:52:18` 主機 `relay.install` → `04:52:20.635` app 經中繼連入 → `04:52:20.912` app 連線關閉(277ms,code 1000,app 收到「主機不在線」放棄)→ `04:52:21` 主機日誌 `relay connected`。後台全 2xx。

### app 端啟用順序(程式碼)

`src/PurrdrHTTPS/RelayEnrollment.swift` `enroll`(hotfix 分支):產生金鑰 → `backend.register(keyHash:)`(**先**向後台註冊)→ 取中繼網址 → `host.install`(主機寫入金鑰)。之後 `RelayActivationModel.activate` 做連線測試,失敗則 `revoke`。**後台註冊早於主機安裝**,所以主機第一次領憑證時雜湊已存在,不會因 `relay_pairing_invalid` 失敗(這一點排除了「主機被後台擋而退避」的另一種解釋)。

### 現行 A 的行為(程式碼)

`RelayActivationModel.swift`(hotfix 分支)第 115–131、251–258 行:`RelayVerifyRetryPolicy` interval 1.5s、totalWait 20s;只有 `HostServiceError.unreachable` 可重試;每次迴圈呼叫 `verify(address)`,而 verify 經 `RelayHostServiceTransport.open` → `establish`,每次都 `tickets.ticket()`(向後台領憑證)+ 新 WebSocket + Noise 握手。整段包在 `HostCommandDeadline.run(verifyDeadline)`。失敗後 `revoke`。

## purrdr 現況

### 中繼 Worker(`purrdr.server relay/src/room.ts`,程式碼)

- 第 139–150 行:新連線進房時,
  - 主機進房:對每條在線 app 送 `peer up`(並通知主機 `app up`)(139–143)。
  - app 進房:`notify(server, {type:"peer", state: hosts.length>0 ? "up":"down"})`(146),**不關線**;回 101 讓連線保持。
- 第 178–183 行:app 在主機缺席時送**二進位訊息**,中繼回 `{"type":"dropped","reason":"host_offline"}` 並丟棄該訊息,**仍不關線**。
- 第 230–233 行:主機離線時對所有 app 送 `peer down`;連線不關。
- 第 7 行與 ADR-0019:不暫存任何訊息;ping 由 `setWebSocketAutoResponse` 自動回,不喚醒 DO(第 44 行)。
- 結論:app 先進房時,relay 會「送 `peer down` 然後保持連線」,主機進房那一刻再送 `peer up`。方案 B 所需的通知**現成存在**。
- 注意:app 在 `peer down` 期間送出的握手第一則(hello,二進位)會被丟棄且不會補送。所以 B 必須**等到 `peer up` 才送 hello**,而不是連上就送。

### app 傳輸層(程式碼)

- `src/PurrdrHTTPS/RelayControlNotice.swift`:已能解析 `peerUp`/`peerDown`/`dropped`;`meansHostUnreachable` 對 `peerDown` 與 `dropped` 回 true。
- `RelayHostServiceTransport.swift:141-152`(`handshake`)連上後**立刻** `wire.send(hello)` 再 `nextBinary`;`nextBinary`(184-193)收到 `.control` 且 `meansHostUnreachable` 就 `throw HostServiceError.unreachable`。這就是 277ms 放棄的來源。
- 逾時:`establish` 整段受 `handshakeTimeout`(預設 30 秒)限制;失敗會 `wire.close()` 釋放名額。

### 主機服務(purrdr.host,程式碼)

- `relay.install`(`host-service/service/src/relay/messages.rs:41-76`):驗證、存檔、`control.pairing_changed()`,**立即**回 `RelayInstallResult`,`state` 在尚未重讀時填 `"connecting"`(70–71 行)。不等連上。
- 監督者(`relay/supervisor.rs`):`wait_for_change` 被喚醒後進 `attempt`:先**向後台領憑證**(`self.ticket`,最多 `TICKET_ATTEMPTS=3`),再 `connector.connect`,成功才 `RelayState::Connected` 並記 `relay connected`(約 334–368 行)。所以「裝完 1~2 秒才連上」= 主機端領憑證 + 建 WebSocket 的自然延遲,不是 bug。
- 重連退避:1s 起、×2、上限 30s(`BACKOFF_START/MAX`,20–22 行);穩定 60 秒歸零;確定性錯誤(營運者未開通、額度、金鑰)10 分鐘一次(`LASTING_RETRY`)。
- 主機提供 `relay status`(`RelayStatusResult` 帶 `state`,`snapshot`)。**推論**:C 的「等到 `connected`」可以在 `relay.install` 內輪詢 `control.status()` 實作,或由 app 呼叫 `relay.status` 輪詢。

## Paseo 的做法

**找到的專案**:官方是 `getpaseo/paseo`(monorepo,`packages/relay` 為 relay 傳輸與加密);`getpaseo/paseo-relay` 是 Elixir 版分散式 relay,README 稱「與 Durable Object relay 協定相容」。ADR-0019 提到的「DO 版」即 `packages/relay/src/cloudflare-adapter.ts`。(搜尋時另出現大量 fork/鏡像,未採用。)

**一手來源與結論**(程式碼,`paseo@61361219`):

- `packages/relay/src/cloudflare-adapter.ts` 檔頭與 `RelayDurableObject`:每個 session 一個 DO,Hibernation。v2 有 daemon **control socket**(每 serverId 一條)與 per-connection **data socket**。
- **暫存**:`pendingFrames` 與 `bufferFrame`(約 252–260 行):client 的訊息在 daemon 資料連線尚未出現時**暫存在 DO 記憶體**,上限 200 則(超過丟最舊的);`flushFrames`(262–275)在 daemon data socket 接上時補送。client 連線全程保持開著(`webSocketMessage` 約 481–485 行 `bufferFrame` 而不關線)。注意:暫存在記憶體,DO 被回收就沒了(**推論**)。
- **對端上線通知**:client 連入時 DO 對 control socket 送 `{type:"connected", connectionId}`,daemon 據此開資料連線(約 394–396 行);client 離開送 `disconnected`。DO 還有 `nudgeOrResetControlForConnection`:10 秒內 daemon 沒開資料連線就補送一次 `sync`,再 5 秒仍沒有就關 control socket 逼 daemon 重連(219–250 行)。
- **daemon 重連**(`packages/server/src/server/relay-transport.ts:329-340`):`min(30000, 1000 * attempt)` 毫秒的**線性**退避。**client 重連**(`packages/client/src/daemon-client-core.ts:1442-1443`):預設基底 1500ms、上限 30000ms。兩處為程式碼常數。
- **配對/驗證**:`paseo-relay` README 與 ADR-0019 都說 DO 版不驗證、只靠知道房間名稱(ADR 為文件宣稱;我未逐行驗證 Paseo 的驗證流程)。
- **「配對完成」的定義**:Paseo 的 daemon 預先常駐連著 relay(control socket),client 靠 QR 取得 serverId 後連入;「兩端都連上過」不是註冊的前置條件。我**沒有**找到類似「註冊後立刻驗證」的啟用流程可對照,所以 Paseo 沒有 #1195 這種競爭。

**對照**:Paseo 的作法 = relay 暫存 + control 通知 + 兩端各自退避重連;**沒有** client 端輪詢重領憑證的設計。purrdr 若採 Paseo 式暫存會違反 ADR-0019(不暫存、避免重送重複、成本),所以不建議照抄暫存,只取「client 連線保持、對端到了再動作」的精神。

## 方案比較

| | A 現行:整條重連輪詢 | B app 留在房間等 `peer up` | C 主機 `relay.install` 等連上才回 | D Paseo:relay 暫存 | E 先裝後驗(兩段式) |
|---|---|---|---|---|---|
| 運作 | verify 失敗(`unreachable`)每 1.5s 整條重連,上限 20s | 連上後先不送 hello;收 `peer down` 就等,收 `peer up` 才握手;一條連線,30s 握手逾時 | 主機 install 回應前輪詢 `RelayState::Connected`(有上限),app 之後的 verify 一次就中 | relay 暫存 client 訊息,daemon 上線補送 | 啟用先存並標「待驗證」,稍後(進入主機頁時)才連線測試 |
| 優點 | 已完成、已在 PR #1196;不動協定與主機 | 單一連線、單一憑證;幾乎即時(主機一進房就觸發);無輪詢間隔浪費;不增加憑證與後台請求 | 時序問題在源頭消除;所有 client 受益 | client 邏輯最簡單 | 避開競爭 |
| 缺點 | 每次重試一張憑證、一次握手建立(20 秒最多約 13 張);靠猜時間;使用者最多多等 1.5s | 主機若真的沒起來,占一個裝置名額到逾時(A 每次重試也占,只是更短暫);要改握手狀態機,需測 `peer up` 後 hello 重送 | 只對新主機服務有效;改 purrdr.host 並發版;install 回應變慢,舊 app 看到的 `relay.install` 回應延遲增加 | 違反 ADR-0019;DO 記憶體暫存會丟;需 relay 改動與重送去重 | 使用者看到「已啟用」但可能其實連不上;失敗撤銷與回報更複雜 |
| 改動範圍 | app(已完成) | app:`RelayHostServiceTransport`(+ 測試替身)| purrdr.host(`messages.rs`、supervisor 狀態) | purrdr.server `room.ts` | app 啟用流程與 UI |
| 不改協定／主機服務可做 | 是 | **是**(relay 現成送通知) | 否 | 否 | 是 |
| 憑證限流風險 | 有(13 張,上限未知) | 無(一張) | 無 | 無 | 無 |
| 裝置名額(app 最多 3 條) | 同一時間只一條,失敗即關;重連瞬間若舊線未釋放可能短暫佔 2 條(**推論**,未實測) | 一條,逾時才釋放 | 不影響 | 不影響 | 不影響 |
| 體感 | 最多晚 1.5s,最壞 20s 後失敗 | 主機一上線即通過,最壞 30s 逾時 | 安裝步驟稍慢、驗證即時 | 即時 | 啟用即時,驗證延後 |
| 失敗時撤銷 | 沿用(`revoke`) | 沿用 | 沿用 | 沿用 | 需新增「待驗證逾時」處理 |
| 舊主機服務相容 | 完全 | 完全(只靠 relay 通知) | 舊版不受益 | 完全 | 完全 |

### 特別評估

- **憑證限流**:A 在 20 秒內最多約 13 次 `relayTicket`(1.5s 間隔)。限流上限我**無法證實**(ADR-0019 只說「套用現有限流」)。B 只領一次,風險消失。若維持 A,建議把間隔拉長或加遞增(例如 1.5s→3s)以降低風險。
- **失敗撤銷正確性**:A 與 B 都在最終失敗時 `revoke`。B 的額外注意點:`establish` 失敗要 `wire.close()`(現有 catch 已做),避免占著名額。
- **語意區分**:B 必須分清「初始 `peer down`(等)」與「已建立後的 `dropped`(失敗)」,否則一般連線失敗被吞 30 秒。建議只在 `establish` 的握手前階段把 `peerDown` 視為等待,並以 `handshakeTimeout` 兜底。
- **主機服務在 install 後從未連上**(例如後台不給中繼網址、額度用完):A 與 B 都會等滿期限才失敗;C 反而能直接回 `last_error`(supervisor 已有 `error.code()`),**能給使用者更具體的原因**——這是 C 的獨有優點。

## 建議

1. **這次熱修:保留 A(PR #1196)**。它能解 #1195、風險低、改動局限。順手檢查:把 20 秒總上限與 1.5 秒間隔視為暫時值,可考慮遞增間隔(降低憑證限流風險)。
2. **另開票做 B**(推薦的長期解):在 `RelayHostServiceTransport.handshake` 連上後先讀 relay 的初始 `peer` 通知;`peer down` → 等待 `peer up`(受握手逾時約束),`peer up` → 才送 hello。完成後 verify 的重試迴圈可移除或降為保險(只在 B 逾時才由使用者按「再試一次」)。測試:fake relay 先 `down` 後 `up`;`dropped` 在握手前階段的行為;逾時與關線。**不需要改 purrdr.server 或 purrdr.host。**
3. **可選互補:C**(purrdr.host):讓 `relay.install` 等待 `Connected` 或回報 `last_error`,改善錯誤訊息。屬主機服務發版,舊版不受益,優先序低於 B。
4. **不建議**:D(違反 ADR-0019);E(UI 複雜度高於收益)。

### 需要使用者決定

- 是否接受「熱修先上 A、B 另開票」,還是在 PR #1196 內直接改 B(B 在單一檔案,但需新測試,風險稍高)。
- 是否要為 C 在 purrdr.host 開票。
- 憑證發放限流上限若可查(purrdr.server 設定),請提供,以決定 A 的間隔是否要放寬。

## 未能證實的部分

- 憑證發放的實際限流門檻(沒讀到 purrdr.server 的限流設定)。
- B 在 `peer up` 與主機實際可處理 hello 之間是否仍有極短的空窗(主機端收到 `app up` 後才開始處理握手;**程式碼層面推論**無問題,未實測)。
- Paseo 的驗證/配對流程細節(只讀了 relay DO 與重連常數,未逐行讀 pairing 流程);Paseo 重連常數為預設值,實際可被設定覆寫。
- A 重連瞬間占用 2 個裝置名額的可能性(推論,未實測)。
- `paseo-relay`(Elixir)的暫存/通知語意未讀。
- PR #1196 的行為依 hotfix 分支原始碼閱讀,未在本機執行測試。
