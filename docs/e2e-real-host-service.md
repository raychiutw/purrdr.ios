# 端到端:真主機服務加假 herdr

app 的連線程式碼(`HTTPSHostConnection` 等)在 CI 對**真的 `purrdr-host-service` 執行檔**跑；主機服務背後接的 herdr 是假的。這是 ADR-0022 放行條件之一(#777)。

## 組成

| 部分 | 位置 | 說明 |
|---|---|---|
| 假 herdr | `scripts/e2e/fake-herdr.py` | 只用 Python 標準函式庫。`serve` 開 herdr 的 Unix socket(ping、session.snapshot、pane.read、pane.send_text／send_keys、events.subscribe 與狀態事件)；`terminal session control` 是 Pane 終端機用的 CLI。回應形狀取自 purrdr.host 的 `fixtures/herdr-0.9.5/`。 |
| 假 herdr 自測 | `scripts/e2e/test_fake_herdr.py` | `python3 -I scripts/e2e/test_fake_herdr.py`(socket 部分需要 Unix，Windows 請在 WSL 跑)。 |
| 測試 harness | `tests/PurrdrCoreTests/RealHostService.swift` | 啟動假 herdr 與主機服務(`--port 0`、暫存的 `HOME` 與狀態資料夾)、以主機的 `pair` 指令換配對碼，再走 app 的 `HostServicePairing` 配對。 |
| 端到端測試 | `tests/PurrdrCoreTests/RealHostServiceEndToEndTests.swift` | 列表、聊天(對話紀錄與送文字)、Pane 終端機、斷線續接、協定(版本與權杖)。 |
| CI | `.github/workflows/e2e-host-service.yml` | `pinned`(手動)、`mainline`(每日與手動，只回報)；PR 的固定版本在 `ci.yml`(見「觸發時機」)。 |

沒設 `PURRDR_HOST_SERVICE_BINARY` 時，端到端測試略過(一般的 `swift test` 不受影響)。E2E workflow 另設 `PURRDR_REQUIRE_HOST_SERVICE=1`，這時沒有執行檔就紅，不會被安靜略過。

## 本機執行

```sh
export PURRDR_HOST_SERVICE_BINARY=/path/to/purrdr-host-service   # 主機端 Release 或自己建置
swift test --filter RealHostServiceEndToEndTests
```

設 `PURRDR_E2E_TRACE=/path/to/trace.log` 時，harness 會把每個測試的啟動、配對、斷線與收尾逐行寫進該檔(不經 stdout 緩衝)。CI 以 `scripts/e2e/run-with-watchdog.sh` 跑測試：建置與測試分兩步，測試 5 分鐘沒結束就傾印行程樹、`sample` 堆疊與這份紀錄後終止。harness 的每個等待都有時限(子行程逾時先 SIGTERM 再 SIGKILL)，卡住會以「等不到 …」的錯誤結束，不會拖到 job 時限。

不要在本機把主機服務「安裝」起來:harness 直接以子行程啟動執行檔，用暫存資料夾，不碰使用者的家目錄、設定與服務管理。

## 觸發時機

- PR 的固定版本端到端在 `ci.yml` 的 `mac` job 跑,只對**往 `master` 的 PR**:所有 Mac 檢查在同一台主機依序做,只排一次隊,端到端直接用單元測試編好的測試。沒通過時由 `result-e2e` 以原本的檢查名稱回報失敗(通過時略過)。`e2e-host-service.yml` 留著假 herdr 自測、手動的固定版本與每日的主機端主線(見 raychiutw/purrdr.host#305)。
- **E2E 目前不是 `master` 的 required check**(master 分支保護的 required checks 只有 CI 的六項)。若日後改為 required,被 `branches` 過濾而跳過的 workflow 不會回報 check,在 required 下會停在 Pending,擋住往整合分支的 PR;屆時要另外處理(例如改成永遠觸發、在 job 層以條件跳過)。參考:[Troubleshooting required status checks](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks)。

## 主機端版本策略

- **固定版本(PR 必過)**:`vendor/purrdr-host/VERSION` 的 `host_service_version`，從 `raychiutw/purrdr.host` 的 GitHub Release(`host-service-v<版本>`)取預編譯執行檔，核對 `SHA256SUMS` 與 `--version`。協定型別、schema 與這個執行檔同源(`scripts/sync-purrdr-host.sh`)，所以 app 與固定版本不合就紅。
- **主機端主線(只回報)**:每日與手動以 purrdr.host `master` 即時建置，並以它的版本跑同一組測試。紅燈代表主線已經領先 app 的同步副本:跑 `scripts/sync-purrdr-host.sh` 後修到綠。它不擋 PR，因為主線可能暫時領先。
- **協定不合會紅**:`hostServiceVersion` 必須等於 VERSION(沒同步、抓錯版本就紅)；連線的 hello／welcome 協定版本由 `HostServiceProtocol.version` 協商；沒配對的權杖要被拒絕並要求重新配對；其餘測試走真協定，欄位改名或語意變動會在解碼或行為上紅。
- 升主機服務版本:先 `scripts/sync-purrdr-host.sh`，PR 的固定版本 job 就跟著換成新版 Release。

## 假 herdr 的限制

- 只涵蓋上述操作；沒列到的 method 回 `invalid_request`(與 herdr 對未知 method 相同)。新增端到端案例時，先在 `test_fake_herdr.py` 寫失敗的測試再擴充假 herdr。
- 終端機是回聲，不模擬真實 TUI；真 TUI 驗證是放行條件中另外一項。
