# 中繼模式的端對端握手要不要用混合式後量子(截至 2026-12-06)

> 目的:給 purrdr.ios#979(中繼模式連線)與 #982(序號補送與去重)決定「Noise NK 握手要不要一開始就用 X25519 + ML-KEM-768 混合式」。握手格式一旦出貨,日後改是破壞性變更。決定由使用者做,本文只寫事實、建議與不確定項。
>
> 標記:**【原始碼】** 本機 repo 或套件原始碼(附路徑);**【文件】** 官方文件、規格、IETF／NIST 文件;**【推論】** 由前述推得、沒有直接驗證;**【未確認】** 找不到一手來源或沒能取到內容。
>
> 研究時只讀(本機 repo、`gh api` 讀 GitHub、抓取公開網頁),沒有改程式、設定或 ADR,也沒有編譯或跑任何 Noise／ML-KEM 程式,所以「能不能編譯、效能」都沒有實測。
>
> 設計來源:purrdr.server ADR-0018、ADR-0019(本機 `/Users/ray/Projects/purrdr.server/docs/adr/`)、spec purrdr.ios#891、票 purrdr.ios#979、#982、purrdr.host#204、#219、#220、purrdr.server#72。

## 摘要

1. app 現在**沒有任何 Noise 實作或相依**,可攜核心允許 `Crypto`,所以「在 swift-crypto 之上自己組 Noise」在依賴規則上可行;出口合規要不要重評要看 App Store Connect 問卷(本文沒能取到問卷原文,見 §1.3)。
2. **iOS 26 起 CryptoKit 就有 `MLKEM768`**(另有 `MLKEM1024`、`XWingMLKEM768X25519`),本專案最低 iOS 26,**不需要任何第三方套件**。swift-crypto 自 **4.0.0** 起在 `Crypto` 模組(不是 `CryptoExtras`)提供同名型別,Linux／Android 走 BoringSSL 實作。本 repo 的 `Package.swift` 寫 `"3.0.0"..<"5.0.0"`,下限要抬到 4.0.0。
3. Noise 有一份 Trevor Perrin 的非正式草案「KEM-based Hybrid Forward Secrecy for Noise」(`hfs` 修飾字,新增 `e1`、`ekem1` token),NK 變成 `NKhfs`:`-> e, es, e1` / `<- e, ee, ekem1`。I2P 已用同一做法把 ML-KEM-768 接進 Noise(XKhfs／IKhfs)。握手增量約 +1.2 KB(訊息 1)、+1.1 KB(訊息 2),總計約 2.4 KB,相對於現在的約 96 B;「約 1 KB 級」屬實。
4. **最大的實作風險在主機端**:預計用的 Rust `snow` 0.10.3 的 HFS 只支援一個寫死的 `Kyber1024`(預標準的 Kyber,不是 FIPS 203 的 ML-KEM),parser 的 `KemChoice` 是封閉列舉,所以 `snow` 不能直接做 ML-KEM-768,要 fork／patch,或自己寫 Noise。app 端反而容易(CryptoKit 現成)。
5. #982 的「重送沿用原序號」與混合式**幾乎無關**:序號要放在 Noise 加密的應用層欄位,不是 Noise nonce;每次重連本來就要整個重新握手。混合式只讓每次重連多約 2.4 KB 與兩次 KEM 運算。
6. 建議(§5):**傾向 A(這一版就上 `NKhfs` + ML-KEM-768)**,同時做好版本欄位與「不自動降級」的規則,讓格式本身日後也能換套件。取捨與不確定項見 §4、§5。

## 1. app 現況與限制

### 1.1 repo 沒有 Noise 或 ML-KEM

- 【原始碼】在 `src/`、`tests/`、`Package.swift` 以 `noise|mlkem|kyber|x25519|relay` 搜尋,沒有 Noise、ML-KEM 或 X25519 握手相關程式;`HTTPSHostConnection.swift:218` 的 `relay` 只是一個本地 `Task` 變數名。`purrdr.host` 的 repo 也沒有 `snow`、ML-KEM 相依(以 Cargo.toml 與 md 搜尋;**主機端目前程式碼只讀了票,沒有逐檔審**,見不確定項)。
- 【文件】ADR-0018／0019 與 #891 已決定:E2EE 是 Noise NK(`Noise_NK_25519_ChaChaPoly_SHA256`),主機端用 Rust `snow`,主機靜態金鑰就是主機身分釘選那一把(purrdr.host#204:首次啟動產生並保存、`welcome` 帶公鑰與簽章;#891:「app 配對時已記下公鑰」)。ADR-0019 寫明「端對端加密與主機身分釘選不在中繼服務範圍,由 app 與主機服務負責(Noise NK),實作放在 `purrdr.host` 與 app 的 ADR」,所以握手格式要由 host 與 app 兩邊的 ADR 決定,目前沒有。
- 【文件】#891 的規格文字**只寫了 `Noise_NK_25519_ChaChaPoly_SHA256`,沒有提混合式**;ADR-0019 提到中繼服務「看不到內容」,但「密文會經過第三方」造成的「先錄下來、以後再解」沒有被討論。

