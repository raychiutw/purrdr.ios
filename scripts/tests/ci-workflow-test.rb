#!/usr/bin/env ruby
# ci.yml、ci-integration.yml 與 e2e-host-service.yml 的守門:以小型模擬器照 needs 與 if 實際推演每種情境,再用 mutation 確認守得住。
#   1. master 的必要檢查名稱都在,而且不會因為任何失敗而變成「略過」(GitHub 把略過的必要檢查當成通過)。
#   2. 一個 run 任何時候最多占一台 runner:所有 job 依 needs 排成一條線,不用 matrix。
#   3. ubuntu 先跑,沒通過就不排 Mac;Mac 檢查只在 ci-plan 明確說 false 時才略過。
#   4. 會略過建置的 run 不屬於 ci.yml:發版與必要檢查只認得往 master 的完整 run。
#   5. 只有「中繼副本過期」的提醒不擋合併,其他步驟都不能用 continue-on-error。
#   6. 每個 Mac job(測試與上傳)都明確指定同一個正式版 Xcode:不吃映像預設值,也不用 RC。
require "yaml"
Dir.chdir(File.expand_path("../..", __dir__))

CI = File.read(".github/workflows/ci.yml")
TICKET = File.read(".github/workflows/ci-integration.yml")
E2E = File.read(".github/workflows/e2e-host-service.yml")
BETA = File.read(".github/workflows/testflight-beta.yml")
PRODUCTION = File.read(".github/workflows/testflight-production.yml")

# master 分支保護的必要檢查(2027-01-02 以 gh api …/branches/master/protection 讀到);值是它代表的步驟 id。
REQUIRED = {
  "Package 測試(swift test)" => "swift-test",
  "Package iOS 編譯與字串表" => "package-ios",
  "App 編譯(xcodebuild build)" => "app-build",
  "依賴方向(import check)" => "swift-test",
  "主機端同步檢查(sync-purrdr-host --check)" => "host-sync",
  "版本說明(CHANGELOG.md)" => "changelog",
}.freeze
E2E_NAME = "端到端(固定版本主機服務)"
# 只提醒、不擋合併的步驟。
ADVISORY = "relay-latest"
MAC_STEPS = %w[package-ios swift-test e2e app-build].freeze
ALL = { "swift-test" => "true", "package-ios" => "true", "app-build" => "true" }.freeze

# GitHub 運算式(只有 ==、!=、&&、||、!、括號、字串與點號取值)換成 Ruby 求值;沒有的值是空字串。
def evaluate(expr, context, ok:)
  text = expr.to_s.strip.sub(/\A\$\{\{(.*)\}\}\z/m, '\1')
  ruby = text.gsub(/'[^']*'|[a-zA-Z][\w.-]*(?:\(\))?/) do |token|
    case token
    when /\A'/ then token
    when "always()" then "true"
    when "cancelled()" then "false"
    when "success()" then ok.to_s
    when "failure()" then (!ok).to_s
    when "true", "false" then token
    else context.fetch(token, "").inspect
    end
  end
  raise "不支援的運算式:#{expr}" unless ruby.gsub(/'[^']*'|"[^"]*"/, "").match?(/\A[\s()!=&|]*(?:(?:true|false)[\s()!=&|]*)*\z/)
  value = eval(ruby) # 內容只剩字面值與運算子
  value = value != "" if value.is_a?(String)
  value &&= ok unless text.match?(/\b(always|cancelled|success|failure)\(\)/)
  value
end

