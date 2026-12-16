#!/bin/sh
# 發版 workflow 結構式不變式(#1391,scripts/workflow-guards.rb)的 mutation,beta 與正式的測試共用。
# 載入前要先有 mutate、expect_ok、expect_fail、work、wf,並定義 guard_only <檔案>(只跑 workflow-guards.rb,參數同 check 腳本)。

# 先以 sed 改成 m.yml,再整份改成 4 格縮排(Psych 重新輸出),驗證守門不依賴縮排風格。
reindent() { ruby -ryaml -e 'puts YAML.dump(YAML.safe_load(File.read(ARGV[0])), indentation: 4)' "$1" > "$2"; }
mutate_reindented() { name="$1"; script="$2"; sed_mutation "mutation(4 格縮排):$name" "$script" "$wf" "$work/pre.yml" || return 0; reindent "$work/pre.yml" "$work/m4.yml"; expect_fail "mutation(4 格縮排):$name" guard_only "$work/m4.yml"; }

workflow_guard_mutations() {
  reindent "$wf" "$work/base4.yml"
  expect_ok "整份改成 4 格縮排,守門仍判斷為通過" guard_only "$work/base4.yml"

  # 1. 鎖 commit(block 與 flow 寫法、git 切換的各種動詞)
  # 有 with 的(beta)就在原本的 with 裡加,沒有的(正式)新增一個 with;block 與 flow 各一種。
  mutate "checkout 指定 ref(block)" '/uses: actions\/checkout/a\
        with:\
          ref: other
/fetch-depth: 0/a\
          ref: other'
  mutate "checkout 指定 ref(flow)" '/uses: actions\/checkout/a\
        with: { ref: other }
/fetch-depth: 0/a\
          ref: other'
  mutate "checkout 指定 repository" '/uses: actions\/checkout/a\
        with: { repository: other/repo }
/fetch-depth: 0/a\
          repository: other/repo'
  mutate "步驟裡 git checkout" '$a\
          git checkout origin/other'
  mutate "步驟裡 git switch" '$a\
          git switch other'
  mutate "步驟裡 git reset" '$a\
          git reset --hard origin/other'
  # git 帶全域選項時,略過選項後取子指令(-C <dir>、-c k=v、--git-dir=…、--git-dir …、--work-tree …)
  mutate "git -C . checkout" '$a\
          git -C . checkout main'
  mutate "git -c a=b switch" '$a\
          git -c a=b switch x'
  mutate "git --git-dir=.git reset" '$a\
          git --git-dir=.git reset --hard'
  mutate "git --git-dir .git --work-tree . checkout" '$a\
          git --git-dir .git --work-tree . checkout x'
  mutate "git restore --source" '$a\
          git restore --source=HEAD~1 .'
  mutate "git -C . restore --source 分開寫" '$a\
          git -C . restore --source HEAD~1 .'
  mutate "管線後面的 git -C checkout" '$a\
          true && git -C . checkout main'

  # with 必須是 mapping(#1393):運算式字串會讓 ref 檢查看不見,不論哪種步驟一律擋。
  # 只跑 workflow-guards.rb(不經 check 腳本),確保是 with 規則本身擋下,不是別的檢查順帶紅燈。
  mutate_guard() { name="$1"; script="$2"; sed_mutation "mutation(只跑守門):$name" "$script" "$wf" "$work/mg.yml" || return 0; expect_fail "mutation(只跑守門):$name" guard_only "$work/mg.yml"; }
  # beta 原本的 with 區塊先刪掉(正式沒有),再加上運算式字串的 with,才不會變成重複 key。
  mutate_guard "checkout 的 with 是運算式字串(藏 ref)" '/uses: actions\/checkout/{a\
        with: ${{ fromJSON('"'"'{"ref":"main"}'"'"') }}
n;/^        with:/{N;N;d;}
}'
  mutate_guard "其他步驟的 with 是字串" 's/^      - name: 工具鏈版本/&\
        with: "x"/'

  # shell:步驟層與任何層級的 defaults.run.shell 只能是字面 bash
  mutate "步驟 shell: bash +e {0}" 's/^      - name: 工具鏈版本/&\
        shell: bash +e {0}/'
  mutate "步驟 shell: sh" 's/^      - name: 工具鏈版本/&\
        shell: sh/'
  mutate "workflow 層 defaults.run.shell: bash +e {0}" 's/^permissions:/defaults:\
  run:\
    shell: bash +e {0}\
permissions:/'
  mutate "job 層 defaults.run.shell: bash +e {0}" 's/^    environment: testflight/&\
    defaults:\
      run:\
        shell: bash +e {0}/'
  mutate "workflow 層 defaults.run.shell: sh" 's/^permissions:/defaults:\
  run:\
    shell: sh\
permissions:/'

  mutate_reindented "checkout 指定 ref(flow)" '/uses: actions\/checkout/a\
        with: { ref: other }