### 1.2 可攜核心的依賴限制

- 【原始碼】`tests/PurrdrCoreTests/PortableCoreImportTests.swift`:可攜 target(`PurrdrNotificationContent`、`PurrdrCore`、`PurrdrSSH`、`PurrdrHTTPS`、`PurrdrDemo`)允許 import 的清單含 `Crypto`(swift-crypto),**不含** `CryptoKit`、`CryptoExtras`。所以 Noise 與 ML-KEM 在可攜核心要寫 `import Crypto`,不能 `import CryptoKit`(`CryptoKit` 目前只出現在 `src/PurrdrFeatures/GoogleSignIn.swift`、`DeviceKey.swift`)。
- 【原始碼】`Package.swift` 的 swift-crypto 寫 `"3.0.0"..<"5.0.0"`;`Package.resolved`(本機,被 git 忽略)解析到 **4.5.2**。

### 1.3 出口合規

- 【原始碼】`AGENTS.md` 與 `docs/launch/checklist.md` 1.14:`ITSAppUsesNonExemptEncryption = NO` 的前提是「只用作業系統提供的加密」(CryptoKit、swift-crypto 在 Apple 平台轉呼叫 CryptoKit、CommonCrypto、系統 TLS);不可自寫演算法、`_CryptoExtras`、OpenSSL／libsodium 等。專案設定 `src/App/Purrdr.xcodeproj/project.pbxproj:501,544` 為 `NO`。
- 【文件】Apple〈Complying with Encryption Export Regulations〉(`developer.apple.com/documentation/security/complying-with-encryption-export-regulations`):「Typically, the use of encryption that's built into the operating system — for example, when your app makes HTTPS connections using URLSession — is exempt from export documentation upload requirements, whereas the use of proprietary encryption is not.」
- 【文件】swift-crypto 在 Apple 平台是 CryptoKit 的轉呼叫:`Sources/Crypto/KEM/MLKEM.swift` 開頭 `#if canImport(CryptoKit) @_exported import CryptoKit`(swift-crypto 4.5.2)。所以經 swift-crypto 用 ML-KEM、X25519、ChaChaPoly、SHA256、HKDF,**在 app 內跑的都是 CryptoKit 的實作,不引入第三方加密程式碼**,與「不可 `_CryptoExtras`／libsodium」那條規則不衝突。
- 【未確認】「在 CryptoKit 原件上自己組 Noise 協定」算不算 Apple／美國出口規範下的「專有(proprietary)加密」。判斷標準應該在 App Store Connect 問卷與 EAR 的說明,我嘗試抓取 Apple Help〈Determine and upload app encryption documentation〉但頁面內容是 JS 渲染,沒取到問卷原文。**本文不下結論;Noise 不是 IETF／IEEE／ITU 標準(是 Trevor Perrin 的規格,WireGuard 採用),這一點可能讓問卷的答案和現在不同,要在實作前先在 App Store Connect 問卷確認。**這與 A、B 方案無關(兩者都要做 Noise);混合式只是多用一個 CryptoKit 的 KEM 原件。
- 【文件】Apple 自己的文件〈Enhancing your app's privacy and security with quantum-secure workflows〉說明:「Even if an attacker doesn't currently have access to a quantum computer, they can store any ciphertext they gain access to, and attack the encryption with a quantum computer later to recover the cleartext.」並建議「Instead of switching to a cryptographic mechanism that only uses a quantum-secure algorithm, you can use a hybrid mechanism…A hybrid scheme remains secure if an attacker breaks either one of the algorithms the scheme uses.」

## 2. iOS 端 ML-KEM

### 2.1 CryptoKit

- 【文件】`https://developer.apple.com/documentation/cryptokit/mlkem768`(以 `developer.apple.com/tutorials/data/documentation/cryptokit/mlkem768.json` 讀取):`MLKEM768`,摘要「The Module-Lattice key encapsulation mechanism (KEM).」,平台 **iOS 26.0、iPadOS 26.0、macOS 26.0、Mac Catalyst 26.0、tvOS 26.0、visionOS 26.0、watchOS 26.0**。巢狀型別:`PrivateKey`、`PublicKey`、`OneTimePrivateKey`。
- 【文件】CryptoKit 頂層文件的「Key encapsulation mechanisms (KEM)」區列出 `KEM`、`MLKEM768`、`MLKEM1024`、`XWingMLKEM768X25519`,另有簽章 `MLDSA65`、`MLDSA87`。`XWingMLKEM768X25519` 平台同為 26.0,文件寫「defined in draft-connolly-cfrg-xwing-kem-06」。
- 【原始碼】API 形狀(swift-crypto 4.5.2 `Sources/Crypto/KEM/MLKEM.swift`、`KEM.swift`):`MLKEM768.PrivateKey.generate()`、`privateKey.publicKey`、`publicKey.rawRepresentation`、`MLKEM768.PublicKey(rawRepresentation:)`、`publicKey.encapsulate() -> KEM.EncapsulationResult`(`.sharedSecret: SymmetricKey`、`.encapsulated: Data`)、`privateKey.decapsulate(_:) -> SymmetricKey`。
- 【文件】`OneTimePrivateKey`(單次使用、`consuming func decapsulate`)是 swift-crypto 5.0.0 release notes 的「Single-use KEM keys」:`KEMOneTimePrivateKey` 協定,符合者 `MLKEM768.OneTimePrivateKey` 等,「aligns the cross-platform API surface with CryptoKit as shipped in Xcode 27」。握手的暫時 KEM 金鑰正好只解封裝一次,適合用它。【未確認】它在 iOS 26.x 是否可用(CryptoKit 頁面只標整個 `MLKEM768` 是 26.0);本專案用 Xcode 27 建置,但 `Crypto`(swift-crypto 4.x)是否有這個型別沒查,**保守起見用一般的 `PrivateKey`**。

