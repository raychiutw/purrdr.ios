# ADR-0038:連線方式新增流程屬於主機,由各連線方式自己的 adapter 管到底

日期:2026-12-17
狀態:已決定(spec #1432,票 #1434 起逐種接上)。補充 [ADR-0033](0033-multiple-connections-optional-failover.md)、[ADR-0034](0034-connection-data-model.md)、[ADR-0036](0036-connection-credential-lifecycle.md)。

## 背景

在一台已經用 Tailscale SSH 連著的主機上,從同一支手機新增中繼連線方式:掃 QR、手機顯示驗證碼之後,這支手機自己的核准提示從最上層蓋下來,新增連線方式的 sheet 被擠掉,配對被中止(0.59.1 與 0.59.26 實機都重現)。根因是兩件事沒有歸屬:

1. **新增流程沒有主人**:中繼的設定與配對 model 由畫面(sheet 的 `@State`)持有,sheet 的 `onDismiss`、頁面的 `onDisappear` 都會取消配對,所以 sheet 一被收起或擠掉,配對就沒了。HTTPS、SSH、Tailscale SSH 的新增是「整台主機編輯器的新增模式」,狀態同樣在畫面上。
2. **新增流程的副作用沒有歸屬**:新增送出的配對,在主機上產生一筆待核准請求。主機把它推給所有已核准的裝置,包括同一支手機在「目前使用」那組的身分(各連線方式互相獨立,主機看到的是兩台不同的裝置,這是正確的)。app 裡沒有任何地方知道「這筆是我自己發起的」。

## 決策

- **新 module `ConnectionAdditions`(`PurrdrFeatures`)**:由主機清單的 model 持有(`HostsModel.connectionAdditions`),每台主機最多一個進行中的新增流程(`ConnectionAddition`),不屬於任何畫面。Interface 只有三件事:
  - **開始新增** `begin(_ method:, on host:)`:回傳新增流程(可觀察的 `phase`:設定中、連線中、等核准〔驗證碼與到期時間〕、存檔中、完成、失敗〔原因〕、已取消)與明確的 `cancel()`;這台主機已有進行中的流程就回傳它(接回,不另開)。沒有這種連線方式的 adapter 時回 `nil`。
  - **查詢** `inProgress(for:)`:這台主機進行中的流程,給畫面接回(連線方式頁的「新增中」列)。
  - **認領** `claims(_:onHost:)`:這筆核准請求是不是新增流程自己發起的,給新裝置核准的 model 問。**舊主機退路(#1435)**:核准 model 第一次看到一筆請求時(快照或推送)告訴 module(`arrived(_:onHost:)`,經 `approvalClaims(forHost:)` 注入 `DeviceApprovalsModel`);當下這台主機的新增流程在連線中、等核准或存檔中,這筆就先暫緩,核准 model 的 `actionable` 不列它。暫緩只在新增期間:新增結束(完成、取消、失敗)後沒拿到 `approval_id` 的就放行;開始新增前就在等的請求、設定中到的、結束後才到的照常;SSH 與 Tailscale SSH 的新增不產生核准請求,不暫緩。用 `approval_id` 精確認領由 #1436、#1438 接上:這台主機的新增流程拿到過的每一個 `approval_id`(含同一次新增重試換掉的)都記在 module(刪除主機才清),那些請求在流程結束、成員重建後重新訂閱都不再出現。
- **每種連線方式一個 adapter(`ConnectionAdditionAdapter`)**,從設定、連線、配對、等核准、存憑證到寫進這台主機管到底。#1434 接上中繼(`RelayConnectionAddition`,內部是既有的 `RelaySetupModel`／`RelayPairingModel`);SSH 與 Tailscale SSH 由 #1439 接上、HTTPS 由 #1437 接上,三種表單式共用 `FormConnectionAddition`(HTTPS:位址、配對碼、配對、帶核准配對碼時等核准、主機身分釘選、存檔;等核准期間是 `waitingForApproval`,自己的請求照舊主機退路認領)。表單式的兩種在畫面收起時不丟掉配對拿到的權杖(`HostEditorModel.screenClosed`),只有取消、刪除主機才經 `end()` 丟掉。adapter 只交出 `phase` 與 `end()`(結束並丟掉暫存的憑證,中繼是設定碼裡的主機中繼金鑰)。
- **生命週期**:流程只有明確取消、完成或刪除主機會結束;畫面收起、被擠掉、離開頁面都不結束它(`RelaySetupView`／`RelayPairingView` 由新增流程顯示時不在 `onDisappear` 取消,sheet 的 `onDismiss` 也不取消)。**失敗結束的是這一次配對**(連線放掉),流程留在主機上讓使用者回來看原因、重試或取消;刪除主機時 `HostsModel` 在刪除前呼叫 `hostRemoved`,流程結束並丟掉暫存憑證。
- **不變式**:新增 X 只寫 X 那一組(憑證只經 `ConnectionCredentials.install`,主機設定只加入或取代 X 那一組);不讀、不用其他組的憑證、連線或身分;不改目前使用的那一組,也不觸發切換連線方式的拆線與探測。
- **重新配對與換中繼服務**本質是「建立這一組的憑證」,經同一個 module 以「取代這一組」模式執行(#1440:`begin(_:on:mode:)` 的 `ConnectionAdditionMode.settingUpAgain`／`.pairingAgain` 帶被取代那一組的識別;沿用連線識別與順序、不改目前使用、身分改變的確認規則不變;取代的識別不是這台主機的同種連線就開不了)。

## 考慮過但不採用

- **以目前使用那組的身分自動核准自己**:等於讓一組連線方式替另一組背書,違反「各連線方式互相獨立」(ADR-0034 更新、#1379),實質是加回已刪掉的 `relay.access`。
- **由主機依 app 自報的安裝識別排除請求者**:識別是新裝置自己宣稱的,可被冒用——攻擊者冒稱被害者手機的識別,被害者就看不到這筆請求,核准提示失去意義。

## 後果

- 新增第五種連線方式只寫一個 adapter,不必改核准提示、連線方式頁或主機存檔流程。
- 被其他提示蓋住時驗證碼暫時看不到,但配對不中止;最上層提示之間的優先序另案處理(#1433)。
- 連線方式頁在有進行中的新增時顯示「新增中」列,點了回到流程畫面。
