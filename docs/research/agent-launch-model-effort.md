# 新增聊天時選模型與 effort:三個 Agent 的啟動參數、清單與預設

研究日期:2026-12-21。只讀研究，沒有啟動任何會話、沒有改設定檔、沒有登入。

實測版本(這台 Mac):

| Agent | 指令 | `--version` |
|---|---|---|
| Claude Code | `claude` | `2.1.353 (Claude Code)` |
| Codex | `codex` | `codex-cli 0.178.0` |
| Antigravity | `agy` | `1.6.1` |

對照的協定版本:本 repo `vendor/purrdr-host/VERSION`(purrdr.host commit `428268c`,主機服務 0.27.0);purrdr.host `origin/master`(`7ae2237c`,2026-12-21)的 `x-agent-start-arguments` 與 vendor 內容相同。

## 結論摘要

| | 啟動帶模型 | 啟動帶 effort | 可選模型清單 | 可選 effort 清單 | 預設從哪讀 | 主機服務目前允許 |
|---|---|---|---|---|---|---|
| Claude Code | `--model <alias\|name>`、`ANTHROPIC_MODEL` | `--effort low\|medium\|high\|xhigh\|max`、`CLAUDE_CODE_EFFORT_LEVEL` | 沒有 CLI 子指令;模型目錄快取 `~/.claude/cache/model-catalog/*-cc.json`(主機服務 `model_catalog.read` 已在讀) | 同一份快取每個模型的 `thinking.effort_options` | `settings.json` 的 `model`、`effortLevel`／`modelSettings`;快取的 `state.model` 與 `runtime.default_effort` | `--model`(name)、`--effort`(五級) **已允許** |
| Codex | `-m, --model <MODEL>`(`resume` 子指令也收) | **沒有專用旗標**,只能 `-c model_reasoning_effort=<level>`(`-c` 已標 Deprecated)或 `config.toml`／`--profile` | `codex debug models`(JSON)、`~/.codex/models_cache.json`、app-server `model/list` | 同上，每個模型的 `supported_reasoning_levels` 與 `default_reasoning_level` | `config.toml` 的 `model`、`model_reasoning_effort`;沒設時是目錄的預設 | **都不允許**(只有 `resume`;`-c`／`--config` 在永不允許清單) |
| Antigravity | `--model <label>` | `--effort`(`none\|low\|medium\|high\|xhigh\|max`,依模型) | `agy models`(輸出格式官方未記載、本次未執行) | 沒有獨立清單;模型標籤內含 effort(例 `Gemini 4 Neon (Medium)`) | `~/.gemini/antigravity-cli/settings.json` 的 `model`(以標籤存) | `--model`(name)、`--effort`(name) **已允許** |

## 1. Claude Code

### 1.1 啟動時帶入

- `claude --help`(2.1.353)摘錄:
  - `--model <model>  Model for the current session. Use an alias for the latest model (e.g. 'fable', 'opus', or 'sonnet') or a model's full name.`
  - `--effort <level>  Effort level for the current session (low, medium, high, xhigh, max)`
  - `-r, --resume [value]  Resume a conversation by session ID or name …`、`-c, --continue`