### 2.2 swift-crypto

- 【原始碼】`apple/swift-crypto` tag **4.0.0**(release notes「Update to WWDC25 release」)的 `Sources/Crypto/KEM/` 已有 `MLKEM.swift`、`XWing.swift`;tag 3.15.1 沒有 `MLKEM.swift`(`gh api` 404)。結論:**ML-KEM 自 4.0.0 起在 `Crypto` 模組**(檔案路徑是 `Sources/Crypto`,不是 `Sources/CryptoExtras`),Apple 平台是 CryptoKit 轉呼叫,非 Apple 平台是 vendored BoringSSL(`Sources/CCryptoBoringSSL/crypto/mlkem/mlkem.cc`、`xwing/xwing.cc`)。
- 【原始碼】4.5.2 `Package.swift`:`Crypto` target 對 `Platform.linux`、`.android`、`.windows`、`.wasi`、`.openbsd` 帶 `CCryptoBoringSSL`、`CXKCP`(SHA-3 用)。所以 Linux 與 Android 理論上都有 ML-KEM-768。**【未確認】我沒有在 Linux 或 Android 實際編譯、跑測試;**swift-crypto 的 `CryptoTests` 有 `MLKEM768KAT.json`、`MLKEM768_BSSLKAT.json`(Package.swift 內 `.copy`)。
- 【文件】最新版:5.2.0(2026-11-24),5.0.0 起要求 Swift 6.2,並移除 `Crypto` 內的 `@available` 標註。本 repo 範圍 `<5.0.0` 停在 4.5.2;升 5.x 是另外一件事(未評估與 swift-nio-ssh 的相依範圍是否相容,**不確定**)。
- 結論:最低 iOS 26 **足夠**;可攜核心用 `import Crypto` 即可用 `MLKEM768`,不需要第三方 ML-KEM 套件,所以也不會碰到出口合規規則的「不可第三方加密」那條。

### 2.3 主機端(Rust)的 ML-KEM 與 `snow`(為了判斷互通)

- 【原始碼】`mcginty/snow` 0.10.3(2026-12-01):`Cargo.toml` 有 `hfs = []` feature 與 `use-pqcrypto-kyber1024`(依賴 `pqcrypto-kyber 0.8`);`src/params/mod.rs` 的 `KemChoice` 只有 `Kyber1024`,字串只認 `"Kyber1024"`,並要求「hfs modifier 存在 iff 指定 KEM」。`snow` 有 `Kem` trait(`pub_len`、`ciphertext_len`、`generate`、`encapsulate`、`decapsulate`)與自訂 resolver,但 **`KemChoice` 是封閉列舉**,所以協定名稱帶 `MLKEM768` 時 `snow` 解析不了。【推論】要在 `snow` 上做 ML-KEM-768 需要 fork／patch(加一個 KEM 名稱與對應 resolver),或改成自己實作 Noise。
- 【文件】`pqcrypto-kyber` 是 Kyber 第三輪的預標準版,不是 FIPS 203 的 ML-KEM,**和 CryptoKit 的 `MLKEM768` 不互通**(FIPS 203 對 Kyber 有修改)。這一句是我的認知,【未確認】沒有逐項比對規格差異,但至少 `Kyber1024` 與 ML-KEM-768 參數級別就不同。
- 【文件】RustCrypto `ml-kem` crate(0.3.4,2026-10-31)README:「The implementation contained in this crate has never been independently audited!」「USE AT YOUR OWN RISK!」,沒有 constant-time 宣告。其他可選項(例如 aws-lc-rs 的 ML-KEM、RustCrypto 的 `x-wing`)我沒有逐一調查,**不確定**。
- 對照:主機端是否已有 Noise 之外的 crypto 相依、主機端 ML-KEM 該用哪個實作,是 purrdr.host 的 ADR,不在本文範圍。

## 3. 混合式握手如何接進 Noise

### 3.1 Noise 規格本身

