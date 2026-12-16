# ADR-0036:連線方式的憑證生命週期收成一個模組(ConnectionCredentials)

日期:2026-12-16
狀態:已決定(票 #1383,設計 B)。補充 [ADR-0034](0034-connection-data-model.md)(裝置權杖以「主機 × 連線方式」為鍵)與 [ADR-0033](0033-multiple-connections-optional-failover.md)。

## 背景

換新權杖、撤銷舊權杖、撥號互斥(同一把中繼 app 金鑰的第二條連線,中繼會以 close code 4000 取代前一條)原本散在六個呼叫點(`retireReplacedToken`、`retireRelayToken`、`discardUnwantedRelayToken`、`HostConnectionFlow` 的撤銷、刪連線、刪主機),各自帶一份「先存新的再撤舊的」「共用權杖不撤銷」「暫停這台主機的連線」規則。#1375 連修五輪,每輪都在補另一個呼叫點漏掉的規則。

## 決策

`ConnectionCredentials`(`PurrdrFeatures`)是憑證生命週期的唯一入口,規則只在它與核心的 `TokenRetirementEngine`:

- **Strategy `CredentialAdapter`**(每種連線方式一個:HTTPS、SSH、中繼):撥號互斥鍵(`exclusivityKey`;中繼是 app 金鑰)、改設定後舊權杖還能不能用(`credentialSurvives`)、附屬憑證(中繼 app 金鑰)的寫入與補償(`stageAttachments`)、怎麼請主機撤銷(`revocation` 回 `RevocationPlan`:嘗試、不需要、沒有路徑)。
- **Saga `install`**:先寫新權杖與附屬憑證並讀回確認 → `commit`(存主機設定)→ 才退役舊的。`commit` 失敗就補償還原,**什麼都不撤銷**。
- **Lease `DialLeaseTable`**:退役期間持有互斥鍵的租約;唯一的撥號閘門在取憑證處(`StoredRelayCredentials.credential()`),租約持有時丟可重試的 `DialDeferred`(備援不計次、`HostErrorText` 說白話)。撤銷連線自己用記憶體的金鑰庫,不經閘門。
- **純值狀態機 `TokenRetirementEngine`**(形狀同 `ConnectionFailoverEngine`:事件進、決策出、不讀時鐘):同一把互斥鍵的退役排隊序列化;共用權杖(同一台主機另一組存著同一把)是 `keptShared`,由模組自己讀存檔判斷、呼叫端不傳旗標;未重新確認的主機不送權杖(`orphaned(.hostUnconfirmed)`);沒有撤銷路徑是 `orphaned(.noRevocationPath)`;等核准的 HTTPS 配對是 `expiresOnHost`(不是孤兒)。期限由注入的 `Sleep` 計時,到了放棄、記孤兒、釋放租約。
- **結算**:孤兒記進 `possibleOrphans`(已配對裝置頁的白話提示);刪主機時失敗的另計 `unrevokedRemovedHostCount`(主機清單提示)。結算時那組仍在用(目前使用或備援引擎使用中)就關掉舊連線、重建。診斷事件 `credential_retired`(固定代碼,不記權杖與位址)。

## 補充 ADR-0034

- **撤銷只經那一組自己的連線方式**(#1379):不跨組借通道,所以 `RetiredDeviceRevocation`(經另一組開臨時橋接撤銷)已刪除。
- **換成不同種類的連線一律退役舊權杖**(不再「中繼沿用 HTTPS 權杖」);Tailscale SSH 與 OpenSSH 同屬 SSH 家族、同一台主機仍沿用。
- 刪除的舊程式:`retireReplacedToken`、`retireRelayToken`、`discardUnwantedRelayToken`、`pausedConnectionHosts`(暫停整台主機連線,改成只擋那把金鑰的撥號)、撤銷側的 `DeadlineRace`、`tokenSurvives`、`RetiredDeviceRevocation`。

## 後果

- 新增連線方式只要寫一個 adapter;撤銷、期限、互斥、孤兒標示不必再抄。
- `IssuedCredential.identityPin` 先帶著、尚未由此模組存檔(主機身分仍是主機層級欄位)。
- 重建連線用「丟掉該主機的成員再重建」,期間有一次短暫重連。
