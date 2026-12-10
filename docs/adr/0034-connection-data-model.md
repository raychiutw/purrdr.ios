# ADR-0034:連線資料模型——有序 connections,裝置權杖以「主機 × 連線方式」為鍵

日期:2026-12-10
狀態:已決定(spec #1260 的 P8,票 #1261;實作在 P13)。支撐 [ADR-0033](0033-multiple-connections-optional-failover.md);改掉「一台主機只有一個 `HostConfiguration.Connection`」的前提(`HostConfiguration.Connection` 的有關聯值分支、#149 不變)。

## 背景

`HostConfiguration` 只有一個 `connection`,加上一個「只記錄、不被讀取」的 `alternateConnections`(2026-12-07 的決定,只為不破壞舊版 app 讀取)。HTTPS 與 SSH 橋接的**裝置權杖**以主機為鍵存在 Keychain(`DeviceTokenStore`),一台主機只能有一把。要存多組連線方式,這兩處都要改。

## 決策

- **有序 `connections`**:`HostConfiguration` 持有有序的連線方式陣列(含中繼),每項是現有的 `HostConfiguration.Connection`(`.tailscaleSSH`、`.openSSH`、`.https`、`.relay`)加一個穩定識別(`ConnectionID`,新增連線方式時產生,不用位址當 id,改位址不換 id)。陣列順序 = 優先序。另存「目前使用」的識別與「自動備援」開關(預設關)。
- **舊欄位繼續寫出**:Keychain 的主機項目照舊同時寫出 `connection` 物件與 0.36 的攤平欄位,內容是**目前使用**那一組,讓舊版 app 仍讀得懂;讀取時有新的 `connections` 就以它為準,沒有就從舊的 `connection` 遷移成一項(`KeychainHostStoreTests` 補遷移與雙向相容的案例)。`alternateConnections` 欄位由 `connections` 取代;舊值第一次讀到時**不自動轉成連線方式**(舊版只是記錄、沒有人寫過有意義的值,見 ADR-0033 取代的決定),原樣保留 encode/decode 不丟失。〔此段為票內補充,spec 只說「舊欄位繼續寫出」。〕
- **備援設定與順序只存這支裝置**:不進 `SyncedHost`、`SharedHost`,同步與分享仍只帶目前使用那一組;`HostConfiguration.applied(to:)` 沿用本機的 `connections` 順序與開關(同 `enabledAgents` 的處理);同步來的連線改變只更新同一個識別的那一組(找不到就不動順序)。
- **裝置權杖以「主機 × 連線方式」為鍵**(`DeviceTokenStore` 的鍵由主機 id 改為 `(hostID, ConnectionID)`):每組 HTTPS／SSH 橋接連線各自配對、各自一把權杖,撤銷也各自撤銷(`HostServiceAccess.revokeWithoutWaiting`、刪除連線方式、「已配對裝置」清單的「這支裝置」判斷)。中繼的權杖原本就另存 Keychain,一併納入同一個鍵。**一次性 Keychain 遷移**:第一次啟動時把舊的「主機 id」權杖搬成「主機 id × 該主機現有那一組連線」,搬成功才刪舊項;任一筆讀寫失敗不刪、下次再試(遷移是阻擋項,先於備援引擎)。
- **推播配對仍以主機為單位**(`push-<裝置 id>` 配對檔與後台配對由主機 id 與裝置 id 決定,與用哪一組連線無關):多組連線方式指向同一台主機、同一個配對檔,所以「加為連線方式」**不需要**舊合併流程的推播配對搬移或後台撤銷(AGENTS.md「合併時的推播配對」只留給從舊版升級後還存在的重複主機)。
- **「加為連線方式」取代合併**:同一個主機 ID 再加入時(主機服務的隨機主機 ID),問使用者是否加成另一種連線方式;確認後新增一項 `connections`(各自配對、各自權杖),**不丟棄任何一組**。`HostMerge.merged` 與 `RetiredDeviceRevocation`／`revokeRetiredSSHToken` 的「被併入的權杖撤銷」流程在 P13 以新模型改寫:兩組都有權杖時**都保留**,不撤銷;`possibleOrphanDevices` 只剩使用者刪除連線方式時撤銷失敗的情況。〔此段為票內補充。〕
- **加為連線方式的身分驗證**(主機 ID 只用來辨識、不是憑證,不能只憑它就信任新組):加入時,既有那組與新那組**都有身分釘選**(`hostIdentityPin`、中繼的 `RelayAddress.hostPublicKey`)就**必須比對**,不符一律擋下、不加入,並警告「這可能不是同一台主機」(同 `HostIdentityPinning` 的「不符不能略過」);新組是第一次看到釘選(沒有可比對的另一邊,例如既有組是舊版主機服務沒出示身分)時,以新組自己的 TOFU 記下,畫面白話說明「這台主機沒辦法確認是不是同一台」並由使用者明確確認。這是 P13(#1268)的驗收項。〔使用者決定外的審查補充。〕
- **舊重複主機的遷移**(從舊版同步或升級而來、已經有兩筆同主機 ID 的設定):遷移路徑**不撤銷任何權杖**——以「留下的主機」(使用者原本選的、或較早建立的那筆)為準,被併入那筆的連線方式轉成留下主機的第二組 `connections`,**兩筆各自的裝置權杖原樣保留**(權杖鍵由舊的主機 id 搬成「主機 id × 該組連線」);釘選屬於各組、各自帶過去(上一條的身分驗證同樣適用,不符就不轉、保留成兩筆並提示)。推播配對以主機為單位:**保留留下主機的配對與種類**,被併入那筆若也開過通知,它的 `keyHash` 與留下的不同時只在後台撤銷被併入那組(沿用 #887 現行行為,失敗進待撤銷清單重送),不搬移、不重複註冊;只有被併入那筆有配對而留下的沒有時,搬到留下的主機。這取代舊流程「被併入那組權杖撤銷」,P13 實作並以測試固定。〔票內補充。〕
- **Relay 的限制**仍由 `RelayConnectionError.isLimit` 分類,`retryDelay(now:)` 決定重連等待(`HostUpdates.backoff`),但改為**按連線方式各自計算**(ADR-0033)。主機身分釘選(`hostIdentityPin`、中繼的 `RelayAddress.hostPublicKey`)是每組連線方式各自的,不跨組沿用(舊合併「既有主機沒有 `hostIdentityPin` 時沿用被併入那台的」不再適用:釘選屬於那一組連線)。〔此段為票內補充。〕

## 考慮過但不採用

- **一台主機多筆 `HostConfiguration`、用某個欄位串起來**:列表、選取中主機、推播、檔案同意、快取鍵都以主機 id 為準,會變成「同一台主機有多個 id」。
- **權杖仍以主機為鍵、只存一把**:不同連線方式配對出的是不同的裝置權杖(經中繼的權杖與直連的權杖由不同入口配對),撤銷時也要分開;共用一把會讓撤銷一組連線方式時誤傷另一組。
- **備援順序與開關同步到後台**:不同裝置在不同網路,順序是個人環境的選擇;同步還要新增後台欄位(Out of Scope)。

## 後果

- 破壞性資料遷移只有 Keychain 的權杖鍵;`KeychainHostStore` 讀新舊格式都要通過測試,舊版 app 讀新資料仍須得到目前使用那一組。
- GLOSSARY「連線方式」「目前使用」「優先序」「自動備援」「備援中」「加為連線方式」;AGENTS.md「主機 ID 與合併」(本票已加現況／目標標註)、「HTTPS 主機與裝置權杖」(本票已在權杖處標註現況／目標;P13〔#1268〕實作時整段改寫)。