- 【文件】Noise Protocol Framework revision 34(2018-07-11,`noiseprotocol.org/noise.html`):
  - §7.6:「Future extensions to Noise might be capable of replacing DH operations with signatures or KEM ciphertexts.」
  - §8.2:多個 DH 名稱「might be used in the DH section to specify "hybrid" post-quantum forward secrecy.」
  - §3:Noise 訊息 ≤ 65535 bytes。
  - NK(§7.5):預訊息 `<- s`,訊息 1 `-> e, es`,訊息 2 `<- e, ee`。
  - §7.7(payload 安全性):NK 訊息 1 的 payload 是「Encryption to a known recipient, forward secrecy for sender compromise only, vulnerable to replay」(source 0、destination 2);訊息 2 是「Encryption to an ephemeral recipient」、對發送者有抗 KCI 的認證(source 2、destination 1)。**所以不要把任何有副作用的資料放在訊息 1 的 payload**(可被重放)。
  - 規格正文沒有 PQ 專章,也沒有 PQNoise 一詞。

### 3.2 Noise HFS 草案(`hfs`)

- 【文件】「KEM-based Hybrid Forward Secrecy for Noise」,Trevor Perrin,Revision 1,2018-11-17,標示 unofficial/unstable,公有領域(`github.com/noiseprotocol/noise_hfs_spec`,`noise_hfs.md`)。
  - 目的:「Old traffic would stay protected unless both the Diffie-Hellman function and the added KEM were broken.」
  - KEM 操作:`GENERATE_KEM_KEYPAIR()`、`GENERATE_KEM_CIPHERTEXT(public_key)`、`KEM(key_pair, ciphertext)`。
  - 兩個新 token:**`e1`**(發送者產生 KEM 金鑰對,送出公鑰,有可用金鑰時加密)、**`ekem1`**(接收方用收到的公鑰產生 KEM 密文送出,雙方 `MixKey(kem_output)`)。
  - 規則:`e1` 放在第一個 `e` 之後;如果那則訊息有 DH 運算則放在 DH token 之後(所以被加密);`ekem1` 放在第一個 `ee` 之後。協定名稱的 DH 名要帶 KEM 名(`DH+KEM`)。
  - 範例:NN → NNhfs:`-> e, e1` / `<- e, ee, ekem1`。NK、XK、IK 同樣處理,例如 IK 的第一則變成 `-> e, es, e1, s, ss`。
  - 安全性:「Due to the Noise key derivation, even using a weak KEM algorithm will not hurt the security of the protocol.」;KEM 公鑰盡量加密送出(讓攻擊者要先破 DH 才看得到);草案**沒有指定任何 KEM 演算法**(「unclear which will stay secure」)。
- 【推論】套到 NK:
  - `NKhfs`:預訊息 `<- s`;訊息 1 `-> e, es, e1`;訊息 2 `<- e, ee, ekem1`。
  - 此處 `e1`(app 的暫時 ML-KEM 公鑰)在 `es` 之後,所以是用 `es` 衍生的金鑰加密後才送,中繼服務(被動者)看不到明文公鑰。
  - 協定名稱:草案的格式是 `DH名+KEM名`,例如 `Noise_NKhfs_25519+MLKEM768_ChaChaPoly_SHA256`。「MLKEM768」這個名字在 HFS 草案裡沒有登記;I2P 在自己的提案裡寫成 `Noise_IKhfselg2_25519+MLKEM512_ChaChaPoly_SHA256`(`elg2` 是它自己的修飾字),可以當先例,**但名稱沒有標準,需要在我們自己的 ADR 固定**。
- 【文件】I2P 提案 169(`i2p.net/en/proposals/169-pq-crypto`)是實際先例:ML-KEM 接進 Noise 的 XKhfs／IKhfs;「Hybrid types will only be defined in combination with X25519.」e1 在訊息 1 於 `es` 之後加密送出,並像額外靜態金鑰一樣混進 transcript hash;ekem1 在訊息 2 加密送出,32 bytes 共享祕密在 payload 前混入 chaining key。變體:MLKEM512／768／1024,「Implementations should prefer MLKEM768; MLKEM512 is not secure enough.」大小增量(訊息 1／訊息 2,bytes):768 為 +1200／+1104。進度(該頁所述):Ratchet 已在 Java I2P 與 i2pd 完成;NTCP2 beta 2026 Q1、release Q2;SSU2 進行中。
- 【文件】學術面:PQNoise(Angel、Dowling、Hülsing、Schwabe、Weber,CCS 2022,ePrint 2022/539)給出把 Noise pattern 的 DH 換成 KEM 的通用做法與證明(`eprint.iacr.org/2022/539`);**我只讀到摘要,沒讀全文**,所以不描述它的細節。其特點是「純 PQ」(也替換靜態金鑰的 DH),與 HFS 的「DH 保留、額外加 KEM」是不同路線。

### 3.3 其他混合式設計(對照用,不是要採用)