# 推演一次 run。fail:會失敗的步驟 id;plan:ci-plan 的輸出;lost:中途消失(逾時、沒分到主機)的 job。
# 回傳 { job id => { result:, steps: {id => outcome} } }。
def simulate(doc, event:, base: "", fail: [], plan: ALL, lost: [])
  jobs = doc["jobs"]
  done = {}
  until done.size == jobs.size
    id, job = jobs.find { |k, j| !done.key?(k) && Array(j["needs"]).all? { |n| done.key?(n) } }
    raise "needs 有循環或指到不存在的 job" unless id
    context = { "github.event_name" => event, "github.base_ref" => base }
    Array(job["needs"]).each do |n|
      context["needs.#{n}.result"] = done[n][:result]
      done[n][:outputs].each { |k, v| context["needs.#{n}.outputs.#{k}"] = v }
    end
    ok = Array(job["needs"]).all? { |n| done[n][:result] == "success" }
    if job.key?("if") ? !evaluate(job["if"], context, ok: ok) : !ok
      done[id] = { result: "skipped", outputs: {}, steps: {} }
      next
    end
    if lost.include?(id)
      done[id] = { result: "failure", outputs: {}, steps: {} }
      next
    end
    outcomes = {}
    step_ok = true
    job["steps"].each do |step|
      run = step.key?("if") ? evaluate(step["if"], context, ok: step_ok) : step_ok
      key = step["id"] || step["name"] || step["uses"]
      failed = fail.include?(key) || (step["run"].to_s.match?(/^exit 1$/))
      outcomes[key] = run ? (failed ? "failure" : "success") : "skipped"
      step_ok = false if outcomes[key] == "failure" && step["continue-on-error"] != true
      context["steps.#{step["id"]}.outcome"] = outcomes[key] if step["id"]
      plan.each { |k, v| context["steps.plan.outputs.#{k}"] = v } if step["id"] == "plan" && outcomes[key] == "success"
    end
    outputs = (job["outputs"] || {}).transform_values { |v| context.fetch(v[/\A\$\{\{\s*(.*?)\s*\}\}\z/, 1], "") }
    done[id] = { result: step_ok ? "success" : "failure", outputs: outputs, steps: outcomes }
  end
  done
end

def depends(jobs, from, to)
  Array(jobs[from]["needs"]).any? { |n| n == to || depends(jobs, n, to) }
end

def one_runner_problems(doc, label)
  jobs = doc["jobs"]
  problems = jobs.select { |_, j| j.key?("strategy") }.map { |id, _| "#{label}:#{id} 用了 strategy,會同時占多台" }
  jobs.keys.combination(2) do |a, b|
    problems << "#{label}:#{a} 與 #{b} 可能同時跑" unless depends(jobs, a, b) || depends(jobs, b, a)
  end
  problems
end

