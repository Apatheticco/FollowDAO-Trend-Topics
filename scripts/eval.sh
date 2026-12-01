#!/bin/bash
# eval.sh — 判断层回放(12-01 学习回路 review 第 1 条,用户「按你的建议都做」)。
# 为什么:机械层有 run-tests 兜底,判断层(按 gates.md 判留/撤)没有——09-30 定标的回放工具 10-15 后没再跑过,
#   这期间规则文字改了约 40 个版本。这里把回放接进固定节奏:
#   周六周报跑盲审题库(eval-build.py 出题,约 100 题≈2.7 美元,每周 +20 题),记分进 eval-scores.tsv 看曲线;
#   合入规则文字前,两套题库(原 558 题的 280 道测试题＋盲审题库)都用改后的 gates.md 跑一遍,与上一次配对比「对→错」。
# 用法:
#   eval.sh weekly                跑盲审题库(已批准的版本)→ 记分;然后重建题库(收进新答的盲审与复审推翻的题),题库变了就打印批准命令
#   eval.sh premerge <改后 gates.md>   两套题库用改后规则各跑一遍,打印与上次的配对翻转;对→错 >0 先看清再合入
#   eval.sh scores [N]            最近 N 次分数
# 回放工具的保护闸:题库/打分/提示词一改,必须你本人运行 `python3 run.py --variant baseline --approve-harness` 才能再跑——我只打印命令,不代跑。
D="$(cd "$(dirname "$0")" && pwd)"
EV="${EVAL_DIR:-$HOME/bin/skill_eval/tt-triage-blind}"; BASE="${EVAL_BASE:-$HOME/bin/skill_eval/tt-triage}"
mkdir -p /tmp/evaliso   # run.py 以它为工作目录隔离调用,不存在会整轮失败

run_one(){   # $1=题库目录 $2=题库名 $3=变体 [$4=gates]
  local dir="$1" name="$2" var="$3" g="${4:-}" out rc
  out=$(cd "$dir" && python3 run.py --variant "$var" --which test -j 4 ${g:+--gates "$g"} 2>&1); rc=$?
  echo "$out" | tail -3
  if [ "$rc" -ne 0 ]; then
    echo "$out" | grep -q 'harness 有改动' && echo "⛔ $name 题库还没批准:请你本人运行 cd $dir && python3 run.py --variant baseline --approve-harness"
    return "$rc"
  fi
  (cd "$dir" && python3 grade.py --split test) > "/tmp/evaliso/grade-$name-$var.txt" 2>&1
  python3 "$D/eval-build.py" record "$name" "$var" "/tmp/evaliso/grade-$name-$var.txt"
}

case "$1" in
  weekly)
    v="v$(date +%Y%m%d)"
    [ -d "$EV/.claude/hillclimb/tt-triage/baseline" ] || v=baseline     # 第一次跑当基线
    if [ -f "$EV/cases_all.json" ]; then run_one "$EV" 盲审 "$v"; else echo "盲审题库还没建,先建"; fi
    python3 "$D/eval-build.py"
    ;;
  premerge)
    [ -f "$2" ] || { echo "用法: eval.sh premerge <改后的 gates.md>"; exit 1; }
    v="v$(date +%Y%m%d%H%M)"
    for pair in "$EV:盲审" "$BASE:原题库"; do
      dir="${pair%%:*}"; name="${pair##*:}"
      run_one "$dir" "$name" "$v" "$2" || continue
      prev=$(ls -t "$dir/.claude/hillclimb/tt-triage" 2>/dev/null | grep -E '^(baseline|v[0-9]+)$' | grep -v "^$v$" | head -1)   # 最近跑过的那次
      [ -n "$prev" ] && (cd "$dir" && python3 grade.py --split test --vs "$prev") 2>&1 | sed -n "/^$v vs $prev/,/^$/p" | head -25
    done
    ;;
  scores) python3 "$D/eval-build.py" scores "${2:-12}" ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