- 【文件】TLS:`draft-ietf-tls-hybrid-design`(已發為 RFC 9954,頁面標示的版本是 -16)§3.3:`concatenated_shared_secret = MyECDH.shared_secret || MyPQKEM.shared_secret`,安全理由是「secure as long as at least one of the component key exchange algorithms is unbroken」(dual-PRF combiner),並規定「MUST only be used with algorithms which have fixed-length shared secrets」。TLS 的 `X25519MLKEM768`(`draft-ietf-tls-ecdhe-mlkem`,頁面顯示為 **RFC 10024**,Proposed Standard,2026-08):client key_share = ML-KEM-768 封裝金鑰(1184)‖ X25519(32)= **1216 bytes**;server = ML-KEM 密文(1088)‖ X25519(32)= **1120 bytes**;共享祕密 = ML-KEM ‖ X25519,64 bytes。
- 【文件】X-Wing(`draft-connolly-cfrg-xwing-kem-11`,2026-09-23,Independent Submission,Informational,「not endorsed by the IETF」,2027-03-27 到期):把 X25519 與 ML-KEM-768 包成單一 KEM,公鑰 **1216**、密文 **1120**、共享祕密 32 bytes,combiner 是 SHA3-256(ML-KEM ss ‖ X25519 ss ‖ X25519 密文 ‖ X25519 公鑰 ‖ 6 bytes 標籤)。「Informally, X-Wing is secure if SHA3 is secure, and either X25519 is secure, or ML-KEM-768 is secure.」TLS 登錄要求的 "Recommended" 為 N。CryptoKit 與 swift-crypto 都有 `XWingMLKEM768X25519`(但依的是 draft -06)。**【推論】在 Noise 裡不建議用 X-Wing 當 `e1`/`ekem1` 的 KEM**:Noise 的 `ee` 已經是 X25519,HFS 的結構本身就是混合式,再包 X-Wing 等於 X25519 做兩次;且 X-Wing 仍是草案、版本與 CryptoKit 實作依的草案版本不同(-06 對 -11)。用純 ML-KEM-768 + Noise 原有 X25519 就是 I2P 的做法。
- 【文件】OpenSSH 10.0(2025-04-09):「the hybrid post-quantum algorithm mlkem768x25519-sha256 is now used by default for key agreement.」10.1(2025-10-06)加上「a warning when the connection negotiates a non-post quantum key agreement algorithm」,理由是 store now, decrypt later(`openssh.org/releasenotes.html`)。這是「ML-KEM-768 + X25519 作為預設」的業界先例之一,同時和本專案現有的 swift-nio-ssh(只有 Curve25519 類)形成對比;【未確認】swift-nio-ssh 是否支援 mlkem 的 kex,沒查。
- 【文件】WireGuard 路線:Rosenpass 在 WireGuard 旁另跑一個 PQ 握手(Classic McEliece + Kyber),把結果經 WireGuard 的 PSK 欄位注入(來源是 web 搜尋的摘要,**我沒有讀 Rosenpass whitepaper 全文**)。這是「把 PQ 祕密當 PSK 灌進 Noise」的另一種接法,對我們的意義在 §3.4。

### 3.4 NK 下 KEM 放哪裡:三種放法

| 放法 | 做法 | 得到什麼 | 代價 |
|---|---|---|---|
| (1) 暫時 KEM(HFS:`NKhfs`) | app 每次連線產生暫時 ML-KEM 金鑰,`e1` 送公鑰、`ekem1` 回密文 | 對「先錄下來、以後再解」有 PQ 前向保密(預錄的密文,即使日後量子電腦解出 X25519,還得解 ML-KEM) | 主機身分驗證仍是 X25519(見下);握手 +~2.3 KB |
| (2) 靜態 KEM(釘選) | 配對時多記主機的 ML-KEM 靜態公鑰(1184 B),app 對它封裝,密文當額外輸入/PSK | 同時讓「主機身分」有 PQ 依據 | 沒有 PQ 前向保密(主機的 KEM 私鑰日後外洩就能解預錄的);配對記錄與 QR／連結變大;**1184 B 公鑰如何安全傳給 app 是新問題**(QR 容量、或只釘雜湊再線上取得,這變成首次信任問題)【推論】 |
| (3) 兩者都做 | (1) + (2) | 最完整 | 設計與實作量最大,不建議第一版 |

- 【推論】**(1) 下主機身分驗證的 PQ 缺口**:NK 的主機驗證靠「app 釘選主機的 X25519 靜態公鑰」。未來若量子電腦可以由釘選的公鑰推出主機私鑰,則**那一刻以後**的**主動**中間人(例如中繼服務本身)可以冒充主機。但預先錄下的過去流量仍受 `e1`/`ekem1` 保護。也就是混合式第一版解的是「被動、事後解密」,不是「未來主動冒充」。本專案的主要威脅描述(「先錄下來、以後再解」)正好是前者。這個限制要寫進 ADR。
- 【推論】混合式的混入方式:HFS 把 ML-KEM 共享祕密以 `MixKey` 混進 chaining key,與 `ee`、`es` 的 X25519 輸出依序進同一條 HKDF 鏈,所以只要 X25519 或 ML-KEM 任何一個沒被破,後續金鑰仍安全。HFS 草案的說法是「even using a weak KEM algorithm will not hurt the security」。TLS 的串接 combiner 也是這個性質。

### 3.5 握手大小