def ci_problems(text)
  doc = YAML.safe_load(text)
  jobs = doc["jobs"]
  problems = one_runner_problems(doc, "ci.yml")
  # YAML 把沒加引號的 on 讀成 true。多一個過濾或少了 master,必要檢查就會停在等待;多了整合分支,略過的綠燈會被發版當成完整驗證。
  problems << "ci.yml 的觸發條件不對:#{doc[true]}" unless doc[true] == { "pull_request" => { "branches" => ["master"] }, "workflow_call" => nil }
  ids = (REQUIRED.keys + [E2E_NAME]).to_h { |name| [name, jobs.select { |_, j| j["name"] == name }.keys] }
  ids.each { |name, found| problems << "檢查「#{name}」要剛好一個 job(#{found.size} 個)" unless found.size == 1 }
  return problems unless problems.empty?

  red = ->(run, name) { run[ids[name].first][:result] == "failure" }
  check = lambda do |title, run, want|
    got = ids.keys.select { |name| red.(run, name) }
    problems << "#{title}:紅燈應為 #{want.inspect},得到 #{got.inspect}" unless got.sort == want.sort
  end
  names = ->(*steps) { REQUIRED.select { |_, s| steps.include?(s) }.keys + (steps.include?("e2e") ? [E2E_NAME] : []) }
  master = { event: "pull_request", base: "master" }
  ticket = { event: "pull_request", base: "integration/x" }
  release = { event: "push" }

  # 全部通過:沒有任何 job 失敗,結果回報不占 runner;往 master 與發版都跑齊。
  { "往 master" => [master, MAC_STEPS], "發版呼叫" => [release, MAC_STEPS - ["e2e"]], "往整合分支" => [ticket, MAC_STEPS - ["e2e"]] }.each do |title, (args, steps)|
    run = simulate(doc, **args)
    check.("#{title}全部通過", run, [])
    problems << "#{title}:有 job 失敗" if run.values.any? { |j| j[:result] == "failure" }
    ran = run.select { |_, j| j[:result] != "skipped" }.keys
    problems << "#{title}:全部通過時只該用到 checks 與 mac,得到 #{ran}" unless ran == %w[checks mac]
    got = MAC_STEPS.select { |s| run["mac"][:steps][s] == "success" }
    problems << "#{title}:Mac 該跑 #{steps},得到 #{got}" unless got == steps
  end

  # 任一 Mac 檢查失敗:只有它代表的名稱變紅,其餘照跑。
  (MAC_STEPS - ["e2e"]).each { |s| check.("往整合分支 #{s} 失敗", simulate(doc, **ticket, fail: [s]), names.(s)) }
  check.("往 master 端到端失敗", simulate(doc, **master, fail: ["e2e"]), names.("e2e"))
  check.("取不到主機服務", simulate(doc, **master, fail: ["host-service"]), names.("e2e"))
  check.("Metal 失敗", simulate(doc, **master, fail: ["metal"]), names.(*MAC_STEPS))
  check.("Mac 沒有結果", simulate(doc, **master, lost: ["mac"]), names.(*MAC_STEPS))
  check.("ubuntu 沒有結果", simulate(doc, **master, lost: ["checks"]), ids.keys)

  # ubuntu 的每一步失敗都擋下 Mac,而且 Mac 的必要檢查是紅的,不是略過。
  steps = jobs["checks"]["steps"].map { |s| s["id"] || s["name"] || s["uses"] }
  (steps - [ADVISORY]).each do |s|
    run = simulate(doc, **master, fail: [s])
    problems << "ubuntu 的「#{s}」失敗仍排了 Mac" unless run["mac"][:result] == "skipped"
    missing = names.(*MAC_STEPS).reject { |n| red.(run, n) }
    problems << "ubuntu 的「#{s}」失敗時 #{missing} 沒有變紅" unless missing.empty?
  end
  # 中繼副本過期只提醒:緊接在比對之後、有短時限,出錯也不影響任何檢查;比對本身(副本被手改)照樣擋。
  check.("中繼副本的提醒出錯", simulate(doc, **master, fail: [ADVISORY]), [])
  index = steps.index(ADVISORY)
  advisory = index ? jobs["checks"]["steps"][index] : {}
  problems << "提醒沒有執行 --check-latest" unless advisory["run"] == "scripts/sync-purrdr-relay.sh --check-latest"
  problems << "提醒的時限要在 2 分鐘內" unless (1..2).cover?(advisory["timeout-minutes"])
  problems << "提醒要緊接在中繼副本的比對之後" unless index && jobs["checks"]["steps"][index - 1]["run"] == "scripts/sync-purrdr-relay.sh --check"
  lenient = jobs.values.flat_map { |j| [j, *j["steps"]] }.select { |x| x.key?("continue-on-error") }
  problems << "只有中繼副本的提醒可以用 continue-on-error" unless lenient == [advisory]
  %w[host-sync changelog].each do |s|
    got = names.("host-sync", "changelog").select { |n| red.(simulate(doc, **master, fail: [s]), n) }
    problems << "#{s} 失敗時應只有 #{names.(s)} 變紅,得到 #{got}" unless got == names.(s)
  end

  # ci-plan 說不用跑的才略過;說不清楚(空字串)就照跑。
  none = ALL.transform_values { "false" }
  {
    "只改文件" => [none.merge("swift-test" => "true"), ["swift-test"]],
    "不用編 app" => [ALL.merge("app-build" => "false"), %w[package-ios swift-test]],
    "沒有判斷結果" => [{}, MAC_STEPS - ["e2e"]],
  }.each do |title, (plan, want)|
    run = simulate(doc, **ticket, plan: plan)
    got = MAC_STEPS.select { |s| run["mac"][:steps][s] == "success" }
    problems << "#{title}:Mac 該跑 #{want},得到 #{got}" unless got == want
    check.(title, run, [])
  end
  run = simulate(doc, **ticket, plan: none)
  problems << "都不用跑時仍排了 Mac" unless run["mac"][:result] == "skipped"
  check.("都不用跑", run, [])

  # 判斷要拿到真的事件與目標分支,而且 checkout 要有 parent 可比。
  plan_step = jobs["checks"]["steps"].find { |s| s["id"] == "plan" } || {}
  problems << "plan 沒有執行 scripts/ci-plan.sh" unless plan_step["run"] == 'scripts/ci-plan.sh >> "$GITHUB_OUTPUT"'
  env = { "EVENT_NAME" => "${{ github.event_name }}", "BASE_REF" => "${{ github.base_ref }}" }
  problems << "plan 的環境變數不對:#{plan_step["env"]}" unless plan_step["env"] == env
  depth = jobs["checks"]["steps"].first.dig("with", "fetch-depth")
  problems << "checks 要取完整歷史(比對 parent 與 beta tag)" unless depth == 0
  # 往 master 的 PR 要比對版本號。
  monotonic = ->(args) { simulate(doc, **args)["checks"][:steps]["version-monotonic"] }
  problems << "版本號比對只該在往 master 的 PR 跑" unless [master, ticket, release].map(&monotonic) == %w[success skipped skipped]
  # 每支腳本測試都有在 CI 跑。
  commands = jobs["checks"]["steps"].map { |s| s["run"] }.join("\n")
  Dir["scripts/tests/*-test.{sh,rb}"].each { |t| problems << "CI 沒有跑 #{t}" unless commands.include?(t) }
  problems
