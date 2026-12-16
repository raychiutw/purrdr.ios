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
- **「加為連線方式」取代合併**:同一個主機 ID 再加入時(主機服務的隨機主機 ID),問使用者是否加成另一種連線方式;確認後新增一項 `connections`(各自配對、各自權杖),**不丟棄任何一組**。`HostMerge.merged` 的「被併入的權杖撤銷」流程已由新模型取代(P13):兩組都有權杖時**都保留**,不撤銷;撤銷失敗的孤兒提示(`HostsModel.possibleOrphanDevices`,讀 `ConnectionCredentials.orphans`)只剩使用者刪除連線方式、換掉連線方式或整台刪除時撤銷沒成功的情況(ADR-0036)。〔此段為票內補充;舊的 `RetiredDeviceRevocation` 已由 ADR-0036 的憑證模組取代並刪除。〕
- **加為連線方式的身分驗證**(主機 ID 只用來辨識、不是憑證,不能只憑它就信任新組):加入時,既有那組與新那組**都有身分釘選**(`hostIdentityPin`、中繼的 `RelayAddress.hostPublicKey`)就**必須比對**,不符一律擋下、不加入,並警告「這可能不是同一台主機」(同 `HostIdentityPinning` 的「不符不能略過」);新組是第一次看到釘選(沒有可比對的另一邊,例如既有組是舊版主機服務沒出示身分)時,以新組自己的 TOFU 記下,畫面白話說明「這台主機沒辦法確認是不是同一台」並由使用者明確確認。這是 P13(#1268)的驗收項。〔使用者決定外的審查補充。〕
- **舊重複主機的遷移**(從舊版同步或升級而來、已經有兩筆同主機 ID 的設定):遷移路徑**不撤銷任何權杖**——以「留下的主機」(使用者原本選的、或較早建立的那筆)為準,被併入那筆的連線方式轉成留下主機的第二組 `connections`,**兩筆各自的裝置權杖原樣保留**(權杖鍵由舊的主機 id 搬成「主機 id × 該組連線」);釘選依上一條的規則處理(同種才比對、既有沒有時沿用被加那筆的;身分驗證同樣適用,不符就不轉、保留成兩筆並提示)。推播配對以主機為單位:**保留留下主機的配對與種類**,被併入那筆若也開過通知,它的 `keyHash` 與留下的不同時只在後台撤銷被併入那組(沿用 #887 現行行為,失敗進待撤銷清單重送),不搬移、不重複註冊;只有被併入那筆有配對而留下的沒有時,搬到留下的主機。這取代舊流程「被併入那組權杖撤銷」,P13 實作並以測試固定。〔票內補充。〕
- **Relay 的限制**仍由 `RelayConnectionError.isLimit` 分類,`retryDelay(now:)` 決定重連等待(`HostUpdates.backoff`),但改為**按連線方式各自計算**(ADR-0033)。主機身分釘選(`hostIdentityPin`、中繼的 `RelayAddress.hostPublicKey`)的比對只在同種之間:既有主機沒有 `hostIdentityPin` 時沿用被加那筆的(使用者已確認是同一台主機;P13 刻意設計,2026-12-11 使用者定案以程式為準),既有已有就以既有的為準;兩邊都有但不同種(例如一邊是身分指紋、一邊是 Noise 公鑰或 SSH host key)不互相比對。〔此段為票內補充,2026-12-11 依實作修正。〕

## 考慮過但不採用

- **一台主機多筆 `HostConfiguration`、用某個欄位串起來**:列表、選取中主機、推播、檔案同意、快取鍵都以主機 id 為準,會變成「同一台主機有多個 id」。
- **權杖仍以主機為鍵、只存一把**:不同連線方式配對出的是不同的裝置權杖(經中繼的權杖與直連的權杖由不同入口配對),撤銷時也要分開;共用一把會讓撤銷一組連線方式時誤傷另一組。
- **備援順序與開關同步到後台**:不同裝置在不同網路,順序是個人環境的選擇;同步還要新增後台欄位(Out of Scope)。

## 後果

- 破壞性資料遷移只有 Keychain 的權杖鍵;`KeychainHostStore` 讀新舊格式都要通過測試,舊版 app 讀新資料仍須得到目前使用那一組。
- GLOSSARY「連線方式」「目前使用」「優先序」「自動備援」「備援中」「加為連線方式」;AGENTS.md「主機 ID 與合併」(本票已加現況／目標標註)、「HTTPS 主機與裝置權杖」(本票已在權杖處標註現況／目標;P13〔#1268〕實作時整段改寫)。

## 實作紀錄(P13〔#1268〕,2026-12-10)

實作時查證出與上文不一致的地方,以這節為準:

- **中繼的權杖不是另存 Keychain**:HTTPS、SSH 橋接與中繼三種連線都用同一個 `DeviceTokenStore`(Keychain service `com.raychiu.purrdr.device-token`、account 是主機 id,`HostServiceAccess.connection(for:address:)`／`connection(for:relay:)` 與 `SSHHostServiceDeviceToken` 都讀同一把),所以現況是「一台主機一把、換連線方式沿用」(例如 HTTPS 啟用中繼後,中繼連線用的就是原本那把 HTTPS 的主機服務權杖)。SSH 橋接的權杖由 `ssh-pair` 另換、與 HTTPS 的不同,但存在同一個鍵。
- **遷移面比 ADR 預想的小**:舊式識別由主機 id 推出(`ConnectionID.legacy(for:)`),Keychain 裡舊式識別那組的 account 維持主機 id,所以**既有使用者的權杖完全不用搬**(沒有 one-way 遷移、舊版 app 照讀)。真正的搬移只發生在「加為連線方式」:被加那筆的權杖從 `(被加主機 id, 舊式識別)` 複製到 `(留下主機 id, 該組識別)`,讀回確認後才存主機、再隨刪除被加那筆清掉舊鍵。
- **`hostIdentityPin` 仍是主機層級**:ADR 寫「釘選屬於各組」,但 HTTPS／SSH 橋接的主機服務身分是整台主機的,現況只有一個欄位;身分驗證只比「同種」釘選(身分指紋對指紋、中繼 Noise 公鑰對公鑰),SSH host key 與主機服務身分是不同金鑰、不互比(Tailscale SSH 與 OpenSSH 各有自己的 host key,硬比會誤擋)。`hostIdentityPin` 既有主機沒有時沿用被加那筆的、有就以既有的為準(`HostMerge.adding`,審查修正:一度寫成「不帶過來」會丟掉已記下的身分)。
- **換連線方式仍沿用同一把權杖**(`switchingConnection`、同步套用都是改目前使用那組的設定、識別不變),因為中繼啟用要用同一把 HTTPS 權杖;「各連線方式各自配對」落在新增連線方式(`addingConnection`)的路徑,UI 在 P14。
- **身分驗證的限制(P15 啟用備援前須重新評估,已列為 #1271 驗收項)**:HTTPS 與 SSH 混加(例如既有是 OpenSSH、新加是 HTTPS)時,兩邊沒有同種釘選,`identity` 是 `.unverifiable`,**完全沒有比對**,只靠主機服務回報的 `hostServiceID` 相等(它不是憑證)加使用者明確確認。P15 備援引擎啟動前,第二組不會被自動使用,所以目前沒有立即可利用的路徑;但備援一旦自動選到第二組,「連到的是不是同一台」就只剩這一次確認,P15 必須重新評估(例如要求第二組首次連線後比對 `hostIdentityPin`)。
- **權杖與刪除的限制**:刪除主機時,非目前使用的 HTTPS 組會不等待地請主機撤銷;**非目前的 SSH 橋接組與中繼組只刪本機權杖、不撤銷**——SSH 組沒有位址可直接呼叫(撤銷要經橋接開臨時連線,與 #887 同類),中繼組原本刪主機就不撤銷(後台配對雜湊留到帳號頁關閉),所以主機端「已配對裝置」可能留一筆沒人用的,使用者可從那台主機的已配對裝置自行撤銷。補撤銷留給 P14(刪除連線方式)一併處理。
- **舊版 app 與「目前使用不是舊式組」**:舊欄位(`connection`、攤平欄位)寫的是目前使用那組,但舊版 app 讀權杖用主機 id(= 舊式識別那組的 account)。只要 `selectingConnection`／`removingConnection` 之後目前使用**不是**舊式組,舊版 app 會把另一組的權杖送給目前使用那組的位址。P13 沒有任何 UI 能走到這個狀態(選用目前使用在 P14);**P14(#1269)加選用 UI 前必須處理**(例如降版相容的寫出策略,或把舊式識別那組的權杖也鏡像寫到目前使用組)。已列入 #1269 驗收。
- **同一把權杖與位址**:`connection` 的 setter 與 `switchingConnection`／同步套用都是原地改目前使用那組(沿用同一個 `ConnectionID`,所以沿用同一把權杖)。HTTPS 組被原地改成別的位址時,舊權杖會送到新位址(既有行為;同步來的位址或釘選改變時由 `needsReconfirmation` 擋下,編輯器改位址則重新配對)。P13 之後這點更需標清楚,P14 的編輯單組連線應該對「改位址」重新配對或清權杖。另外:**`ConnectionID.legacy(for:)` 與主機 UUID 刻意相等**,這是舊權杖鍵不必搬的前提,不要改。

## 實作紀錄(P14〔#1269〕,2026-12-10)

連線方式頁與新增／編輯 sheet 上線,P13 留下的三件事這樣處理:

- **舊版 app 讀錯權杖(偏離上文「舊欄位 = 目前使用」)**:舊欄位(`connection` 與攤平欄位)改成描述**舊式識別那一組**(`ConnectionID.legacy(for:)`,也就是舊版 app 讀權杖用的主機 id),舊式組還在時不論目前使用是哪一組都如此;舊式組被刪掉就退回目前使用那組,同時清掉舊式權杖鍵,舊版 app 只會看到「還沒配對」而不是把別組的權杖送錯位址。代價:降版後舊版 app 連的是舊式那組、不是新版的目前使用。
- **改位址一定重新配對**:編輯單組連線改了位址時,`needsPairingCode` 為真、流程只在位址沒變(或從中繼改回備份的同一個 HTTPS 位址)才沿用存著的權杖,舊權杖不會送到新位址;重新配對後舊權杖在舊位址撤銷。
- **撤銷範圍補齊**:刪除連線方式與刪除主機時,非目前使用的 HTTPS(不等待撤銷)、SSH 橋接(臨時橋接連線送 `device.revoke_self`)與中繼(`RelayRemovalCleanup`,不動推播配對)的權杖都請主機撤銷;失敗只記診斷、不擋刪除。取代 P13 紀錄「權杖與刪除的限制」。
- 自動備援開關(預設關、只存這支裝置、不同步、不進分享連結)與「備援到中繼」的同意(`allowsRelayFailover`)只有狀態與說明,引擎在 P15。新增連線方式不提供中繼、編輯非目前使用那組也不提供中繼啟用(中繼啟用是取代目前使用那組)。
- **已知限制**:SSH 的祕密(密碼或私鑰)在主機層級只存一份,同一台主機多組 SSH 連線共用它。

## 實作紀錄(spec #1260 收尾,2026-12-11)

- **替換連線方式時撤銷舊權杖**:編輯單組連線時,那組的種類或位址換了(HTTPS 改 SSH、SSH 改 HTTPS、換了 SSH 主機〔位址或埠〕),舊權杖本機刪掉並請主機撤銷(經 `ConnectionCredentials.retire(.replaced…)`,由那一組自己的連線方式 adapter 撤銷,規則見 ADR-0036;原 `HostConnectionFlow.retireToken`／`HostsModel.retireReplacedToken` 與各 adapter 的 `revokeDeviceToken` 已刪)。失敗不擋存檔,記入 `possibleOrphanDevices`(只在本次執行)。換成中繼、同位址、同一台 SSH 主機時權杖照用不撤銷。
- **刪除整台主機撤銷失敗**:`HostsModel.unrevokedRemovedHostCount` 加診斷一行(只有主機 id);設定根頁主機區顯示一次白話提示,按「OK」關閉即清除。只在本次執行期間記著(沒有跨重啟保存,取捨:避免常駐噪音與多一份儲存)。

## 更新 2026-12-16(#1379):身分每組一份、加為連線方式不比對

取代上面「加為連線方式的身分驗證」「`hostIdentityPin` 仍是主機層級」「身分驗證的限制」三段:

- **身分存在每一組**:`HostConfiguration.hostIdentityPin` 刪除,改為 `HostConnectionEntry.identityPin`(讀寫用 `identityPin(of:)`／`settingIdentityPin(_:for:)`,連線建立時用 `currentIdentityPin`)。連線方式換種類、HTTPS 組換位址時那一組的身分作廢,重新記下。
- **加為連線方式不比對身分**(`HostMerge.Identity`、`blockedMerge`、`PendingHostMerge.identity`、「這可能不是同一台主機」警告都刪除):詢問後直接加成一組,被加那組帶著自己記下的身分;既有同連線已存在時,既有沒有身分才採用被加那筆的。
- **Keychain 遷移**(K3):舊格式的主機層級 `hostIdentityPin`(主機服務指紋)讀入時搬給「能產生這個身分的那一組」(`identityCarrier`:舊式識別那組若是 HTTPS 就是它,否則第一個 HTTPS 組,沒有 HTTPS 組就丟掉);新格式每組在 `connections` 項目裡寫自己的 `identityPin` 與 `needsReconfirmation`,並照舊寫出主機層級 `hostIdentityPin`(內容是同一個 `identityCarrier` 那組的身分,給舊版 app 讀,讀寫對稱)。`connections` 項目只要有任一項帶這兩個鍵(`hasOwnState`),就以各組自己的為準,否則才用主機層級值遷移。SSH host key 與中繼公鑰本來就各在自己那組的設定裡,不需遷移。
- 權杖搬鍵(`copyDeviceToken`)是同一組自己換鍵,不算組間關聯,保留。
- **審查補充(#1379 K1–K4)**:(K1)「這次寫入是否取代那一組(種類、位址、SSH 端點或中繼房間不同)並重置它的身分」只有 `HostConnectionEntry.replace(with:)` 一個擁有者(`Connection.replaces` 判斷),entry 的 `connection`、`identityPin`、`needsReconfirmation` 都是 `private(set)`;編輯、同步套用(`SyncedHost.applied`)、加為連線方式都經它,繞過在編譯期不可能。裝置權杖的退役仍由 `ConnectionCredentials`(換位址的編輯走 `.replaced`;同步換位址靠待確認擋住送出)。(K2)`needsReconfirmation` 也屬於每一組(`HostConnectionEntry.needsReconfirmation`;`HostConfiguration.needsReconfirmation` 是「目前使用那組」的唯讀代理,依組判斷用 `needsReconfirmation(of:)`),刪除主機時「位址未確認一律標孤兒」各組看自己的旗標。`hostServiceID` 維持主機層級:它只是主機服務的辨識值、只拿來挑「加為連線方式」候選,不擋任何連線。備援引擎在某一組身分改變時只重置那一組(`ConnectionFailoverEngine.resetIdentityBlock(of:)`),不重建整個引擎、不解除別組的封鎖。(K3)舊的主機層級 `hostIdentityPin` 是主機服務(HTTPS)指紋,遷移給「能產生這種身分的那組」:舊式識別那組若是 HTTPS 就給它,否則給第一組 HTTPS,沒有 HTTPS 組就丟掉;寫出相容欄位用同一條規則(讀寫對稱)。舊版 app 改存後(丟掉每組欄位)再讀回,身分仍落在原組;若兩個 HTTPS 組都有身分,經舊版 app 改存後只剩承載組那一個(已知限制)。(K4)SSH 橋接連線的建構只收 `SSHBridgeTarget`(這一組的識別、種類與 SSH 設定),拿不到整台主機設定,所以讀不到備援開關;`IndependentConnectionsGuardTests` 再掃所有 adapter 檔。

