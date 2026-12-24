# ADR-0036:連線方式的憑證生命週期收成一個模組(ConnectionCredentials)

日期:2026-12-16
狀態:已決定(票 #1383,設計 B)。補充 [ADR-0034](0034-connection-data-model.md)(裝置權杖以「主機 × 連線方式」為鍵)與 [ADR-0033](0033-multiple-connections-optional-failover.md)。

## 背景

換新權杖、撤銷舊權杖、撥號互斥(同一把中繼 app 金鑰的第二條連線,中繼會以 close code 4000 取代前一條)原本散在六個呼叫點(`retireReplacedToken`、`retireRelayToken`、`discardUnwantedRelayToken`、`HostConnectionFlow` 的撤銷、刪連線、刪主機),各自帶一份「先存新的再撤舊的」「共用權杖不撤銷」「暫停這台主機的連線」規則。#1375 連修五輪,每輪都在補另一個呼叫點漏掉的規則。

## 決策

`ConnectionCredentials`(`PurrdrFeatures`)是憑證生命週期的唯一入口,規則只在它與核心的 `TokenRetirementEngine`。**沒有任何對 `HostsModel` 的回呼**:有哪幾組(拓撲)隨呼叫傳入,撥號端以 `ConnectionRef`(slot 加連線方式)傳入。

- **Strategy `CredentialAdapter`**(每種連線方式一個:HTTPS 與 SSH 共用 `TokenAdapter`、中繼是 `RelayAdapter`):家族 `family`(`CredentialFamily` 列舉)、撥號互斥鍵(`exclusivityKey(for:revoking:)`;只有中繼有,鍵是 app 金鑰的值,型別是 `ExclusivityKey` 列舉)、改設定後舊權杖還能不能用(`credentialSurvives`)、附屬憑證(中繼 app 金鑰)的寫入與補償(`stageAttachments`)、怎麼請主機撤銷(`revocation` 回 `RevocationPlan`:嘗試、不需要、沒有路徑)、整台主機刪除時的收尾(`hostRemoved`)。對 `ConnectionMethod` 的 exhaustive switch 只有 `CredentialAdapters.adapter(for:)` 一處。撤銷管道(開臨時連線)在 `RevocationChannels`,由 composition root 注入;`HostAdapter` 不再有撤銷或清理。
- **Saga `install`**:先寫新權杖與附屬憑證並讀回確認 → `commit`(存主機設定)→ 才退役舊的。`commit` 失敗就補償還原,**什麼都不撤銷**。
- **退役 `retire(intent)`**(回傳 `[Retirement]` 而非單一把手:`hostRemoved` 一次對每一組各出一筆,同一把權杖的組共用同一個把手;其他意圖恆為零或一筆。「同一把權杖只撤銷一次」只由引擎判斷,整批刪除以 batch 編號表達「同一批已出現的權杖」,前一筆先結算也算):`replaced`、`connectionRemoved`、`hostRemoved`、`discarded` 四種意圖。**刪除整台主機也走同一條路**:每一組(含目前使用)各自退役;目前使用那組的撤銷工作順便做主機端清理(推播配對移除、還原公鑰),**清理與撤銷在同一個工作、同一條臨時連線、同一個期限**(刪除主機 20 秒,其餘 10 秒,`RetirementPolicy`);位址未確認的主機每一組一律標孤兒、不送出任何權杖。
- **撥號閘門 `DialGating.permit(ref)`**:退役期間持有互斥鍵的租約(從入列到結算,按鍵計數);三種傳輸取憑證前都問閘門(HTTPS 與 SSH 橋接經 `DeviceTokenSource`,中繼在 `StoredRelayCredentials.credential()`),鍵被持有就**等待**(可取消),全部結算才放行。**不丟錯、沒有重連回呼**:等待的撥號放行後以新憑證撥號。撤銷連線自己不經閘門。目前只有中繼有互斥鍵;HTTPS 與 SSH 的鍵是 nil,閘門對它們是立即放行,但傳輸層仍一律先問(第五種有互斥的連線方式只需改 adapter),`TransportUsesGateTests` 守住三種都有問。
- **純值狀態機 `TokenRetirementEngine`**(形狀同 `ConnectionFailoverEngine`:事件進、決策出、不讀時鐘):**唯一的排程規則**:兩筆退役同 slot 或同互斥鍵就依到達順序排隊,否則並行。共用權杖(同一台主機另一組存著同一把;整台刪除除外,同一把只撤銷一次)是 `keptShared`,由模組自己讀存檔判斷;重複退役(同主機同權杖)共用同一筆;未重新確認的主機不送權杖(`orphaned(.hostUnconfirmed)`);沒有撤銷路徑是 `orphaned(.noRevocationPath)`;等核准的 HTTPS 配對也請主機作廢,沒成功(主機拒絕、連不上、逾時)是 `expiresOnHost`(不是孤兒,主機到期自己作廢)。期限由執行器(`RetirementExecuting`,正式 `TaskRetirementExecutor` 加注入的 `Sleep`,測試 `ManualRetirementExecutor` 同步驅動)計時,到了取消、記孤兒、釋放租約。
- **結算**:孤兒記進 `orphans`(已配對裝置頁的白話提示);整台刪除失敗的另計 `removedHostCount`(主機清單提示)。還沒還原的公鑰放在 `RevocationSink`,期限取消也留得住,由 `Retirement.deviceKeyLeftBehind` 帶給畫面。

## 補充 ADR-0034

- **撤銷只經那一組自己的連線方式**(#1379):不跨組借通道,所以 `RetiredDeviceRevocation`(經另一組開臨時橋接撤銷)已刪除。
- **換成不同種類的連線一律退役舊權杖**(不再「中繼沿用 HTTPS 權杖」);Tailscale SSH 與 OpenSSH 同屬 SSH 家族、同一台主機仍沿用。
- 刪除的舊程式:`retireReplacedToken`、`retireRelayToken`、`discardUnwantedRelayToken`、`pausedConnectionHosts`、撤銷側的 `DeadlineRace`、`tokenSurvives`、`RetiredDeviceRevocation`、`DialLeaseTable`、`DialDeferred`、`HostAdapter.cleanUpAfterRemoval／revocation(of:)`、`HostsModel.revocationConfiguration`。

## 行為變化

- 位址未確認的主機整台刪除:每一組一律標孤兒(含目前使用那組),不再略過。
- 被擋的中繼撥號改為等待,不再丟 `DialDeferred`;畫面不再有「更新登入中」的說明。
- 整台刪除時目前使用的 SSH 那組的權杖現在也會撤銷(以前只清理公鑰與推播)。
- 主機清單與刪除主機的提示計數,改由模組的帳本提供。

## 後果

- 新增連線方式只要寫一個 adapter;撤銷、期限、互斥、孤兒標示不必再抄。
- `IssuedCredential.identityPin` 先帶著、尚未由此模組存檔(主機身分仍是主機層級欄位)。
- 憑證模組由 composition root 建立**唯一一個**(`ConnectionCredentials.assemble`),交出 `HostConnectionDependencies`(模組、已接閘門的 `HostServiceAccess`、SSH 憑證、通道工廠;init 是 package)給 `HostsModel`,畫面 model 只收這一個值。會帶閘門的 `HostServiceAccess.init`、`gated(by:)` 與 `OpenDialGate` 對 App module 不可見(package),所以 App 只能成對取得模組與已接閘門的存取。它依賴的撤銷環境(`RevocationEnvironment`:通道工廠、權杖庫、推播、流量、診斷)不含任何 `HostsModel` 回呼,所以能先於 `HostsModel` 建好,沒有 IUO、先建後設或換實例;測試要換 adapter 或執行器,在建構時給。