end

def ticket_problems(text)
  doc = YAML.safe_load(text)
  problems = []
  problems << "ci-integration.yml 只該由往整合分支的 PR 觸發" unless doc[true] == { "pull_request" => { "branches" => ["integration/**"] } }
  job = { "name" => "整合分支", "uses" => "./.github/workflows/ci.yml" }
  problems << "ci-integration.yml 只該原樣呼叫 ci.yml" unless doc["jobs"] == { "ci" => job }
  problems
end

def e2e_problems(text)
  doc = YAML.safe_load(text)
  problems = one_runner_problems(doc, "e2e-host-service.yml")
  ran = ->(**args) { simulate(doc, **args).select { |_, j| j[:result] != "skipped" }.keys }
  problems << "排程要跑假 herdr 與主線" unless ran.(event: "schedule") == %w[fake-herdr mainline]
  problems << "手動要三個都跑" unless ran.(event: "workflow_dispatch") == %w[fake-herdr pinned mainline]
  problems << "PR 只跑假 herdr" unless ran.(event: "pull_request", base: "master") == %w[fake-herdr]
  problems << "假 herdr 失敗就不排 Mac" unless ran.(event: "schedule", fail: ["假 herdr 的測試"]) == %w[fake-herdr]
  problems << "固定版本失敗就不排主線" unless ran.(event: "workflow_dispatch", fail: ["端到端測試"]) == %w[fake-herdr pinned]
  problems
end

# xcode-27 映像(20261216.0451)上最高的正式版;同一份映像的 27.3(27C47)是 RC。升級時在這裡改,五個 Mac job 要一起改。
XCODE = "/Applications/Xcode_27.2.app/Contents/Developer".freeze

def xcode_problems(text)
  doc = YAML.safe_load(text)
  # 明確寫 ubuntu-* 以外的主機(含運算式與自訂標籤)都當成 Mac;只呼叫別的 workflow 的 job 沒有 runs-on。
  macs = doc["jobs"].select { |_, j| j.key?("runs-on") && !j["runs-on"].to_s.match?(/\Aubuntu-[\d.]+\z/) }
  problems = []
  macs.each do |id, job|
    problems << "#{id} 的 DEVELOPER_DIR 要是 #{XCODE},得到 #{job.dig("env", "DEVELOPER_DIR").inspect}" unless job.dig("env", "DEVELOPER_DIR") == XCODE
    job["steps"].each do |s|
      problems << "#{id} 的步驟「#{s["name"]}」另外選了 Xcode" if (s["env"] || {}).key?("DEVELOPER_DIR") || s["run"].to_s.match?(%r{DEVELOPER_DIR|xcode-select|/Applications/Xcode}) || s["uses"].to_s.match?(/xcode/i)
    end
  end
  problems
end

failures = Dir[".github/workflows/*.{yml,yaml}"].flat_map { |f| xcode_problems(File.read(f)).map { |p| "#{File.basename(f)}:#{p}" } }
failures += ci_problems(CI) + ticket_problems(TICKET) + e2e_problems(E2E)

mutate = lambda do |title, text, from, to, problems|
  changed = text.sub(from, to)
  if changed == text then failures << "#{title}(mutation 沒有改到東西)"
  elsif method(problems).call(changed).empty? then failures << "mutation 沒被擋下:#{title}"
  end
