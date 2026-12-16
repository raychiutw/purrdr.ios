#!/bin/sh
# 發版 workflow 共用的四條不變式(#1391);由 check-beta-workflow.sh、check-production-workflow.sh 以 `.` 載入。
# 每個函式一條不變式,參數是 workflow 路徑,違反就印說明到 stderr 並回傳 1(通過回 0)。
#
#   guard_pins_commit            1. 每個 job 都建 github.sha:不得有 `ref:`,也不得在步驟裡切換 commit。
#   guard_no_error_tolerance     2. 關鍵步驟不得容錯:禁止 continue-on-error 與 `|| true`／`|| :`／`|| exit 0`,
#                                   例外只能寫在允許清單(見下),並附理由。
#   guard_secrets_step_scoped    3. 機密(secrets.*)只出現在用到它的那一步的 env。
#   guard_concurrency <group>    4. 最上層 concurrency 的 group 是指定值、cancel-in-progress 為 false,
#                                   且 job 層不得另設 concurrency。
#
# guard_no_error_tolerance 的允許清單由呼叫端在載入後設定,格式是以 | 分隔的片段:
#   TOLERATED_STEPS  容許 continue-on-error 的步驟名稱片段
#   TOLERATED_LINES  容許 `|| true` 的那行所含的片段
# 兩者每一項都要在呼叫端以註解寫理由。

guard_pins_commit() {
  _file="$1"; _rc=0
  if grep -nE '^[[:space:]]+ref:' "$_file" >&2; then
    echo "$_file 不可以有 checkout 的 ref:(Re-run 或單一 job 會建到別的 commit;一律建 github.sha)" >&2; _rc=1
  fi
  if grep -nE '^[^#]*git[[:space:]]+(checkout|switch|reset[[:space:]]+--hard)' "$_file" >&2; then
    echo "$_file 不可以在步驟裡切換 commit" >&2; _rc=1
  fi
  return "$_rc"
}

guard_no_error_tolerance() {
  _file="$1"
  awk -v steps="${TOLERATED_STEPS:-}" -v lines="${TOLERATED_LINES:-}" '
    function tolerated(list, text,   n, a, i) {
      n = split(list, a, "|")
      for (i = 1; i <= n; i++) if (a[i] != "" && index(text, a[i]) > 0) return 1
      return 0
    }
    /^  [A-Za-z_-]+:/ { step = 0 }
    /^      - / { step++ }
    /^      - name:|^        name:/ { name[step] = $0 }
    /^[[:space:]]*#/ { next }
    /continue-on-error/ { coe[++nc] = step; coel[nc] = NR ": " $0 }
    /\|\| *(true|:|exit 0)([^A-Za-z0-9_]|$)/ {
      if (!tolerated(lines, $0)) { print FILENAME ":" NR ": 不可以用 || true 容錯:" $0 > "/dev/stderr"; bad = 1 }
    }
    END {
      for (i = 1; i <= nc; i++) {
        if (coe[i] == 0 || !tolerated(steps, name[coe[i]])) {
          print FILENAME ":" coel[i] "  <- continue-on-error 不在允許清單" > "/dev/stderr"; bad = 1
        }
      }
      exit bad
    }' "$_file"
}

guard_secrets_step_scoped() {
  _file="$1"; _rc=0
  if grep -nE '^[[:space:]]+secrets:[[:space:]]*inherit' "$_file" >&2; then
    echo "$_file 不可以 secrets: inherit(機密只給用到的那一步)" >&2; _rc=1
  fi
  awk '
    /^[[:space:]]*#/ { next }
    /^  [A-Za-z_-]+:/ { step = 0 }
    /^      - / { step++ }
    { match($0, /^ */); indent = RLENGTH; body[step] = body[step] "\n" $0 }
    indent == 8 { last8 = $0 }
    /\$\{\{[[:space:]]*secrets\./ {
      if (indent != 10 || last8 !~ /^        env:/) {
        print FILENAME ":" NR ": 機密只能放在步驟自己的 env(不可在 workflow／job 層或 with):" $0 > "/dev/stderr"; bad = 1
      } else {
        n++; var[n] = $1; sub(/:$/, "", var[n]); at[n] = step; ln[n] = NR ": " $0
      }
    }
    END {
      # 機密只給「用到它」的步驟:該步驟的 run 要引用這個變數
      for (i = 1; i <= n; i++) {
        b = body[at[i]]; gsub(var[i] ": [$][{][{][^\n]*", "", b)
        if (index(b, "$" var[i]) == 0 && index(b, "${" var[i]) == 0) {
          print FILENAME ":" ln[i] "  <- 這個步驟沒有用到這個機密" > "/dev/stderr"; bad = 1
        }
      }
      exit bad
    }' "$_file" || _rc=1
  return "$_rc"
}

guard_concurrency() {
  _file="$1"; _want="$2"; _rc=0
  _group="$(awk '/^concurrency:/{f=1;next} f&&/^  group:/{sub(/^  group:[ ]*/,"");print;exit} f&&/^[^ ]/{exit}' "$_file")"
  _cancel="$(awk '/^concurrency:/{f=1;next} f&&/^  cancel-in-progress:/{sub(/^  cancel-in-progress:[ ]*/,"");print;exit} f&&/^[^ ]/{exit}' "$_file")"
  if [ "$_group" != "$_want" ]; then echo "$_file 的 concurrency group 必須是 $_want(目前:${_group:-無})" >&2; _rc=1; fi
  if [ "$_cancel" != "false" ]; then echo "$_file 的 concurrency cancel-in-progress 必須是 false(目前:${_cancel:-無})" >&2; _rc=1; fi
  if grep -nE '^    concurrency:' "$_file" >&2; then echo "$_file 不可以在 job 層另設 concurrency" >&2; _rc=1; fi
  return "$_rc"
}