/fetch-depth: 0/a\
          ref: other'

  # 2. 不容錯
  mutate "關鍵步驟 continue-on-error: true" 's/^      - name: 工具鏈版本/&\
        continue-on-error: true/'
  mutate "continue-on-error: false 也不行(任何值)" 's/^      - name: 工具鏈版本/&\
        continue-on-error: false/'
  mutate "continue-on-error 用運算式" 's/^      - name: 工具鏈版本/&\
        continue-on-error: ${{ true }}/'
  mutate "continue-on-error 寫成字串" "s/^      - name: 工具鏈版本/&\\
        continue-on-error: 'true'/"
  mutate "job 層 continue-on-error" 's/^    environment: testflight/&\
    continue-on-error: true/'
  mutate "|| true" '/ruby scripts\/wait-for-testflight\.rb/s/$/ || true/'
  mutate "|| :" 's/run: xcodebuild -version/run: xcodebuild -version || :/'
  mutate "|| exit 0" 's/run: xcodebuild -version/run: xcodebuild -version || exit 0/'
  mutate "|| echo ignore" 's/run: xcodebuild -version/run: xcodebuild -version || echo ignore/'
  mutate "|| /bin/true" 's/run: xcodebuild -version/run: xcodebuild -version || \/bin\/true/'
  mutate "set +e" '$a\
          set +e'
  mutate "set +eu" '$a\
          set +eu'
  # set 的判斷是解析參數:任何 + 開頭的選項、或單獨的 `-` 都擋,不論前面還有什麼選項或接在什麼指令後面。
  mutate "set -e +e" '$a\
          set -e +e'
  mutate "set -u +x" '$a\
          set -u +x'
  mutate "set - e(非常規寫法)" '$a\
          set - e'
  mutate "set +o errexit" '$a\
          set +o errexit'
  mutate "set +e 接在 then 後面" '$a\
          if true; then set +e; fi'
  mutate "set +e 接在 && 後面" '$a\
          true && set +e'
  # 多份 YAML 文件(--- 分隔):守門只會讀第一份,所以整檔判定失敗。
  mutate "檔尾多一份 YAML 文件" '$a\
---\
name: extra'
  mutate "檔頭前多一份 YAML 文件" '1i\
name: extra\
---'
  mutate "; true 收尾" 's/run: xcodebuild -version/run: xcodebuild -version; true/'
  mutate "允許清單的行再多一個 ||" '/PlistBuddy -c .Print :aps-environment./s/ || true)"/ || true) || true"/'
  mutate "允許清單的行換成別的容錯" '/PlistBuddy -c .Print :aps-environment./s/|| true/|| echo none/'
  mutate_reindented "|| echo ignore" 's/run: xcodebuild -version/run: xcodebuild -version || echo ignore/'

  # 3. 機密只在步驟層 env 的值
  mutate "機密放在 job 層 env" '/^      APPLE_TEAM_ID:/a\
      LEAK: ${{ secrets.ASC_PRIVATE_KEY }}'
  mutate "機密放在 workflow 層 env" 's/^permissions:/env:\
  LEAK: ${{ secrets.ASC_PRIVATE_KEY }}\
permissions:/'
  mutate "機密放進沒用到它的步驟 env" 's/^      - name: 工具鏈版本/&\
        env:\
          UNUSED_SECRET: ${{ secrets.ASC_PRIVATE_KEY }}/'
  mutate "機密用 bracket 寫法" 's/\${{ secrets\.ASC_KEY_ID }}/${{ secrets["ASC_KEY_ID"] }}/'
  mutate "機密包在函式裡" 's/\${{ secrets\.ASC_KEY_ID }}/${{ toJSON(secrets) }}/'
  mutate "機密出現在 run 內文" 's/run: xcodebuild -version/run: echo ${{ secrets.ASC_PRIVATE_KEY }}/'
  mutate "機密放在 with" 's/^      - name: 工具鏈版本/&\
        with:\
          token: ${{ secrets.ASC_PRIVATE_KEY }}/'
  mutate "機密放在 job 的 if" 's/^    environment: testflight/&\
    if: ${{ secrets.ASC_KEY_ID != "" }}/'
  mutate "secrets: inherit" 's/^    uses: \.\/\.github\/workflows\/ci\.yml/&\
    secrets: inherit/'
  mutate_reindented "機密放在 job 層 env" '/^      APPLE_TEAM_ID:/a\
      LEAK: ${{ secrets.ASC_PRIVATE_KEY }}'

  # 機密只能在宣告它的那一步用:衍生變數(env 名稱)在沒宣告的步驟、或寫進 GITHUB_ENV／GITHUB_OUTPUT 都擋(只跑守門)。
  mutate_guard "未宣告機密的步驟用機密衍生變數" 's/run: xcodebuild -version/run: echo "$ASC_KEY_ID"/'
  mutate_guard "宣告機密的那一步把它寫進 GITHUB_ENV" '/: "\${ASC_KEY_ID:?/a\
          echo "KEY=$ASC_KEY_ID" >> "$GITHUB_ENV"'
  mutate_guard "宣告機密的那一步把它寫進 GITHUB_OUTPUT" '/: "\${ASC_KEY_ID:?/a\
          echo "key=${ASC_KEY_ID}" >> "$GITHUB_OUTPUT"'
  # 結構式:env 帶機密的步驟,run 內不得出現這幾個字(heredoc、變數拼接、換行都一樣),不看那一行有沒有機密。
  mutate_guard "heredoc 把機密寫進 GITHUB_ENV(跨行)" '/: "\${ASC_KEY_ID:?/a\
          cat >> "$GITHUB_ENV" <<EOF\
          KEY=$ASC_KEY_ID\
          EOF'
  mutate_guard "heredoc 寫進 GITHUB_OUTPUT" '/: "\${ASC_KEY_ID:?/a\
          cat >> "$GITHUB_OUTPUT" <<EOF\
          key=$ASC_KEY_ID\
          EOF'
  mutate_guard "機密步驟提到 GITHUB_STEP_SUMMARY" '/: "\${ASC_KEY_ID:?/a\
          echo hi >> "$GITHUB_STEP_SUMMARY"'
  mutate_guard "機密步驟提到 GITHUB_STATE" '/: "\${ASC_KEY_ID:?/a\
          echo hi >> "$GITHUB_STATE"'
  mutate_guard "把機密衍生變數寫進 GITHUB_ENV(未宣告的步驟)" 's/run: xcodebuild -version/run: echo "K=$ASC_PRIVATE_KEY" >> "$GITHUB_ENV"/'

  # 4. 步驟與 job 的 if 只有允許清單放行(#1396)。只跑守門,確保是 if 規則本身擋下。
  mutate_guard "關鍵步驟加 if: false" 's/^      - name: 工具鏈版本/&\
        if: false/'
  mutate_guard '關鍵步驟加 if: 運算式 false' 's/^      - name: 工具鏈版本/&\
        if: ${{ false }}/'
  mutate_guard "關鍵步驟加 if: github.event_name != 'x'(任何條件)" "s/^      - name: 工具鏈版本/&\\
        if: github.event_name != 'x'/"
  mutate_guard "deploy job 層加 if: false" 's/^    environment: testflight/&\
    if: false/'
  mutate_guard "允許清單步驟改條件(always() 後面接 && false)" 's/^        if: always()$/        if: always() \&\& false/'
  mutate_guard "允許清單步驟的條件換成 false" 's/^        if: always()$/        if: false/'
  mutate_guard "允許清單的 job 條件被改動" "s/github\\.ref == 'refs\\/heads\\/master'/github.ref != 'refs\\/heads\\/master'/"
  mutate_reindented "關鍵步驟加 if: false" 's/^      - name: 工具鏈版本/&\
        if: false/'

  # 共用允許清單(common-if.tsv、common.tsv):兩邊都讀它,所以共用檔裡的條件或行被改,守門也要紅(去重後不能讓共用項失效)。
  sed_mutation "共用 if 允許清單的條件被改" 's/\talways() && steps.dsym/\talways() \&\& false \&\& steps.dsym/' scripts/workflow-tolerated/common-if.tsv "$work/common-if.tsv" &&
    { COMMON_IF="$work/common-if.tsv"; expect_fail "共用 if 允許清單的條件被改,守門要紅" guard_only "$wf"; unset COMMON_IF; }
  sed_mutation "共用容錯清單的行被改" 's/aps="\$(/aps2="$(/' scripts/workflow-tolerated/common.tsv "$work/common.tsv" &&
    { COMMON_TSV="$work/common.tsv"; expect_fail "共用容錯清單的行被改,守門要紅" guard_only "$wf"; unset COMMON_TSV; }

  # 5. 必要指令只認「實際會執行的指令」:行尾註解不算,引號內與 $#、${#x} 的 # 不是註解。
  mutate "必要指令只出現在行尾註解" 's/ruby scripts\/wait-for-testflight\.rb/true # ruby scripts\/wait-for-testflight.rb/'
  mutate "必要指令只出現在整行註解" 's/ruby scripts\/wait-for-testflight\.rb/true\
          # ruby scripts\/wait-for-testflight.rb/'
  mutate "必要指令只出現在雙引號之後的註解" 's/ruby scripts\/wait-for-testflight\.rb/echo "x" # ruby scripts\/wait-for-testflight.rb/'
  sed_mutation "引號內含 # 的合法指令" 's/ruby scripts\/wait-for-testflight\.rb/echo "a # b" $# ${#PATH} '"'x # y'"'; ruby scripts\/wait-for-testflight.rb/' "$wf" "$work/q.yml"
  expect_ok "引號內含 # 與 \$#、\${#x} 的合法指令仍算數" check "$work/q.yml"
  ruby scripts/workflow-guards.rb "$work/q.yml" --print-commands > "$work/q.out"
  expect_ok "--print-commands 保留引號內的 # 與 \$#、\${#x}" grep -qF "echo \"a # b\" \$# \${#PATH} 'x # y'; ruby scripts/wait-for-testflight.rb" "$work/q.out"
  sed_mutation "行尾註解" 's/ruby scripts\/wait-for-testflight\.rb/ruby scripts\/wait-for-testflight.rb # 說明/' "$wf" "$work/c.yml"
  ruby scripts/workflow-guards.rb "$work/c.yml" --print-commands > "$work/c.out"
  expect_fail "--print-commands 去掉行尾註解" grep -q "# 說明" "$work/c.out"

  # 6. concurrency
  mutate "job 層另設 concurrency" 's/^    environment: testflight/&\
    concurrency: other/'
  mutate "cancel-in-progress 改 true" 's/cancel-in-progress: false/cancel-in-progress: true/'
  mutate "cancel-in-progress 改成運算式" 's/cancel-in-progress: false/cancel-in-progress: ${{ false }}/'
  mutate "拿掉 concurrency" '/^concurrency:/,/^  cancel-in-progress/d'
}