- 官方 Model configuration(https://code.claude.com/docs/en/model-config ,「Setting your model」)模型的優先序:`/model` > `claude --model` > `ANTHROPIC_MODEL` > settings 的 `model` > `ANTHROPIC_DEFAULT_MODEL`(新 session 的預設)。
- 同頁「Adjust effort level」:effort 可由 `--effort`、`CLAUDE_CODE_EFFORT_LEVEL`、settings 的 `effortLevel`(只收 `low`／`medium`／`high`／`xhigh`,**`max` 不能存進設定**)或 `modelSettings` 的每模型值、`/effort` 設定。解析順序:**環境變數 `CLAUDE_CODE_EFFORT_LEVEL` 最優先**,其次 session 內選的、`--effort`、settings、模型預設。所以主機上若設了 `CLAUDE_CODE_EFFORT_LEVEL`,`--effort` 會被它蓋過。
- 設了模型不支援的級別時，取「不高於它的最高支援級」(例 Opus 4.6 的 `xhigh` 變 `high`),不會啟動失敗(同頁)。
- 與續接併用:`--model`／`--effort` 說明都是「for the current session」,說明裡沒有與 `--resume` 互斥;協定也允許續接旗標與其他旗標同時帶(只限制續接類旗標最多一個、不能與 `resume_session` 同時帶,`vendor/purrdr-host/protocol/host-service.schema.json:46`)。**未實測**續接時帶 `--model` 是否改變被續接 session 的模型。

### 1.2 可選清單

- CLI 沒有列模型的子指令(`claude --help` 的 Commands 只有 accept-program、agents、attach、auth、auto-mode、doctor、gateway、import、install、logs、mcp、plugin、purge、respawn、rm、setup-token 等)。
- 模型目錄快取:`~/.claude/cache/model-catalog/<…>-cc.json`。本機實測結構 `{version, fetchedAt, staleAt, catalog:{surface, config, state}}`:
  - `config.models[]` 每筆有 `id`、`name`、`short_name`、`section`(main／overflow)、`quick_select`、`min_claude_code_version`、`thinking.effort_options[]`(`id`／`name`／`badge`,例 medium 標 `Recommended`、max 標 `3.5× or more usage`)、`runtime.effort_levels`、`runtime.default_effort`。
  - 實測 13 個模型;`claude-haiku-4-5-20251001` 的 `effort_options` 為空，Opus 4.6／Sonnet 4.6 只有四級(沒有 `xhigh`),與官方表一致。
  - `config.provider_alias_targets` 是別名對應(例 `opus` → `claude-opus-5-5`)。
- 主機服務已讀這份快取:`model_catalog.read`(schema `ModelCatalogRead`,vendor 檔 3566 行起;purrdr.host `host-service/service/src/model_catalog.rs:57-64` 讀最新的 `*-cc.json`)。app 端 `ModelCatalogResolver` 三層退回:主機快取 → 公開目錄 `https://downloads.claude.ai/model-catalog/v1/catalog.json`(`src/PurrdrCore/ModelCatalog.swift:196`)→ 內建表(`ModelCatalog.swift:1-9`)。
- effort 選項：主機的 `agent.controls` 依快取取這個模型的 `thinking.effort_options`(`effort_options_source = catalog`),查不到給預設五級(`default`)(purrdr.host `agent_controls.rs:30-31`、`370-404`)。

### 1.3 預設

- 使用者設定 `~/.claude/settings.json`:本機有 `"model": "opus"`、`"effortLevel": "xhigh"`。實際生效還要疊 project／local／managed settings 與環境變數(官方 settings 階層),單讀使用者檔不保證是生效值。
- 快取的 `catalog.state`:本機 `{"model":"claude-opus-5-5","selection_source":"user_setting","thinking":{"effort":"medium"},"thinking_by_model":[…]}`。注意它的 effort(medium)與 settings 的 `effortLevel: xhigh` 不一致，所以 `state.thinking` 不能直接當「預設 effort」;模型那欄可信度較高(標了 `selection_source`)。
- 沒設定時：模型是帳號的 runtime default(別名 `default`);effort 是模型預設——Fable 5.2、Opus 5.5、Sonnet 5.5、Haiku 5.5 為 `medium`,Opus 4.7 為 `xhigh`,其他 `high`(官方同頁)。快取的 `runtime.default_effort` 給的就是這個值。

## 2. Codex

### 2.1 啟動時帶入

- `codex --help`(0.178.0):`-m, --model <MODEL>  Model the agent should use`;`-p, --profile <CONFIG_PROFILE_V2>  Layer $CODEX_HOME/<name>.config.toml on top of the base user config`;`-c, --config <key=value>  Deprecated. Override a legacy configuration key. Prefer a dedicated flag or set the key in config.toml.`
- **沒有 effort 專用旗標**:`codex --help`、`codex resume --help`、`codex exec --help` 都找不到 `effort`／`reasoning`。唯一的命令列做法是 `-c model_reasoning_effort=high`,而 `-c` 已標 Deprecated。
- `codex resume --help` 也有 `-m, --model` 與 `-c`,所以續接時語法上能帶;**未實測**續接後是否真的換模型。
- 協定現況:`x-agent-start-arguments.codex` 只有 `{"resume": "session"}`;`x-agent-start-arguments-never.codex` 明列 `-c`、`--config`(理由：在 Codex 是改設定)(schema 27-55 行)。所以目前**主機服務會拒絕** Codex 的 `-m` 與 `-c`。
- 官方設定參考(https://learn.chatgpt.com/docs/config-file/config-reference):`model`「Model to use」;`model_reasoning_effort`「Reasoning effort advertised by the selected model, such as low, medium, high, xhigh, max, or ultra. Available levels depend on the model and client.」;profile 檔是 `$CODEX_HOME/<name>.config.toml`,以 `--profile` 選。

### 2.2 可選清單

- `codex debug models`:「Render the raw model catalog as JSON」(`--bundled` 只輸出內建目錄、不更新)。實測輸出 `{"models":[{slug, display_name, description, default_reasoning_level, supported_reasoning_levels:[{effort, description}], visibility, priority, …}]}`。
- 快取檔 `~/.codex/models_cache.json`(`{fetched_at, etag, client_version, identity, models}`)內容相同。本機 5 個模型，其中 `visibility: list` 的只有 `gpt-6-luna`、`gpt-5.6-luna`(其餘 `hide`);`gpt-5.6-terra` 多一級 `ultra`;`default_reasoning_level` 都是 `medium`。
- app-server 協定(`codex app-server generate-json-schema` 產生的 v2 schema):`model/list`(`ModelListParams`:`includeHidden`、`cursor`、`limit`)回 `Model`(`id`、`displayName`、`hidden`、`isDefault`、`supportedReasoningEfforts`、`defaultReasoningEffort`)。`ThreadStartParams` 也有 `model` 與 `config`。主機服務已經會跑 `codex app-server`(方案用量 `codex_usage.rs`)與連 Codex TUI 的共用 daemon(`codex_live.rs`,只連不啟動),是取清單的現成管道。

### 2.3 預設

- `~/.codex/config.toml` 的 `model`、`model_reasoning_effort`;本機兩者都沒設(`grep` 無結果)。
- 沒設時：模型是目錄的預設(`model/list` 的 `isDefault`;官方設定參考沒寫明預設模型),effort 是該模型的 `default_reasoning_level`。

## 3. Antigravity(`agy`)

### 3.1 啟動時帶入

- `agy --help`(1.6.1):`--model  Model for the current CLI session`;`--effort  Reasoning effort for the current CLI session (none|low|medium|high|xhigh|max)`;續接用 `--conversation`／`--resume`／`-r`,`-c`／`--continue`;另有 `--settings`(只限這個 session 的 settings JSON,協定永不允許)。
- 官方 CLI reference(https://antigravity.google/docs/cli/reference.md):`--model`「Select the model for the current CLI session (refer to `agy models`)」;`--effort`「(`low` through `max`, depending on the model)」。CHANGELOG(`~/.gemini/antigravity-cli/cache/CHANGELOG.md:37`)提到自訂模型可用 `--effort` 帶 `xhigh`、`max`。
- 協定已允許:`agy` 的 `--model`(name 規則)、`--effort`(name 規則)、`--conversation`、`-c`、`--mode`(schema 27-45 行)。`name` 規則只收英數、`.`、`_`、`-`,**不收空白與括號**——而 Antigravity 的模型是以標籤(例 `Gemini 4 Neon (Medium)`)選的，帶標籤會被拒;要用模型 id(對話紀錄裡出現的形式是 `gemini-4-neon-high`,`docs/research/antigravity-cli-facts.md:93`)才過得了，**`--model` 收不收 id 未實測**。
- 與續接併用:說明沒有互斥;未實測。

### 3.2 可選清單

- `agy models`:「List available models」,沒有旗標(`agy models --help` 只有 `-h`),官方未記載輸出格式。本次依指示沒有執行(它要讀帳號的模型設定，非純說明)。
- 模型清單依登入方式而異(CHANGELOG 156、177、258 行:`GEMINI_API_KEY`、`AGY_ADC_AUTH`、企業 gateway 各自加入不同模型);effort 多半編進模型標籤(Low／Medium／High／XHigh),沒有獨立的 effort 清單來源。
- 主機的 `agent.controls` 對 Antigravity 給預設五級、來源 `default`(`agent_controls.rs:85-88`、`370-383`)。

### 3.3 預設

- `~/.gemini/antigravity-cli/settings.json` 的 `model`:官方「The model you chose with `/model`, saved by its label」,預設 `""`。本機值 `"Gemini 4 Neon (Medium)"`(標籤，已含 effort)。官方未寫預設 effort。

## 4. Purrdr 現況

- `agent.start`(schema `AgentStart`,1994 行起)已有 `args`;app 送 `args` 前檢查主機宣告 `agentStartArguments`(`src/PurrdrHTTPS/HTTPSTypedOperations.swift:151-158`、`src/PurrdrCore/HostServiceFeature.swift:59`)。主機以 schema 的 `x-agent-start-arguments` 為唯一定義檢查(purrdr.host `host-service/service/src/agent_arguments.rs:1-20`)。
- 新增聊天目前只送權限模式與續接(`src/PurrdrFeatures/NewChatModel.swift:297`、`453`);沒有模型與 effort。
- 開聊天後的控制已有 `agent.controls`(讀)與 `agent.controls.switch`(切換)。

## 5. 對 Purrdr 的建議

### 5.1 協定(app → 主機)

不要讓 app 自己組旗標字串，改成型別化欄位，旗標對應留在主機(與 `permission_mode`、`resume_session` 同一種做法):

- `agent.start` 新增 `model?: string`、`effort?: string`(省略 = 不帶，沿用 Agent 自己的預設)。主機對應:
  - Claude:`--model <值>`、`--effort <值>`(effort 照現有五級白名單)。
  - Codex:`-m <值>`;effort 由主機轉成 `-c model_reasoning_effort=<值>`——`-c` 仍留在永不允許清單(app 不能直接帶),只由主機在型別化欄位下產生，值以模型目錄驗證。`-c` 已 Deprecated,主機要有版本偵測或在 Codex 拿掉它時回 `unsupported`。
  - Antigravity:`--model <id>`、`--effort <值>`;先實測 `--model` 收不收 id,收標籤就要放寬值規則(或由主機以清單的 id 換成標籤，再交給 herdr 處理引號)。
- 加能力旗標(例 `agent_start_model_effort`),沒宣告時 app 不顯示選擇器。
- 主機驗證值在清單內，否則回 `value_not_offered`、不啟動(與 `agent.controls.switch` 同一組 reason)。

### 5.2 清單從哪來

新增一個唯讀訊息(例 `agent.launch_options`,參數 `kind`),回 `models:[{value, display, is_default, effort_options:[…], default_effort}]`、`default_model`、`default_effort`、`source`:

- Claude:主機已讀的 `*-cc.json`(`config.models` 取 `section`／`quick_select`,`thinking.effort_options`,`runtime.default_effort`);沒有快取退回 app 既有的 `ModelCatalogResolver` 公開目錄與內建表。
- Codex:`~/.codex/models_cache.json` 或 `codex debug models`(只取 `visibility: list`),進階可用 app-server `model/list`。
- Antigravity:`agy models`(先錄一次真實輸出再定解析;主機解析、app 不解析)。取不到就不提供清單。

### 5.3 不支援時怎麼顯示

- 主機沒宣告能力：不顯示模型與 effort 列(或一行白話「更新主機服務後可以選擇」,與現有 `hostServiceOutdated` 說法一致)。
- 某 Agent 拿不到清單(例 Antigravity 沒有 `agy models` 結果):不顯示該列，不讓使用者手打。
- 模型沒有 effort(例 Haiku 4.5 `effort_options` 空):effort 列隱藏。
- 選了模型後 effort 選項跟著換;原本選的級別新模型沒有時，退回「預設」。

### 5.4 不填時顯示什麼

- 兩欄都非必填，預設選項寫成「預設(<值>)」,值由主機回報:Claude 讀 settings 的 `model`／`effortLevel`,沒有就用快取 `state.model` 與該模型 `runtime.default_effort`;Codex 讀 `config.toml`,沒有就用目錄的預設模型與 `default_reasoning_level`;Antigravity 讀 `settings.json` 的 `model` 標籤。讀不到就只寫「預設」,不猜。
- 不填時 **app 什麼都不送**,讓 Agent 自己決定(也就尊重 project 設定、環境變數 `CLAUDE_CODE_EFFORT_LEVEL` 等 app 看不到的來源)。
- 提醒:Claude 的 `CLAUDE_CODE_EFFORT_LEVEL` 會蓋過 `--effort`,所以「選了但沒生效」有可能；啟動後以 `agent.controls` 讀回實際值，不一致時在聊天裡提示即可。

## 待驗證

1. 三個 Agent 續接時帶模型／effort 是否生效。
2. `agy --model` 收模型 id 還是只收標籤;`agy models` 的輸出格式。
3. Codex 拿掉 `-c` 之後 effort 的替代(是否會出 `--reasoning-effort` 之類的旗標)。