- 【文件】FIPS 203 final(2024-08-13,`csrc.nist.gov/pubs/fips/203/final`):三組參數 ML-KEM-512／768／1024。ML-KEM-768 的封裝金鑰 1184 B、密文 1088 B、共享祕密 32 B(這三個數字我是由 RFC 10024 的 key_share 長度反推:1216−32=1184、1120−32=1088,NIST 頁面本身沒列位元組數)。
- 【推論】NK 傳統:訊息 1 = e(32)+ 空 payload 的 tag(16)= 48 B;訊息 2 = e(32)+ tag(16)= 48 B;共 96 B。NKhfs + MLKEM768:訊息 1 = 32 + (1184+16 tag)+ 16 = **1248 B**;訊息 2 = 32 + (1088+16)+ 16 = **1152 B**;共約 **2.4 KB**。與 I2P 表的增量(+1200／+1104)一致。都遠小於 Noise 上限 65535 B。
- 【文件】Cloudflare Durable Object 的 WebSocket 收到訊息上限為 32 MiB(`developers.cloudflare.com/durable-objects/platform/limits/`),握手訊息沒有大小問題。ADR-0019 的用量是以**入站訊息數**計(20:1),握手仍是各 1 則訊息,所以**混合式不增加計費的訊息數**;若握手要拆成多個 WebSocket frame 才會變多,沒有理由要拆。
- 【推論】每次連線被平台回收(ADR-0018 實測約每 2.4 小時中位一次、最短 472 秒)就整個重新握手,握手成本是「每次重連」的成本,不是「每個 session 一次」。2.4 KB 與兩次 KEM 運算(ML-KEM 運算量級預期遠小於一次網路往返,**但我沒有實測 iPhone 上的數字,不確定**)對這個頻率可以忽略。

### 3.6 對 #982(重送沿用原序號、序號補送)的影響