end
if failures.empty?
  mutate.("必要檢查改名", CI, "name: App 編譯(xcodebuild build)", "name: App", :ci_problems)
  mutate.("回報不用 always()", CI, /always\(\) && (needs\.checks\.outputs\.app-build)/, '\1', :ci_problems)
  mutate.("沒有結果當成通過", CI, "needs.mac.outputs.app-build != 'success'", "needs.mac.outputs.app-build == 'failure'", :ci_problems)
  mutate.("Mac 不等 ubuntu", CI, /(  mac:\n.*?)    needs: checks\n/m, '\1', :ci_problems)
  mutate.("ubuntu 失敗仍跑 Mac", CI, /(  mac:\n.*?if: \$\{\{ )/m, '\1!cancelled() && ', :ci_problems)
  mutate.("app 編譯永遠略過", CI, "'success' && needs.checks.outputs.app-build != 'false'", "'success' && needs.checks.outputs.app-build == 'x'", :ci_problems)
  mutate.("沒有判斷結果就略過", CI, "&& needs.checks.outputs.package-ios != 'false' }}", "&& needs.checks.outputs.package-ios == 'true' }}", :ci_problems)
  mutate.("判斷寫死目標分支", CI, "BASE_REF: ${{ github.base_ref }}", "BASE_REF: integration/x", :ci_problems)
  mutate.("端到端不在往 master 的 PR 跑", CI, "github.base_ref == 'master' }}", "github.base_ref == 'main' }}", :ci_problems)
  mutate.("結果回報同時跑", CI, "needs: [checks, mac, result-swift-test]", "needs: [checks, mac]", :ci_problems)
  mutate.("往 master 的 PR 不觸發", CI, "branches: [master]", "branches: ['integration/**']", :ci_problems)
  mutate.("略過的 run 屬於 ci.yml", CI, "branches: [master]", "branches: [master, 'integration/**']", :ci_problems)
  mutate.("往 master 的 PR 依路徑觸發", CI, "branches: [master]", "branches: [master]\n    paths-ignore: ['docs/**']", :ci_problems)
  mutate.("發版不能呼叫", CI, "  workflow_call:\n", "", :ci_problems)
  mutate.("中繼副本的提醒會擋合併", CI, "        continue-on-error: true\n", "", :ci_problems)
  mutate.("中繼副本的比對不擋合併", CI, "        run: scripts/sync-purrdr-relay.sh --check\n", "        continue-on-error: true\n        run: scripts/sync-purrdr-relay.sh --check\n", :ci_problems)
  mutate.("沒有提醒中繼副本過期", CI, "--check-latest", "--check", :ci_problems)
  mutate.("中繼副本的提醒沒有短時限", CI, /(continue-on-error: true\n        timeout-minutes: )2/, '\115', :ci_problems)
  mutate.("整合分支的 CI 也收 master", TICKET, "branches: ['integration/**']", "branches: [master, 'integration/**']", :ticket_problems)
  { "CI" => CI, "端到端" => E2E, "beta" => BETA, "正式版" => PRODUCTION }.each do |name, text|
    mutate.("#{name} 改用 RC", text, "Xcode_27.2.app", "Xcode_27.3.app", :xcode_problems)
    mutate.("#{name} 改吃映像預設的 Xcode", text, /^ +DEVELOPER_DIR: .*\n/, "", :xcode_problems)
    mutate.("#{name} 在步驟裡另外選 Xcode", text, "      - name: 安裝 Metal Toolchain\n", "      - name: 安裝 Metal Toolchain\n        env: { DEVELOPER_DIR: /Applications/Xcode.app }\n", :xcode_problems)
    mutate.("#{name} 在指令裡切換 Xcode", text, "xcodebuild -showComponent", "sudo xcode-select -s /Applications/Xcode.app; xcodebuild -showComponent", :xcode_problems)
  end
  mutate.("Mac job 用運算式選主機又不指定 Xcode", TICKET, "jobs:\n", "jobs:\n  extra:\n    runs-on: ${{ vars.MAC }}\n    steps: []\n", :xcode_problems)
  mutate.("用 action 切換 Xcode", BETA, /uses: actions\/upload-artifact@\h+/, "uses: maxim-lobanov/setup-xcode@v1", :xcode_problems)
  mutate.("主線與固定版本同時跑", E2E, "needs: [fake-herdr, pinned]", "needs: fake-herdr", :e2e_problems)
end
abort failures.uniq.map { |f| "FAIL: #{f}" }.join("\n") unless failures.empty?
puts "ci-workflow: 全部通過"