- 【文件】Noise §11.4:亂序傳輸要由應用把 nonce 帶在訊息裡、接收方 `SetNonce()`,並「reject any message which repeats such a value」;§14:同一把金鑰重用 nonce 是「catastrophic」。(規格正文;`noiseprotocol.org/noise.html`)
- 【推論】ADR-0019 說「重送沿用原序號與 id」。這個「序號」必須是**應用層欄位,放在 Noise 加密的 payload 裡**,不能是 Noise 傳輸層的 nonce:每次重連都是新握手、新金鑰、nonce 從 0 起算;重送是「用新連線的新 nonce 重新加密同一則應用層訊息」。如果有人把「重送」實作成重送舊的密文,舊 session 的密文在新 session 解不開。因此:
  - 重送緩衝要存**應用層明文(或應用層 frame)**,不存 Noise 密文;
  - #982 與 #220 的序號、id、去重邏輯**不受 A／B 影響**,混合式只改握手;
  - 握手後第一個應用層訊息應該是「回報最後收到的序號」(#982 已經這樣設計);
  - 重連時的握手訊息 1 可被中繼服務重放給主機(NK 沒有發起者認證,規格 §7.7),所以**不要在訊息 1 的 payload 放任何有副作用的資料**(例如「補送請求」要等握手完成、在訊息 2 之後的傳輸階段送);混合式下重放訊息 1 會逼主機多做一次 KEM 封裝,量很小,但主機端最多 3 條連線(ADR-0019)可以順便對握手速率做上限。
- 【推論】握手卡住或失敗(例如 KEM 運算錯誤、訊息被截斷)現在比傳統 NK 多一種失敗樣態(1.2 KB 的訊息被中繼服務或網路丟掉)。#979 的「3 秒內恢復」驗收是在連線層量測,混合式握手多 1 個往返時間以外的成本很小,但**要把握手計入 3 秒預算來測**。

## 4. #979 與 #982 的影響、A／B 比較

### 4.1 實作量(推論,未實測;單位是相對大小)

app 端(Swift,可攜核心):
- 沒有現成 Swift Noise 套件:搜尋只找到 `swift-libp2p-noise`(README 警告「should NOT be used in production」)、`OuterCorner/Noise`(包 noise-c 與 OpenSSL)、`OuterCorner/CNoise`(依賴 libsodium),**都會違反出口合規規則**或不適合;Noise 官方實作清單沒有 Swift。所以 app 要在 `Crypto` 之上自己寫 Noise NK 狀態機。
- 傳統 NK 所需原件在 `Crypto`:`Curve25519.KeyAgreement`、`ChaChaPoly`、`SHA256`、`HMAC`/`HKDF`。Noise 的 HKDF 是自己的 `HKDF(chaining_key, input, 2)` 形式(用 `HMAC<SHA256>` 組),約數百行,**要用 Noise 官方測試向量(cacophony 的向量)驗證**,規格正文沒有 NK 的測試向量。
- 混合式多出:`MLKEM768` 一組產生／解封裝、`e1`／`ekem1` 兩個 token、`MixKey`、訊息 1／2 的大小與長度檢查;約為傳統 NK 的 1.3～1.5 倍。**HFS 沒有官方測試向量**(草案沒有附),所以互通測試要靠 app 與主機兩邊逐位元組比對的自製向量,或與一個獨立實作互測。
- 核心要加:協定版本欄位、`MixKey`、錯誤型別、重連狀態機;這些 A、B 都要做。

主機端(Rust,purrdr.host#219、#220):
- **A:`snow` 0.10.3 不能直接用**(§2.3),要 fork 加 KEM 名稱與 ML-KEM-768 resolver,或自己實作 Noise。這是 A 最大的額外成本,也是風險最高的一塊(自己維護 Noise 的 fork,或自寫密碼協定)。
- **B:`snow` 直接用**,現成。

### 4.2 兩個選項的比較

| | A:這一版就上混合式 | B:先 X25519、格式預留版本欄位 |
|---|---|---|
| 抵抗「先錄下來、以後再解」 | 是,從第一天起 | 否,日後升級以前的流量都暴露 |
| 握手大小 | 約 2.4 KB | 約 96 B |
| app 實作 | 中,`MLKEM768` 現成 | 小 |
| 主機實作 | **大**:`snow` 要 fork 或自寫 Noise | 小,`snow` 現成 |
| 互通測試 | 缺官方向量,要自製 | 有 Noise 官方向量 |
| 日後格式變更 | 小(已有版本欄位時,換 KEM 是新版本號) | 之後升級要處理降級與雙格式並存 |
| 出口合規 | 同 B(Noise 本身的問題),多用一個 CryptoKit 原件 | 同左 |
| 風險 | 自製／fork 的混合式握手實作錯誤(沒有官方向量);ML-KEM 的 Rust 實作(`ml-kem` crate 沒審計) | 之後的升級比現在做更痛(已出貨、有舊 app 與舊主機服務) |

### 4.3 B 的降級攻擊怎麼擋

- 【文件】Noise 的協定名稱會雜湊進 `h` 與 chaining key 的初始值(`InitializeSymmetric(protocol_name)`),握手的 prologue 也被認證:兩邊名稱或 prologue 不同,握手一定失敗,不會安靜地降級。NoiseSocket(Rev 1,2017-07-27,`noiseprotocol.org/specs/noisesocket.html`)做的就是把協定協商資料放進 prologue(「The prologue is cryptographically authenticated…」);它**沒有**專門的降級防護章節,「用 prologue 認證協商資料」是它最接近的機制(我的解讀)。
- 【推論】B 的升級要避免降級攻擊,至少要同時做到:
  1. **協定名稱(含套件)和版本寫進 Noise 協定名稱與 prologue**,兩邊不一致就失敗,沒有「協商出較弱的」這條路;
  2. **app 記住「這台主機已經支援 PQ」並且之後不再接受舊版**(只升不降的 ratchet)。要記的資訊在經過認證的通道取得:例如主機身分金鑰簽的 `welcome`(purrdr.host#204)、或升級前的 NK 連線內的訊息,**不能由中繼服務(不可信)傳的未認證欄位決定**;
  3. **app 在握手失敗後不自動退回舊格式**(否則中繼服務只要丟掉新格式的封包就能強迫降級);降級要由使用者明確操作(「這台主機還沒更新,改用不加 PQ 的連線」);
  4. **主機端提供「拒絕舊格式」的設定**(新主機服務預設只收新格式,舊 app 只能升級);
  5. 升級瞬間仍有一段窗口(app 還沒學到「主機支援 PQ」之前):這段期間的主動降級攻擊只有在攻擊者已能破 X25519 靜態金鑰時才成立,與 NK 的認證等級相同,所以可接受,但要寫進 ADR。
- 【推論】A 也需要同一套規則(1、3、4),因為日後從 ML-KEM-768 換成別的 KEM 時一樣有降級問題。差別只是「A 把 PQ 當預設,B 把 PQ 當日後的升級」。

## 5. 建議、事實與不確定項

### 5.1 事實小結(都有上面的來源)

- iOS 26 的 CryptoKit 與 swift-crypto ≥ 4.0.0 的 `Crypto` 都有 `MLKEM768`,本專案不需要第三方 ML-KEM,不碰出口合規的「不可第三方加密」規則;
- Noise 有 HFS 草案與 I2P 先例,`NKhfs` 約增加 2.4 KB;
- Rust `snow` 的 HFS 只支援寫死的 `Kyber1024`,不能直接做 ML-KEM-768;
- 混合式握手只解被動「事後解密」,主機身分仍是 X25519(§3.4);
- #982 的序號補送與握手無關,但序號必須在應用層。

### 5.2 建議

1. **傾向 A:這一版就用 `NKhfs`(ML-KEM-768 + X25519),不是 X-Wing**。理由:格式一出貨就難改;app 端的成本很低(CryptoKit 現成、iOS 26 夠用);威脅描述(中繼服務可以錄下全部密文)正是 Apple 文件與 OpenSSH 10.x 在防的情境;I2P 提供了同一做法的實作先例。
2. **不管選 A 或 B,現在就做這四件事**:
   - 握手格式帶**版本／套件識別**,並同時放進 Noise 協定名稱與 prologue(§4.3 的 1);
   - app 記「主機最低套件」只升不降(§4.3 的 2)、握手失敗不自動降級(3)、主機可設定拒絕舊格式(4);
   - 訊息 1 的 payload 不放有副作用的資料(§3.6);
   - 序號與 id 放在應用層 payload,重送緩衝存應用層明文(§3.6)。
3. **主機端要先決定 `snow` 的處置**(fork 加 ML-KEM-768,或自寫 Noise 或改用別的庫)才能鎖定 A。如果 purrdr.host 團隊(使用者)評估 fork 的維護成本太高,**B 是可接受的退路**,前提是上面第 2 點的降級防護一起做,並接受「升級前的流量不受 PQ 保護」。
4. 若選 A,**第一個動作是產生與互測向量**:HFS 沒有官方向量,app 與主機兩邊各自實作容易有一致性錯誤。建議以主機端(或獨立實作)產生固定亂數種子的握手紀錄,app 的測試逐位元組比對;傳統部分(X25519、ChaChaPoly、SHA256、HKDF)可用 Noise 的官方測試向量。
5. 在 ADR 明寫三個限制:(a)只防被動事後解密,不防未來的主動冒充(主機身分是 X25519);(b)HFS 是非正式草案,名稱需自訂,日後可能要換版本;(c)出口合規問卷要在實作前確認(§1.3)。

### 5.3 不確定項(需要使用者或進一步查證)

- **出口合規**:自己組 Noise 是否改變 `ITSAppUsesNonExemptEncryption` 的答案(§1.3),沒取到 App Store Connect 問卷原文。這是兩個選項共有的風險,也應該先確認,因為它影響整個 #979。
- **效能**:ML-KEM-768 在 iPhone 與 Rust 主機端的實際耗時、握手 RTT 增加量,沒有實測;預期可忽略但未驗證,尤其 #979 的「3 秒內恢復」。
- **Linux／Android 可用性**:`Crypto` 的 `MLKEM768` 在 Linux／Android 理論可編譯(Package.swift 與檔案路徑可證),**沒有實際編譯或跑測試**。
- **`OneTimePrivateKey`** 在 iOS 26.x 與 swift-crypto 4.x 是否可用,沒查證;可以先用一般 `PrivateKey`。
- **swift-crypto 升 5.x**:與 swift-nio-ssh 的相依範圍是否相容,沒查。
- **主機端**:purrdr.host 目前的程式(是否已有 Noise、`snow` 版本、密碼相依)只讀了票,沒有審原始碼;ML-KEM 的 Rust 候選(`ml-kem`、aws-lc-rs、`x-wing`)沒有逐一評比,`ml-kem` crate 官方自述未經獨立審計。
- **HFS 草案的穩定度**:Revision 1(2018),標示 unofficial/unstable,沒有官方 ML-KEM 命名與測試向量;I2P 是目前找到唯一的實際部署(依該頁敘述,NTCP2／SSU2 在 2026 年才 beta／release,**我沒有驗證這些進度的真實狀態**)。
- **PQNoise 全文**沒讀,只讀到摘要;沒有評估「靜態金鑰也換成 KEM」的純 PQ 做法。
- **靜態 KEM 公鑰(1184 B)的配對傳遞**(§3.4 的(2))只是推論,沒有深入評估,第一版不建議。

## 來源清單

- 本機:`/Users/ray/Projects/purrdr.ios/AGENTS.md`(出口合規段)、`Package.swift`、`Package.resolved`(swift-crypto 4.5.2)、`tests/PurrdrCoreTests/PortableCoreImportTests.swift`、`docs/launch/checklist.md` 1.14、`src/App/Purrdr.xcodeproj/project.pbxproj`;purrdr.server `docs/adr/0018-relay-durable-object.md`、`0019-relay-access-control-and-usage.md`;GitHub issues purrdr.ios#891、#979、#982,purrdr.host#204、#219、#220,purrdr.server#72。
- Apple:CryptoKit `MLKEM768`、`XWingMLKEM768X25519`、〈Enhancing your app's privacy and security with quantum-secure workflows〉、〈Complying with Encryption Export Regulations〉(`developer.apple.com/documentation/cryptokit/…`、`…/security/…`)。
- swift-crypto:`github.com/apple/swift-crypto` tag 4.0.0、4.5.2、5.0.0、5.2.0 的 release notes 與 `Sources/Crypto/KEM/*`、`Package.swift`。
- Noise:`noiseprotocol.org/noise.html`(rev 34)、`noiseprotocol.org/specs/noisesocket.html`、`github.com/noiseprotocol/noise_hfs_spec`(`noise_hfs.md`,rev 1)。
- 其他:PQNoise `eprint.iacr.org/2022/539`;I2P `i2p.net/en/proposals/169-pq-crypto`;NIST FIPS 203 `csrc.nist.gov/pubs/fips/203/final`;RFC 10024(`draft-ietf-tls-ecdhe-mlkem`)、RFC 9954(`draft-ietf-tls-hybrid-design`)於 `datatracker.ietf.org`;`draft-connolly-cfrg-xwing-kem-11`;OpenSSH `openssh.org/releasenotes.html`;`github.com/mcginty/snow`(v0.10.3,`Cargo.toml`、`src/params/mod.rs`、`src/types.rs`);RustCrypto `ml-kem` README;Cloudflare Durable Objects limits。
