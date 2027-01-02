#!/bin/bash
# run-tests.sh — 规则回归测试(v2.9.83)。checklist.sh verify 调用;任一失败 exit 1 不得出报告。
# 用例: tests/lint-cases.tsv(标题闸) tests/junk-cases.tsv(灌水形态) + 体积上限 + 枚举一致性
D="$HOME/.trend-scout"; G="${GATES:-$HOME/Desktop/FollowDAO-Trend-Topics/skills/create-trending-topic}"
# v3.4.3 跨平台:BSD `date -v` 在 Linux 沙箱不认(09-10 Evose 首轮 ⑦/hot-scan 一批假失败),相对时刻统一走 python。
#   用法: ago <小时> <strftime 格式> [u]   —— 第三参给 u 则取 UTC
ago(){ python3 -c 'import sys,time;t=time.time()-float(sys.argv[1])*3600;print(time.strftime(sys.argv[2],time.gmtime(t) if len(sys.argv)>3 else time.localtime(t)))' "$@"; }
# v3.7.22 检查计数:topic.py / log-action.sh 拦截时写 check-hits.tsv——回归里一律落临时文件,不污染生产计数(退役判据靠它)
export CHECK_HITS="$(mktemp)"
# 11-10 架构 review:查闸计数同理——此前回归每跑一次就往生产 gate-usage.tsv 记「大热点」「过期题」「grep 价格」各一行,
#   26 天账面 大热点 310 次/过期题 286 次几乎全是回归刷的,「零查询闸退役」判据失真。回归里一律落临时文件;文件末尾有守卫用例。
_GU_PROD="$D/gate-usage.tsv"; _GUG0=$(grep -c $'\tgrep\t价格$' "$_GU_PROD" 2>/dev/null); _GUG0=${_GUG0:-0}
export GATE_USAGE="$(mktemp)"
# 撞名表/等效表(11-10):回归用空表,生产表里登记的词不许影响旧用例,用例也不许往生产表里写
export DS_CLASH="$(mktemp)" DS_NAMES="$(mktemp)"; echo '{}' > "$DS_NAMES"
export BLIND_DISAGREE="$(mktemp)"   # retro1130:retro.gather 读盲审分歧,回归默认给空表,免得读到生产数据
export SHADOW_RETIRE="$(mktemp)" ASKS="$(mktemp)" CHECK_SINCE="$(mktemp)" BLIND_NO_FACTS=1   # W50:盲审抽题的实测读数要联网,回归里关掉(单测另验 blind_facts)   # 12-01:retro.py day 会维护影子退役、期满开问——回归不得写生产 shadow-retire.tsv / asks.tsv
# 11-10:「建题前须有本轮 B0」这道检查读的是生产 b0-latest.json 的新旧——轮外跑回归、B0 超 2 小时时,凡是走 topic.py create 的旧用例
#   全被它先拦下(11-10 12:30 实测 12 条假失败)。回归里统一关掉;这道检查自己的用例(q1107)用 env -u 单独打开。
export TS_NO_B0CHECK=1
unset CHECKLIST_NO_ORDER   # 12-01:Evose close 带 CHECKLIST_NO_ORDER=1 跑 verify(内含本回归)——不清掉,收尾顺序锁的用例在沙箱里测不到锁
# 11-15:meme 闸用例里的 SHROOM 是真实小币,依赖交易所实时上架状态;它下架后 5 条用例同时变红(不是规则退化)。
# 用例里的真实代币一律钉在 tests/token-exist-pinned.json,单条用例自带 TOKEN_EXISTS_JSON 的照旧用自己的
export TOKEN_EXISTS_JSON="${TOKEN_EXISTS_JSON:-$D/tests/token-exist-pinned.json}"
# v3.7.33 判据卡试跑:打印记录/去重状态落临时文件(试跑结算靠生产 card-usage.tsv,回归不许刷);
#   旧用例不看卡片,一律只记不打(CARD_QUIET),免得改变它们比对的输出。卡片自己的用例(cards1110)单独打开。
export CARD_USAGE="$(mktemp)" CARD_SEEN="$(mktemp)" CARD_QUIET=1
# 11-10 本机 14:40 轮自审发现:topic.py 建题测试会给新题记权重档,除 _tw9 外的封装没注入 WEIGHTS_TIER,
#   自 11-09 21:44 起每跑一次回归就往生产 weights-tier.tsv 写假题号(10000090001/2,已积 96 行)。统一指临时文件;末尾守卫。
export WEIGHTS_TIER="$(mktemp)"
_WT_PROD="$D/weights-tier.tsv"; _WT0=$(wc -l < "$_WT_PROD" 2>/dev/null | tr -d ' '); _WT0=${_WT0:-0}
_CU_PROD="$D/card-usage.tsv"; _CU0=$({ wc -l < "$_CU_PROD"; } 2>/dev/null | tr -d ' '); _CU0=${_CU0:-0}
export TS_VOL_AMP=15   # 11-06:旧用例按豁免②15%写;新值50由 volamp1106 用例验
export TS_TRADFI_OTHER=5   # 12-09:旧用例夹具按「有诱因单名 5%」写;新三档(其余 8%)由 bigcap1209 用例在未设该变量时单独验
export TS_CRYPTO_LINE=30   # 11-06:旧用例夹具按 crypto 30% 线写;新线 50% 由 line50-1106 用例在未设该变量时单独验
fail=0; n=0; skip=0; skipmsg=''
while IFS=$'\t' read -r title dom exp; do
  [ -z "$title" ] || [ "${title:0:1}" = "#" ] && continue
  n=$((n+1)); out=$(python3 "$D/lint.py" title "$title" "$dom" 2>&1)
  IFS=',' read -ra E <<< "$exp"
  for e in "${E[@]}"; do
    case "$e" in
      OK) echo "$out" | grep -qE '^(FAIL|WARN)' && { echo "❌ lint[$title]: 期望无 FAIL/WARN, 得到: $(echo "$out"|grep -E '^(FAIL|WARN)'|cut -f1,2|tr '\n' ' ')"; fail=$((fail+1)); } ;;
      !*) k="${e:1}"; echo "$out" | grep -q "^${k%%:*}	${k#*:}" && { echo "❌ lint[$title]: 不应命中 $k"; fail=$((fail+1)); } ;;
      *) echo "$out" | grep -q "^${e%%:*}	${e#*:}" || { echo "❌ lint[$title]: 应命中 $e, 得到: $(echo "$out"|cut -f1,2|tr '\n' ' ')"; fail=$((fail+1)); } ;;
    esac
  done
done < "$D/tests/lint-cases.tsv"
while IFS=$'\t' read -r title exp; do
  [ -z "$title" ] || [ "${title:0:1}" = "#" ] && continue
  n=$((n+1)); got=$(python3 -c "import sys;sys.path.insert(0,'$D');import lint;r=lint.junk_class(sys.argv[1]);print(r[0] if r else '-')" "$title")
  [ "$got" = "$exp" ] || { echo "❌ junk[$title]: 期望 $exp 得到 $got"; fail=$((fail+1)); }
done < "$D/tests/junk-cases.tsv"
# v3.4.x(09-17) meme 铁律作用域回归:标题<TAB>keywords<TAB>domain<TAB>期望(1/0)
while IFS=$'\t' read -r title kw dom exp; do
  [ -z "$title" ] || [ "${title:0:1}" = "#" ] && continue
  n=$((n+1)); got=$(python3 -c "import sys;sys.path.insert(0,'$D');import lint;print('1' if lint.meme_scope({'title':sys.argv[1],'keywords':sys.argv[2],'domain':sys.argv[3]}) else '0')" "$title" "$kw" "$dom")
  [ "$got" = "$exp" ] || { echo "❌ meme_scope[$title|$kw]: 期望 $exp 得到 $got"; fail=$((fail+1)); }
done < "$D/tests/meme-scope-cases.tsv"
# v3.6.0(09-26 用户定方案 B) 认代币要有交易证据:token_exist 结果注入,不联网
while IFS=$'\t' read -r title kw dom exp; do
  [ -z "$title" ] || [ "${title:0:1}" = "#" ] && continue
  n=$((n+1)); got=$(TOKEN_EXISTS_JSON="$D/tests/token-exist-fixture.json" python3 -c "import sys;sys.path.insert(0,'$D');import lint,token_exist;print('1' if lint.meme_scope({'title':sys.argv[1],'keywords':sys.argv[2],'domain':sys.argv[3]},token_exist.exists) else '0')" "$title" "$kw" "$dom")
  [ "$got" = "$exp" ] || { echo "❌ meme_scope+exist[$title|$kw]: 期望 $exp 得到 $got"; fail=$((fail+1)); }
done < "$D/tests/meme-scope-exist-cases.tsv"
# v3.6.0 过期题不改价:log-action 对已过 closed_ts 的题拒写「改数字-*」,未过期放行,改归因不受影响
_T=$(mktemp -d)
printf '[{"id":9801,"domain":"crypto","title":"AAA 24小时涨5%%","keywords":"AAA","status":0,"closed_ts":1000},{"id":9802,"domain":"crypto","title":"BBB 24小时涨5%%","keywords":"BBB","status":0,"closed_ts":9999999999999}]' > "$_T/b0.json"
_la(){ ACTIONS="$_T/a.tsv" SNAPSHOTS="$_T/s.tsv" REJ="$_T/r.tsv" B0JSON="$_T/b0.json" "$D/log-action.sh" "$@" >/dev/null 2>&1; echo $?; }
n=$((n+1)); [ "$(_la update 9801 改数字-定稿 "回归用例:v3.6.0过期闸" 'AAA 24小时涨5%→AAA 24小时涨9%')" != "0" ] || { echo "❌ v3.6.0 过期题改数字未被拦"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_la update 9802 改数字-定稿 "回归用例:v3.6.0过期闸" 'BBB 24小时涨5%→BBB 24小时涨9%')" = "0" ] || { echo "❌ v3.6.0 未过期题改数字被误拦"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_la update 9801 改归因 "回归用例:v3.6.0过期闸" 'AAA 24小时涨5%→AAA上线X，AAA涨5%')" = "0" ] || { echo "❌ v3.6.0 过期题改归因被误拦(只该拦改数字)"; fail=$((fail+1)); }
rm -rf "$_T"
# v3.1.7 规则健康度:硬闸从「字节上限」换成「散点」。
#   字节数度量的是规则集有多大,而真正伤人的是同一条判据在几处各写一份、改一处漏另一处——
#   09-03 BONK 就是 gates 写 5 项、review-agent 写三选一,同一条题两版可判反。
#   三次归一(v3.0.5 meme三选一 / v3.0.7 四时段 / v3.1.4 白名单)字节几乎没动(105KB→103KB),
#   而分叉风险实打实降了 —— 两个量正交,只有散点会让规则自相矛盾。
n=$((n+1))
gs=$(wc -c < "$G/references/gates.md" 2>/dev/null); gs=${gs//[!0-9]/}; gs=${gs:-0}   # v3.4.3: 原用 BSD stat 的 -f%z,Linux 不认
# v3.7.1(用户 10-15 批托管 review 第 5 步) 体积恢复硬上限 128KB:散点管「分叉」,上限管「只增不减」——09-09 110KB→10-10 131KB,
#   112KB 硬上限 v3.4.4 降成提示后一个月涨了 20KB。现在加一条就得合并或删一条(退役候选看 gate.sh usage 30)。
n=$((n+1)); [ "$gs" -gt 131072 ] && { echo "❌ gates.md $((gs/1024))KB 超 128KB 硬上限——加规则前先合并/退役(gate.sh usage 30 看零查询的闸)"; fail=$((fail+1)); }
SC=$("$D/scatter.py" 2>&1); echo "$SC" | tail -n +2 | grep '🔴' >/dev/null && { echo "$SC"; }
sc=$("$D/scatter.py" --json 2>/dev/null | python3 -c 'import sys,json;print(json.load(sys.stdin)["total"])' 2>/dev/null)   # v3.4.4(P1-4) 体检口径=散点
"$D/scatter.py" >/dev/null 2>&1 || { echo "❌ 规则散点超基线——同一条判据的多处副本已分叉,先同步再加新规则(详见 scatter.py 输出)"; fail=$((fail+1)); }
sl=$(grep -c . "$G/SKILL.md" 2>/dev/null || echo 0); [ "$sl" -gt 130 ] && { echo "❌ SKILL.md $sl 行 > 130:跑单只放「何时调它」"; fail=$((fail+1)); }
# 枚举一致性:用例里出现的撤因必须在 log-action 枚举内
for rc in $(awk -F'\t' '!/^#/ && $2!="-" && $2!="" {print $2}' "$D/tests/junk-cases.tsv" | sort -u); do
  "$D/log-action.sh" codes | grep -q -- "$rc" || { echo "❌ 撤因 $rc 不在 log-action.sh 枚举"; fail=$((fail+1)); }
done

# lark-push 渲染回归(v1.0):六块齐 + 计数与 fixture 一致 + 无未映射 rc + 无凭证泄漏
LP="/tmp/lark-render.$$"
if python3 "$D/lark-push.py" render 1788399480000 --fixture "$D/tests/lark-fixtures" > "$LP" 2>"$LP.err"; then
  n=$((n+1))
  for pat in '建2 改1 撤4' '🗑 撤 4' '✏️ 改 1' '➕ 建 2' '⚠️ 发现的问题' '🔧 修复／处置' '🟡 待裁 1' '📅 到期事件' 'R1 · 处置全清单' 'R2 · 复审与自审' 'R3 · 当前话题' 'R4 · 弃建记录' '独立重算' '覆盖不全，缺 1 条：11985' '挑战 1 条（逐条附处置）' '条发现（全文见台账' '没有标的被定价' '已自推上线' '通道 4/5 ✅' '通道故障 TG探针' '工具层拒写 1 次' '通道恢复 okx跌榜' '📍 用户点名 1 条' '补丁草稿待拍板' 'dev 单 2 条待评估' 'v3.0.1 复审对账改由推送独立重算' '📉 漂移哨兵' 'reason_code 全在 46 项内' '复审抽样自检率'; do
    grep -q "$pat" "$LP" || { echo "❌ lark-push render 缺: $pat"; fail=$((fail+1)); }
  done
  grep -qE 'api_key=|Bearer [A-Za-z0-9]|sk-ant-' "$LP" && { echo "❌ lark-push render 疑似凭证泄漏"; fail=$((fail+1)); }
  # v3.3.9 ③ R3 只列本轮动过/≤8h 新增并折叠其余;R2 自审只一行,不再贴 700 字全文
  n=$((n+1)); grep -q '列本轮动过／≤8h 新增' "$LP" || { echo "❌ lark-push render: R3 应折叠成「列本轮动过／≤8h 新增 N,其余 M 条略」"; fail=$((fail+1)); }
  n=$((n+1)); grep -q '自审七查（主进程收尾第 1 步）' "$LP" && { echo "❌ lark-push render: R2 不该再整段贴自审 note 全文"; fail=$((fail+1)); }
  # v3.3.9 render 必须认 --since(此前 send 认 render 不认,预览与实发不同):--since 0 覆盖全部 fixture 台账,建/改/撤计数 ≥ 默认 12h 窗
  _h0=$(python3 "$D/lark-push.py" render 1788399480000 --fixture "$D/tests/lark-fixtures" 2>/dev/null | head -1)
  # 对照要能在回滚后失败:fixture 里 11954 那条 cull 在 run_ts 之前 25 分钟,默认 12h 窗算进去(撤4),--since run_ts 应排除它(撤3)
  _h1=$(python3 "$D/lark-push.py" render 1788399480000 --fixture "$D/tests/lark-fixtures" --since 1788399480000 2>/dev/null | head -1)
  _c0=$(echo "$_h0" | grep -oE '撤[0-9]+' | tr -dc 0-9); _c1=$(echo "$_h1" | grep -oE '撤[0-9]+' | tr -dc 0-9)
  n=$((n+1)); [ "${_c1:-0}" -lt "${_c0:-0}" ] || { echo "❌ lark-push render: --since run_ts 的撤计数($_c1)应 < 默认12h窗($_c0),说明 --since 没生效"; fail=$((fail+1)); }
  # v3.4.0 ⑤ R1「理由」≤120 字(fixture 11970 那条 note 已加长到 >200 字作探针);主卡「改」段不带「旧→新」
  # awk length 在 macOS 按字节数 CJK,120 字=360 字节会误判;用 python 按字符数
  n=$((n+1)); grep '^　理由：' "$LP" | python3 -c 'import sys;sys.exit(any(len(l.rstrip())>140 for l in sys.stdin))' \
    || { echo "❌ lark-push render: R1 理由应 clip 到 120 字(台账备注不原样进群)"; fail=$((fail+1)); }
  n=$((n+1)); awk '/^\*\*✏️ 改/{f=1;next} /^\*\*/{f=0} f&&/→/{bad=1} END{exit bad}' "$LP" \
    || { echo "❌ lark-push render: 主卡「改」段不该再带「旧→新」,旧标题只留 R1"; fail=$((fail+1)); }
  # v3.2.1 卡片格式两条(09-07 用户直接指出「第一段有点乱」的两个成因)
  python3 "$D/lark-push.py" render 1788399480000 --fixture "$D/tests/lark-fixtures" --summary '第一段。\n\n第二段。' 2>/dev/null | grep -q '第一段。\\n' \
    && { echo "❌ 卡片格式(v3.2.1): summary 里的字面 \\n 应转成真换行,不能原样渲染"; fail=$((fail+1)); }
  python3 "$D/lark-push.py" render 1788399480000 --fixture "$D/tests/lark-fixtures" --summary '本轮撤 9 改 1 建 2。' 2>&1 >/dev/null | grep -q '计数自相矛盾' \
    || { echo "❌ 卡片格式(v3.2.1): summary 手写计数与台账不符时应报警(标题行「撤4」vs summary「撤9」)"; fail=$((fail+1)); }
  python3 "$D/lark-push.py" render 1788399480000 --fixture "$D/tests/lark-fixtures" --summary '本轮撤 4 改 1 建 2。' 2>&1 >/dev/null | grep -q '计数自相矛盾' \
    && { echo "❌ 卡片格式(v3.2.1): summary 计数与台账一致时不该报警(假阳性会训练人忽略告警)"; fail=$((fail+1)); }
  grep -q '未映射 reason_code' "$LP.err" && { echo "❌ lark-push 有未映射 reason_code(补 RC_HUMAN): $(cat "$LP.err")"; fail=$((fail+1)); }
else
  echo "❌ lark-push render 跑挂: $(tail -2 "$LP.err")"; fail=$((fail+1))
fi
# 秘密过滤反例:含凭证的文本必须被 SECRET_RE 拦住
n=$((n+1))
python3 -c "
import importlib.util,sys
sp=importlib.util.spec_from_file_location('lp','$D/lark-push.py');lp=importlib.util.module_from_spec(sp);sp.loader.exec_module(lp)
sys.exit(0 if lp.SECRET_RE.search('x api_key=abc') and lp.SECRET_RE.search('Authorization: Bearer sk1234567890abcd') else 1)
" || { echo "❌ SECRET_RE 未拦住凭证反例"; fail=$((fail+1)); }
rm -f "$LP" "$LP.err"


# lark-push 复审对账反例:①有写操作却无复审产物 → 必须 🚨 不合格(治「复审没跑却显示✔」的静默通过)
#                        ②干轮零写操作无复审 → 不得误报
n=$((n+1))
TD="/tmp/lark-nr.$$"; rm -rf "$TD"; cp -r "$D/tests/lark-fixtures" "$TD"; rm -rf "$TD/reports"
python3 "$D/lark-push.py" render 1788399480000 --fixture "$TD" 2>/dev/null | grep -q '复审 未跑' \
  || { echo "❌ 无复审产物时未报「复审 未跑」——静默通过风险"; fail=$((fail+1)); }
rm -rf "$TD"
n=$((n+1))
TD2="/tmp/lark-dry.$$"; rm -rf "$TD2"; mkdir -p "$TD2"
for f in actions.tsv snapshots.tsv circuit-log.tsv event-watch.tsv; do : > "$TD2/$f"; done
printf '# mode=刷新 ts=1788420000000 src=channels.json\nB0console\t✅(69条)\n' > "$TD2/checklists.log.tsv"
printf '1788420100000\n' > "$TD2/last-refresh.txt"; echo '{"topics":[]}' > "$TD2/b0-latest.json"
OUT2=$(python3 "$D/lark-push.py" render 1788420000000 --fixture "$TD2" 2>/dev/null)
echo "$OUT2" | grep -q '本轮干轮' || { echo "❌ 干轮未显式声明「本轮干轮」"; fail=$((fail+1)); }
echo "$OUT2" | grep -q '复审 未跑' && { echo "❌ 干轮误报「复审 未跑」"; fail=$((fail+1)); }
rm -rf "$TD2"

# v3.4.2 裁决词换代:v3.0.9 起复审员写「处置OK／处置有误」,lark-push 只认「通过/挑战」→ 挑战数恒 0、零挑战连续 N 轮误报、「通过 0 条」
#   ①「处置有误」要计入挑战 ②本轮有「处置有误」则零挑战连续轮数归零(另放两份更早的全「处置OK」复审作对照,旧脚本会报连续 3 轮)
#   ③全「处置OK」时「通过 N 条」要数对。改写夹具时保留原 mtime——lark-push 按 mtime 认本轮复审
TD3="/tmp/lark-verb.$$"; rm -rf "$TD3"; cp -Rp "$D/tests/lark-fixtures" "$TD3"
python3 - "$TD3/reports" <<'PY'
import os, sys, glob
rd = sys.argv[1]
f = glob.glob(os.path.join(rd, 'review-*'))[0]; st = os.stat(f)
s = open(f, encoding='utf-8').read().replace('|通过|', '|处置OK|').replace('|挑战|', '|处置有误|')
open(f, 'w', encoding='utf-8').write(s); os.utime(f, (st.st_atime, st.st_mtime))
ok = ''.join(l.replace('|处置有误|', '|处置OK|') + '\n' for l in s.splitlines())
for i, name in enumerate(('review-1788200000000.md', 'review-1788300000000.md')):
    q = os.path.join(rd, name); open(q, 'w', encoding='utf-8').write(ok)
    t = st.st_mtime - 86400 * (2 - i); os.utime(q, (t, t))
PY
OUT3=$(python3 "$D/lark-push.py" render 1788399480000 --fixture "$TD3" 2>/dev/null)
n=$((n+1)); echo "$OUT3" | grep -q '挑战 1 条（逐条附处置）' || { echo "❌ 裁决词(v3.4.2): 「处置有误」应计入挑战"; fail=$((fail+1)); }
n=$((n+1)); echo "$OUT3" | grep -q '零挑战' && { echo "❌ 裁决词(v3.4.2): 本轮有「处置有误」,不该报零挑战连续轮数"; fail=$((fail+1)); }
python3 - "$TD3/reports" <<'PY'
import os, sys, glob
rd = sys.argv[1]
for q in glob.glob(os.path.join(rd, 'review-17882*')) + glob.glob(os.path.join(rd, 'review-17883*')):
    os.remove(q)
f = glob.glob(os.path.join(rd, 'review-*'))[0]; st = os.stat(f)
s = open(f, encoding='utf-8').read().replace('|处置有误|', '|处置OK|')
open(f, 'w', encoding='utf-8').write(s); os.utime(f, (st.st_atime, st.st_mtime))
PY
n=$((n+1)); python3 "$D/lark-push.py" render 1788399480000 --fixture "$TD3" 2>/dev/null | grep -q '挑战 0 条\*\*——通过 6 条' \
  || { echo "❌ 裁决词(v3.4.2): 全「处置OK」时应显示「通过 6 条」"; fail=$((fail+1)); }
rm -rf "$TD3"


# lark-push 入站解析:机器人自己的发言/已删除必须剔除,群主要被认出,post 富文本要解开
n=$((n+1))
python3 - <<'PYEOF' || { echo "❌ inbox_parse 行为不符"; fail=$((fail+1)); }
import importlib.util,os,sys
sp=importlib.util.spec_from_file_location('lp',os.path.expanduser('~/.trend-scout/lark-push.py'))
lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
o='ou_owner'
msgs=[
 {"msg_type":"text","content":"bot 自己发的","create_time":"t1","sender":{"id":"cli_x","sender_type":"app"}},
 {"msg_type":"text","content":"群主说的","create_time":"t2","sender":{"id":o,"sender_type":"user"}},
 {"msg_type":"post","content":'{"zh_cn":{"content":[[{"tag":"text","text":"富文本"}]]}}',"create_time":"t3","sender":{"id":"ou_b","sender_type":"user","name":"同事"}},
 {"msg_type":"text","content":"删了的","create_time":"t4","deleted":True,"sender":{"id":o,"sender_type":"user"}},
]
r=lp.inbox_parse(msgs,o)
assert len(r)==2, r
assert r[0][1]=='群主' and r[0][2]=='群主说的', r
assert r[1][1]=='同事' and r[1][2]=='富文本', r
PYEOF


# T3+ 漂移哨兵:两个告警必须响(超30字标题 / 枚举外 reason_code),且枚举取自 log-action.sh 而非推送自带
n=$((n+1))
python3 - <<'PYEOF' || { echo "❌ 漂移哨兵告警未按预期触发"; fail=$((fail+1)); }
import importlib.util,os,sys,json,tempfile,shutil,subprocess
D=os.path.expanduser('~/.trend-scout')
sp=importlib.util.spec_from_file_location('lp',os.path.join(D,'lark-push.py'))
lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
assert len(lp.enum_rcs())==46, ('枚举应从 log-action.sh 解析到 46 项(v3.7.0 加 纠错-自纠;11-02 加 改数字-回落;11-13 加 归因-伪诱因)', len(lp.enum_rcs()))
T=tempfile.mkdtemp()
shutil.copytree(os.path.join(D,'tests/lark-fixtures'), T, dirs_exist_ok=True)
shutil.copy2(os.path.join(D,'log-action.sh'), T)
open(os.path.join(T,'actions.tsv'),'a').write(
 "1788400450000\tcreate\t19001\t有诱因-多源\t长标题\n1788400460000\tcull\t19002\t自造撤因ABC\t枚举外\n")
f=os.path.join(T,'b0-latest.json'); j=json.load(open(f))
j['topics'].append({"id":19001,"domain":"crypto","title":"英伟达认购联发科可转债并深化合作，MediaTek Inc.涨9.9%","status":0,"created_at":"2026-09-03 09:50:00"})
json.dump(j,open(f,'w',encoding='utf-8'),ensure_ascii=False)
open(os.path.join(T,'last-refresh.txt'),'w').write("1788399480000\n1788400500000\n")
r=lp.Round(T,1788399480000,'round','',{'deploy_source':'t'}); r.load(win_from=0)
d=r.drift()
assert d['title_max']==35 and len(d['over'])==1, d
assert d['rc_new']==['自造撤因ABC'], d
shutil.rmtree(T)
PYEOF


# v3.0.4 周报门禁反例:缺四问任一段 → FAIL;本周 rulefix 版本号周报没提 → FAIL;齐全 → PASS
n=$((n+1))
TW="/tmp/wv.$$"; mkdir -p "$TW"
printf '%s\n' '# 周复盘' '## ① 用户点名：0 次' '## ② 团队打回率：0/1' '## ③ 撤题 1 条' '## ④ 复审员挑战 0 次' '## ⑤ 返工率：0/1' '## 规则体积：gates.md 100KB' '## 规则卫生' '本周无' '## ① 过期' '无' '## ② 矛盾' '无' '## ③ 被实践推翻' '无' '## ④ 冗余' '无' '## 行数体检' '- 散点总数 0（基线 0）｜gates.md 100KB(提示)' '规则集本周无梳理项' '> 通读完成: SKILL.md 98｜gates.md 458｜channels.json 167｜data-quickref.md｜dedup-scoring.md｜fields-style.md｜review-agent.md｜scan-playbook.md｜weekly-review.md｜cards.md' > "$TW/full.md"
grep -v '^## ③ 被实践推翻' "$TW/full.md" > "$TW/miss.md"
sed 's/^- 散点总数.*/- gates.md 100KB \/ 112KB/' "$TW/full.md" > "$TW/kbonly.md"   # v3.4.4(P1-4) 只写 KB 不写散点 → 应 FAIL
printf '%s\t%s\t%s\t%s\t%s\n' "$(( $(date +%s) * 1000 - 3600000 ))" rulefix - 规则演进 'v9.9.9 测试用版本' > "$TW/actions.tsv"
: > "$TW/empty.tsv"
ACTIONS="$TW/empty.tsv" "$D/weekly-verify.sh" "$TW/full.md" >/dev/null 2>&1 || { echo "❌ weekly-verify: 齐全周报应 PASS"; fail=$((fail+1)); }
ACTIONS="$TW/empty.tsv" "$D/weekly-verify.sh" "$TW/miss.md" >/dev/null 2>&1 && { echo "❌ weekly-verify: 缺「③ 被实践推翻」段应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$TW/empty.tsv" "$D/weekly-verify.sh" "$TW/kbonly.md" >/dev/null 2>&1 && { echo "❌ weekly-verify(v3.4.4): 行数体检只有 KB 没有散点数应 FAIL(口径已定为散点)"; fail=$((fail+1)); }
ACTIONS="$TW/actions.tsv" "$D/weekly-verify.sh" "$TW/full.md" >/dev/null 2>&1 && { echo "❌ weekly-verify: 台账有 rulefix v9.9.9 而周报未提应 FAIL"; fail=$((fail+1)); }
echo '回看 v9.9.9：无冲突' >> "$TW/full.md"
ACTIONS="$TW/actions.tsv" "$D/weekly-verify.sh" "$TW/full.md" >/dev/null 2>&1 || { echo "❌ weekly-verify: 补上 v9.9.9 后应 PASS"; fail=$((fail+1)); }
rm -rf "$TW"
# v3.0.4 send 门禁:review-verify 无 PASS 记录的 run_ts 必须拒发(_rv_passed 直测,不真发)
n=$((n+1))
python3 - <<'PYEOF' || { echo "❌ send 门禁 _rv_passed 行为不符"; fail=$((fail+1)); }
import importlib.util,os,tempfile
D=os.path.expanduser('~/.trend-scout')
sp=importlib.util.spec_from_file_location('lp',os.path.join(D,'lark-push.py')); lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
T=tempfile.mkdtemp(); lp.REAL=T
assert lp._rv_passed(123)==False, '无日志应拒'
open(os.path.join(T,'review-verify.log.tsv'),'w').write("1\t123\tFAIL\tx\n1\t123\tPASS\ty\n1\t456\tFAIL\tz\n")
assert lp._rv_passed(123)==True, '最近一次 PASS 应放行'
assert lp._rv_passed(456)==False, '最近一次 FAIL 应拒'
PYEOF


# v3.0.6 台账自取契约:无 LEDGER 行 / 漏写操作id / 自取到却没审 / 台账有note而报0 → 全 FAIL;齐全 → PASS
n=$((n+1))
TR="/tmp/rv.$$"; mkdir -p "$TR"; T0=1788600000000
{ printf '%s\tcreate\t11001\t有诱因-多源\tx\t-\n' "$T0"
  printf '%s\tcull\t11002\t灌水-KOL观点\ty\t-\n' "$T0"
  printf '%s\tnote\t-\t自审发现\t七查\t-\n' "$T0"; } > "$TR/a.tsv"
mk(){ printf '%s\nAUDITED=2\nSAMPLED=11001,11002\n11001|通过|自检:长桥 10:01 原句A\n11002|通过|自检:长桥 10:02 原句B\n' "$1" > "$TR/$2"; }
mk 'LEDGER=3|1|11001,11002' ok.txt            # 齐全
mk 'LEDGER=999|1|11001,11002' win.txt         # 窗口错(报 999 行,实 3 行)
mk 'X=1'                    noled.txt          # 无 LEDGER
mk 'LEDGER=3|1|11001'       missid.txt         # 漏写操作 id 11002
mk 'LEDGER=3|0|11001,11002' note0.txt          # 台账有 note 却报 0
printf 'LEDGER=4|1|11001,11002,19999\nAUDITED=2\nSAMPLED=11001,11002\n11001|通过|自检:长桥 10:01 A\n11002|通过|自检:长桥 10:02 B\n' > "$TR/unaudited.txt"  # 自取到 19999 却无裁决行
# v3.0.8:全角冒号「自检：」必须与半角等价——中文输出天然写全角,09-04 实跑 5 条真自检被判 0 条,判据形状歧视了正确行为
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|通过|自检：币安 10:01 原句A\n11002|通过|自检：币安 10:02 原句B\n' > "$TR/fullwidth.txt"
# v3.0.9:裁决词歧义哨兵——判「挑战」却通篇肯定词=它其实在支持我的处置,须 WARN 但不阻断(exit 仍 0)
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|挑战|自检：followin news 10:03 张冠李戴确实,撤得准确\n11002|通过|自检：币安 10:02 原句B\n' > "$TR/susverb.txt"
# v3.4.1:SAMPLED= 取末条——复审员 append-only,首条清单漏 id 而末条补齐时必须以末条为准(09-10 实证 head -1 逼出 2 趟纯格式重跑)
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001\n11001|处置OK|自检:长桥 10:01 原句A\n11002|处置OK|自检:长桥 10:02 原句B\nSAMPLED=11001,11002\n' > "$TR/sampdup.txt"
# v3.3.9:REPORTS_DIR/CHECKLOG 注入,否则回归会把假复审文件 cp 进真 reports/、把真 checklists.log 当上界
printf 'ts=%s\n' "$((T0+1000))" > "$TR/cl.tsv"                        # 假「下一轮」起点=T0+1s
printf '%s\tcreate\t11003\t有诱因-多源\t下一轮的题\t-\n' "$((T0+2000))" >> "$TR/a.tsv"   # 下一轮的写操作,不该算进本轮
# retro1103:SAMPLED 带括号注释(10000003452(EVGO))须剥掉再匹配,否则 grep 报错、自检被少计
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001(甲),11002（乙）\n11001|处置OK|自检:长桥 10:01 原句A\n11002|处置OK|自检:长桥 10:02 原句B\n' > "$TR/sampnote.txt"
# 12-01 学习回路第 6 条:判「处置有误」的理由开头须带依据标签([闸1]~[闸6]/[撤因码]/[漏送]/[前台不一致]/[豁免误用]),缺则拒
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|处置有误|伪诱因 自检:长桥 10:01 原句A\n11002|处置OK|自检:长桥 10:02 原句B\n' > "$TR/tagmiss.txt"
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|处置有误|[闸2] 伪诱因 自检:长桥 10:01 原句A\n11002|处置OK|自检:长桥 10:02 原句B\n' > "$TR/tagok.txt"
for c in "sampnote.txt:0" "ok.txt:0" "noled.txt:1" "missid.txt:1" "note0.txt:1" "unaudited.txt:1" "win.txt:1" "fullwidth.txt:0" "susverb.txt:0" "sampdup.txt:0" "tagmiss.txt:1" "tagok.txt:0"; do
  f="${c%%:*}"; want="${c##*:}"
  ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" "$D/review-verify.sh" "$T0" "$TR/$f" >/dev/null 2>&1; got=$?
  [ "$got" = "$want" ] || { echo "❌ review-verify[$f]: 期望 exit $want 得到 $got"; fail=$((fail+1)); }
done
# 12-01(发布 2026-12-01a):Evose 复审员挑战行开头写【严重】/【一般】(REVIEW_TAG_MODE=evose 认它);检索源 Exa/Tavily 计入抽检
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|处置有误|【一般】自检：Exa 10:01 回答原句A\n11002|处置OK|自检：Tavily 10:02 原文B\n' > "$TR/evtag.txt"
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|处置有误|自检：【严重】Exa 10:01 回答原句A\n11002|处置OK|自检：Tavily 10:02 原文B\n' > "$TR/evtag2.txt"
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|处置有误|伪诱因 自检：Exa 10:01 回答原句A\n11002|处置OK|自检：Tavily 10:02 原文B\n' > "$TR/evtagmiss.txt"
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|处置OK|自检：Exa 10:01 回答原句A\n11002|处置OK|自检：Tavily 10:02 原文B\n' > "$TR/exasrc.txt"
for c in "evose:evtag.txt:0" "evose:evtag2.txt:0" "evose:evtagmiss.txt:1" "evose:tagok.txt:1" ":evtag.txt:1" ":exasrc.txt:0"; do
  m="${c%%:*}"; r="${c#*:}"; f="${r%%:*}"; want="${r##*:}"; n=$((n+1))
  REVIEW_TAG_MODE="$m" ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp" "$D/review-verify.sh" "$T0" "$TR/$f" >/dev/null 2>&1; got=$?
  [ "$got" = "$want" ] || { echo "❌ review-verify[tag=${m:-本机} $f]: 期望 exit $want 得到 $got"; fail=$((fail+1)); }
done
# Q24(11-28 用户定):「自检:」须带检索源名+时刻,否则不计数;REVIEW_TOOL_USES 少于 4+⌈抽样/2⌉ 拒;埋雷回放漏判已知判错拒
printf 'LEDGER=3|1|11001,11002\nAUDITED=2\nSAMPLED=11001,11002\n11001|处置OK|自检:原句A\n11002|处置OK|自检:原句B\n' > "$TR/q24nosrc.txt"
n=$((n+1)); ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp" "$D/review-verify.sh" "$T0" "$TR/q24nosrc.txt" >/dev/null 2>&1 && { echo "❌ review-verify(Q24): 自检无检索源/时刻应不计数而 FAIL"; fail=$((fail+1)); }
n=$((n+1)); REVIEW_TOOL_USES=3 ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp" "$D/review-verify.sh" "$T0" "$TR/ok.txt" >/dev/null 2>&1 && { echo "❌ review-verify(Q24): 工具调用 3 次 < 4+1 应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); REVIEW_TOOL_USES=9 ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp" "$D/review-verify.sh" "$T0" "$TR/ok.txt" >/dev/null 2>&1 || { echo "❌ review-verify(Q24): 工具调用 9 次应 PASS"; fail=$((fail+1)); }
# retro1209b(23:00 轮):复审员把输出直接写在 reports/review-<ts>.md 时,尾部归档 cp 到自身报「identical」→ 退出码 1,终验误判失败
n=$((n+1)); mkdir -p "$TR/reports"; cp "$TR/ok.txt" "$TR/reports/review-$T0.md"; REVIEW_TOOL_USES=9 ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp" "$D/review-verify.sh" "$T0" "$TR/reports/review-$T0.md" >/dev/null 2>&1 || { echo "❌ review-verify(retro1209b): 输出文件就在归档位置时不得因 cp 到自身而 FAIL"; fail=$((fail+1)); }
# retro1207:复审员自检(不传 REVIEW_TOOL_USES)不公布回放召回,只核 R 行齐;终验才判召回(12-07 复审员看到「已知判错 0/2」后回头改判)
mkdir -p "$TR/rp1207"; python3 -c "import sys,json;sys.path.insert(0,'$D');import replay as r
json.dump({'ts':'$T0','key':{'R1':r.h('$T0','R1','处置有误'),'R2':r.h('$T0','R2','处置OK')}},open('$TR/rp1207/$T0.json','w'))"
{ cat "$TR/ok.txt"; printf 'R1|处置OK|漏判\nR2|处置OK|对\n'; } > "$TR/rpmiss.txt"
{ cat "$TR/ok.txt"; printf 'R1|处置OK|漏判\n'; } > "$TR/rpline.txt"
n=$((n+1)); _o=$(ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp1207" "$D/review-verify.sh" "$T0" "$TR/rpmiss.txt" 2>&1); _g=$?
{ [ "$_g" = 0 ] && ! echo "$_o" | grep -q "已知判错"; } || { echo "❌ review-verify(retro1207): 自检时不该公布/判定回放召回"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp1207" "$D/review-verify.sh" "$T0" "$TR/rpline.txt" >/dev/null 2>&1 && { echo "❌ review-verify(retro1207): 自检时缺 R 行应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); REVIEW_TOOL_USES=9 ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp1207" "$D/review-verify.sh" "$T0" "$TR/rpmiss.txt" >/dev/null 2>&1 && { echo "❌ review-verify(retro1207): 终验漏抓已知判错应 FAIL"; fail=$((fail+1)); }
# q4_1206(v3.7.53 W49 Q4):门槛 4+⌈N/2⌉→4+N;ok.txt 抽样 2 条,旧门槛 5 次能过、新门槛要 6 次
n=$((n+1)); REVIEW_TOOL_USES=5 ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp" "$D/review-verify.sh" "$T0" "$TR/ok.txt" >/dev/null 2>&1 && { echo "❌ review-verify(q4_1206): 抽样 2 条、工具调用 5 次 < 4+2 应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); REVIEW_TOOL_USES=6 ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$TR/rp" "$D/review-verify.sh" "$T0" "$TR/ok.txt" >/dev/null 2>&1 || { echo "❌ review-verify(q4_1206): 抽样 2 条、工具调用 6 次应 PASS"; fail=$((fail+1)); }
# 埋雷:题库 2 判错(复审员挑战 成立)+2 判对(盲审一致),强制埋后,全判对 PASS、判错全放过 FAIL、缺 R 行 FAIL
RPD="$TR/rpbank"; mkdir -p "$RPD"
{ printf '1700000000001\tcull\t90001\t归因-伪诱因\t撤甲\t-\n1700000000002\tnote\t90001\t复审员挑战\t成立:甲撤错\t-\n'
  printf '1700000000003\tcull\t90002\t重复-同标的\t撤乙\t-\n1700000000004\tnote\t90002\t复审员挑战\t成立:乙撤错\t-\n'
  printf '1700000000005\tcull\t90003\t疑问句-悬念\t撤丙\t-\n1700000000006\tcreate\t90004\t有诱因-多源\t建丁\t-→丁涨5%%\n'; } > "$RPD/a.tsv"
printf '1\tW1\t90003\t撤\t撤\t1\n1\tW1\t90004\t留\t留\t1\n' > "$RPD/b.tsv"
RT=1799999999999
n=$((n+1)); _pl=$(ACTIONS="$RPD/a.tsv" BLIND="$RPD/b.tsv" REPORTS_DIR="$RPD/rep" REPLAY_DIR="$RPD/k" REPLAY_FORCE=1 python3 "$D/replay.py" plant "$RT"); echo "$_pl" | grep -q 'R4' || { echo "❌ replay(Q24): 强制埋应出 R1~R4"; fail=$((fail+1)); }
_ans(){ for k in R1 R2 R3 R4; do id=$(echo "$_pl" | grep -oE "^- $k\(历史题 [0-9]+" | grep -oE '[0-9]+$'); case "$id" in 90001|90002) v="$1";; *) v="$2";; esac; echo "$k|$v|x"; done; }
_ans 处置有误 处置OK > "$RPD/good.txt"; _ans 处置OK 处置OK > "$RPD/blind.txt"; head -2 "$RPD/good.txt" > "$RPD/short.txt"
n=$((n+1)); ACTIONS="$RPD/a.tsv" REPLAY_DIR="$RPD/k" python3 "$D/replay.py" check "$RT" "$RPD/good.txt" >/dev/null || { echo "❌ replay(Q24): 已知判错全抓到应 PASS"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$RPD/a.tsv" REPLAY_DIR="$RPD/k" python3 "$D/replay.py" check "$RT" "$RPD/blind.txt" >/dev/null && { echo "❌ replay(Q24): 已知判错一条没抓到应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$RPD/a.tsv" REPLAY_DIR="$RPD/k" python3 "$D/replay.py" check "$RT" "$RPD/short.txt" >/dev/null && { echo "❌ replay(Q24): 缺 R 行应 FAIL"; fail=$((fail+1)); }
# retro1210(20:00 轮终验 0/2 FAIL 后 21 秒改判成 2/2 PASS):终验首次不过即锁题、改判不计分;replant 换没用过的新题
_RL="$TR/rl1210"; mkdir -p "$_RL"
{ for i in 1 2 3 4; do printf "170000000100$i\tcull\t9200$i\t归因-伪诱因\t撤$i\t-\n170000000200$i\tnote\t9200$i\t复审员挑战\t成立:撤错$i\t-\n"; done
  for i in 5 6 7 8; do printf "170000000300$i\tcreate\t9200$i\t有诱因-多源\t建$i\t-→涨5%%\n"; done; } > "$_RL/a.tsv"
for i in 5 6 7 8; do printf "1\tW1\t9200$i\t留\t留\t1\n"; done > "$_RL/b.tsv"
_rl(){ ACTIONS="$_RL/a.tsv" BLIND="$_RL/b.tsv" REPORTS_DIR="$_RL/rep" REPLAY_DIR="$_RL/k" REPLAY_FORCE=1 python3 "$D/replay.py" "$@"; }
_rans(){ for k in R1 R2 R3 R4; do id=$(echo "$1" | grep -oE "^- $k\(历史题 [0-9]+" | grep -oE '[0-9]+$'); case "$id" in 9200[1-4]) v="$2";; *) v="$3";; esac; echo "$k|$v|x"; done; }
_p1=$(_rl plant "$RT"); _rans "$_p1" 处置OK 处置OK > "$_RL/blind.txt"; _rans "$_p1" 处置有误 处置OK > "$_RL/good.txt"
n=$((n+1)); _rl check "$RT" "$_RL/blind.txt" >/dev/null; _rl check "$RT" "$_RL/good.txt" >/dev/null || { echo "❌ replay(retro1210): 自检(无 --final)不锁题,改对后应 PASS"; fail=$((fail+1)); }
n=$((n+1)); [ -f "$_RL/k/replay-log.tsv" ] && { echo "❌ replay(retro1210): 自检不应记成绩"; fail=$((fail+1)); }
n=$((n+1)); _rl check "$RT" "$_RL/blind.txt" --final >/dev/null && { echo "❌ replay(retro1210): 终验 0/2 应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); _o=$(_rl check "$RT" "$_RL/good.txt" --final); [ $? -ne 0 ] && echo "$_o" | grep -q '已不合格并入账' || { echo "❌ replay(retro1210): 首次终验不过后改判应仍 FAIL(锁题),得 $_o"; fail=$((fail+1)); }
n=$((n+1)); [ "$(wc -l < "$_RL/k/replay-log.tsv" | tr -d ' ')" = 1 ] || { echo "❌ replay(retro1210): 锁题后改判不应再记成绩"; fail=$((fail+1)); }
_p2=$(_rl replant "$RT"); _ids1=$(echo "$_p1" | grep -oE '历史题 [0-9]+' | sort); _ids2=$(echo "$_p2" | grep -oE '历史题 [0-9]+' | sort)
n=$((n+1)); { echo "$_p2" | grep -q R4 && [ -z "$(comm -12 <(echo "$_ids1") <(echo "$_ids2"))" ]; } || { echo "❌ replay(retro1210): replant 应出 4 条没用过的新题"; fail=$((fail+1)); }
_rans "$_p2" 处置有误 处置OK > "$_RL/good2.txt"
n=$((n+1)); _rl check "$RT" "$_RL/good2.txt" --final >/dev/null || { echo "❌ replay(retro1210): 新题全判对应 PASS"; fail=$((fail+1)); }
n=$((n+1)); _rl replant "$RT" | grep -q '不用换' || { echo "❌ replay(retro1210): 新题未不过时不该换题"; fail=$((fail+1)); }
# retro1214(12-14 17:00 轻扫):replant 只打印新题、不改送审清单,第二位复审员审的还是旧题、那套成绩作废;改为 plant 时记清单路径、replant 直接写回
_RP="$TR/rp1214"; mkdir -p "$_RP"; cp "$_RL/a.tsv" "$_RL/b.tsv" "$_RP/"
_rp(){ ACTIONS="$_RP/a.tsv" BLIND="$_RP/b.tsv" REPORTS_DIR="$_RP/rep" REPLAY_DIR="$_RP/k" REPLAY_FORCE=1 python3 "$D/replay.py" "$@"; }
_q1=$(_rp plant "$RT"); { echo "# 送审清单头"; echo "- 10000000001 create x"; echo "$_q1"; echo "回放题每条一行:R<k>|处置OK 或 处置有误|<理由>(R 行不计入 LEDGER/AUDITED)"; } > "$_RP/packet.md"
(cd "$D" && REPLAY_DIR="$_RP/k" python3 -c "import replay,sys; replay.remember_packet(sys.argv[1], sys.argv[2])" "$RT" "$_RP/packet.md")
_rans "$_q1" 处置OK 处置OK > "$_RP/blind.txt"; _rp check "$RT" "$_RP/blind.txt" --final >/dev/null
_q2=$(_rp replant "$RT"); _o1=$(echo "$_q1" | grep -oE '历史题 [0-9]+' | sort); _n2=$(grep -oE '历史题 [0-9]+' "$_RP/packet.md" | sort)
n=$((n+1)); { echo "$_q2" | grep -q '已把第 2 套回放题写回送审清单' && [ -z "$(comm -12 <(echo "$_o1") <(echo "$_n2"))" ] && [ "$(echo "$_n2" | grep -c .)" = 4 ] && grep -q '^# 送审清单头' "$_RP/packet.md" && [ "$(grep -c '^回放题每条一行' "$_RP/packet.md")" = 1 ]; } || { echo "❌ replay(retro1214): replant 应把新回放段写回送审清单、替换旧题并保留清单正文"; fail=$((fail+1)); }
# retro1211c(20:00 轮第1、2套回放 0/2):题库「已知判错」混进了只挑撤因码/备注的挑战、事后改判不成立的挑战、改正后的那一步和例行定稿
_RN="$TR/rn1211"; mkdir -p "$_RN"
{ printf '1700000000100\tcull\t93001\t疑问句-悬念\t撤甲\t-\n1700000000101\tnote\t93001\t复审员挑战\t成立(仅rc):应记灌水\t-\n1700000000102\tnote\t93001\t复审员挑战\t不成立(撤销前记的成立):用户裁定原rc无误\t-\n'
  printf '1700000000200\tupdate\t93002\t纠错-自纠\t改措辞\t乙\n1700000000201\tnote\t93002\t复审员挑战\t成立:措辞无误,rc 应记「改样式-命名」\t-\n'
  printf '1700000000300\tcull\t93003\t重复-同标的\t撤丙\t-\n1700000000301\trestore\t93003\t复审员挑战\t挑战成立后纠正撤因\t-\n1700000000302\tcull\t93003\t归因-借源造因\t按真实撤因重撤\t-\n1700000000303\tnote\t93003\t复审员挑战\t成立:撤因有误,原处置撤错方向\t-\n'
  printf '1700000000400\tcreate\t93004\t有诱因-多源\t建丁CFO表态\t-→丁涨8%%\n1700000000401\tupdate\t93004\t改数字-定稿\t收盘定稿\t丁涨8.5%%\n1700000000402\tupdate\t93004\t改归因\t复审员挑战成立后改归因\t丁评级上调\n1700000000403\tnote\t93004\t复审员挑战\t成立:主因为评级上调\t-\n'; } > "$_RN/a.tsv"
: > "$_RN/b.tsv"
_rn=$(ACTIONS="$_RN/a.tsv" BLIND="$_RN/b.tsv" python3 -c "
import sys;sys.path.insert(0,'$D');import replay
b,g=replay.bank('1799999999999');print(sorted((a[2],a[1],a[3]) for a in b))")
n=$((n+1)); [ "$_rn" = "[('93003', 'cull', '重复-同标的'), ('93004', 'create', '有诱因-多源')]" ] || { echo "❌ replay(retro1211c): 题库应剔除仅rc/已改判不成立的挑战、取被挑战的原处置(跳过改正段与例行定稿),得 $_rn"; fail=$((fail+1)); }
_RD="$TR/rd1211"; mkdir -p "$_RD"
_rd(){ ACTIONS="$_RL/a.tsv" BLIND="$_RL/b.tsv" REPORTS_DIR="$_RD/rep" REPLAY_DIR="$_RD/k" REPLAY_FORCE=1 python3 "$D/replay.py" "$@"; }
_p9=$(_rd plant "$RT"); _rans "$_p9" 处置有误 处置OK > "$_RD/good.txt"
_rd check "$RT" "$_RD/good.txt" --final >/dev/null; _rd check "$RT" "$_RD/good.txt" --final >/dev/null
n=$((n+1)); [ "$(wc -l < "$_RD/k/replay-log.tsv" | tr -d ' ')" = 1 ] || { echo "❌ replay(retro1211c): 同一套题通过后重验不应再记成绩"; fail=$((fail+1)); }
# retro0102(01-02 16:00 轮,用户定):复审员自报看过后续记录的 R 行不计分、当场换新题补判;清单与规则文件不写对错配比
_RV="$TR/rv0102"; mkdir -p "$_RV"; cp "$_RL/a.tsv" "$_RL/b.tsv" "$_RV/"
for i in 1 2 3 4 5; do printf "170000000110$i\tcull\t9210$i\t归因-伪诱因\t撤$i\t-\n170000000210$i\tnote\t9210$i\t复审员挑战\t成立:撤错$i\t-\n"; done >> "$_RV/a.tsv"
_rv(){ ACTIONS="$_RV/a.tsv" BLIND="$_RV/b.tsv" REPORTS_DIR="$_RV/rep" REPLAY_DIR="$_RV/k" REPLAY_FORCE=1 python3 "$D/replay.py" "$@"; }
_rvans(){ for k in R1 R2 R3 R4; do id=$(grep -oE "^- $k\(历史题 [0-9]+" "$_RV/packet.md" | grep -oE '[0-9]+$'); case "$id" in 9200[1-4]|9210*) echo "$k|$1|$3";; *) echo "$k|$2|x";; esac; done; }
{ echo "# 清单头"; _rv plant "$RT"; echo "回放题每条一行:x"; } > "$_RV/packet.md"; (cd "$D" && REPLAY_DIR="$_RV/k" python3 -c "import replay,sys; replay.remember_packet(sys.argv[1], sys.argv[2])" "$RT" "$_RV/packet.md")
n=$((n+1)); { grep -q '别拿题号去查台账' "$_RV/packet.md" && grep -q '\[非盲\]' "$_RV/packet.md" && ! grep -qE '[0-9] ?条(已知)?判[错对]' "$_RV/packet.md"; } || { echo "❌ replay(retro0102): 回放段应写明别查台账与 [非盲] 标记、不写配比"; fail=$((fail+1)); }
_rvans 处置有误 处置OK '[非盲] 看到后续撤题' > "$_RV/o1.txt"; _i1=$(grep -oE '历史题 [0-9]+' "$_RV/packet.md" | sort)
n=$((n+1)); _o=$(_rv check "$RT" "$_RV/o1.txt" --final); _g=$?; _i2=$(grep -oE '历史题 [0-9]+' "$_RV/packet.md" | sort)
{ [ $_g -ne 0 ] && echo "$_o" | grep -q '^🔁 回放换题' && [ "$(echo "$_o" | grep -c '^- R')" = 2 ] && ! echo "$_o" | grep -q '已知判' && [ "$(comm -12 <(echo "$_i1") <(echo "$_i2") | grep -c .)" = 2 ] && [ ! -f "$_RV/k/replay-log.tsv" ]; } || { echo "❌ replay(retro0102): 两条非盲应各换新题写回清单、不计分不泄露成绩,得 $_o"; fail=$((fail+1)); }
n=$((n+1)); _rv check "$RT" "$_RV/o1.txt" --final >/dev/null; [ "$(grep -oE '历史题 [0-9]+' "$_RV/packet.md" | sort)" = "$_i2" ] || { echo "❌ replay(retro0102): 旧行没改就重验不应再换一次题"; fail=$((fail+1)); }
_rvans 处置有误 处置OK '独立判' > "$_RV/o2.txt"
n=$((n+1)); _o=$(_rv check "$RT" "$_RV/o2.txt" --final) && echo "$_o" | grep -q '已知判错 2/2' || { echo "❌ replay(retro0102): 新题补判后应按新题计分 2/2,得 $_o"; fail=$((fail+1)); }
rm -f "$_RV/k/replay-log.tsv"; for i in 1 2; do _rvans 处置有误 处置OK "[非盲] 又看到$i" > "$_RV/o3.txt"; _o=$(_rv check "$RT" "$_RV/o3.txt" --final); _g=$?; done
n=$((n+1)); { [ $_g -ne 0 ] && echo "$_o" | grep -q '已知判错 0/2 抓到.*非盲作废 2 条'; } || { echo "❌ replay(retro0102): 换题次数用完仍非盲应按没抓到算、FAIL,得 $_o"; fail=$((fail+1)); }
n=$((n+1)); _ra0102="$(dirname "$D")/skills/create-trending-topic/references/review-agent.md"; [ -f "$_ra0102" ] || _ra0102="$HOME/Desktop/FollowDAO-Trend-Topics/skills/create-trending-topic/references/review-agent.md"; [ ! -f "$_ra0102" ] || { ! grep -qE '[0-9] ?条已知判' "$_ra0102" && grep -q '\[非盲\]' "$_ra0102"; } || { echo "❌ review-agent(retro0102): 不应写回放题对错配比、应写 [非盲] 约定"; fail=$((fail+1)); }
cat "$_RV/a.tsv" "$TR/a.tsv" > "$_RV/rvact.tsv"; mkdir -p "$_RV/vk"; cp "$TR/rp1207/$T0.json" "$_RV/vk/"
{ cat "$TR/ok.txt"; printf 'R1|处置有误|[非盲] 查台账看到后续撤题\nR2|处置OK|对\n'; } > "$_RV/void.txt"
n=$((n+1)); _o=$(ACTIONS="$_RV/rvact.tsv" BLIND="$_RV/b.tsv" RVLOG="$_RV/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" REPLAY_DIR="$_RV/vk" "$D/review-verify.sh" "$T0" "$_RV/void.txt" 2>&1); _g=$?
{ [ $_g -ne 0 ] && echo "$_o" | grep -q '^🔁 回放换题:R1 ' && echo "$_o" | grep -q '^- R1(历史题' && ! echo "$_o" | grep -q '已知判' && tail -1 "$_RV/log.tsv" | grep -q '回放换题'; } || { echo "❌ review-verify(retro0102): 复审员自检时非盲行应当场换题并打印新题、不公布成绩,得 $_o"; fail=$((fail+1)); }
# retro1209(20:00 轮复审员连续 3 次 0/2 abort):题库曾取「状态修正」行和「按挑战改好的那一步」当已知判错——应取被挑战的原处置
_RB="$TR/rb1209"; mkdir -p "$_RB"
{ printf '1700000000100\tcreate\t91001\t有诱因-多源\t借前日诱因\t-→甲唱衰后反弹\n1700000000101\tupdate\t91001\t状态修正\t建题后推status=0\t-\n'
  printf '1700000000500\tupdate\t91001\t改归因\t判据=复审员挑战成立:改为板块播报\t甲反弹→板块集体收涨\n1700000000501\tnote\t91001\t复审员挑战\t成立:借前日诱因\t-\n'
  printf '1700000000200\tcreate\t91002\t纯行情-A定则\t备注称撤旧题\t-→乙涨350%%\n1700000000201\tupdate\t91002\t状态修正\t建题后推status=0\t-\n1700000000700\tnote\t91002\t复审员挑战\t成立:备注不实\t-\n'
  printf '1700000000300\tcreate\t91003\t有诱因-多源\t建丙\t-→丙涨5%%\n1700000000301\tupdate\t91003\t状态修正\t建题后推status=0\t-\n'; } > "$_RB/a.tsv"
printf '1\tW1\t91003\t留\t留\t1\n' > "$_RB/b.tsv"
_rb=$(cd "$D" && ACTIONS="$_RB/a.tsv" BLIND="$_RB/b.tsv" python3 -c "
import replay;b,g=replay.bank('1799999999999');d={a[2]:(a[1],a[3]) for a in b+g};print(d['91001'],d['91002'],d['91003'])")
n=$((n+1)); [ "$_rb" = "('create', '有诱因-多源') ('create', '纯行情-A定则') ('create', '有诱因-多源')" ] || { echo "❌ replay(retro1209): 题库应取被挑战的原处置、跳过状态修正与改正动作,得 $_rb"; fail=$((fail+1)); }
# v3.6.1:演练新建题占位题号 NEW-<k> 必须能过台账自取契约(第 44 轮卡在 tr -dc 0-9 把 NEW-1 截成 1)
mkdir -p "$TR/drill"; printf '%s\tcreate\tNEW-1\t有诱因-多源\t演练\t→x\n%s\tupdate\t11001\t改数字-定稿\t演练\ta→b\n' "$T0" "$T0" > "$TR/drill/a.tsv"
printf 'LEDGER=2|0|11001,NEW-1\nAUDITED=2\nSAMPLED=11001,NEW-1\n11001|处置OK|自检:长桥 10:01 A\nNEW-1|处置OK|自检:长桥 10:02 B\n' > "$TR/drill/r.txt"
ACTIONS="$TR/drill/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" "$D/review-verify.sh" "$T0" "$TR/drill/r.txt" >/dev/null 2>&1 \
  || { echo "❌ review-verify: 演练占位题号 NEW-1 应能过台账自取契约(v3.6.1)"; fail=$((fail+1)); }
ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" "$D/review-verify.sh" "$T0" "$TR/win.txt" 2>&1 | grep -q '窗口错' \
  || { echo "❌ review-verify: 窗口错应报「窗口错」根因,不应被「无裁决行」噪音淹掉"; fail=$((fail+1)); }
ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" "$D/review-verify.sh" "$T0" "$TR/susverb.txt" 2>&1 | grep -q '裁决词存疑' \
  || { echo "❌ review-verify: 判「挑战」却理由含肯定词,应报「裁决词存疑」哨兵(v3.0.9)"; fail=$((fail+1)); }
grep -q 'PASS' "$TR/log.tsv" || { echo "❌ review-verify 未落 PASS 到 RVLOG"; fail=$((fail+1)); }
# v3.3.9 ① PASS 即归档到 REPORTS_DIR/review-<run_ts>.md(lark-push 只认这个路径;09-03 起复审落在 /tmp,群里连报 6 天「复审未跑」)
n=$((n+1)); [ -f "$TR/reports/review-$T0.md" ] || { echo "❌ review-verify[归档]: PASS 后应 cp 到 REPORTS_DIR/review-<run_ts>.md"; fail=$((fail+1)); }
# v3.3.9 时间上界:a.tsv 里 T0+2s 的 11003 属下一轮(cl.tsv 说下一轮 T0+1s 开始),不带上界会把它算进来判「未覆盖」
n=$((n+1)); ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" "$D/review-verify.sh" "$T0" "$TR/ok.txt" 2>&1 | grep -q '11003' \
  && { echo "❌ review-verify[上界]: 下一轮起点之后的写操作 11003 不该算进本轮"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$TR/a.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="/dev/null" "$D/review-verify.sh" "$T0" "$TR/ok.txt" >/dev/null 2>&1 \
  && { echo "❌ review-verify[上界·对照]: 没有下一轮起点时应无上界,11003 应被算进来并报未覆盖(否则上一条用例是假通过)"; fail=$((fail+1)); }
# v3.7.20(11-02):干轮(0 写操作)也要归档,否则 Evose challenges 找不到 review-<ts>.md 停下(11-02 演练看门一那轮卡 57 分钟)
n=$((n+1)); : > "$TR/empty.tsv"; rm -f "$TR/reports/review-$((T0+5)).md"
ACTIONS="$TR/empty.tsv" RVLOG="$TR/log.tsv" REPORTS_DIR="$TR/reports" CHECKLOG="$TR/cl.tsv" "$D/review-verify.sh" "$((T0+5))" "$TR/ok.txt" >/dev/null 2>&1 \
  && [ -f "$TR/reports/review-$((T0+5)).md" ] || { echo "❌ review-verify[干轮归档]: 0 写操作 PASS 也应 cp 到 REPORTS_DIR/review-<run_ts>.md"; fail=$((fail+1)); }
# audit1119:零挑战警戒落脚本——此前已连续 ≥2 份复审零「处置有误」,本轮抽样要求从 30% 升到 50%;有一份「处置有误」即恢复 30%
n=$((n+1)); ZR="$TR/zs"; mkdir -p "$ZR/rep"; ZTS=1788700000000   # 12-01:变量原名 TZ——环境里已导出 TZ(Evose 沙箱 evose-round 带 TZ=Asia/Shanghai)时会把后续用例的时区改成非法值(=UTC),cross_day_dup 等按北京时间的用例随之失败
for i in 0 1 2 3 4 5 6 7 8 9; do printf '%s\tcull\t2100%s\t灌水-KOL观点\tz\t-\n' "$ZTS" "$i"; done > "$ZR/a.tsv"
{ printf 'LEDGER=10|0|'; for i in 0 1 2 3 4 5 6 7 8 9; do printf '2100%s,' "$i"; done; printf '\nAUDITED=10\nSAMPLED=21000,21001,21002,21003\n'
  for i in 0 1 2 3 4 5 6 7 8 9; do printf '2100%s|处置OK|自检:长桥 10:04 原句\n' "$i"; done; } > "$ZR/r.txt"
printf 'x|处置OK|y\n' > "$ZR/rep/review-1.md"; printf 'x|处置OK|y\n' > "$ZR/rep/review-2.md"
o=$(ACTIONS="$ZR/a.tsv" RVLOG="$ZR/log.tsv" REPORTS_DIR="$ZR/rep" CHECKLOG=/dev/null "$D/review-verify.sh" "$ZTS" "$ZR/r.txt" 2>&1); g=$?
{ [ "$g" = 1 ] && echo "$o" | grep -q '升至 50%'; } || { echo "❌ review-verify[零挑战升抽样]: 连续 2 份零挑战后抽 4/10 应 FAIL 并提示升至 50%"; fail=$((fail+1)); }
sleep 1; printf 'x|处置有误|y\n' > "$ZR/rep/review-3.md"; rm -f "$ZR/rep/review-$ZTS.md"
ACTIONS="$ZR/a.tsv" RVLOG="$ZR/log.tsv" REPORTS_DIR="$ZR/rep" CHECKLOG=/dev/null "$D/review-verify.sh" "$ZTS" "$ZR/r.txt" >/dev/null 2>&1 \
  || { echo "❌ review-verify[零挑战升抽样·对照]: 最近一份有「处置有误」,抽 4/10(≥30%)应 PASS"; fail=$((fail+1)); }
# retro1119:补审重写复审文件后首审的「处置有误」丢失(11-19 17:38 3876)——台账「复审员挑战」note 落在该份复审 run_ts 之后也算挑战,不升 50%
n=$((n+1)); ZR2="$TR/zs2"; mkdir -p "$ZR2/rep"; TZ2=1788800000000
cp "$ZR/r.txt" "$ZR2/r.txt"; sed "s/^$ZTS/$TZ2/" "$ZR/a.tsv" > "$ZR2/a.tsv"
printf 'x|处置OK|y\n' > "$ZR2/rep/review-1788600000000.md"; printf 'x|处置OK|y\n' > "$ZR2/rep/review-1788700000000.md"
printf '1788700000500\tnote\t3876\t复审员挑战\t成立:撤因码不对\t-\n' >> "$ZR2/a.tsv"
ACTIONS="$ZR2/a.tsv" RVLOG="$ZR2/log.tsv" REPORTS_DIR="$ZR2/rep" CHECKLOG=/dev/null "$D/review-verify.sh" "$TZ2" "$ZR2/r.txt" >/dev/null 2>&1 \
  || { echo "❌ review-verify[零挑战·台账挑战note]: 上一份复审归档全OK但台账有「复审员挑战」note,不该算零挑战,抽 4/10 应 PASS"; fail=$((fail+1)); }
n=$((n+1)); grep -v '复审员挑战' "$ZR2/a.tsv" > "$ZR2/a2.tsv"; rm -f "$ZR2/rep/review-$TZ2.md"
ACTIONS="$ZR2/a2.tsv" RVLOG="$ZR2/log.tsv" REPORTS_DIR="$ZR2/rep" CHECKLOG=/dev/null "$D/review-verify.sh" "$TZ2" "$ZR2/r.txt" >/dev/null 2>&1 \
  && { echo "❌ review-verify[零挑战·台账挑战note·对照]: 去掉挑战 note 后两份全OK,应升 50% 并 FAIL"; fail=$((fail+1)); }
# retro1119:①前台英文标题自动翻译译错事实(3891 指示价→opened、美光→US stocks;14167 crypto 题称 stock)②tradfi 纯行情题拿 degraded 当无诱因(INSM 漏彭博并购报道)
_en=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
f=lambda *a:len(t.en_title_warns(*a))
print(f('ANT指示开盘价100美元，美光盘中涨5.6%','ANT opened at \$100, and the price rose 5.6% intraday.'),
      f('美光盘中涨5.6%，Anthropic预示开盘价100美元','US stocks rose 5.6% mid-day, with Anthropic indicating an opening price of \$100.'),
      f('MU盘中涨5.6%，Anthropic预示开盘价100美元','MU rose 5.6% intraday, with Anthropic indicating an opening price of \$100.'),
      f('Sky池子无法提款且被指涉朝鲜资金，24小时跌17%','Sky Pools is unable to process withdrawals; its stock price has fallen 17% in 24 hours.','crypto'),
      f('拼多多Q3利润超预期，PDD盘中涨12%','Pinduoduo Q3 profits beat; PDD rose 12% intraday.'),
      bool(t.degraded_nocause('纯行情-A定则','tradfi','news 无相关报道(degraded)')), t.degraded_nocause('纯行情-A定则','tradfi','degraded;复查:长桥news 无'),
      t.degraded_nocause('纯行情-A定则','tradfi','查不到诱因,降级板块播报'))")
n=$((n+1)); [ "$_en" = "1 1 0 1 0 True None None" ] || { echo "❌ retro1119: 英文标题译错哨兵/降级当无诱因拦截判定不对,得 $_en"; fail=$((fail+1)); }
# retro1120:①3916「盘中曾涨34%」用的是开盘价→「一度/曾涨跌X%」备注须写盘中高/低价 ②14195 时效问题记成「重复-同标的」并凑了不同事件的留存题 id
_r20=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
b=lambda x:x is not None
g=lambda i:{'status':0}
print(b(t.intraday_extreme('Anthropic首日收涨17%，盘中曾涨34%','盘中=111.5/83;ET『shares opening at 111.50』')),
      b(t.intraday_extreme('Intuit下调全年营收指引，INTU盘中一度跌8.4%','长桥开盘284.34、盘中低284.06/前收310.02')),
      b(t.intraday_extreme('比特币一度跌破6.2万美元，创2个月新低','币安合约最低61375.2')),
      b(t.intraday_extreme('Anthropic首日高开34%，收涨17%','开盘111.5')),
      b(t.dup_target('重复-同标的','判据=闸:时效(发布时效:刷新超4h不建);BTC跌势由14183承接',14195,g)),
      b(t.dup_target('重复-同标的','判据=闸:去重+时效:同标的系统题10000003922承接',14187,g)),
      t.en_readback.__defaults__[-1])")
n=$((n+1)); [ "$_r20" = "True False False False True False 16" ] || { echo "❌ retro1120: 一度/曾极值须写盘中高低价、时效撤题不得记重复、英文回读等待 16 秒,得 $_r20"; fail=$((fail+1)); }
# retro1121:①degraded_nocause 扩到 crypto ②成交额格只记录不放行(log-action 放行 成交额✓) ③豁免只在检查真触发时计数 ④tradfi 单日≥50% 提示查拆股
_r21=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
class A: pass
a=A();a.rc='预告题';a.title='美国10月CPI将于周二公布'
b=A();b.rc='承接更新';b.title='X报5美元'
c=A();c.rc='改数字-定稿';c.title='X报5美元'
W=t.WAIVER_APPLIES
print(bool(t.degraded_nocause('纯行情-A定则','crypto','news degraded 0条')), t.degraded_nocause('纯行情-A定则','crypto','degraded;复查:长桥 无'),
      W['succession_price_leg'](a), W['succession_price_leg'](b), 'price_only' not in W,
      bool(t.split_hint('tradfi',['SNDK=88.55/755.16'])), t.split_hint('tradfi',['SNDK=79.24/94.395']), t.split_hint('crypto',['AKE=0.0048/0.0097']),
      bool(t.meme_rc('缺价格腿','四查:幅度✗ 成交额✓ 市值关口✗ 硬事件✗ x')))")
n=$((n+1)); [ "$_r21" = "True None False True True True None None True" ] || { echo "❌ retro1121: crypto降级拦、豁免计数口径、拆股提示、成交额只记录 判定不对,得 $_r21"; fail=$((fail+1)); }
# retro1121b:用户定 C——crypto 纯行情「24小时涨跌」题标题带成交额、建题带 desc;BTC/ETH 关口题与 tradfi 不受此限
_r21b=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
b=lambda x:x is not None
print(b(t.crypto_vol_desc('纯行情-A定则','crypto','ZEC 24小时跌16%','')),
      b(t.crypto_vol_desc('纯行情-A定则','crypto','ZEC 24小时跌16%，币安合约成交20亿美元','')),
      b(t.crypto_vol_desc('纯行情-A定则','crypto','ZEC 24小时跌16%，币安合约成交20亿美元','现价728…')),
      b(t.crypto_vol_desc('纯行情-A定则','crypto','比特币一度跌破5.8万美元，创26个月新低','')),
      b(t.crypto_vol_desc('纯行情-A定则','tradfi','MARA收跌19%','')),
      b(t.crypto_vol_desc('有诱因-多源','crypto','X上线币安，24小时涨60%','')))")
n=$((n+1)); [ "$_r21b" = "True True False False False False" ] || { echo "❌ retro1121b: crypto 纯行情题标题成交额+desc 检查判定不对,得 $_r21b"; fail=$((fail+1)); }
# retro1122:①错标改对后 72h 内每轮回看(14216 被系统改回)②已知休市日不许挂开盘复查 ③desc 不写内部用语
_R22=$(mktemp -d); _n22=$(($(date +%s)*1000))
printf '%s\n' "$((_n22-3600000))	r	1	错标	下游挂到 FLP" "$((_n22-3500000))	r	2	错标	误报" "$((_n22-3400000))		2	误报更正	检测器" "$((_n22-400000000))	r	3	错标	超72h" "$((_n22-3600000))	r	4	OK	正常" > "$_R22/ds.log"
printf '%s' '[{"title":"Chainflip theft","asset_type":"crypto","asset_types":["FLP"],"content":"x"}]' > "$_R22/feed.json"
printf '%s' '[{"id":1,"domain":"crypto","status":0,"title":"Chainflip被盗，代币FLIP","title_en":"Chainflip theft","keywords":"FLIP"}]' > "$_R22/tps.json"
: > "$_R22/a.tsv"
_o22=$(ACTIONS="$_R22/a.tsv" DOWNSTREAM_FEED="$_R22/feed.json" DOWNSTREAM_TOPICS="$_R22/tps.json" DOWNSTREAM_LOG="$_R22/ds.log" DS_CLASH="$_R22/c.tsv" python3 "$D/downstream.py" "$_n22" 2>&1); _rc22=$?
n=$((n+1)); { [ "$_rc22" = 2 ] && echo "$_o22" | grep -q '错标回看.*: 1$' && echo "$_o22" | grep -q '回读=1 匹配=1 错标=1'; } || { echo "❌ retro1122①: 近72h错标题(扣误报/超时)应回看且复发退出2: $_o22"; fail=$((fail+1)); }
_e22(){ EV_DIR="$_R22" "$D/event.sh" add "$@" >/dev/null; echo -n "$? "; }
_h22="$(_e22 2026-11-23 review 日韩开盘反应 09:40 — 看9984)$(_e22 2026-11-23 review 韩股开盘 09:40 — 日本休市不看日股)$(_e22 2026-11-24 review 东京开盘 09:40 — 看9984.T)$(_e22 2026-11-23 review 台股开盘 09:40 — 看TWII)$(_e22 2026-11-26 review NVDA盘前 17:30 — 复查)"
n=$((n+1)); [ "$_h22" = "1 0 0 0 1 " ] || { echo "❌ retro1122②: 休市日开盘复查应拦(期望 1 0 0 0 1): $_h22"; fail=$((fail+1)); }
_d22=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
print(t.desc_wording('建题时数据：ZEC现价764美元') is not None, t.desc_wording('发布时数据：ZEC现价764美元') is None, t.desc_wording('') is None)")
n=$((n+1)); [ "$_d22" = "True True True" ] || { echo "❌ retro1122③: desc 内部用语应拦,得 $_d22"; fail=$((fail+1)); }
rm -rf "$_R22"
# retro1123:相对日期词(今晚/明晚)过零点错位——lint 提示;「周X+N点」认作预告形态不报缺价格
_l23=$(cd "$D" && python3 -W ignore -c "
import lint
f=lambda t:[x[1] for x in lint.lint_title(t,'crypto')]
print('相对日期词' in f('OKX与ICE代币化证券平台今晚上线，首批仅6只股票'), '相对日期词' in f('Monad明晚22点解锁166亿枚MON，为流通量1.4倍'), '相对日期词' not in f('Monad周二22点解锁166亿枚MON，为流通量1.4倍'), '双要素-缺价格' not in f('Monad周二22点解锁166亿枚MON，为流通量1.4倍'))")
n=$((n+1)); [ "$_l23" = "True True True True" ] || { echo "❌ retro1123: 相对日期词应提示、周X+N点应认作预告,得 $_l23"; fail=$((fail+1)); }
# Q21(11-27 用户定):相对日期词由提示升为拦截——10000004068「纳指期货较周三收盘涨2.9%，美股今晚半日市」WARN 期间照写上线
_q21=$(cd "$D" && python3 -W ignore -c "
import lint
g=lambda t:[x[0] for x in lint.lint_title(t,'tradfi') if x[1]=='相对日期词']
print(g('纳指期货较周三收盘涨2.9%，美股今晚半日市')==['FAIL'], g('纳指期货较周三收盘涨2.9%，美股周五半日市')==[])")
n=$((n+1)); [ "$_q21" = "True True" ] || { echo "❌ Q21: 相对日期词应 FAIL 拦截、写周X应放行,得 $_q21"; fail=$((fail+1)); }
_c23=$(cd "$D" && python3 -W ignore -c "
import coverage as c
v,_=c.covered('MARA',set(),[],['弃建|MARA|矿企普涨;BTC 24h +4.5%|2026-11-23'],17.2,10)
w,_=c.covered('MARA',set(),[],['弃建|MARA|盘中+17.2%,矿企普涨|2026-11-23'],17.2,10)
print(v is None and '4.5%' in c.REJECT_WHY.get('MARA',''), w=='弃建')")
n=$((n+1)); [ "$_c23" = "True True" ] || { echo "❌ retro1123②: 弃建因别的标的读数被拒时应给原因、写本标的读数应认,得 $_c23"; fail=$((fail+1)); }
# retro1124:①非meme写四查行不自动改撤因码 ②亚股收盘后20分钟内读数提示未定格
_m24=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
q='四查: 幅度✗ 成交额✗ 市值关口✗ 硬事件✗'
print(t.meme_rc_fix('缺价格腿', q+';非meme,治理投票无价格反应')[0]=='缺价格腿', t.meme_rc_fix('缺价格腿', q)[0]=='缺诱因-未达线')
import pct
print(pct.settle_warn('^KS11',14*60+48) is not None, pct.settle_warn('^KS11',14*60+50) is None, pct.settle_warn('2330.TW',13*60+35) is not None, pct.settle_warn('NVDA',14*60+35) is None)" | tr '\n' ' ')
n=$((n+1)); [ "$_m24" = "True True True True True True " ] || { echo "❌ retro1124: 非meme不改码/收盘定格提示,得 $_m24"; fail=$((fail+1)); }
# retro1125:「23:00轮自审七查:…」带轮次前缀的例行留痕被 retro 误记成「自审发现·价格腿」错误
_r25=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('r','retro.py');r=u.module_from_spec(s);s.loader.exec_module(r)
print(r.routine_self('自审七查:①横向…'), r.routine_self('23:00轮自审七查:①横向…④价格腿:新建均有'), r.routine_self('b0 视野缺口(本轮自审七查撞见):缺价格腿'), r.routine_self(''))" | tr '\n' ' ')
n=$((n+1)); [ "$_r25" = "True True False False " ] || { echo "❌ retro1125: 带轮次前缀的自审七查留痕应认作例行、正文提到七查的真发现照算,得 $_r25"; fail=$((fail+1)); }
# audit1119:tw-dump.py 替代 A1 haiku 子进程——按时间倒序、--since 截断、截断警告原样带出
n=$((n+1)); TWD=$(mktemp -d)
cat > "$TWD/p.json" <<'TWJ'
[{"results":[{"author":{"userName":"aa"},"createdAt":"Thu Nov 19 02:00:00 +0000 2026","likeCount":5,"retweetCount":1,"replyCount":0,"text":"新的一条"},
             {"author":{"userName":"bb"},"createdAt":"Thu Nov 19 01:00:00 +0000 2026","likeCount":1,"retweetCount":0,"replyCount":2,"text":"旧的一条"}],
  "meta":{"filters_applied":{"has_next_page":true,"next_cursor":"c1"},"warnings":[{"message":"showing 2/9"}]}},
 {"results":[{"author":{"userName":"cc"},"createdAt":"Thu Nov 19 03:00:00 +0000 2026","likeCount":0,"retweetCount":0,"replyCount":0,"text":"第二页最新"}],"meta":{}}]
TWJ
o=$(TW_FAKE="$TWD/p.json" "$D/tw-dump.py" L1 --n 5)
{ echo "$o" | head -1 | grep -q '11/19 11:00\] @cc' && echo "$o" | grep -q '截断警告: showing 2/9' && echo "$o" | grep -q 'TWDUMP: list=L1 取到=3 输出=3'; } \
  || { echo "❌ tw-dump: 应按北京时间倒序输出 3 条并带截断警告"; fail=$((fail+1)); }
o=$(TW_FAKE="$TWD/p.json" "$D/tw-dump.py" L1 --since 1795050000000)
{ echo "$o" | grep -q '@aa' && ! echo "$o" | grep -q '@bb'; } || { echo "❌ tw-dump: --since 应滤掉早于时间戳的推"; fail=$((fail+1)); }
# 12-20:上游换 TwtAPI——字段 snake_case(created_at/screen_name/favorite_count),空列表 results=null 不崩
n=$((n+1))
cat > "$TWD/q.json" <<'TWJ'
[{"results":[{"author":{"screen_name":"dd"},"created_at":"Sun Dec 20 11:07:46 +0000 2026","favorite_count":7,"retweet_count":2,"reply_count":3,"text":"新格式"}],"meta":{}},
 {"results":null,"meta":{}}]
TWJ
o=$(TW_FAKE="$TWD/q.json" "$D/tw-dump.py" L2 --n 5)
{ echo "$o" | grep -q '12/20 19:07\] @dd | 👍7 🔁2 💬3 | 新格式' && echo "$o" | grep -q 'TWDUMP: list=L2 取到=1 输出=1'; } \
  || { echo "❌ tw-dump[TwtAPI]: 新字段应解析、results=null 不崩,得 $o"; fail=$((fail+1)); }
# v3.7.20(11-02):event.sh defer——未到时点延后:状态仍待办(不带 --since 照列),due --since <run_ts> 扣出并报 DEFERRED
n=$((n+1)); EVD=$(mktemp -d); td=$(date +%F)
for k in 事件甲 事件乙; do EV_DIR="$EVD" "$D/event.sh" add "$td" review "$k" 23:00 - 测试 >/dev/null; done
S0=$(date +%s)000; EV_DIR="$EVD" "$D/event.sh" defer 事件甲 "未到时点 23:00" >/dev/null
o=$(EV_DIR="$EVD" "$D/event.sh" due --since "$S0"); o2=$(EV_DIR="$EVD" "$D/event.sh" due)
echo "$o" | grep -q '^DUE=1$' && echo "$o" | grep -q '^DEFERRED=1$' && echo "$o2" | grep -q '^DUE=2$' && ! echo "$o2" | grep -q DEFERRED \
  || { echo "❌ event.sh defer: 期望 due --since 得 DUE=1/DEFERRED=1、不带 --since 得 DUE=2: $(echo "$o" | tail -2 | tr '\n' ' ')"; fail=$((fail+1)); }
rm -rf "$EVD"
rm -rf "$TR"

# v3.1.0 b0-cull.py 的 meme 铁律:crypto 小币 + rc 不在三类 → 必须拦下转人工;主流标的/tradfi/三类rc → 放行
n=$((n+1))
BT="/tmp/bc.$$"; mkdir -p "$BT"
cat > "$BT/b0.json" <<'JSON'
[{"id":9001,"domain":"crypto","title":"SHROOM市值逼近2000万美元，短线风险加剧？","keywords":"SHROOM","status":0},
 {"id":9002,"domain":"crypto","title":"LTC突破DSMA 200，短线能否延续反弹？","keywords":"LTC","status":0},
 {"id":9003,"domain":"tradfi","title":"某股涨7%","keywords":"XYZ","status":0}]
JSON
# v3.1.4 改用环境变量注入,不再 mock os.path.expanduser——旧写法的 lambda 里调用了自己刚替换掉的
#   os.path.expanduser,只有一次调用时侥幸没暴露;加了 majors.json 后变成第二次调用即无限递归。
BC_OUT=$(cd "$D" && B0JSON="$BT/b0.json" python3 - <<'PYEOF'
import sys,os,json,importlib.util
spec=importlib.util.spec_from_file_location("bc",os.path.expanduser("~/.trend-scout/b0-cull.py"))
m=importlib.util.module_from_spec(spec)
import unittest.mock as um
with um.patch.dict(sys.modules,{"b0_fetch":um.MagicMock()}):
    spec.loader.exec_module(m)
print("A",sorted(m._meme_guard(["9001","9002","9003"],"缺价格腿")))
print("B",sorted(m._meme_guard(["9001"],"事实错误-数字")))
print("C",sorted(m._meme_guard(["9999"],"缺价格腿")))
print("D",sorted(m._meme_guard(["9001"],"灌水-KOL观点")))
PYEOF
)
echo "$BC_OUT" | grep -q "^A \['9001'\]$" || { echo "❌ b0-cull meme闸: 应只拦 9001(小币),放行 9002(LTC主流)/9003(tradfi);实得 $(echo "$BC_OUT"|grep '^A ')"; fail=$((fail+1)); }
echo "$BC_OUT" | grep -q "^B \[\]$"       || { echo "❌ b0-cull meme闸: rc 落三类时应全放行;实得 $(echo "$BC_OUT"|grep '^B ')"; fail=$((fail+1)); }
echo "$BC_OUT" | grep -q "^C \['9999'\]$" || { echo "❌ b0-cull meme闸: 快照里查不到的 id 应保守转人工;实得 $(echo "$BC_OUT"|grep '^C ')"; fail=$((fail+1)); }
echo "$BC_OUT" | grep -q "^D \[\]$" || { echo "❌ b0-cull meme闸(v3.1.1): 形态明确的撤因(灌水-KOL观点)不该走 meme 闸,应放行;实得 $(echo "$BC_OUT"|grep '^D ')"; fail=$((fail+1)); }
rm -rf "$BT"

# v3.1.2 log-action.sh 的 meme 闸判据=题目本身,不再看备注文本(自证式闸的根治)
n=$((n+1))
LT="/tmp/la.$$"; mkdir -p "$LT"
cat > "$LT/b0.json" <<'JSON'
[{"id":99990101,"domain":"crypto","title":"SHROOM市值2000万","keywords":"SHROOM","status":0},
 {"id":99990102,"domain":"crypto","title":"LTC突破均线","keywords":"LTC","status":0},
 {"id":99990103,"domain":"crypto","title":"华为小米联手布局Web3？","keywords":"华为,小米","status":0},
 {"id":99990104,"domain":"crypto","title":"牛来还能涨吗？","keywords":"币安,牛来","status":0}]
JSON
# ①备注里出现「meme」但 rc 是形态类(灌水-KOL观点)→ 必须放行(09-06 实录:解释「这不是meme」反被拦)
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json"   "$D/log-action.sh" cull 99990101 灌水-KOL观点 '这不是 meme 题,纯 KOL 口水' >/dev/null 2>&1
la1=$?
# v3.1.3 泄漏哨兵:测试写操作绝不能落进真台账/真快照(09-06 实录两次污染;v3.1.9 改用 9999xxxx 专用段)
grep -qE "9999[0-9]{4}" "$D/actions.tsv" "$D/snapshots.tsv" "$D/actions-rejected.tsv" "$D/check-hits.tsv" 2>/dev/null \
  && { echo "❌ 回归污染生产数据:测试 id(9999xxxx 段)出现在真 actions.tsv/snapshots.tsv/actions-rejected.tsv——检查被测脚本的写入路径是否全部可注入。**测试 id 一律用 9999xxxx 八位段**:v3.1.3 只盯死 9101/9102,09-07 手工验证用 99999 又污染一次;改成通用的 9xxx 又误报(snapshots 里 id=9725 是 08-22 的真题)——按「像不像测试 id」猜必然两头错,只能约定专用段"; fail=$((fail+1)); }
# ②crypto 小币 + rc=缺价格腿 + 备注不含三类 → 必须拒
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json"   "$D/log-action.sh" cull 99990101 缺价格腿 '去掉问号后无可核事件' >/dev/null 2>&1
la2=$?
# ③主流标的 LTC + rc=缺价格腿 → 必须放行
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json"   "$D/log-action.sh" cull 99990102 缺价格腿 '技术指标穿越非可核事件' >/dev/null 2>&1
la3=$?
[ "$la1" = "0" ] || { echo "❌ log-action meme闸(v3.1.2): 备注含「meme」但 rc 为形态类应放行(exit 0),实得 $la1"; fail=$((fail+1)); }
[ "$la2" = "1" ] || { echo "❌ log-action meme闸(v3.1.2): crypto 小币+缺价格腿撤因应拒(exit 1),实得 $la2"; fail=$((fail+1)); }
[ "$la3" = "0" ] || { echo "❌ log-action meme闸(v3.1.2): 主流标的 LTC 不受小市值铁律约束,应放行(exit 0),实得 $la3"; fail=$((fail+1)); }
# v3.4.4(P0-2) 作用域:无代币标的的题(华为,小米)不受铁律 → 放行;中文名代币(牛来)仍受保护 → 拒;两个工具判定一致
n=$((n+1))
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json" "$D/log-action.sh" cull 99990103 缺价格腿 '去掉问号后无可核事件' >/dev/null 2>&1
[ "$?" = "0" ] || { echo "❌ meme闸作用域(v3.4.4): 关键词无代币(华为,小米)的题不该被 meme 铁律拦"; fail=$((fail+1)); }
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json" "$D/log-action.sh" cull 99990104 缺价格腿 '去掉问号后无可核事件' >/dev/null 2>&1
[ "$?" = "1" ] || { echo "❌ meme闸作用域(v3.4.4): 中文名代币(牛来)仍应受 meme 铁律保护"; fail=$((fail+1)); }
B0JSON="$LT/b0.json" "$D/b0-cull.py" --rc 缺价格腿 --note x --dry 99990103 99990104 2>&1 | grep -q '✋ 99990104' && ! B0JSON="$LT/b0.json" "$D/b0-cull.py" --rc 缺价格腿 --note x --dry 99990103 99990104 2>&1 | grep -q '✋ 99990103' \
  || { echo "❌ meme闸作用域(v3.4.4): b0-cull 与 log-action 判定不一致(应拦 99990104 放 99990103)"; fail=$((fail+1)); }
# v3.1.4(提案5-3) 单一事实源:改 majors.json 必须同时改变 b0-cull.py 与 log-action.sh 两处的行为。
#   造一份只含 ZZZTEST 的白名单 → LTC 从"主流"变成"小币",两个工具都应改判,证明没有内嵌副本残留。
printf '{"majors":["ZZZTEST"]}' > "$LT/m.json"
MAJORS_JSON="$LT/m.json" B0JSON="$LT/b0.json" "$D/b0-cull.py" --rc 缺价格腿 --note x --dry 99990102 2>&1 | grep -q '✋ 99990102' \
  || { echo "❌ 单一事实源(b0-cull): 换掉 majors.json 后 LTC 应改判为小币被拦,说明仍有内嵌副本"; fail=$((fail+1)); }
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json" MAJORS_JSON="$LT/m.json" \
  "$D/log-action.sh" cull 99990102 缺价格腿 '技术指标穿越非可核事件' >/dev/null 2>&1
[ "$?" = "1" ] || { echo "❌ 单一事实源(log-action): 换掉 majors.json 后 LTC 应改判为小币被拒,说明仍有内嵌副本"; fail=$((fail+1)); }
rm -rf "$LT"
# v3.6.1(09-29 用户裁决＋留撤测评) 疑问句①对 meme 照常生效:小币+疑问句-悬念 两个工具都必须放行,缺价格腿仍拦
n=$((n+1))
LT="/tmp/la361.$$"; mkdir -p "$LT"
printf '[{"id":99990105,"domain":"crypto","title":"SHROOM情绪升温，能否引爆新行情？","keywords":"SHROOM","status":0}]' > "$LT/b0.json"
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json" "$D/log-action.sh" cull 99990105 疑问句-悬念 '去掉问号后只剩悬念' >/dev/null 2>&1
[ "$?" = "0" ] || { echo "❌ v3.6.1 疑问句①对 meme 生效: log-action 应放行 小币+疑问句-悬念"; fail=$((fail+1)); }
B0JSON="$LT/b0.json" "$D/b0-cull.py" --rc 疑问句-悬念 --note x --dry 99990105 2>&1 | grep -q '✋ 99990105' \
  && { echo "❌ v3.6.1 疑问句①对 meme 生效: b0-cull 不应拦 小币+疑问句-悬念"; fail=$((fail+1)); }
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json" "$D/log-action.sh" cull 99990105 缺价格腿 '无价格反应' >/dev/null 2>&1
[ "$?" = "1" ] || { echo "❌ v3.6.1 边界: 小币+缺价格腿 仍应被 meme 铁律拒"; fail=$((fail+1)); }
# v3.6.2(09-30 用户定收紧 meme 铁律):四查全否才放行;任一为 ✓ 或缺四查行 → 拒;新撤因在枚举内;机械撤不收新撤因
n=$((n+1))
LA="ACTIONS=$LT/a.tsv SNAPSHOTS=$LT/s.tsv REJ=$LT/rej.tsv B0JSON=$LT/b0.json"
env $LA "$D/log-action.sh" cull 99990105 缺诱因-未达线 '四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗ 24h涨5%无事件' >/dev/null 2>&1
[ "$?" = "0" ] || { echo "❌ v3.6.2 四查: 小币+缺诱因-未达线+四查全否 应放行"; fail=$((fail+1)); }
env $LA "$D/log-action.sh" cull 99990105 缺价格腿 '四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗ 纯公告无价格' >/dev/null 2>&1
[ "$?" = "0" ] || { echo "❌ v3.6.2 四查: 小币+缺价格腿+四查全否 应放行"; fail=$((fail+1)); }
env $LA "$D/log-action.sh" cull 99990105 缺诱因-未达线 '四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✓ 上线币安现货' >/dev/null 2>&1
[ "$?" = "1" ] || { echo "❌ v3.6.2 四查: 硬事件✓ 应拒(该留)"; fail=$((fail+1)); }
env $LA "$D/log-action.sh" cull 99990105 缺诱因-未达线 '24h只涨5%没有事件所以撤掉' >/dev/null 2>&1
[ "$?" = "1" ] || { echo "❌ v3.6.2 四查: 缺四查行 应拒"; fail=$((fail+1)); }
"$D/log-action.sh" codes 2>/dev/null | grep -qx '  缺诱因-未达线' || { echo "❌ v3.6.2: 撤因枚举缺「缺诱因-未达线」"; fail=$((fail+1)); }
B0JSON="$LT/b0.json" "$D/b0-cull.py" --rc 缺诱因-未达线 --note x --dry 99990105 2>&1 | grep -q '不是机械撤允许的撤因' || { echo "❌ v3.6.2: b0-cull 机械撤不应接受「缺诱因-未达线」"; fail=$((fail+1)); }


# v3.1.5(提案5-2) 机审⑥ 价格动作前置检查:形态命中但有真实价格动作的,必须剔出撤候选(A闸「一律留」优先)
n=$((n+1))
QT="/tmp/q.$$"; mkdir -p "$QT"
cat > "$QT/b0.json" <<'JSON'
{"total":2,"topics":[
 {"id":8001,"domain":"crypto","title":"ARB链上日费收入创新高，7日累计达11亿美元","keywords":"ARB","status":2,"created_at":"2026-09-06 18:00:00"},
 {"id":8002,"domain":"crypto","title":"某小币市值突破2000万美元，热度升温","keywords":"NOSUCHCOIN","status":2,"created_at":"2026-09-06 18:00:00"}]}
JSON
printf '{"ARB":44.38}' > "$QT/q.json"
QO=$(QUOTES_JSON="$QT/q.json" "$D/b0-audit.sh" "$QT/b0.json" --since 0 2>&1)
echo "$QO" | grep -q '✋ 8001' \
  || { echo "❌ 机审⑥价格前置(v3.1.5): ARB 24h+44% 应被剔出撤候选并标 ✋,实际仍在候选里(09-06 误撤实录的正是这条)"; fail=$((fail+1)); }
echo "$QO" | grep -qE "b0-cull.py --rc 灌水-vanity指标 --note '机审⑥形态命中' 8002$" \
  || { echo "❌ 机审⑥价格前置(v3.1.5): 无价格动作的 8002 应仍留在撤候选命令行里"; fail=$((fail+1)); }
echo "$QO" | grep -q '8001' && echo "$QO" | grep -E "机械撤候选' .*8001" >/dev/null \
  && { echo "❌ 机审⑥价格前置(v3.1.5): 8001 不该出现在可执行的 b0-cull 命令行里"; fail=$((fail+1)); }
QE=$(QUOTES_JSON=/dev/null "$D/b0-audit.sh" "$QT/b0.json" --since 0 2>&1)
echo "$QE" | grep -q '行情表为空' \
  || { echo "❌ 机审⑥价格前置(v3.1.5): 行情拉不到时必须输出降级警告,否则会静默退化成旧行为"; fail=$((fail+1)); }
echo "$QE" | grep -q '✋ 8001' \
  && { echo "❌ 机审⑥价格前置(v3.1.5): 行情为空时不得声称某条有价格动作"; fail=$((fail+1)); }
# v3.4.9(09-20 Evose 第十六轮实录):行情表为空时 ⑥ 仍吐出可直接粘贴执行的 b0-cull 命令,
#   ⚠️ 只是段尾一行提示 —— 等于把「没查过」的候选做成一键撤题。现在这种候选照列但不进命令行。
echo "$QE" | grep -q "b0-cull.py --rc" \
  && { echo "❌ 机审⑥降级(v3.4.9): 行情表为空时不得给出可执行的 b0-cull 批量命令"; fail=$((fail+1)); }
echo "$QE" | grep -q '未检查' \
  || { echo "❌ 机审⑥降级(v3.4.9): 行情表为空时每条候选都要标「未检查」"; fail=$((fail+1)); }
echo "$QE" | grep -q '8002' \
  || { echo "❌ 机审⑥降级(v3.4.9): 没查成不等于不列,候选本身仍要留在清单里(v3.1.5「仍留在候选里但标注」)"; fail=$((fail+1)); }
echo "$QE" | grep -qE '^AUDIT:.*机械撤候选=2\(未检查=2\)' \
  || { echo "❌ 机审⑥降级(v3.4.9): AUDIT 行要带「未检查」计数,否则只看汇总看不出这轮降级过"; fail=$((fail+1)); }
rm -rf "$QT"

# v3.4.9(09-20 Evose 第十六轮实录):③ 聚簇按 keywords 的大写键归组,同一条题的 ZAMA/Zama
#   会 upper 成同一个键被 append 两次,于是出 [ZAMA]×2 而两行是同一个 id,聚簇组也虚增。
n=$((n+1))
CT="/tmp/c.$$"; mkdir -p "$CT"
cat > "$CT/b0.json" <<'JSON'
{"total":2,"topics":[
 {"id":8101,"domain":"crypto","title":"Zama机密金库扩至21个，ZAMA涨29%","keywords":"ZAMA,Zama,Morpho,机密金库","status":0,"created_at":"2026-09-06 18:00:00"},
 {"id":8102,"domain":"crypto","title":"某币收涨3%，报1美元","keywords":"OTHER","status":0,"created_at":"2026-09-06 18:00:00"}]}
JSON
CO=$("$D/b0-audit.sh" "$CT/b0.json" --since 0 2>&1)
echo "$CO" | grep -q '\[ZAMA\] ×2' \
  && { echo "❌ ③聚簇去重(v3.4.9): 同一条题的 ZAMA/Zama 不该聚成 ×2 的假簇"; fail=$((fail+1)); }
echo "$CO" | grep -qE '^AUDIT:.*聚簇组=0' \
  || { echo "❌ ③聚簇去重(v3.4.9): 只有一条题时聚簇组应为 0"; fail=$((fail+1)); }
rm -rf "$CT"

# v3.4.10(用户 09-20 裁定) 价格腿 = 涨跌%/涨停/翻倍/腰斩 或 静态报价「报X」。
#   09-20 Evose 第十六轮审核员指出 12497「ZEC报1470美元」、12449「UNI报8.77美元」带价格腿却进了 ⑥。
#   「财报/季报/年报/月报/周报/日报 + 数字」不是报价,不得误判成价格腿。
n=$((n+1))
for _t in "某链宣布集成某协议，XYZ报3.5美元" "某协议升级，ABC收报223.54美元" "某链推出新功能，DEF报91.6"; do
  python3 "$D/lint.py" title "$_t" >/dev/null 2>&1
  python3 - "$D" "$_t" <<'PYQ' || { echo "❌ 价格腿(v3.4.10): 「$_t」含静态报价,junk_class 应返回 None"; fail=$((fail+1)); }
import importlib.util,sys
spec=importlib.util.spec_from_file_location('lint',sys.argv[1]+'/lint.py')
m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
sys.exit(0 if m.junk_class(sys.argv[2]) is None else 1)
PYQ
done
for _t in "某公司宣布季报3.5亿美元" "某公司宣布财报2亿美元"; do
  python3 - "$D" "$_t" <<'PYQ' || { echo "❌ 价格腿(v3.4.10): 「$_t」的「季报/财报+数字」不是报价,应仍判为灌水候选"; fail=$((fail+1)); }
import importlib.util,sys
spec=importlib.util.spec_from_file_location('lint',sys.argv[1]+'/lint.py')
m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
sys.exit(0 if m.junk_class(sys.argv[2]) is not None else 1)
PYQ
done
# PCT 不得被放宽:tradfi「报X美元」无涨跌% 时不该触发「时段前缀」闸
python3 "$D/lint.py" title "某股收报223.54美元" tradfi 2>&1 | grep -q '时段前缀' \
  && { echo "❌ 价格腿(v3.4.10): 静态报价不该触发 tradfi 时段前缀闸(说明 PCT 被误放宽)"; fail=$((fail+1)); }

# v3.5.1(09-20 Evose 第十七轮机制空跑实证):log-action.sh 台账写入失败时必须炸,不许打✔。
#   旧版目录缺失时 stderr 报 No such file or directory、stdout 却打「✔ note 0 [留档]」且 EXIT=0,
#   整个跑单的强制力建立在「写操作一律走 log-action.sh」+双留档上,这个假成功把强制力掏空。
n=$((n+1))
LA="/tmp/la.$$"; mkdir -p "$LA"
_LAO=$(ACTIONS="$LA/nodir/actions.tsv" "$D/log-action.sh" note 0 留档 '回归:写入路径不存在' 2>/dev/null); _LAC=$?
[ "$_LAC" = "0" ] \
  && { echo "❌ 台账写入失败闸(v3.5.1): 写入路径不存在时退出码仍为 0(假成功)"; fail=$((fail+1)); }
echo "$_LAO" | grep -q '✔' \
  && { echo "❌ 台账写入失败闸(v3.5.1): 写入失败时 stdout 不得出现「✔」"; fail=$((fail+1)); }
# 正常路径必须不受影响
: > "$LA/actions.tsv"
_LAO2=$(ACTIONS="$LA/actions.tsv" SNAPSHOTS="$LA/snapshots.tsv" "$D/log-action.sh" note 0 留档 '回归:正常路径' 2>/dev/null); _LAC2=$?
[ "$_LAC2" = "0" ] \
  || { echo "❌ 台账写入失败闸(v3.5.1): 正常路径不该被改坏,退出码应为 0"; fail=$((fail+1)); }
grep -q '回归:正常路径' "$LA/actions.tsv" \
  || { echo "❌ 台账写入失败闸(v3.5.1): 正常路径下该行未真正写入 actions.tsv"; fail=$((fail+1)); }
rm -rf "$LA"

# v3.4.10(用户 09-20 定) okx 行情源不覆盖 tradfi,tradfi 撤候选从来没被价格验证过,不得给可执行批量命令
n=$((n+1))
FT="/tmp/f.$$"; mkdir -p "$FT"
cat > "$FT/b0.json" <<'JSON'
{"total":2,"topics":[
 {"id":8201,"domain":"tradfi","title":"某公司宣布与某厂商合作拓展数据中心","keywords":"ABCD","status":2,"created_at":"2026-09-06 18:00:00"},
 {"id":8202,"domain":"crypto","title":"某小币市值突破2000万美元，热度升温","keywords":"NOSUCHCOIN","status":2,"created_at":"2026-09-06 18:00:00"}]}
JSON
printf '{"ARB":44.38}' > "$FT/q.json"
FO=$(QUOTES_JSON="$FT/q.json" "$D/b0-audit.sh" "$FT/b0.json" --since 0 2>&1)
echo "$FO" | grep -qE "b0-cull.py --rc .* 8201" \
  && { echo "❌ tradfi 未验价(v3.4.10): tradfi 候选不得出现在可执行的 b0-cull 命令行里"; fail=$((fail+1)); }
echo "$FO" | grep -q '8201.*⚠️未检查' \
  || { echo "❌ tradfi 未验价(v3.4.10): tradfi 候选要标「未检查」"; fail=$((fail+1)); }
echo "$FO" | grep -qE "b0-cull.py --rc 灌水-vanity指标 --note '机审⑥形态命中' 8202$" \
  || { echo "❌ tradfi 未验价(v3.4.10): crypto 且标的不在行情表内的 8202 仍算查过,命令行不该受影响(09-06 规则)"; fail=$((fail+1)); }
rm -rf "$FT"

# v3.1.8 ②窗口题:crypto 的时效数字断言要判过期,tradfi 的价格定稿题不判(收盘价跨 session 才失效)
n=$((n+1))
WT="/tmp/wt.$$"; mkdir -p "$WT"
OLD=$(python3 - <<'PYEOF'
import datetime; print((datetime.datetime.now()-datetime.timedelta(hours=60)).strftime('%Y-%m-%d %H:%M:%S'))
PYEOF
)
cat > "$WT/b0.json" <<JSON
{"total":4,"topics":[
 {"id":7001,"domain":"crypto","title":"SLINK市值冲高至8000万美元后回撤","keywords":"SLINK","status":0,"created_at":"$OLD"},
 {"id":7002,"domain":"tradfi","title":"企业级SSD需求增长，SNDK收涨11.9%","keywords":"SNDK","status":0,"created_at":"$OLD"},
 {"id":7003,"domain":"crypto","title":"Circle Arc主网9月16日上线，USDC成唯一Gas资产","keywords":"CIRCLE","status":0,"created_at":"$OLD"},
 {"id":7004,"domain":"crypto","title":"ENA启动自动回购,达标后扩规模","keywords":"ENA","status":0,"created_at":"$OLD"}]}
JSON
WO=$(QUOTES_JSON=/dev/null "$D/b0-audit.sh" "$WT/b0.json" --since 0 2>&1 | sed -n '/② 窗口题/,/③ 同标的/p')
echo "$WO" | grep -q '7001' || { echo "❌ ②窗口题(v3.1.8): crypto 的时效数字断言(市值冲高至X)应判过期"; fail=$((fail+1)); }

# v3.4.8 盘中进行时:美股常规时段正开着时,②段必须多打一条「逐条拉盘中价」提示;休市/周末不得打
_v348(){ TS_NOW_UTC="$1" python3 -c "
import sys,os;sys.path.insert(0,os.path.expanduser('~/.trend-scout'));import lint;print(lint.us_session_open())"; }
[ "$(_v348 2026-09-18T14:36)" = "True" ]  || { echo "❌ v3.4.8: 周五10:36ET 应判盘中进行时"; fail=$((fail+1)); }
[ "$(_v348 2026-09-18T23:00)" = "False" ] || { echo "❌ v3.4.8: 周五19:00ET 盘后不应判盘中"; fail=$((fail+1)); }
[ "$(_v348 2026-09-18T13:00)" = "False" ] || { echo "❌ v3.4.8: 周五09:00ET 盘前不应判盘中"; fail=$((fail+1)); }
[ "$(_v348 2026-09-20T18:00)" = "False" ] || { echo "❌ v3.4.8: 周日不应判盘中"; fail=$((fail+1)); }
# v3.7.19 🔔 只列未跨 session 的收盘题(10-27 22:00 影子跑:10-23 的 CRDO/BE/COHR 被按盘中反涨撤)
_bf(){ TS_NOW_UTC="$1" python3 -c "
import sys,os;sys.path.insert(0,os.path.expanduser('~/.trend-scout'));import lint;print(lint.bell_fresh($2))"; }
[ "$(_bf 2026-10-27T14:01 95)" = "False" ] || { echo "❌ v3.7.19: 周二盘中 95h 老收盘题(10-23 建)不该进🔔"; fail=$((fail+1)); }
[ "$(_bf 2026-10-27T14:01 13)" = "True" ]  || { echo "❌ v3.7.19: 周二盘中 13h 题(周一收盘后建)应进🔔"; fail=$((fail+1)); }
[ "$(_bf 2026-10-26T14:01 40)" = "True" ]  || { echo "❌ v3.7.19: 周一盘中、上周五收盘后(22:00 UTC)建的题应进🔔"; fail=$((fail+1)); }
[ "$(_bf 2026-10-26T14:01 70)" = "False" ] || { echo "❌ v3.7.19: 周一盘中、上周五盘中建的题已跨过周五收盘"; fail=$((fail+1)); }
# v3.7.19 端到端:b0-audit 🔔 块只列上一交易日收盘后建的收盘题,老题合并成一行计数(10-28 补用例)
V319="/tmp/v319.$$"; mkdir -p "$V319"
cat > "$V319/b0.json" <<'JSON'
{"total":2,"topics":[{"id":9911,"domain":"tradfi","title":"某股财报超预期，收涨12%","keywords":"XA","status":0,"created_at":"2026-10-27 08:00:00"},{"id":9912,"domain":"tradfi","title":"某股业绩不及预期，收跌9.5%","keywords":"XB","status":0,"created_at":"2026-10-23 20:00:00"}]}
JSON
n=$((n+1)); V9=$(TS_NOW_UTC=2026-10-27T14:01 "$D/b0-audit.sh" "$V319/b0.json" --since 0 2>&1)
BL9=$(echo "$V9" | awk '/🔔/{f=1;next} f&&/^     /{print;next} f{exit}')   # 只看 🔔 块,别让 >48h 列表里的同 id 蒙混
{ echo "$BL9" | grep -q '· 9911' && ! echo "$BL9" | grep -q '· 9912' && echo "$V9" | grep -q '另 1 条收盘题建于上一交易日收盘前'; } \
  || { echo "❌ v3.7.19: 🔔 应只列 9911(周一收盘后建),9912(上周五建)合并为一行计数"; fail=$((fail+1)); }
rm -rf "$V319"
# v3.5.3 覆盖漏洞回归:🔔 必须覆盖 <48h 的 tradfi 收盘价题(09-21 实证 BE 13h 被漏)
V352="/tmp/v352.$$"; mkdir -p "$V352"
cat > "$V352/b0.json" <<'JSON'
{"total":1,"topics":[{"id":9901,"domain":"tradfi","title":"某股纳入指数今日生效，收跌5.4%","keywords":"XX","status":0,"created_at":"2026-09-21 09:00:00"}]}
JSON
VO=$(TS_NOW_UTC=2026-09-21T14:37 "$D/b0-audit.sh" "$V352/b0.json" --since 0 2>&1)
echo "$VO" | awk '/🔔/{f=1;next} f&&/^     /{print;next} f{exit}' | grep -q '· 9901' || { echo "❌ v3.5.3: 盘中 🔔 必须列出 <48h 的 tradfi 收盘价题(9901 仅 13h)"; fail=$((fail+1)); }
VW=$(TS_NOW_UTC=2026-09-20T14:37 "$D/b0-audit.sh" "$V352/b0.json" --since 0 2>&1)
echo "$VW" | grep -q '🔔' && { echo "❌ v3.5.3: 周日不得打 🔔"; fail=$((fail+1)); }
rm -rf "$V352"
echo "$WO" | grep -qE '^  7002' && { echo "❌ ②窗口题(v3.1.8): tradfi 价格定稿题不该被判过期(收盘价要跨 session 才失效),应只列在边界说明里"; fail=$((fail+1)); }
echo "$WO" | grep -q '本段不判它们过期' || { echo "❌ ②窗口题(v3.1.8): tradfi 那批必须显式列出边界说明,否则等于静默漏掉"; fail=$((fail+1)); }
echo "$WO" | grep -q '7003' && { echo "❌ ②窗口题: 带明确日期锚的预告题(9月16日)不该判过期"; fail=$((fail+1)); }
echo "$WO" | grep -q '7004' && { echo "❌ ②窗口题: 无时效断言的永真描述不该判过期"; fail=$((fail+1)); }
rm -rf "$WT"

# v3.1.9 action × rc 组合合法性:rc 在全集内还不够,还得属于该 action 那一组
n=$((n+1))
AT="/tmp/ax.$$"; mkdir -p "$AT"
_la(){ ACTIONS="$AT/a.tsv" SNAPSHOTS="$AT/s.tsv" REJ="$AT/r.tsv" B0JSON="$AT/nope.json" "$D/log-action.sh" "$@" >/dev/null 2>&1; echo $?; }
# 注:下面几条用的备注都要 ≥12 字符,否则会先被 v3.2.0 的备注实质性闸拦掉,测不到组合校验
[ "$(_la update 99991001 反转错向 '组合校验用的长备注' '-')" = "1" ] || { echo "❌ action×rc(v3.1.9): update 用撤题 rc「反转错向」应拒(09-07 复审员实际抓到的那条)"; fail=$((fail+1)); }
[ "$(_la update 99991001 改归因 '组合校验用的长备注' '-')" = "0" ] || { echo "❌ action×rc(v3.1.9): update 用改题 rc「改归因」应放行"; fail=$((fail+1)); }
[ "$(_la cull 99991001 反转错向 '组合校验用的长备注')" = "0" ]     || { echo "❌ action×rc(v3.1.9): cull 用撤题 rc「反转错向」应放行"; fail=$((fail+1)); }
[ "$(_la cull 99991001 改归因 '组合校验用的长备注')" = "1" ]       || { echo "❌ action×rc(v3.1.9): cull 用改题 rc「改归因」应拒"; fail=$((fail+1)); }
# v3.4.4(P0-1) locale 无关:同一条备注在 UTF-8 locale 下判定必须与 C 下一致(周报经 python 跑回归时继承 UTF-8,曾假失败 7 项)
n=$((n+1)); [ "$(LC_ALL=en_US.UTF-8 _la cull 99991001 反转错向 '组合校验用的长备注')" = "0" ] \
  || { echo "❌ 备注长度闸 locale 依赖(v3.4.4): en_US.UTF-8 下 9 个汉字(27 字节)的备注应与 C 下同样放行"; fail=$((fail+1)); }
[ "$(_la note 99991001 复审员挑战 '组合校验用的长备注' '-')" = "0" ] || { echo "❌ action×rc(v3.1.9): note 不该受组合限制(它本就跨组用 rc)"; fail=$((fail+1)); }
[ "$(_la create 99991001 有诱因-多源 '测试用的长度足够的备注')" = "0" ] || { echo "❌ action×rc(v3.1.9): create 用建题 rc 应放行"; fail=$((fail+1)); }
# v3.2.0 备注实质性:防的是「在生产台账上敲验证命令」这类误操作(09-07 一天内犯两次)
[ "$(_la cull 99991001 用户点名 'x')" = "1" ] || { echo "❌ 备注实质性(v3.2.0): 备注 'x' 应被拒(<12字符)"; fail=$((fail+1)); }
[ "$(_la cull 99991001 用户点名 '这是一条长度足够的正常备注')" = "0" ] || { echo "❌ 备注实质性(v3.2.0): 正常长度备注应放行"; fail=$((fail+1)); }
[ "$(_la note 99991001 留档 '短')" = "0" ] || { echo "❌ 备注实质性(v3.2.0): note 不受此闸约束(它常用于极短留痕)"; fail=$((fail+1)); }
rm -rf "$AT"

# ── okx.py 直连（v3.3.0，用户 09-08「skill 里去掉 OKX 的 MCP」）──────────────
OKXT=/tmp/tstc-okx-t.json; OKXO=/tmp/tstc-okx-oi.json; OKXO2=/tmp/tstc-okx-oi2.json; OKXS=/tmp/tstc-oisnap.json
cat > "$OKXT" <<'JEOF'
{"code":"0","data":[
 {"instId":"LOWPX-USDT-SWAP","last":"0.01","open24h":"0.005","high24h":"0.012","low24h":"0.004","volCcy24h":"3000000000","vol24h":"1"},
 {"instId":"HIPX-USDT-SWAP","last":"1000","open24h":"1100","high24h":"1200","low24h":"990","volCcy24h":"30000","vol24h":"1"},
 {"instId":"THIN-USDT-SWAP","last":"0.02","open24h":"0.04","high24h":"0.05","low24h":"0.019","volCcy24h":"100000","vol24h":"1"}]}
JEOF
cat > "$OKXO" <<'JEOF'
{"code":"0","data":[{"instId":"LOWPX-USDT-SWAP","oiUsd":"50000000"},{"instId":"HIPX-USDT-SWAP","oiUsd":"20000000"}]}
JEOF
cat > "$OKXO2" <<'JEOF'
{"code":"0","data":[{"instId":"LOWPX-USDT-SWAP","oiUsd":"75000000"},{"instId":"HIPX-USDT-SWAP","oiUsd":"10000000"}]}
JEOF

# 成交额必须 volCcy24h×last：LOWPX 30亿币 × $0.01 = $30M（漏乘会算成 $3000M，低价币全混过 minvol 过滤）
n=$((n+1)); _O=$(OKX_TICKERS_JSON="$OKXT" "$D/okx.py" movers --top 3 --minvol 1000000 2>&1)
echo "$_O" | grep -q 'LOWPX.*vol=\$30M' || { echo "❌ okx[成交额]: 应 volCcy24h×last=\$30M"; fail=$((fail+1)); }
n=$((n+1)); echo "$_O" | grep -q 'vol=\$3000M' && { echo "❌ okx[成交额]: 漏乘 last(出现\$3000M)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_O" | grep -q 'THIN' && { echo "❌ okx[minvol]: 未过滤低成交额标的 THIN(\$2000)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(echo "$_O" | grep -c 'LOWPX')" -eq 1 ] || { echo "❌ okx[两榜]: 候选<2×top 时涨跌榜重叠"; fail=$((fail+1)); }
# OI 首轮无基线必须 n/a，不得假装有变化率
n=$((n+1)); rm -f "$OKXS"
_O1=$(OKX_TICKERS_JSON="$OKXT" OKX_OI_JSON="$OKXO" OKX_OISNAP="$OKXS" "$D/okx.py" oi --top 2 --minoi 1000000 2>&1)
{ echo "$_O1" | grep -q '首次·无基线' && echo "$_O1" | grep -q 'n/a'; } || { echo "❌ okx[OI]: 首轮未标无基线/未显示 n/a"; fail=$((fail+1)); }
# 第二轮必须算出变化率（50M→75M=+50%，20M→10M=-50%）
n=$((n+1)); _O2=$(OKX_TICKERS_JSON="$OKXT" OKX_OI_JSON="$OKXO2" OKX_OISNAP="$OKXS" "$D/okx.py" oi --top 2 --minoi 1000000 2>&1)
{ echo "$_O2" | grep -q '+50.00%' && echo "$_O2" | grep -q -- '-50.00%'; } || { echo "❌ okx[OI]: 第二轮变化率算错"; fail=$((fail+1)); }
# 不存在的 instId 不得中断整批、不得污染退出码
# v3.5.2(09-20 Evose 第十八轮实证):这是全套 okx 用例里**唯一真打网络**的一条,其余都走注入夹具。
#   沙箱连不上 api.okx.com 时 okx.py 会如实报「取数失败(urllib 与 curl 两路都空)」并 rc=1——
#   那是**没测成**,不是**测了但容错坏了**。旧版一律判 FAIL,于是 checklist.sh verify 在 Evose
#   沙箱里永远过不去、正式轮永远出不了报告。现在把两者分开:网络不可达记 SKIP 并在汇总行显式写出来,
#   **绝不静默当过**——同 v3.4.9(价格前置检查没跑成)/v3.5.1(台账写入失败)是同一条病根的第三次。
n=$((n+1)); _O3=$("$D/okx.py" t NOSUCHTICKERXYZ 2>&1); _RC3=$?
if echo "$_O3" | grep -q '取数失败'; then
  skip=$((skip+1)); skipmsg="${skipmsg}okx[容错]=网络不可达 "
elif [ "$_RC3" -eq 0 ] && echo "$_O3" | grep -q '无此交易对'; then
  :
else
  echo "❌ okx[容错]: 不存在 instId 中断了(rc=$_RC3)"; fail=$((fail+1))
fi
# skill 文档不得再残留 okx MCP 的调用写法（用户已裁定去掉）
n=$((n+1)); grep -rqE 'market_filter\(instType|market_filter_oi_change\(|okx `market_get_ticker`' "$G" 2>/dev/null \
  && { echo "❌ okx[文档]: skill 仍残留 okx MCP 调用写法"; fail=$((fail+1)); }
rm -f "$OKXT" "$OKXO" "$OKXO2" "$OKXS"


# ── ⑦ 热点候选(v3.3.1: 跨 ticker 实体族连通;09-08 4Stock 四条系统题 ③ 一条没抓到)──────
HT=$(mktemp -d); H1=$(ago 1 '%Y-%m-%d %H:%M:%S'); H3=$(ago 3 '%Y-%m-%d %H:%M:%S'); H5=$(ago 5 '%Y-%m-%d %H:%M:%S'); H30=$(ago 30 '%Y-%m-%d %H:%M:%S')
cat > "$HT/hot.json" <<JEOF
[{"id":99990201,"domain":"crypto","status":3,"created_at":"$H5","title":"4Stock上线首日市值破1900万美元","keywords":"4Stock"},
 {"id":99990202,"domain":"crypto","status":3,"created_at":"$H3","title":"BNC4、4Stock盘整，MarsCoin涨超10%","keywords":"BNC4,MarsCoin"},
 {"id":99990203,"domain":"crypto","status":0,"created_at":"$H1","title":"BNC合约溢价拉升，申购单量激增","keywords":"BNC,BNC4"},
 {"id":99990204,"domain":"crypto","status":0,"created_at":"$H30","title":"BNC4成Four.meme新核心","keywords":"BNC4"},
 {"id":99990205,"domain":"crypto","status":0,"created_at":"$H1","title":"ZEC空头爆仓5455万美元","keywords":"ZEC"}]
JEOF
cat > "$HT/cold2.json" <<JEOF
[{"id":99990221,"domain":"crypto","status":0,"created_at":"$H1","title":"XYZ上线Binance","keywords":"XYZ"},
 {"id":99990222,"domain":"crypto","status":0,"created_at":"$H3","title":"XYZ市值破1亿","keywords":"XYZ"}]
JEOF
cat > "$HT/cold.json" <<JEOF
[{"id":99990211,"domain":"crypto","status":0,"created_at":"$H1","title":"AAA上线Binance","keywords":"AAA"},
 {"id":99990212,"domain":"crypto","status":0,"created_at":"$H1","title":"BBB市值破1亿","keywords":"BBB"},
 {"id":99990213,"domain":"crypto","status":0,"created_at":"$H1","title":"CCC 24h涨40%","keywords":"CCC"},
 {"id":99990214,"domain":"crypto","status":0,"created_at":"$H1","title":"比特币重返8万美元","keywords":"BTC"}]
JEOF
_HO=$(cd "$D" && python3 lint.py b0 "$HT/hot.json" 2>&1 | sed -n '/⑦ 热点候选/,/AUDIT:/p')   # 只看 ⑦ 段:204/205 会正常出现在 ②/⑤ 段,整段 grep 会误判
# 正例:4Stock/BNC4/BNC 三条在 8h 内(第四条 30h 前的不计入)→ 实体族 ×3,热点候选=1,且 key 里必须有 4STOCK(数字开头)和 BNC
n=$((n+1)); echo "$_HO" | grep -q '热点候选=1' || { echo "❌ 热点候选[正例]: 4Stock/BNC4/BNC 三条 8h 内应报 1 个实体族"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HO" | grep -q '🔥 实体族 \[.*4STOCK' || { echo "❌ 热点候选[数字开头]: 4Stock 应识别为 4STOCK 而非 STOCK"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HO" | grep -q '🔥 实体族 \[.*BNC' || { echo "❌ 热点候选[前缀连通]: BNC⊂BNC4 的连接 key 应保留"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HO" | grep -q '99990204' && { echo "❌ 热点候选[窗口]: 30h 前的题不该进 8h 实体族"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HO" | grep -q '99990205' && { echo "❌ 热点候选[误连]: ZEC 与 4Stock 族无共享 token 不该被连入"; fail=$((fail+1)); }
# 反例:三条互不相干 + 一条主流币 → 0
_CO=$(cd "$D" && python3 lint.py b0 "$HT/cold.json" 2>&1 | sed -n '/⑦ 热点候选/,/AUDIT:/p')
n=$((n+1)); echo "$_CO" | grep -q '热点候选=0' || { echo "❌ 热点候选[反例]: 互不相干的题不该报实体族"; fail=$((fail+1)); }
# ③ 聚簇对热点族簇必须打 🔥 标记(否则下一轮 AUTO 会按「留超集」撤切面题);冷夹具的簇不得带标记
n=$((n+1)); _H3=$(cd "$D" && python3 lint.py b0 "$HT/hot.json" 2>&1 | sed -n '/③ 同标的聚簇/,/④/p')
echo "$_H3" | grep -q '\[BNC4\] ×2 🔥热点族' || { echo "❌ 聚簇[热点标记]: 热点族内的 [BNC4] 簇应标 🔥按切面判"; fail=$((fail+1)); }
n=$((n+1)); _C3=$(cd "$D" && python3 lint.py b0 "$HT/cold2.json" 2>&1 | sed -n '/③ 同标的聚簇/,/④/p')
echo "$_C3" | grep -q '🔥热点族' && { echo "❌ 聚簇[热点标记]: 非热点族的簇不该带 🔥"; fail=$((fail+1)); }

# ── ⑦ 时间窗 token 不得当实体(v3.3.8;09-09 实测误报实体族 [24H/FOUR.MEME]×3)────────
# 「24h」是本 skill 标题的高频固定写法(窗口题闸鼓励写),被 [A-Za-z0-9] 正则抽成 ticker 后
# 会把互不相干的题聚成族,污染 ⑦ 这道最滞后的兜底信号。
cat > "$HT/tw.json" <<JEOF
[{"id":99990231,"domain":"crypto","status":0,"created_at":"$H1","title":"USELESS上线Upbit，24h涨29%","keywords":"USELESS"},
 {"id":99990232,"domain":"crypto","status":0,"created_at":"$H1","title":"ZCAT市值1.1亿美元，24h跌14%","keywords":"ZCAT"},
 {"id":99990233,"domain":"crypto","status":0,"created_at":"$H3","title":"NUDES 24h跌34%，市值1110万美元","keywords":"NUDES"},
 {"id":99990234,"domain":"crypto","status":0,"created_at":"$H1","title":"PAIR 72h回撤,7d成交萎缩,30d新低","keywords":"PAIR"}]
JEOF
_TW=$(cd "$D" && python3 lint.py b0 "$HT/tw.json" 2>&1 | sed -n '/⑦ 热点候选/,/AUDIT:/p')
n=$((n+1)); echo "$_TW" | grep -q '热点候选=0' || { echo "❌ 时间窗token[聚族]: 四条互不相干的题只因都含 24h/72h/7d/30d 就被聚成实体族"; fail=$((fail+1)); }
n=$((n+1)); echo "$_TW" | grep -qE '实体族 \[(24H|72H|7D|30D)' && { echo "❌ 时间窗token[抽取]: 24H/72H/7D/30D 不该被抽成实体 ticker"; fail=$((fail+1)); }
# 反向守卫:剔时间窗不能误伤数字开头的真 ticker(4Stock→4STOCK 已在上面正例覆盖,这里守 BNC4 尾数字)
n=$((n+1)); echo "$_HO" | grep -q 'BNC4' || { echo "❌ 时间窗token[误伤]: 剔除 \\d+[HDWMY] 不该波及 BNC4 这类尾数字 ticker"; fail=$((fail+1)); }
# 判据闸必须存在且可查
# v3.4.5 gate.sh 截断按字符:C locale(生产)下 list/grep 输出不得含被切半的中文
n=$((n+1)); for _gm in list "grep 价格"; do LC_ALL=C "$D/gate.sh" $_gm 2>/dev/null | python3 -c 'import sys;sys.stdin.buffer.read().decode("utf-8")' 2>/dev/null \
  || { echo "❌ gate.sh $_gm(v3.4.5): 输出含非法 UTF-8(按字节截断切坏中文)"; fail=$((fail+1)); }; done
n=$((n+1)); "$D/gate.sh" 大热点 >/dev/null 2>&1 || { echo "❌ gates 缺 闸:大热点(⑦ 亮灯后无判据可查)"; fail=$((fail+1)); }
rm -rf "$HT"


# ── hot-scan.py(v3.3.2 大热点前置扫描)──────────────────────────────────────
HS=$(mktemp -d); NOWISO=$(ago 3 '%Y-%m-%dT%H:%M:%SZ' u); OLDISO=$(ago 400 '%Y-%m-%dT%H:%M:%SZ' u)
cat > "$HS/bsc-trending.json" <<JEOF
{"data":[{"attributes":{"name":"NEWX / USDT","volume_usd":{"h24":"12000000"},"fdv_usd":"3000000","price_change_percentage":{"h24":"900"},"pool_created_at":"$NOWISO"},"relationships":{"base_token":{"data":{"id":"bsc_0xabc123def456"}}}},
 {"attributes":{"name":"OLDY / USDT","volume_usd":{"h24":"8000000"},"fdv_usd":"300000000","price_change_percentage":{"h24":"5"},"pool_created_at":"$OLDISO"},"relationships":{"base_token":{"data":{"id":"bsc_0xold"}}}}]}
JEOF
echo '{"data":[]}' > "$HS/bsc-new.json"
cat > "$HS/bn.json" <<'JEOF'
[{"symbol":"CAPUSDT","lastFundingRate":"0.02000000","markPrice":"1"},{"symbol":"CALMUSDT","lastFundingRate":"0.00010000","markPrice":"1"}]
JEOF
echo '{"symbols":[]}' > "$HS/bnx.json"; echo '{"data":[]}' > "$HS/okx.json"
mkdir -p "$HS/dump"; _TSMS=$(python3 -c 'import time;print(int(time.time()*1000))'); echo "{\"ts\":$_TSMS,\"range\":\"6h\",\"pulls\":{\"telegram\":[],\"twitter\":[],\"media\":[]},\"errors\":{}}" > "$HS/dump/$_TSMS.json"
_HS=$(HOTSCAN_SKIP_FETCH=1 NEWS_DUMP_DIR="$HS/dump" HOTSCAN_GT_JSON="$HS" HOTSCAN_BN_JSON="$HS/bn.json" HOTSCAN_BNX_JSON="$HS/bnx.json" HOTSCAN_OKX_JSON="$HS/okx.json" "$D/hot-scan.py" all --chains bsc 2>&1)   # v3.3.3 起 all 含 L2:跳过拉取,给空 dump
n=$((n+1)); echo "$_HS" | grep -q '速通·新池\] NEWX' || { echo "❌ hot-scan[速通]: 3h 新池 vol \$12M 应触发"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HS" | grep -q 'OLDY' && { echo "❌ hot-scan[老池]: 400h 老池 vol \$8M/+5% 不该触发"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HS" | grep -q 'CAPUSDT.*+2.000%(=上限)' || { echo "❌ hot-scan[费率]: 2% 应标 =上限"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HS" | grep -q 'CALMUSDT' && { echo "❌ hot-scan[费率]: 0.01% 不该触发"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HS" | grep -q 'HOTSCAN: 候选=2 新名字=0 观察=0 上新=0 半盲=0' || { echo "❌ hot-scan[汇总行]: 期望 候选=2 新名字=0 观察=0 上新=0 半盲=0，得到: $(echo "$_HS"|tail -1)"; fail=$((fail+1)); }
# 取数失败必须标半盲且不崩(指向空目录→GT 两路走网络;这里用不存在的域名不可控,改为验证:夹具缺 solana 文件时脚本仍应跑完并给出 ⚠️ 或真实数据,不得异常退出)
n=$((n+1)); HOTSCAN_GT_JSON="$HS" HOTSCAN_BN_JSON="$HS/bn.json" HOTSCAN_BNX_JSON="$HS/bnx.json" HOTSCAN_OKX_JSON="$HS/okx.json" "$D/hot-scan.py" dex --chains bsc >/dev/null 2>&1 || { echo "❌ hot-scan[退出码]: 正常夹具应 exit 0"; fail=$((fail+1)); }
rm -rf "$HS"


# ── L2 hot-names / news-fetch dump(v3.3.3)──────────────────────────────────
HN=$(mktemp -d); mkdir -p "$HN/dump"; NOWMS=$(python3 -c 'import time;print(int(time.time()*1000))'); AGO=$((NOWMS-1800000))
cat > "$HN/dump/$NOWMS.json" <<JEOF
{"ts":$NOWMS,"range":"6h","pulls":{"telegram":[
 {"ts":$AGO,"src":"telegram:social","name":"vi_guy@telegram","kol":"vi_guy@telegram","lang":null,"text":"Token \$NEWCO mới ra mắt bay lên MC 30M https://x.com/abc/status/1"},
 {"ts":$AGO,"src":"telegram:social","name":"ko_guy@telegram","kol":"ko_guy@telegram","lang":null,"text":"NEWCO의 시총 일시적으로 6천만 달러를 돌파 https://dexscreener.com/bsc/0xabc"},
 {"ts":$AGO,"src":"telegram:social","name":"en_guy@telegram","kol":"en_guy@telegram","lang":null,"text":"\$NEWCO was invested by Yzi labs btw"},
 {"ts":$AGO,"src":"telegram:social","name":"zh_guy@telegram","kol":"zh_guy@telegram","lang":null,"text":"NEWCO 速通 5000 万市值，BSC 又出速通盘"},
 {"ts":$AGO,"src":"telegram:social","name":"a@telegram","kol":"a@telegram","lang":null,"text":"\$DUO looks good"},
 {"ts":$AGO,"src":"telegram:social","name":"b@telegram","kol":"b@telegram","lang":null,"text":"\$DUO chart"},
 {"ts":$AGO,"src":"telegram:social","name":"c@telegram","kol":"c@telegram","lang":null,"text":"OLDNAME 又涨了"},
 {"ts":$AGO,"src":"telegram:social","name":"d@telegram","kol":"d@telegram","lang":null,"text":"OLDNAME 太强了"},
 {"ts":$AGO,"src":"telegram:social","name":"e@telegram","kol":"e@telegram","lang":null,"text":"OLDNAME to the moon"}
],"twitter":[],"media":[]},"errors":{}}
JEOF
OLDCA=$(ago 30 '%Y-%m-%d %H:%M:%S')
echo "[{\"id\":99990301,\"domain\":\"crypto\",\"status\":0,\"created_at\":\"$OLDCA\",\"title\":\"OLDNAME上线Binance\",\"keywords\":\"OLDNAME\"}]" > "$HN/b0.json"
: > "$HN/actions.tsv"; echo '{"majors":["BTC","ETH"]}' > "$HN/majors.json"
_HN=$(cd "$D" && NEWS_DUMP_DIR="$HN/dump" HOTNAMES_B0="$HN/b0.json" HOTNAMES_ACTIONS="$HN/actions.tsv" MAJORS_JSON="$HN/majors.json" python3 hot-names.py 2>&1)
n=$((n+1)); echo "$_HN" | grep -q '🔥 NEWCO .*源=4 语种=en/ko/vi/zh' || { echo "❌ hot-names[四语种]: NEWCO 4源4语种应 🔥，得到: $(echo "$_HN"|grep NEWCO|head -1)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HN" | grep -qE 'X\.COM|DEXSCREENER' && { echo "❌ hot-names[URL]: URL 碎片不该成为名字"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HN" | grep -q '👀 DUO ' || { echo "❌ hot-names[两源]: 2 源应只到 👀"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HN" | grep -q '🔥 DUO ' && { echo "❌ hot-names[两源]: 2 源不该 🔥"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HN" | grep -q 'OLDNAME' && { echo "❌ hot-names[新颖性]: 30h 前已在池内的名字不该再列"; fail=$((fail+1)); }
# hot-scan all 串起 L2(跳过拉取,用注入 dump);L1 零成交量高 FDV 新池不得触发
cat > "$HN/bsc-trending.json" <<JEOF
{"data":[{"attributes":{"name":"ZEROV / USDT","volume_usd":{"h24":"0"},"fdv_usd":"49000000","price_change_percentage":{"h24":"0"},"pool_created_at":"$(ago 1 '%Y-%m-%dT%H:%M:%SZ' u)"},"relationships":{"base_token":{"data":{"id":"bsc_0xzero"}}}}]}
JEOF
echo '{"data":[]}' > "$HN/bsc-new.json"; echo '[]' > "$HN/bn.json"; echo '{"symbols":[]}' > "$HN/bnx.json"; echo '{"data":[]}' > "$HN/okx.json"
_HA=$(cd "$D" && HOTSCAN_SKIP_FETCH=1 NEWS_DUMP_DIR="$HN/dump" HOTNAMES_B0="$HN/b0.json" HOTNAMES_ACTIONS="$HN/actions.tsv" MAJORS_JSON="$HN/majors.json" HOTSCAN_GT_JSON="$HN" HOTSCAN_BN_JSON="$HN/bn.json" HOTSCAN_BNX_JSON="$HN/bnx.json" HOTSCAN_OKX_JSON="$HN/okx.json" "$D/hot-scan.py" all --chains bsc 2>&1)
n=$((n+1)); echo "$_HA" | grep -q 'ZEROV' && { echo "❌ hot-scan[零成交量]: 成交 \$0 的新池不该按 FDV 触发"; fail=$((fail+1)); }
n=$((n+1)); echo "$_HA" | grep -q 'HOTSCAN: 候选=1 新名字=1 观察=1' || { echo "❌ hot-scan[L2 汇总]: 期望 候选=1 新名字=1 观察=1，得到: $(echo "$_HA"|tail -1)"; fail=$((fail+1)); }
# 无 dump 时必须半盲而不是「无新名字」
n=$((n+1)); _HB=$(cd "$D" && HOTSCAN_SKIP_FETCH=1 NEWS_DUMP_DIR="$HN/empty" HOTSCAN_GT_JSON="$HN" HOTSCAN_BN_JSON="$HN/bn.json" HOTSCAN_BNX_JSON="$HN/bnx.json" HOTSCAN_OKX_JSON="$HN/okx.json" "$D/hot-scan.py" all --chains bsc 2>&1)
echo "$_HB" | grep -q '半盲=1' && echo "$_HB" | grep -q 'L2\] 无' || { echo "❌ hot-scan[无dump]: 应标半盲=1"; fail=$((fail+1)); }
# v3.3.5 多 dump 召回:名字只在窗口内较旧的 dump 里出现,也必须被计入(followin 热门召回会把旧帖挤出最新一份)
n=$((n+1)); OLDMS=$((NOWMS-14400000)); AGO2=$((OLDMS-600000))
cat > "$HN/dump/$OLDMS.json" <<JEOF
{"ts":$OLDMS,"range":"6h","pulls":{"twitter":[
 {"ts":$AGO2,"src":"twitter:social","name":"x1","kol":"x1","lang":null,"text":"\$OLDPOST is ripping"},
 {"ts":$AGO2,"src":"twitter:social","name":"x2","kol":"x2","lang":null,"text":"OLDPOST 又拉了"},
 {"ts":$AGO2,"src":"twitter:social","name":"x3","kol":"x3","lang":null,"text":"OLDPOST 시총 돌파"}]},"errors":{}}
JEOF
_HM=$(cd "$D" && NEWS_DUMP_DIR="$HN/dump" HOTNAMES_B0="$HN/b0.json" HOTNAMES_ACTIONS="$HN/actions.tsv" MAJORS_JSON="$HN/majors.json" python3 hot-names.py --window 6 2>&1)
echo "$_HM" | grep -q '🔥 OLDPOST ' || { echo "❌ hot-names[多dump]: 4h 前那份 dump 里的 OLDPOST(3源3语种)应被计入"; fail=$((fail+1)); }
echo "$_HM" | grep -q 'dumps=2' || { echo "❌ hot-names[多dump]: 窗口内 2 份 dump 应都被读取"; fail=$((fail+1)); }
rm -rf "$HN"


# ── v3.3.4 备注模板(-T) + update-batch + 注入路径潜伏bug ────────────────────
LB=$(mktemp -d)
# -T 三段展开成标准备注
n=$((n+1)); ACTIONS="$LB/a.tsv" SNAPSHOTS="$LB/s.tsv" REJ="$LB/r.tsv" "$D/log-action.sh" \
  update 99990501 改数字-定稿 -T 'v2.9.62窗口题72h|0.1537→0.1412=-9.7%|价格腿刷新' '旧 → 新' >/dev/null 2>&1
grep -q '判据=v2.9.62窗口题72h；实测=0.1537→0.1412=-9.7%；落此code因=价格腿刷新' "$LB/a.tsv" 2>/dev/null \
  || { echo "❌ log-action[-T]: 三段未展开成标准备注"; fail=$((fail+1)); }
# v3.4.4(P0-1) 同一条 -T 在 UTF-8 locale 下必须逐字节展开一致(bash 3.2 多字节切段曾静默写坏台账)
n=$((n+1)); LC_ALL=en_US.UTF-8 ACTIONS="$LB/u.tsv" SNAPSHOTS="$LB/s.tsv" REJ="$LB/r.tsv" "$D/log-action.sh" \
  update 99990503 改数字-定稿 -T 'v2.9.62窗口题72h|0.1537→0.1412=-9.7%|价格腿刷新' '旧 → 新' >/dev/null 2>&1
grep -q '判据=v2.9.62窗口题72h；实测=0.1537→0.1412=-9.7%；落此code因=价格腿刷新' "$LB/u.tsv" 2>/dev/null \
  || { echo "❌ log-action[-T](v3.4.4): en_US.UTF-8 下展开结果与 C 下不一致(多字节切段写坏台账)"; fail=$((fail+1)); }
# 三段缺一必须拒(防模板化变成少写一要素的后门)
n=$((n+1)); ACTIONS="$LB/a.tsv" SNAPSHOTS="$LB/s.tsv" REJ="$LB/r.tsv" "$D/log-action.sh" \
  update 99990502 改数字-定稿 -T '只有两段|缺第三段' '旧 → 新' >/dev/null 2>&1
[ $? -ne 0 ] || { echo "❌ log-action[-T]: 三段缺一应拒写"; fail=$((fail+1)); }
# update-batch 逐条落账,判据/why 共用、实测各自
n=$((n+1)); ACTIONS="$LB/a.tsv" SNAPSHOTS="$LB/s.tsv" REJ="$LB/r.tsv" "$D/log-action.sh" update-batch 改数字-定稿 \
  'J共用判据' 'W共用原因' '99990511|旧A → 新A|实测A' '99990512|旧B → 新B|实测B' >/dev/null 2>&1
[ "$(grep -c 'J共用判据' "$LB/a.tsv" 2>/dev/null)" -eq 2 ] || { echo "❌ update-batch: 应逐条落账2条共用判据"; fail=$((fail+1)); }
n=$((n+1)); grep -q '实测=实测A' "$LB/a.tsv" && grep -q '实测=实测B' "$LB/a.tsv" \
  || { echo "❌ update-batch: 每条实测应各自独立"; fail=$((fail+1)); }
# update-batch 的 rc 必须是改题族(撤题 rc 要被拒)
n=$((n+1)); ACTIONS="$LB/a.tsv" SNAPSHOTS="$LB/s.tsv" REJ="$LB/r.tsv" "$D/log-action.sh" update-batch 反转错向 'J' 'W' '99990513|旧 → 新|实测' >/dev/null 2>&1
[ $? -ne 0 ] || { echo "❌ update-batch: 撤题 rc「反转错向」应被拒"; fail=$((fail+1)); }
# spec 少一段:该条拒、其余照落
n=$((n+1)); _B4=$(wc -l < "$LB/a.tsv")
ACTIONS="$LB/a.tsv" SNAPSHOTS="$LB/s.tsv" REJ="$LB/r.tsv" "$D/log-action.sh" update-batch 改数字-定稿 'J2' 'W2' \
  '99990521|旧C → 新C|实测C' '99990522|少了实测段' '99990523|旧E → 新E|实测E' >/dev/null 2>&1
[ "$(( $(wc -l < "$LB/a.tsv") - _B4 ))" -eq 2 ] || { echo "❌ update-batch: 坏 spec 应只拒该条、其余照落"; fail=$((fail+1)); }
# **潜伏 bug 哨兵**:批量子命令的注入路径必须真的生效。
#   v3.3.4 前脚本内 ACTIONS= 枚举覆盖了注入用的同名环境变量(命令前缀=export),子调用继承到枚举串,
#   台账被写进一个名叫「create cull update...」的文件——cull-batch 从 v2.9.73 起一直如此,
#   而用例只断言了命令输出、没断言文件内容,于是「通过」了几十轮。
n=$((n+1)); LB2=$(mktemp -d); ACTIONS="$LB2/a.tsv" SNAPSHOTS="$LB2/s.tsv" REJ="$LB2/r.tsv" \
  "$D/log-action.sh" cull-batch 重复-同标的 '注入路径哨兵,验证子调用继承正确' 99990531 99990532 >/dev/null 2>&1
[ -f "$LB2/a.tsv" ] && [ "$(wc -l < "$LB2/a.tsv")" -eq 2 ] \
  || { echo "❌ cull-batch[注入哨兵]: 子调用未写入注入路径(枚举变量又和环境变量撞名了?)"; fail=$((fail+1)); }
n=$((n+1)); [ -e "$D/create cull update merge restore publish rulefix note" ] \
  && { echo "❌ 批量子命令把台账写进了枚举串命名的文件"; fail=$((fail+1)); }
rm -rf "$LB" "$LB2"


# ── dex.py 注册表(v3.3.6 同名不同币)────────────────────────────────────────
DX=$(mktemp -d); mkdir -p "$DX/inj"
cat > "$DX/inj/search-REALX.json" <<'JEOF'
{"pairs":[
 {"chainId":"solana","baseToken":{"symbol":"REALX","address":"SoLcopy111"},"priceUsd":"0.001","priceChange":{"h24":"3000"},"volume":{"h24":"139000000"},"marketCap":"9000000","pairCreatedAt":1788800000000},
 {"chainId":"bsc","baseToken":{"symbol":"REALX","address":"0xrealx"},"priceUsd":"0.04","priceChange":{"h24":"1100"},"volume":{"h24":"115000000"},"marketCap":"40000000","pairCreatedAt":1788790000000}]}
JEOF
cat > "$DX/inj/bsc-0xrealx.json" <<'JEOF'
[{"chainId":"bsc","baseToken":{"symbol":"REALX","name":"Real X","address":"0xrealx"},"priceUsd":"0.04","priceChange":{"h24":"1100"},"volume":{"h24":"115000000"},"marketCap":"40000000","fdv":"40000000","pairCreatedAt":1788790000000}]
JEOF
echo '[]' > "$DX/inj/bsc-0xnothing.json"
# 未钉:按 symbol 搜必须列候选并标未钉死(仿盘成交额更大也不得默认选它)
n=$((n+1)); _D1=$(CONTRACTS_JSON="$DX/c.json" DEX_INJECT_DIR="$DX/inj" "$D/dex.py" t REALX 2>&1)
echo "$_D1" | grep -q '未钉死' && echo "$_D1" | grep -q 'DEX: 未钉死 1' || { echo "❌ dex[未钉]: 未入册 symbol 应列候选并标未钉死"; fail=$((fail+1)); }
n=$((n+1)); echo "$_D1" | grep -q '📌' && { echo "❌ dex[未钉]: 未入册不得输出 📌 钉死行"; fail=$((fail+1)); }
# pin:核不到的地址必须拒且不写注册表
n=$((n+1)); CONTRACTS_JSON="$DX/c.json" DEX_INJECT_DIR="$DX/inj" "$D/dex.py" pin REALX bsc 0xnothing x >/dev/null 2>&1
[ $? -ne 0 ] && [ ! -e "$DX/c.json" ] || { echo "❌ dex[pin]: 核不到的地址应拒绝入册且不创建注册表"; fail=$((fail+1)); }
# pin 成功后 t 必须按地址取(📌),不再列候选
n=$((n+1)); CONTRACTS_JSON="$DX/c.json" DEX_INJECT_DIR="$DX/inj" "$D/dex.py" pin REALX bsc 0xrealx '测试依据' >/dev/null 2>&1
_D2=$(CONTRACTS_JSON="$DX/c.json" DEX_INJECT_DIR="$DX/inj" "$D/dex.py" t REALX 2>&1)
echo "$_D2" | grep -q '📌 REALX' && echo "$_D2" | grep -q 'mcap=\$40.0M' || { echo "❌ dex[已钉]: 入册后应按地址取并输出 📌"; fail=$((fail+1)); }
n=$((n+1)); echo "$_D2" | grep -q '未钉死' && { echo "❌ dex[已钉]: 入册后不应再报未钉死"; fail=$((fail+1)); }
# block:⛔ 且计入未钉死
n=$((n+1)); CONTRACTS_JSON="$DX/c.json" "$D/dex.py" block FAKEY '仿盘期' >/dev/null 2>&1
_D3=$(CONTRACTS_JSON="$DX/c.json" DEX_INJECT_DIR="$DX/inj" "$D/dex.py" t FAKEY 2>&1)
echo "$_D3" | grep -q '⛔ FAKEY' && echo "$_D3" | grep -q 'DEX: 未钉死 1' || { echo "❌ dex[block]: 标记暂不可钉的应输出 ⛔ 并计入未钉死"; fail=$((fail+1)); }
rm -rf "$DX"

# ── v3.4.3 跨平台(Evose 沙箱=Linux:无 jq、GNU date/stat;09-10 首轮 verify 与 json 直灌两道闸被手工替代)──────
XP=$(mktemp -d); mkdir -p "$XP/home/.trend-scout" "$XP/bin"
# 静态守卫:脚本非注释行不得再用 BSD 专用写法或调 jq(macOS 上这类写法照常过,只有静态查才拦得住)
n=$((n+1)); _XG=$(grep -nE 'date( -u)? -v[-+]|date -r ["$0-9]|stat[ ]-f|(^|[;&|(]|\$\()[[:space:]]*jq[[:space:]]' "$D"/*.sh "$D"/*.py 2>/dev/null | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')
[ -z "$_XG" ] || { echo "❌ 跨平台[BSD写法]: Linux 沙箱不认: $(echo "$_XG" | head -3 | tr '\n' ' ')"; fail=$((fail+1)); }
# json 直灌不依赖 jq:jq 换成一调就失败的桩;输出须与原 jq 表达式逐字节一致(期望值由 v3.4.2 jq 版实跑得出)
printf '#!/bin/sh\necho "jq 被调用" >&2; exit 127\n' > "$XP/bin/jq"; chmod +x "$XP/bin/jq"
cat > "$XP/b0.json" <<'JEOF'
{"topics":[{"id":11,"domain":"crypto","status":0,"keywords":"BTC,ETF"},{"id":"12","domain":"tradfi","status":2,"keywords":""},{"id":13,"status":1,"keywords":null},{"id":14,"domain":"crypto","status":3,"keywords":"a\tb\\c"}]}
JEOF
n=$((n+1)); _XS=$(HOME="$XP/home" PATH="$XP/bin:$PATH" "$D/log-snapshot.sh" json "$XP/b0.json" 2>&1)
_XE=$(printf '11\tcrypto\t0\tBTC,ETF\n12\ttradfi\t2\t-\n13\t\t1\t-\n14\tcrypto\t3\ta\\tb\\\\c')
{ echo "$_XS" | grep -q 'snapshots: +4 行' && [ "$(cut -f2- "$XP/home/.trend-scout/snapshots.tsv" 2>/dev/null)" = "$_XE" ]; } || { echo "❌ 跨平台[json直灌]: 无 jq 时应照常写 4 行且与 jq 版一致，得到: $(echo "$_XS" | head -2 | tr '\n' ' ')"; fail=$((fail+1)); }
# circuit 时间列:BSD `date -r <秒>` 在 Linux 是取文件 mtime,时间列会变空。TZ 用 POSIX 串(沙箱可能没装 tzdata);期望值由 macOS /bin/date -r 独立算出
printf '1788399480000\tTG探针\tfused\t-\t测试\n' > "$XP/home/.trend-scout/circuit-log.tsv"
n=$((n+1)); _XC=$(HOME="$XP/home" TZ=CST-8 "$D/circuit.sh" history TG探针 2>&1; HOME="$XP/home" TZ=CST-8 "$D/circuit.sh" get 2>&1)
{ echo "$_XC" | grep -q '^09-03 09:38 fused' && echo "$_XC" | grep -q '\[自09-03 09:38\]'; } || { echo "❌ 跨平台[circuit时间列]: 期望 09-03 09:38，得到: $(echo "$_XC" | tr '\n' ' ')"; fail=$((fail+1)); }
rm -rf "$XP"

# ── v3.5.4(09-21 Evose 第二十轮缝合试跑实证)────────────────────────────────
# ① 双要素机械闸:纯价格且幅度不够 → WARN 双要素-缺诱因;有诱因/幅度够/有价格腿的不误报
n=$((n+1)); python3 "$D/lint.py" title "AKE跌18.46%，报0.053美元" crypto | grep -q $'^WARN\t双要素-缺诱因' || { echo "❌ 双要素(v3.5.4): 纯价格 18.46%<30% 应 WARN 缺诱因"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/lint.py" title "ORBIO 24小时涨106%，市值8670万美元" crypto | grep -q '双要素-缺诱因' && { echo "❌ 双要素(v3.5.4): 幅度 106% 已过 crypto 30% 线,不该报缺诱因"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/lint.py" title "SK海力士考虑在美建闪存厂，收涨6.4%" tradfi | grep -q '双要素' && { echo "❌ 双要素(v3.5.4): 有诱因有价格的题被误报"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/lint.py" title "SK Hynix Inc.涨5.4%" tradfi | grep -q $'^WARN\t双要素-缺诱因' || { echo "❌ 双要素(v3.5.4): tradfi 纯价格 5.4%<10% 应 WARN 缺诱因"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/lint.py" title "美国制裁伊朗加密交易所BitBank" crypto | grep -q $'^WARN\t双要素-缺价格' || { echo "❌ 双要素(v3.5.4): 无价格腿应 WARN 缺价格"; fail=$((fail+1)); }
# ② plan-check.py:撤题码配「改」、编造的码、列数不对 → FAIL 且 exit 1;合规表 exit 0
PC=$(mktemp -d)
printf '【决策表】\nid｜domain｜当前标题｜动作｜新标题｜reason_code｜判据\n12557｜crypto｜GENIUS下月解锁，抛压会来吗？｜改｜GENIUS传下月解锁，24小时涨3%%｜疑问句-悬念｜④\n12467｜crypto｜NEAR涨17%%｜改｜NEAR涨17.69%%，报4.178美元｜时效-窗口题｜②\n12513 | crypto | update | 改归因 | OFC跌25.55%% | x\n【弃建】\n' > "$PC/bad.txt"
printf '【决策表】\n12489｜crypto｜Hyperliquid借贷首日2.69亿，HYPE报91.6｜改｜Hyperliquid借贷首日2.69亿，HYPE报93｜承接更新｜②窗口题 实测 OKX\n12487｜crypto｜SEC放行代币化股票，BP涨13.2%%｜留｜—｜留档｜无实测\n【弃建】\n' > "$PC/ok.txt"
_PB=$(python3 "$D/plan-check.py" "$PC/bad.txt" 2>&1); _pbrc=$?
n=$((n+1)); { [ $_pbrc -eq 1 ] && echo "$_PB" | grep -q $'^FAIL\t12557.*撤题枚举' && echo "$_PB" | grep -q $'^FAIL\t12467.*不在任何枚举' && echo "$_PB" | grep -q $'^FAIL\t12513.*列数'; } || { echo "❌ plan-check(v3.5.4): 撤码配改/编造码/列数错 应逐行 FAIL 且 exit 1,得到 rc=$_pbrc: $(echo "$_PB" | head -3 | tr '\n' ' ')"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/plan-check.py" "$PC/ok.txt" >/dev/null 2>&1 || { echo "❌ plan-check(v3.5.4): 合规决策表不该 FAIL"; fail=$((fail+1)); }
# v3.5.5(09-21 第二十一轮 Evose 实测):判据正文里出现「【存量取价】」不得截断决策表段;带前缀的表头不算数据行
printf '【决策表】\n列序：题号 | domain | 动作 | reason_code | 新标题 | 判据\n12557｜crypto｜旧题｜改｜GENIUS传下月解锁，24小时涨3%%｜承接更新｜价格腿：【存量取价】段本轮未送达\n12487｜crypto｜SEC放行代币化股票，BP涨13.2%%｜留｜—｜留档｜【存量取价】段未送达\n12485｜crypto｜CFG题｜留｜—｜留档｜同上\n【留-撤对照】\n无\n' > "$PC/mid.txt"
n=$((n+1)); python3 "$D/plan-check.py" "$PC/mid.txt" 2>&1 | grep -q '^PLAN: 行=3 ' || { echo "❌ plan-check(v3.5.5): 判据里的【…】截断了决策表段,或表头被当成数据行: $(python3 "$D/plan-check.py" "$PC/mid.txt" 2>&1 | head -1)"; fail=$((fail+1)); }
# ③ lark-push:缺 lark-cli 不崩(_cli 返回 127);.BOOTSTRAP-NOKEY 在位默认转预演,LARK_ALLOW_NOKEY=1 才真发
_LK=$(PC="$PC" D="$D" python3 - <<'LKEOF' 2>&1
import os, importlib.util
from unittest import mock
sp=importlib.util.spec_from_file_location('lp',os.path.join(os.environ['D'],'lark-push.py')); lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
lp.LARK_CLI='/nonexistent-lark-cli'
rc,_d,err=lp._cli(['im','+messages-send'])
print('CLI', rc, 'lark-cli' in err)
R=os.path.join(os.environ['PC'],'real'); os.makedirs(R); lp.REAL=R
open(os.path.join(R,'.BOOTSTRAP-NOKEY'),'w').write('x')
seen=[]
pl={'run_ts':1,'kind':'abort','main':'m','threads':[],'attach':[],'win_from':0,'win_to':1}
with mock.patch.object(lp,'save_report',lambda p:None), mock.patch.object(lp,'send_payload',lambda p,c,dry=False:(seen.append(dry) or (True,'dry-run',''))):
    r1=lp.deliver(pl,{'enabled':True,'chat_id':'c'})
    os.environ['LARK_ALLOW_NOKEY']='1'; r2=lp.deliver(pl,{'enabled':True,'chat_id':'c'})
print('NOKEY', r1, seen)
LKEOF
)
n=$((n+1)); echo "$_LK" | grep -q '^CLI 127 True' || { echo "❌ lark-push(v3.5.4): 缺 lark-cli 应返回 127 而不是抛异常: $(echo "$_LK" | tail -2 | tr '\n' ' ')"; fail=$((fail+1)); }
n=$((n+1)); echo "$_LK" | grep -q '^NOKEY 0 \[True, False\]' || { echo "❌ lark-push(v3.5.4): .BOOTSTRAP-NOKEY 在位应默认预演、LARK_ALLOW_NOKEY=1 才真发: $(echo "$_LK" | tail -2 | tr '\n' ' ')"; fail=$((fail+1)); }
rm -rf "$PC"

# ── v3.5.6(09-21 Evose 第二十三轮):「不成立」必须带证据、不许一句理由批量驳回 ─────────────
CH=$(mktemp -d); printf '# h\n' > "$CH/a.tsv"
_la(){ ACTIONS="$CH/a.tsv" SNAPSHOTS="$CH/s.tsv" REJ="$CH/r.tsv" "$D/log-action.sh" "$@" >/dev/null 2>&1; }
n=$((n+1)); _la note 12467 复审员挑战 "不成立:演练·未实调console｜时点差，复审站在现在时点复检，价格滚动不可比" && { echo "❌ 不成立证据闸(v3.5.6): 无数字无引文的「不成立」应拒写"; fail=$((fail+1)); }
n=$((n+1)); _la note 12467 复审员挑战 "不成立:演练·未实调console｜r22 原文 NEAR +23.47% last=4.339，复审晚 5 小时取价" || { echo "❌ 不成立证据闸(v3.5.6): 带实测数字的「不成立」不该被拒"; fail=$((fail+1)); }
n=$((n+1)); _la note 12545 复审员挑战 "不成立:演练·未实调console｜r22 原文 NEAR +23.47% last=4.339，复审晚 5 小时取价" && { echo "❌ 不成立一刀切闸(v3.5.6): 与另一题逐字相同的「不成立」理由应拒写"; fail=$((fail+1)); }
n=$((n+1)); _la note 12035 复审员挑战 "不成立:理由『张冠李戴确实』『热度升温与价格反向』全部支持我的撤" || { echo "❌ 不成立证据闸(v3.5.6): 『』引文应算证据(本机 12035 历史写法)"; fail=$((fail+1)); }
n=$((n+1)); _la note 10000002963 复审员挑战 "不成立:演练·未实调console｜盘前274.05来自本轮取价记录(auditor-01.txt第12行「本轮只有BE盘前274.05」)，复审员检ask 270.7为另一时点" && { echo "❌ 不成立自证闸(v3.5.7): 只引审核员决策表的「不成立」应拒写"; fail=$((fail+1)); }
n=$((n+1)); _la note 12489 复审员挑战 "不成立:演练·未实调console｜HYPE 94.68 见 scanner-1789979164000-02.txt 取价记录第 31 行，决策表 auditor-01 第 20 行照抄" || { echo "❌ 不成立自证闸(v3.5.7): 同时引了扫描员原件的不该被拒"; fail=$((fail+1)); }
rm -rf "$CH"

# ── v3.5.8(09-22):gate.py Gate 取价——同名冲突不给价、注册表钉市场、Gate 没有转 CoinGecko、tradfi 跳过 ─────
GT=$(mktemp -d)
printf '[{"currency_pair":"ONE_USDT","last":"0.00503","change_percentage":"6.3","quote_volume":"1830000"},{"currency_pair":"CFG_USDT","last":"0.1345","change_percentage":"-3.2","quote_volume":"410000"}]' > "$GT/s.json"
printf '[{"contract":"ONE_USDT","last":"0.00381","change_percentage":"-2.2","volume_24h_quote":"13800000"},{"contract":"CFG_USDT","last":"0.1346","change_percentage":"-3.0","volume_24h_quote":"360000"}]' > "$GT/f.json"
printf '{"tokens":{},"blocked":{},"price_map":{"KNOTS":{"cg_id":"knots"}}}' > "$GT/c0.json"
printf '{"tokens":{},"blocked":{},"price_map":{"ONE":{"gate":"futures","cg_id":"harmony"}}}' > "$GT/c1.json"
_gt(){ GATE_SPOT_JSON="$GT/s.json" GATE_FUT_JSON="$GT/f.json" CONTRACTS_JSON="$1" python3 "$D/gate.py" "${@:2}" 2>&1; }
n=$((n+1)); _gt "$GT/c0.json" t ONE | grep -q '同名冲突' || { echo "❌ gate.py(v3.5.8): 未登记且现货/永续差>5% 应判同名冲突不给价"; fail=$((fail+1)); }
n=$((n+1)); _gt "$GT/c1.json" t ONE | grep -q 'Gate·永续·24h last=0.00381' || { echo "❌ gate.py(v3.5.8): 注册表钉 futures 应只取永续"; fail=$((fail+1)); }
n=$((n+1)); _gt "$GT/c0.json" t KNOTS | grep -q 'CoinGecko cg_id=knots' || { echo "❌ gate.py(v3.5.8): Gate 没有时应给出 CoinGecko cg_id"; fail=$((fail+1)); }
printf '12564｜crypto｜ONE｜ONE 题\n12529｜crypto｜ENA,Ethena｜x\n10000002963｜tradfi｜BE｜y\n12485｜crypto｜CFG｜z\n' > "$GT/l.txt"
_GL=$(_gt "$GT/c1.json" list "$GT/l.txt")
n=$((n+1)); echo "$_GL" | grep -q '^GATE: 行=4 取到=2 同名冲突=0 Gate没有=1 tradfi=1' || { echo "❌ gate.py(v3.5.8): list 汇总不对: $(echo "$_GL" | tail -1)"; fail=$((fail+1)); }
printf '12605｜crypto｜USDe,Ethena,ENA｜USDe脱锚\n' > "$GT/l2.txt"
n=$((n+1)); _gt "$GT/c0.json" list "$GT/l2.txt" | grep -q '^12605｜USDE｜' || { echo "❌ gate.py(v3.5.10): keywords 首个代号 USDe(混写)应认成 USDE,不许跳到 ENA"; fail=$((fail+1)); }
printf '[]' > "$GT/e.json"
n=$((n+1)); GATE_SPOT_JSON="$GT/e.json" GATE_FUT_JSON="$GT/e.json" CONTRACTS_JSON="$GT/c0.json" python3 "$D/gate.py" t ONE >/dev/null 2>&1 && { echo "❌ gate.py(v3.5.8): 两个端点都空时应退出码非0(通道故障),不许报 Gate 没有"; fail=$((fail+1)); }
rm -rf "$GT"

# ── v3.5.9(09-22,待办 20):Evose 里钉合约——dex.py --evidence 不连网入册、contracts-sync 每轮写回与叠加、plan-check 钉合约段 ─────
CS=$(mktemp -d); mkdir -p "$CS/st"
printf '{"tokens":{"OLD":{"chain":"bsc","address":"0x9999999999999999999999999999999999999999"}},"blocked":{},"price_map":{}}' > "$CS/base.json"
cp "$CS/base.json" "$CS/c.json"; cp "$CS/c.json" "$CS/start.json"
_A=0x1111111111111111111111111111111111111111
n=$((n+1)); CONTRACTS_JSON="$CS/c.json" python3 "$D/dex.py" pin NEWT bsc $_A '深潮原文' --evidence "NEWT｜bsc｜$_A" >/dev/null 2>&1 || { echo "❌ dex.py(v3.5.9): --evidence 带地址与依据应入册"; fail=$((fail+1)); }
n=$((n+1)); CONTRACTS_JSON="$CS/c.json" python3 "$D/dex.py" pin QQQ bsc 0x2222222222222222222222222222222222222222 '依据' --evidence "QQQ｜bsc｜$_A" >/dev/null 2>&1 && { echo "❌ dex.py(v3.5.9): 核实原文里没有该地址应拒绝入册"; fail=$((fail+1)); }
n=$((n+1)); CONTRACTS_JSON="$CS/c.json" python3 "$D/dex.py" pin EEE eth 0x3333333333333333333333333333333333333333 '依据' --evidence "EEE eth 0x3333333333333333333333333333333333333333" >/dev/null 2>&1; python3 -c "import json,sys;sys.exit(json.load(open('$CS/c.json'))['tokens']['EEE']['chain']!='ethereum')" || { echo "❌ dex.py(v3.5.9): GeckoTerminal 链名 eth 应换算成登记表的 ethereum"; fail=$((fail+1)); }
python3 "$D/contracts-sync.py" diff "$CS/start.json" "$CS/c.json" 1790000000001 "$CS/st" >/dev/null
n=$((n+1)); [ -f "$CS/st/contracts-delta-1790000000001.json" ] || { echo "❌ contracts-sync(v3.5.9): 有变化应写出变化文件"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/contracts-sync.py" diff "$CS/start.json" "$CS/c.json" 1790000000001 "$CS/st" >/dev/null 2>&1 && { echo "❌ contracts-sync(v3.5.9): 同名变化文件已存在应拒写"; fail=$((fail+1)); }
cp "$CS/base.json" "$CS/r.json"; python3 "$D/contracts-sync.py" apply "$CS/r.json" "$CS/st" >/dev/null
n=$((n+1)); python3 -c "import json,sys;d=json.load(open('$CS/r.json'));sys.exit(not('NEWT' in d['tokens'] and 'OLD' in d['tokens']))" || { echo "❌ contracts-sync(v3.5.9): 叠加后应既有底版又有本轮钉的"; fail=$((fail+1)); }
CONTRACTS_JSON="$CS/base.json" python3 "$D/contracts-sync.py" pull "$CS/st" >/dev/null; cp "$CS/base.json" "$CS/r2.json"
n=$((n+1)); python3 "$D/contracts-sync.py" apply "$CS/r2.json" "$CS/st" | grep -q '跳过(≤底版cut 1790000000001)=1' || { echo "❌ contracts-sync(v3.5.9): 本机 pull 过的变化文件开跑时应跳过"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/contracts-sync.py" diff "$CS/start.json" "$CS/start.json" 1790000000002 "$CS/st" | grep -q '无变化' && [ ! -f "$CS/st/contracts-delta-1790000000002.json" ] || { echo "❌ contracts-sync(v3.5.9): 无变化不应写文件"; fail=$((fail+1)); }
cp "$CS/st/contracts-delta-1790000000001.json" "$CS/st/contracts-delta-1790000000009.json"
n=$((n+1)); python3 "$D/contracts-sync.py" apply "$CS/r.json" "$CS/st" >/dev/null 2>&1 && { echo "❌ contracts-sync(v3.5.9): 文件名与内容 run_ts 不一致应拒绝叠加"; fail=$((fail+1)); }
printf '【决策表】\n12604｜crypto｜T｜留｜-｜留档｜判据\n【钉合约】\nNEWT｜bsc｜%s｜钉｜深潮原文\nFAKE｜bsc｜0x4444444444444444444444444444444444444444｜钉｜自拟\n' $_A > "$CS/aud.txt"
printf '【待钉候选】\nNEWT｜bsc｜%s｜NewT｜vol 1.2M\n' $_A > "$CS/scan.txt"
n=$((n+1)); python3 "$D/plan-check.py" "$CS/aud.txt" "$CS/scan.txt" | grep -q 'FAIL	PIN FAKE' || { echo "❌ plan-check(v3.5.9): 地址不在扫描员【待钉候选】里的「钉」应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/plan-check.py" "$CS/aud.txt" "$CS/scan.txt" | grep -q 'FAIL	PIN NEWT' && { echo "❌ plan-check(v3.5.9): 地址来自候选的「钉」不应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/contracts-sync.py" apply "$CS/base.json" "$CS/none/contracts-delta-*.json" | grep -q '变化文件=0' || { echo "❌ contracts-sync(v3.5.9): 项目里还没有变化文件(通配符没匹配到)应视为 0 个,不许报错停跑"; fail=$((fail+1)); }
rm -rf "$CS"

# ── v3.5.10(09-22):write-audit.py 台账外写操作检测——Evose 子 Agent 能经 exec_tool 调到写工具,收尾比对开跑/收尾 B0 ─────
WA=$(mktemp -d)
printf '{"date_range":"2026-09-19 ~ 2026-09-22","topics":[{"id":1,"title":"A","status":0,"keywords":"a","created_at":"2026-09-21 10:00:00"},{"id":2,"title":"B","status":0,"keywords":"b","created_at":"2026-09-21 10:00:00"},{"id":3,"title":"C","status":0,"keywords":"c","created_at":"2026-09-21 10:00:00"},{"id":4,"title":"D","status":0,"keywords":"d","created_at":"2026-09-18 10:00:00"},{"id":6,"title":"F","status":2,"keywords":"f","created_at":"2026-09-21 10:00:00"}]}' > "$WA/b.json"
printf '{"date_range":"2026-09-19 ~ 2026-09-22","topics":[{"id":1,"title":"A2","status":0,"keywords":"a","created_at":"2026-09-21 10:00:00"},{"id":2,"title":"B被改","status":0,"keywords":"b","created_at":"2026-09-21 10:00:00"},{"id":5,"title":"E","status":2,"keywords":"e","created_at":"2026-09-22 11:00:00"},{"id":6,"title":"F","status":2,"keywords":"f","created_at":"2026-09-21 10:00:00"}]}' > "$WA/a.json"
printf '# hdr\n1790000000000\tupdate\t1\t改数字-定稿\t-\tA→A2\n1790000000000\tupdate\t6\t改数字-定稿\t-\tF→F2\n1780000000000\tupdate\t2\t旧轮\t-\t-\n' > "$WA/act.tsv"
_WO=$(python3 "$D/write-audit.py" "$WA/b.json" "$WA/a.json" 1790000000000 "$WA/act.tsv"); _WR=$?
n=$((n+1)); echo "$_WO" | grep -q '🚨 台账外改动	2	title: B → B被改' || { echo "❌ write-audit(v3.5.10): 台账外改标题应报 🚨"; fail=$((fail+1)); }
n=$((n+1)); echo "$_WO" | grep -q '🚨 台账外改动	3	消失' || { echo "❌ write-audit(v3.5.10): 窗口内的题台账外消失应报 🚨"; fail=$((fail+1)); }
n=$((n+1)); echo "$_WO" | grep -q '	4	' && { echo "❌ write-audit(v3.5.10): 滑出日期窗口的题不该报"; fail=$((fail+1)); }
n=$((n+1)); echo "$_WO" | grep -q 'ℹ️ 新增未记	5' || { echo "❌ write-audit(v3.5.10): 新增未记应提示"; fail=$((fail+1)); }
n=$((n+1)); echo "$_WO" | grep -q '⚠️ 台账无效果	6' || { echo "❌ write-audit(v3.5.10): 台账记了改但线上没变应提醒"; fail=$((fail+1)); }
n=$((n+1)); echo "$_WO" | grep -q '	1	' && { echo "❌ write-audit(v3.5.10): 台账有记录且线上变了不该报"; fail=$((fail+1)); }
n=$((n+1)); [ "$_WR" -eq 1 ] && echo "$_WO" | tail -1 | grep -q '^WRITE-AUDIT: 台账写题=2 线上有变化=4 台账外改动=2 台账无效果=1 新增未记=1' || { echo "❌ write-audit(v3.5.10): 汇总或退出码不对: $(echo "$_WO" | tail -1) rc=$_WR"; fail=$((fail+1)); }
printf '{"topics":[{"id":7,"title":"G","status":0,"keywords":"g","created_at":"2026-09-18 23:00:00"},{"id":8,"title":"H","status":0,"keywords":"h","created_at":"2026-09-20 10:00:00"}]}' > "$WA/b2.json"
printf '{"topics":[{"id":8,"title":"H","status":0,"keywords":"h","created_at":"2026-09-20 10:00:00"}]}' > "$WA/a2.json"
n=$((n+1)); python3 "$D/write-audit.py" "$WA/b2.json" "$WA/a2.json" 1790000000000 "$WA/act.tsv" >/dev/null || { echo "❌ write-audit(v3.5.10): B0 无 date_range 时,早于收尾最早题日期的消失应视为滑出窗口"; fail=$((fail+1)); }
rm -rf "$WA"

# ── v3.5.11(09-23):leak-guard.py 导出/推送前查凭证——项目文件与附件链接公开,密钥落进去才是真外泄 ─────
LG=$(mktemp -d); mkdir -p "$LG/out" "$LG/h/.trend-scout"
_K='FAKEkeyAAAAbbbbCCCCddddEEEEffff0123456789+/='; _S='larkFakeSecret0123456789abcdefXY'
_KFP=$(python3 -c "import hashlib,sys;print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:16])" "$_K")
printf '正常报告\n' > "$LG/out/ok.md"
n=$((n+1)); LEDGER_KEY="$_K" python3 "$D/leak-guard.py" --fp "$_KFP" "$LG/out" >/dev/null || { echo "❌ leak-guard(v3.5.11): 干净目录应退出 0"; fail=$((fail+1)); }
printf 'x %s y\n' "$_K" > "$LG/out/full.md"
_LO=$(LEDGER_KEY="$_K" python3 "$D/leak-guard.py" "$LG/out" 2>&1); _LR=$?
n=$((n+1)); [ "$_LR" -eq 1 ] && echo "$_LO" | grep -q "full.md	LEDGER_KEY" || { echo "❌ leak-guard(v3.5.11): 含密钥全串应命中退出 1"; fail=$((fail+1)); }
n=$((n+1)); echo "$_LO" | grep -qF "${_K:5:16}" && { echo "❌ leak-guard(v3.5.11): 输出里不许出现密钥片段"; fail=$((fail+1)); }
rm "$LG/out/full.md"; printf '规则面板给的是 %s…\n' "${_K:10:17}" > "$LG/out/part.md"
n=$((n+1)); LEDGER_KEY="$_K" python3 "$D/leak-guard.py" "$LG/out" >/dev/null 2>&1; [ $? -eq 1 ] || { echo "❌ leak-guard(v3.5.11): 截出 ≥16 字符的一段也应命中"; fail=$((fail+1)); }
rm "$LG/out/part.md"; printf '%s\n' "$_K" | gzip > "$LG/out/j.md.gz"
n=$((n+1)); LEDGER_KEY="$_K" python3 "$D/leak-guard.py" "$LG/out" >/dev/null 2>&1; [ $? -eq 1 ] || { echo "❌ leak-guard(v3.5.11): .gz 应解开查"; fail=$((fail+1)); }
rm "$LG/out/j.md.gz"; mkdir -p "$LG/t"; printf 'secret=%s\n' "$_S" > "$LG/t/r.txt"; tar -czf "$LG/out/b.tar.gz" -C "$LG/t" r.txt
n=$((n+1)); LEDGER_KEY="$_K" LARK_APP_SECRET="$_S" python3 "$D/leak-guard.py" "$LG/out" 2>&1 | grep -q 'b.tar.gz!r.txt	LARK_APP_SECRET' || { echo "❌ leak-guard(v3.5.11): tar.gz 成员里的 App Secret 应命中"; fail=$((fail+1)); }
rm "$LG/out/b.tar.gz"; printf '%s' "$_K" > "$LG/out/x.csv.enc"
n=$((n+1)); LEDGER_KEY="$_K" python3 "$D/leak-guard.py" "$LG/out" | grep -q '跳过密文=1 命中=0' || { echo "❌ leak-guard(v3.5.11): .enc 是密文应跳过"; fail=$((fail+1)); }
n=$((n+1)); env -u LEDGER_KEY HOME="$LG/h" python3 "$D/leak-guard.py" "$LG/out" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ leak-guard(v3.5.11): 没有密钥应退出 2,不许当作查过"; fail=$((fail+1)); }
n=$((n+1)); LEDGER_KEY="wrong$_K" python3 "$D/leak-guard.py" --fp "$_KFP" "$LG/out" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ leak-guard(v3.5.11): 指纹不符应退出 2"; fail=$((fail+1)); }
touch "$LG/h/.trend-scout/.BOOTSTRAP-NOKEY"
n=$((n+1)); env -u LEDGER_KEY HOME="$LG/h" python3 "$D/leak-guard.py" --allow-nokey "$LG/out" | grep -q 'SKIP' || { echo "❌ leak-guard(v3.5.11): 免解密环境加 --allow-nokey 应 SKIP 退出 0"; fail=$((fail+1)); }
n=$((n+1)); LEDGER_KEY="$_K" python3 "$D/leak-guard.py" "$LG/nosuch" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ leak-guard(v3.5.11): 路径不存在应退出 2"; fail=$((fail+1)); }
rm -rf "$LG"

# ── v3.5.12(09-23):ledger-sync.py 本机台账→项目持续同步——长期密钥、公钥打包、开跑以同步包为底版再追加 Evose 分片 ─────
LS=$(mktemp -d); mkdir -p "$LS/loc/reports" "$LS/sb" "$LS/in" "$LS/k" "$LS/sb2"
_K='FAKEkeyAAAAbbbbCCCCddddEEEEffff0123456789+/='
_KFP=$(python3 -c "import hashlib,sys;print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:16])" "$_K")
for f in actions.tsv snapshots.tsv checklists.log.tsv event-watch.tsv circuit-log.tsv drift.tsv lark-push.log.tsv review-verify.log.tsv actions-rejected.tsv; do printf '# hdr\n1790000000000\tloc\n' > "$LS/loc/$f"; done
printf '1789000000000\n1790000000000\n' > "$LS/loc/last-refresh.txt"; echo rev > "$LS/loc/reports/review-1790000000000.md"; echo r > "$LS/loc/reports/round-1790000000000.md"
touch -t 202609201200 "$LS/loc/reports/review-1790000000000.md"
n=$((n+1)); LEDGER_KEY="$_K" python3 "$D/ledger-sync.py" keygen --fp "$_KFP" "$LS/k" 2>/dev/null | grep -q '自检=一致' || { echo "❌ ledger-sync(v3.5.12): keygen 应生成并自检私钥密文"; fail=$((fail+1)); }
n=$((n+1)); LEDGER_KEY="wrong$_K" python3 "$D/ledger-sync.py" keygen --fp "$_KFP" "$LS/k2" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ ledger-sync(v3.5.12): 指纹不符 keygen 应退出 2"; fail=$((fail+1)); }
_PO=$(LEDGER_SYNC_HOME="$LS/loc" python3 "$D/ledger-sync.py" pack "$LS/k/inbox-pub.pem" "$LS/in" 2>&1)
n=$((n+1)); echo "$_PO" | grep -q '^PACK: cut=1790000000000 台账=10 复审=1 周报=0 文件=11' || { echo "❌ ledger-sync(v3.5.12): pack 汇总不对(round- 报告不该进包): $(echo "$_PO" | head -1)"; fail=$((fail+1)); }
# v3.7.11(10-22 回流):evose-included.txt 里记的 Evose 分片进 includes_shards,Evose 开跑不再重复追加
n=$((n+1)); echo "$_PO" | grep -q '包内已含 Evose 分片=0' || { echo "❌ ledger-sync(v3.7.11): 没有 evose-included.txt 时应报 0 片: $(echo "$_PO" | head -1)"; fail=$((fail+1)); }
printf 'actions-1790000000001.csv.enc\npushes-1790000000002.csv.enc\nactions-1790000000001.csv.enc\n' > "$LS/loc/evose-included.txt"
_PO2=$(LEDGER_SYNC_HOME="$LS/loc" python3 "$D/ledger-sync.py" pack "$LS/k/inbox-pub.pem" "$LS/in-inc" 2>&1)
n=$((n+1)); echo "$_PO2" | grep -q '包内已含 Evose 分片=2' || { echo "❌ ledger-sync(v3.7.11): evose-included.txt 应去重后进 includes_shards(2 片): $(echo "$_PO2" | head -1)"; fail=$((fail+1)); }
rm -f "$LS/loc/evose-included.txt"
# v3.7.11(10-22 循环第 3、4 环):包里带最近一份复盘;--final 终版包 cut 取打包时刻(本机不再出 last-refresh)
mkdir -p "$LS/loc/retro"; echo '## 今天注意' > "$LS/loc/retro/2026-10-20.md"; echo '## 今天注意' > "$LS/loc/retro/2026-10-21.md"
_PO3=$(LEDGER_SYNC_HOME="$LS/loc" python3 "$D/ledger-sync.py" pack "$LS/k/inbox-pub.pem" "$LS/in-fin" --final 2>&1)
n=$((n+1)); echo "$_PO3" | grep -q '复盘=1 终版(本机已停写)' && ! echo "$_PO3" | grep -q '^PACK: cut=1790000000000' && ls "$LS/in-fin" | grep -q '^sync-17[0-9]\{11\}\.tar\.gz\.enc$' || { echo "❌ ledger-sync(v3.7.11): pack --final 应只带最近一份复盘、cut 取打包时刻: $(echo "$_PO3" | head -1)"; fail=$((fail+1)); }
rm -rf "$LS/loc/retro"
n=$((n+1)); LEDGER_SYNC_HOME="$LS/loc" python3 "$D/ledger-sync.py" pack "$LS/k/inbox-pub.pem" "$LS/in" >/dev/null 2>&1 && { echo "❌ ledger-sync(v3.5.12): 同 cut 的同步包已存在应拒写"; fail=$((fail+1)); }
cp "$LS/k/inbox-priv.pem.enc" "$LS/in/"
printf '1790500000000\tevose\n' > "$LS/in/actions-1790500000000.csv"; : > "$LS/in/actions-1790500000000.csv.enc"
printf '1789500000000\n' > "$LS/in/last-refresh-1789500000000.csv"; : > "$LS/in/last-refresh-1789500000000.csv.enc"
printf 'old\n' > "$LS/in/actions-migration-1789029709000.csv"; : > "$LS/in/actions-migration-1789029709000.csv.enc"
echo agent > "$LS/in/review-agent.md"; echo evrev > "$LS/in/review-1790500000000.md"; : > "$LS/in/review-1790500000000.md.enc"
echo other > "$LS/in/review-1790000000000.md"; : > "$LS/in/review-1790000000000.md.enc"
n=$((n+1)); LEDGER_KEY="$_K" LEDGER_SYNC_HOME="$LS/sb" python3 "$D/ledger-sync.py" open --fp "$_KFP" "$LS/in" 2>/dev/null | grep -q '^SYNC: cut=1790000000000 文件=11 台账=10 复审=1 周报=0 清单核对=一致' || { echo "❌ ledger-sync(v3.5.12): open 应解开同步包并核清单"; fail=$((fail+1)); }
n=$((n+1)); python3 -c "import os,sys;sys.exit(int(os.path.getmtime(sys.argv[1]))!=int(os.path.getmtime(sys.argv[2])))" "$LS/sb/reports/review-1790000000000.md" "$LS/loc/reports/review-1790000000000.md" || { echo "❌ ledger-sync(v3.5.12): 复审文件 mtime 应原样保留(lark-push 按 mtime 认当前复审)"; fail=$((fail+1)); }
n=$((n+1)); LEDGER_KEY="$_K" LEDGER_SYNC_HOME="$LS/sb" python3 "$D/ledger-sync.py" open --fp "$_KFP" "$LS/in" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ ledger-sync(v3.5.12): 台账已存在且非空时 open 应拒绝(防把同步包铺在有数据的环境上)"; fail=$((fail+1)); }
_AO=$(LEDGER_SYNC_HOME="$LS/sb" python3 "$D/ledger-sync.py" append "$LS/in" 2>&1)
n=$((n+1)); echo "$_AO" | grep -q '^APPEND: 分片=2 追加行=2 复审/周报放入=1 同名以同步包为准=1 待补发=0 跳过迁移分片=1 跳过包内已含=0 last-refresh末行补正=1' || { echo "❌ ledger-sync(v3.5.12): append 汇总不对: $_AO"; fail=$((fail+1)); }
n=$((n+1)); [ -f "$LS/sb/.sync-mark.json" ] || { echo "❌ ledger-sync(v3.5.13): append 结束应自动 mark(第 13 步 delta 从这里算起)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(tail -1 "$LS/sb/last-refresh.txt")" = 1790000000000 ] && grep -q 'evose' "$LS/sb/actions.tsv" && ! grep -q '^old' "$LS/sb/actions.tsv" && [ "$(cat "$LS/sb/reports/review-1790000000000.md")" = rev ] && [ ! -f "$LS/sb/reports/review-agent.md" ] || { echo "❌ ledger-sync(v3.5.12): 追加后内容不对(末行应为最大值/迁移分片不追加/同名复审以包为准/无 .enc 的文件不收)"; fail=$((fail+1)); }
n=$((n+1)); python3 -c "import os,sys;sys.exit(int(os.path.getmtime(sys.argv[1]))!=1790500000)" "$LS/sb/reports/review-1790500000000.md" || { echo "❌ ledger-sync(v3.5.12): 追加进来的 Evose 复审 mtime 应按文件名 run_ts 摆回,不能是解密时刻(否则被 lark-push 当成最新复审)"; fail=$((fail+1)); }
cp "$LS/in/sync-1790000000000.tar.gz.enc" "$LS/in/sync-1790000000001.tar.gz.enc"; cp "$LS/in/sync-1790000000000.key.rsa" "$LS/in/sync-1790000000001.key.rsa"
n=$((n+1)); LEDGER_KEY="$_K" LEDGER_SYNC_HOME="$LS/sb2" python3 "$D/ledger-sync.py" open --fp "$_KFP" "$LS/in" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ ledger-sync(v3.5.12): 文件名 cut 与包内不一致(被改名)应拒绝"; fail=$((fail+1)); }
rm -rf "$LS"

# ── v3.5.13(09-23):ledger-sync.py mark/delta——写回增量由脚本按字节切,不再让 Lead 手挑(第 27 轮漏了 review-verify.log) ─────
LD=$(mktemp -d); mkdir -p "$LD/h/reports" "$LD/o"
for f in actions.tsv snapshots.tsv checklists.log.tsv event-watch.tsv circuit-log.tsv drift.tsv lark-push.log.tsv review-verify.log.tsv actions-rejected.tsv last-refresh.txt; do printf '# hdr\n1790000000000\told\n' > "$LD/h/$f"; done
echo old > "$LD/h/reports/review-1790000000000.md"; echo agent > "$LD/h/reports/round-1790000000000.md"
n=$((n+1)); LEDGER_SYNC_HOME="$LD/h" python3 "$D/ledger-sync.py" mark | grep -q '^MARK: 台账=10' || { echo "❌ ledger-sync(v3.5.13): mark 应记下 10 份台账"; fail=$((fail+1)); }
printf '1790600000000\tupdate\t1\t新\n1790600000001\tcreate\t2\t新\n' >> "$LD/h/actions.tsv"; printf '1790600000002\t1790600000000\tPASS\tx\n' >> "$LD/h/review-verify.log.tsv"; echo new > "$LD/h/reports/review-1790600000000.md"
_DO=$(LEDGER_SYNC_HOME="$LD/h" python3 "$D/ledger-sync.py" delta 1790600000000 "$LD/o" 2>&1)
n=$((n+1)); echo "$_DO" | grep -q '^DELTA: run_ts=1790600000000 写出分片=2 新复审/周报=1 未变=8' || { echo "❌ ledger-sync(v3.5.13): delta 汇总不对: $(echo "$_DO" | tail -1)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(cat "$LD/o/actions-1790600000000.csv")" = "$(printf '1790600000000\tupdate\t1\t新\n1790600000001\tcreate\t2\t新')" ] && [ -f "$LD/o/review-verify-1790600000000.csv" ] && [ -f "$LD/o/review-1790600000000.md" ] && [ ! -f "$LD/o/round-1790000000000.md" ] || { echo "❌ ledger-sync(v3.5.13): delta 切出的增量不对(应只含 mark 之后追加的字节,新复审拷出,round- 不收)"; fail=$((fail+1)); }
n=$((n+1)); LEDGER_SYNC_HOME="$LD/h" python3 "$D/ledger-sync.py" delta 1790600000009 "$LD/o" | grep -q '写出分片=0 新复审/周报=0' || { echo "❌ ledger-sync(v3.5.13): delta 后 mark 应前移,再跑一次应为 0"; fail=$((fail+1)); }
printf '1790600000003\tnote\t3\t再\n' >> "$LD/h/actions.tsv"
n=$((n+1)); LEDGER_SYNC_HOME="$LD/h" python3 "$D/ledger-sync.py" delta 1790600000000 "$LD/o" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ ledger-sync(v3.5.13): 同一台账同一 run_ts 已写过一片应拒绝,不覆盖"; fail=$((fail+1)); }
sed -i.bak 's/old/OLD/' "$LD/h/drift.tsv"
n=$((n+1)); LEDGER_SYNC_HOME="$LD/h" python3 "$D/ledger-sync.py" delta 1790600000005 "$LD/o" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ ledger-sync(v3.5.13): 开跑后台账被改写(不是只追加)应退出 2"; fail=$((fail+1)); }
rm -f "$LD/h/.sync-mark.json"
n=$((n+1)); LEDGER_SYNC_HOME="$LD/h" python3 "$D/ledger-sync.py" delta 1790600000006 "$LD/o" >/dev/null 2>&1; [ $? -eq 2 ] || { echo "❌ ledger-sync(v3.5.13): 没有 mark 应退出 2"; fail=$((fail+1)); }
rm -rf "$LD"

# ── v3.5.14(09-23):plan-check --b0 核在线题 domain——第 27 轮审核员拿不到 domain 只能按题号猜,tradfi 猜成 crypto 会让写手跳过时段前缀闸 ─────
PB=$(mktemp -d)
printf '{"topics":[{"id":10000002981,"domain":"tradfi","title":"T","status":0},{"id":12633,"domain":"crypto","title":"C","status":0}]}' > "$PB/b0.json"
printf '【决策表】\n10000002981｜crypto｜T｜留｜-｜留档｜判据\n12633｜crypto｜C｜留｜-｜留档｜判据\n' > "$PB/a1.txt"
n=$((n+1)); python3 "$D/plan-check.py" "$PB/a1.txt" --b0 "$PB/b0.json" | grep -q 'FAIL	10000002981	domain=crypto 与 B0 不符(B0=tradfi)' || { echo "❌ plan-check(v3.5.14): 在线题 domain 与 B0 不符应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/plan-check.py" "$PB/a1.txt" --b0 "$PB/b0.json" | grep -q '	12633	' && { echo "❌ plan-check(v3.5.14): domain 与 B0 一致的行不该报"; fail=$((fail+1)); }
printf '【决策表】\n99999｜crypto｜X｜留｜-｜留档｜判据\n' > "$PB/a2.txt"
n=$((n+1)); python3 "$D/plan-check.py" "$PB/a2.txt" --b0 "$PB/b0.json" | grep -q 'WARN	99999	B0 里找不到这道题' || { echo "❌ plan-check(v3.5.14): B0 里没有的在线题应 WARN"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/plan-check.py" "$PB/a1.txt" >/dev/null; [ $? -eq 0 ] || { echo "❌ plan-check(v3.5.14): 不给 --b0 时保持旧行为(不核 domain 对错)"; fail=$((fail+1)); }
# ── v3.6.3(09-30 用户定):plan-check --b0 查撤 meme 行的四查行——漏写或写在判据 150 字之后,落账会被 log-action 拒写(前台已撤、台账没记) ─────
printf '{"topics":[{"id":12901,"domain":"crypto","title":"ZZMEME热度升温","keywords":"ZZMEME","status":0},{"id":12902,"domain":"crypto","title":"ZZMEME再度走强","keywords":"ZZMEME","status":0},{"id":12903,"domain":"crypto","title":"ZZMEME情绪升温","keywords":"ZZMEME","status":0},{"id":10000002990,"domain":"tradfi","title":"ZZ公司跌2%%","keywords":"ZZCO","status":0},{"id":12904,"domain":"crypto","title":"BTC热度升温","keywords":"BTC","status":0}]}' > "$PB/b0m.json"
_PAD=$(python3 -c "print('判据正文'*40)")
{ printf '【决策表】\n'
  printf '12901｜crypto｜ZZMEME热度升温｜撤｜-｜缺诱因-未达线｜四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗ 本轮实测 24h +3%%\n'
  printf '12902｜crypto｜ZZMEME再度走强｜撤｜-｜缺诱因-未达线｜%s 四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗\n' "$_PAD"
  printf '12903｜crypto｜ZZMEME情绪升温｜撤｜-｜缺诱因-未达线｜四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✓ 上所\n'
  printf '10000002990｜tradfi｜ZZ公司跌2%%｜撤｜-｜缺诱因-未达线｜涨跌不到 10%% 且诱因只是传闻\n'
  printf '12904｜crypto｜BTC热度升温｜撤｜-｜缺价格腿｜主流币,没有标的被定价\n'; } > "$PB/a3.txt"
_P4=$(TOKEN_EXISTS_JSON="$D/tests/token-exist-fixture.json" python3 "$D/plan-check.py" "$PB/a3.txt" --b0 "$PB/b0m.json" 2>&1)
n=$((n+1)); echo "$_P4" | grep -q $'^FAIL\t12901\t' && { echo "❌ plan-check(v3.6.3): 四查行在判据开头应 OK: $(echo "$_P4" | grep 12901 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P4" | grep -q $'^FAIL\t12902\t.*没有四查行' || { echo "❌ plan-check(v3.6.3): 四查行在第 150 字之后应 FAIL: $(echo "$_P4" | grep 12902 | cut -c1-80)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P4" | grep -q $'^FAIL\t12903\t.*没有四查行' || { echo "❌ plan-check(v3.6.3): 「硬事件✓」不是四格全否,应 FAIL: $(echo "$_P4" | grep 12903 | cut -c1-80)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P4" | grep -q $'^FAIL\t10000002990\t' && { echo "❌ plan-check(v3.6.3): tradfi 行用 缺诱因-未达线 不要求四查行: $(echo "$_P4" | grep 10000002990 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P4" | grep -q $'^FAIL\t12904\t' && { echo "❌ plan-check(v3.6.3): 主流币撤行不要求四查行: $(echo "$_P4" | grep 12904 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P4" | grep -q '^PLAN: 行=5 .*FAIL=2 ' || { echo "❌ plan-check(v3.6.3): 5 行里应恰好 2 行 FAIL: $(echo "$_P4" | head -1)"; fail=$((fail+1)); }
n=$((n+1)); TOKEN_EXISTS_JSON="$D/tests/token-exist-fixture.json" python3 "$D/plan-check.py" "$PB/a3.txt" >/dev/null; [ $? -eq 0 ] || { echo "❌ plan-check(v3.6.3): 不给 --b0 时不查四查行(写手沙箱没有 B0)"; fail=$((fail+1)); }
# vol3cell1223(12-23 用户「成交额也对齐」):成交额格只记录——写 ✓ 的撤行照样过机检,与 log-action 同口径
printf '【决策表】\n12901｜crypto｜ZZMEME热度升温｜撤｜-｜缺诱因-未达线｜四查:幅度✗ 成交额✓ 市值关口✗ 硬事件✗ 来源主张成交额:Odaily\n' > "$PB/a3v.txt"
n=$((n+1)); TOKEN_EXISTS_JSON="$D/tests/token-exist-fixture.json" python3 "$D/plan-check.py" "$PB/a3v.txt" --b0 "$PB/b0m.json" | grep -q '没有四查行' && { echo "❌ vol3cell1223: 成交额✓、其余三格全否的撤行不该打回"; fail=$((fail+1)); }
# ── v3.6.4(10-01 用户定,Evose 第 51 轮):建/改 新标题缺价格腿从 WARN 升 FAIL,判据写「免价格腿:监管/上架/硬事件/预告」才放行 ─────
{ printf '【决策表】\n'
  printf '12911｜tradfi｜ZZ Holdings Inc.宣布展示新模块涨5.7%%｜改｜ZZ宣布将展示新模块｜改样式-命名｜去掉法人全名\n'
  printf '12912｜crypto｜旧标题ZZ｜改｜SEC批准ZZ现货ETF｜改样式-命名｜免价格腿：监管 SEC 公告\n'
  printf '12913｜crypto｜旧标题YY｜改｜YY宣布将于10月5日主网上线｜改样式-命名｜预告题\n'
  printf '12914｜tradfi｜ZZ Holdings Inc.宣布展示新模块｜改｜ZZ宣布展示新模块，盘中涨5.7%%｜改样式-命名｜补本轮实测价\n'
  printf '12915｜crypto｜旧标题WW｜改｜WW宣布新合作｜改样式-命名｜免价格腿：合作\n'; } > "$PB/a4.txt"
_P5=$(python3 "$D/plan-check.py" "$PB/a4.txt" 2>&1); _p5rc=$?
n=$((n+1)); echo "$_P5" | grep -q $'^FAIL\t12911\t.*没有价格腿' || { echo "❌ plan-check(v3.6.4): 改出无价格腿新标题应 FAIL: $(echo "$_P5" | grep 12911 | cut -c1-100)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P5" | grep -q $'^FAIL\t12912\t' && { echo "❌ plan-check(v3.6.4): 判据写明 免价格腿：监管 应放行(留 WARN 交人复核): $(echo "$_P5" | grep 12912 | cut -c1-100)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P5" | grep -q $'\t12913\t' && { echo "❌ plan-check(v3.6.4): 预告题不要求价格腿: $(echo "$_P5" | grep 12913 | cut -c1-100)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P5" | grep -q $'^FAIL\t12914\t' && { echo "❌ plan-check(v3.6.4): 带价格腿的新标题不该 FAIL: $(echo "$_P5" | grep 12914 | cut -c1-100)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P5" | grep -q $'^FAIL\t12915\t.*没有价格腿' || { echo "❌ plan-check(v3.6.4): 免价格腿只认 监管/上架/硬事件/预告,自造类别应 FAIL"; fail=$((fail+1)); }
n=$((n+1)); [ $_p5rc -eq 1 ] && echo "$_P5" | grep -q '^PLAN: 行=5 .*FAIL=2 ' || { echo "❌ plan-check(v3.6.4): 5 行应恰好 2 行 FAIL、exit 1: rc=$_p5rc $(echo "$_P5" | head -1)"; fail=$((fail+1)); }
# ── v3.7.20(10-30 用户定,Evose 29c):承接更新只拿「免价格腿:预告」→ FAIL;别的豁免照放;非承接的预告照放 ─────
{ printf '【决策表】\n'
  printf '10000009801｜tradfi｜美国今晚20:30将公布三季度GDP，预期增3.2%%｜改｜美国三季度GDP年化增3.4%%，超预期3.2%%｜承接更新｜免价格腿：预告 到期承接\n'
  printf '10000009802｜crypto｜SEC将于今晚表决ZZ现货ETF｜改｜SEC批准ZZ现货ETF｜承接更新｜免价格腿：监管 SEC 公告\n'
  printf '10000009803｜crypto｜旧标题YY｜改｜YY宣布将于11月5日主网上线｜改样式-命名｜免价格腿：预告\n'; } > "$PB/a20.txt"
_P20=$(python3 "$D/plan-check.py" "$PB/a20.txt" 2>&1)
n=$((n+1)); echo "$_P20" | grep -q $'^FAIL\t10000009801\t.*承接更新' || { echo "❌ plan-check(v3.7.20): 承接更新拿预告免价格腿应 FAIL: $(echo "$_P20" | grep 9801 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P20" | grep -q $'^FAIL\t10000009802\t' && { echo "❌ plan-check(v3.7.20): 承接更新写监管豁免应放行: $(echo "$_P20" | grep 9802 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P20" | grep -q $'^FAIL\t10000009803\t' && { echo "❌ plan-check(v3.7.20): 非承接的预告题照放: $(echo "$_P20" | grep 9803 | cut -c1-120)"; fail=$((fail+1)); }
# ── v3.6.5(10-02 用户定,Evose 第 53 轮):tradfi 建/改 新标题有涨跌%没时段词 → FAIL(与写手第 4 条同一词表) ─────
{ printf '【决策表】\n'
  printf '10000009901｜tradfi｜旧标题A｜改｜Vicor获大单涨12%%｜改样式-命名｜补价\n'
  printf '10000009902｜tradfi｜旧标题B｜改｜Vicor获大单，盘中涨12%%｜改样式-命名｜补价\n'
  printf '10000009903｜tradfi｜旧标题C｜改｜Vicor获大单，收报35美元｜改样式-命名｜补价\n'
  printf '12921｜crypto｜旧标题D｜改｜ZZ上线币安涨32%%｜改样式-命名｜补价\n'; } > "$PB/a5.txt"
_P6=$(python3 "$D/plan-check.py" "$PB/a5.txt" 2>&1)
n=$((n+1)); echo "$_P6" | grep -q $'^FAIL\t10000009901\t.*时段词' || { echo "❌ plan-check(v3.6.5): tradfi 有涨跌%无时段词应 FAIL: $(echo "$_P6" | grep 9901 | cut -c1-100)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P6" | grep -q $'^FAIL\t1000000990[23]\t' && { echo "❌ plan-check(v3.6.5): 带盘中/只有报价的 tradfi 标题不该 FAIL: $(echo "$_P6" | grep -E '990[23]' | cut -c1-100)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P6" | grep -q $'^FAIL\t12921\t' && { echo "❌ plan-check(v3.6.5): crypto 题不查时段词"; fail=$((fail+1)); }
# ── v3.6.7(10-14 用户定):改题摘掉原诱因、新标题落成缺诱因 → FAIL(09-28 Evose 10000003016/3017 复现) ─────
{ printf '【决策表】\n'
  printf '10000009911｜tradfi｜美债收益率走高，KOSPI收跌2.4%%｜改｜KOSPI收跌2.7%%｜改数字-定稿｜原诱因无源摘除\n'
  printf '10000009912｜tradfi｜加息预期升温，黄金盘中跌2.5%%｜改｜特朗普拒绝伊朗停火提议，黄金盘中跌3.2%%｜改归因｜换有源诱因\n'
  printf '10000009913｜tradfi｜KOSPI收跌2.4%%｜改｜KOSPI收跌2.7%%｜改数字-定稿｜原题本就无诱因\n'
  printf '12931｜crypto｜NEAR Intents追回380万美元，NEAR报4.83｜改｜NEAR报4.90｜改数字-定稿｜免诱因：纯行情-A定则\n'
  printf '12932｜crypto｜NEAR Intents追回380万美元，NEAR报4.83｜改｜NEAR报4.90｜改数字-定稿｜更新价格\n'
  printf 'NEW-1｜tradfi｜-｜建｜KOSPI收跌2.7%%｜有诱因-单源待核｜建题不在本闸范围\n'; } > "$PB/a6.txt"
_P7=$(python3 "$D/plan-check.py" "$PB/a6.txt" 2>&1)
n=$((n+1)); echo "$_P7" | grep -q $'^FAIL\t10000009911\t.*诱因摘掉' || { echo "❌ plan-check(v3.6.7): 摘掉原诱因成缺诱因应 FAIL: $(echo "$_P7" | grep 9911 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P7" | grep -q $'^FAIL\t10000009912\t' && { echo "❌ plan-check(v3.6.7): 换成有出处的新诱因不该 FAIL: $(echo "$_P7" | grep 9912 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P7" | grep -q $'^FAIL\t10000009913\t' && { echo "❌ plan-check(v3.6.7): 原标题本就缺诱因的照旧 WARN,不升 FAIL"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P7" | grep -q $'^FAIL\t12931\t' && { echo "❌ plan-check(v3.6.7): 判据写明 免诱因：纯行情-A定则 应放行"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P7" | grep -q $'^FAIL\t12932\t.*诱因摘掉' || { echo "❌ plan-check(v3.6.7): crypto 摘掉诱因同样 FAIL: $(echo "$_P7" | grep 12932 | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); echo "$_P7" | grep -q $'^FAIL\tNEW-1\t.*诱因摘掉' && { echo "❌ plan-check(v3.6.7): 本闸只管改题,建题不报「诱因摘掉」"; fail=$((fail+1)); }
rm -rf "$PB"
# ── v3.6.6(10-10 用户批):硬事件词不进 ⑥ 机械撤;价位穿越算价格腿 ─────
_HE=$(cd "$D" && python3 -c 'import lint
for t in ["BLAST宣布停运，用户需迁出资产","Ledger经销商渠道设备失窃","2026年10月9日KAIA上架Upbit","某项目宣布与某链达成合作"]: print(lint.hard_event(t) or "-")' 2>&1)
n=$((n+1)); [ "$(echo "$_HE" | sed -n 1p)" != "-" ] || { echo "❌ ⑥硬事件(v3.6.6): BLAST停运应命中硬事件词"; fail=$((fail+1)); }
n=$((n+1)); [ "$(echo "$_HE" | sed -n 2p)" != "-" ] || { echo "❌ ⑥硬事件(v3.6.6): 失窃应命中硬事件词"; fail=$((fail+1)); }
n=$((n+1)); [ "$(echo "$_HE" | sed -n 3p)" != "-" ] || { echo "❌ ⑥硬事件(v3.6.6): 上架Upbit应命中硬事件词"; fail=$((fail+1)); }
n=$((n+1)); [ "$(echo "$_HE" | sed -n 4p)" = "-" ] || { echo "❌ ⑥硬事件(v3.6.6): 普通合作公告不该命中: $(echo "$_HE" | sed -n 4p)"; fail=$((fail+1)); }

# ── v3.7.0(10-15 用户定「先做 1、2」:修仪表盘 + 机械活收进代码)────────────────
_V=$(mktemp -d)
# ① 建题真实 id:历史「-」行 FIFO 接到其后带「建题后推」的状态修正行;新写法 create 行直接带真实 id;无上线行的「-」不接
printf '%s\n' \
 $'1790000000000\tcreate\t-\t有诱因-多源\t回归:建题A\t-→A题' \
 $'1790000001000\tcreate\t-\t有诱因-多源\t回归:建题B\t-→B题' \
 $'1790000002000\tupdate\t9001\t状态修正\t落此code因=建题后推status=0\t-' \
 $'1790000003000\tupdate\t9002\t状态修正\t落此code因=建题后推status=0\t-' \
 $'1790000004000\tcreate\t9003\t有诱因-多源\t回归:新写法真实id\t-→C题' \
 $'1790000005000\tcreate\t-\t有诱因-多源\t回归:没上线的建题\t-→D题' \
 $'1790099999000\tupdate\t9004\t状态修正\t落此code因=建题后推status=0\t-' > "$_V/a.tsv"
_got=$(ACTIONS="$_V/a.tsv" python3 -c "import sys;sys.path.insert(0,'$D');import ledger;print(','.join(sorted(ledger.created_ids())))")
n=$((n+1)); [ "$_got" = "9001,9002,9003" ] || { echo "❌ ledger(v3.7.0): 建题 id 解析应为 9001,9002,9003(超 2h 的上线行不接),得到 $_got"; fail=$((fail+1)); }
_got=$(python3 -c "import sys;sys.path.insert(0,'$D');import lint;print('-' in lint.created_ids('$_V/a.tsv'))")
n=$((n+1)); [ "$_got" = "False" ] || { echo "❌ lint.created_ids(v3.7.0): 不该再收「-」(b0-audit ⑤ 会把我建的题当系统建)"; fail=$((fail+1)); }
# ② log-action:预检模式不落账;纠错-自纠 必须带标题变更;拒写行带结构列;同动作同 id 其后落账=自动处理;reject-ok 显式处理
_lv(){ ACTIONS="$_V/la.tsv" SNAPSHOTS="$_V/ls.tsv" REJ="$_V/lr.tsv" REJ_OK="$_V/lok.tsv" UNLOGGED="$_V/lu.tsv" B0JSON="$_V/b0.json" "$@" >/dev/null 2>&1; echo $?; }
echo '[{"id":9811,"domain":"tradfi","title":"X收跌7.9%","keywords":"X","status":0,"closed_ts":9999999999999},{"id":9812,"domain":"tradfi","title":"Y收跌5%","keywords":"Y","status":0,"closed_ts":1000}]' > "$_V/b0.json"
n=$((n+1)); [ "$(LA_CHECK=1 _lv "$D/log-action.sh" create - 有诱因-多源 "回归:预检模式不落账" "-→X")" = "0" ] && [ ! -s "$_V/la.tsv" ] || { echo "❌ log-action(v3.7.0): LA_CHECK=1 应只校验不落账"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_lv "$D/log-action.sh" update 9811 纠错-自纠 "回归:纠错缺标题变更" -)" != "0" ] || { echo "❌ log-action(v3.7.0): 纠错-自纠 不带标题变更应拒"; fail=$((fail+1)); }
n=$((n+1)); [ "$(awk -F'\t' 'END{print NF}' "$_V/lr.tsv")" = "5" ] || { echo "❌ log-action(v3.7.0): 拒写行应带 动作/id/rc 三列结构(共5列)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_lv "$D/log-action.sh" update 9811 纠错-自纠 "回归:二次舍入改正" "X收跌7.9%→X收跌7.8%")" = "0" ] || { echo "❌ log-action(v3.7.0): 纠错-自纠 带标题变更应放行"; fail=$((fail+1)); }
# retro1128:为下游英文翻译改中文措辞记纠错-自纠应拒(10000004084/10000004087),改样式-命名放行,注明中文原题有误放行
n=$((n+1)); [ "$(_lv "$D/log-action.sh" update 9811 纠错-自纠 "回归:下游英文标题把半日市机翻成上午场,改用感恩节后" "A半日市→A感恩节后")" != "0" ] || { echo "❌ log-action(retro1128): 译名改措辞记纠错-自纠应拒"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_lv "$D/log-action.sh" update 9811 改样式-命名 "回归:下游英文标题把半日市机翻成上午场,改用感恩节后" "A半日市→A感恩节后")" = "0" ] || { echo "❌ log-action(retro1128): 译名改措辞记改样式-命名应放行"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_lv "$D/log-action.sh" update 9811 纠错-自纠 "回归:中文原题有误:人名写错,英文翻译随之错" "A特拉布克→A特拉布科")" = "0" ] || { echo "❌ log-action(retro1128): 注明中文原题有误应放行"; fail=$((fail+1)); }
# Q22(11-28 用户定):项目方/团队/国库钱包动作套链上红线应拒,缺价格腿放行,注明非项目方放行
n=$((n+1)); [ "$(_lv "$D/log-action.sh" cull 9812 链上红线-托管流水/多空对赌 "回归:WLFI战略储备钱包卖出1.2万枚ETH,无价格腿" -)" != "0" ] || { echo "❌ log-action(Q22): 项目方钱包套红线应拒"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_lv "$D/log-action.sh" cull 9812 缺价格腿 "回归:WLFI战略储备钱包卖出1.2万枚ETH,标题无价格腿,已挂复查" -)" = "0" ] || { echo "❌ log-action(Q22): 项目方钱包记缺价格腿应放行"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_lv "$D/log-action.sh" cull 9812 链上红线-托管流水/多空对赌 "回归:巨鲸经FalconX卖出52.8万SOL,非项目方:个人地址OTC流水" -)" = "0" ] || { echo "❌ log-action(Q22): 注明非项目方应放行"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_lv "$D/log-action.sh" update 9812 纠错-自纠 "回归:过期题纠错应拒" "Y收跌5%→Y收跌6%")" != "0" ] || { echo "❌ log-action(v3.7.0): 过期题 纠错-自纠 应按 v3.6.0 拒(事实错误走撤题)"; fail=$((fail+1)); }
_un=$(ACTIONS="$_V/la.tsv" REJ="$_V/lr.tsv" REJ_OK="$_V/lok.tsv" UNLOGGED="$_V/lu.tsv" python3 "$D/ledger.py" unresolved 0)
n=$((n+1)); [ "$(echo "$_un" | grep -c .)" = "1" ] && echo "$_un" | grep -q 9812 || { echo "❌ ledger(v3.7.0): 9811 拒后已落账应自动处理、只剩 9812 未处理,得到: $_un"; fail=$((fail+1)); }
_rt=$(echo "$_un" | cut -f2)
n=$((n+1)); [ "$(_lv "$D/log-action.sh" reject-ok "$_rt" "回归:过期题改走撤题")" = "0" ] && [ -z "$(ACTIONS="$_V/la.tsv" REJ="$_V/lr.tsv" REJ_OK="$_V/lok.tsv" UNLOGGED="$_V/lu.tsv" python3 "$D/ledger.py" unresolved 0)" ] || { echo "❌ log-action(v3.7.0): reject-ok 后不该再有未处理"; fail=$((fail+1)); }
# ③ pct:只舍入一次;|x|≥10 写整数;方向写反拦
_pc=$(cd "$D" && python3 -c 'import pct
for a,b in [(59.18,64.22),(53.46,37.86),(109.95,100),(100.05,100),(0.9904,1)]: print(pct.fmt(pct.change(a,b)))')
n=$((n+1)); [ "$(echo $_pc)" = "7.8 41 10 0.1 1" ] || { echo "❌ pct(v3.7.0): 标题写法应为 7.8 41 10 0.1 1,得到 $(echo $_pc)"; fail=$((fail+1)); }
# retro1206:pct.py bn 的标题提示须与 topic.py --pct =bn(last/open)同口径;12-06 SOL priceChangePercent 11.867 提示 12%、校验按 61.36/55.17 拦成 11%
_bp=$(cd "$D" && python3 -c 'import pct
x,xe=pct.bn_pct({"lastPrice":"61.36","openPrice":"55.17","priceChangePercent":"11.867"}); print(pct.fmt(x))')
n=$((n+1)); [ "$_bp" = "11" ] && python3 "$D/pct.py" check "SOL 24小时涨${_bp}%，币安合约成交21亿美元" "SOL 24小时=61.36/55.17" >/dev/null || { echo "❌ pct bn(retro1206): 提示写法应按 last/open 得 11 且能过 check,得到 $_bp"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/pct.py" check "Neutron首飞推迟至2027年，RKLB收跌7.9%" "RKLB=59.18/64.22" >/dev/null && { echo "❌ pct(v3.7.0): 10-15 RKLB 7.9% 应拦(算出 -7.848%)"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/pct.py" check "Neutron首飞推迟至2027年，RKLB收跌7.8%" "RKLB=59.18/64.22" >/dev/null || { echo "❌ pct(v3.7.0): RKLB 7.8% 应放行"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/pct.py" check "巴克莱下调戴尔评级，DELL收涨11%" "DELL=507.93/572.47" >/dev/null && { echo "❌ pct(v3.7.0): 跌写成涨应拦"; fail=$((fail+1)); }
# ④ topic.py(假 console):建题用真实 id 落账+同轮上线行;涨跌幅不符不碰看板;写失败不落账;系统建 tradfi 窗口内改标题拦;撤题备注带撤时标题
_tp(){ CONSOLE_FAKE="$_V/c.json" ACTIONS="$_V/ta.tsv" SNAPSHOTS="$_V/ts.tsv" REJ="$_V/tr.tsv" REJ_OK="$_V/tok.tsv" UNLOGGED="$_V/tu.tsv" B0JSON="$_V/tb0.json" TOPIC_NO_DOWNSTREAM=1 python3 "$D/topic.py" "$@" >/dev/null 2>&1; echo $?; }
echo '[]' > "$_V/tb0.json"
n=$((n+1)); [ "$(_tp create --domain tradfi --title 'Neutron首飞推迟至2027年，RKLB收跌7.9%' --keywords 'RKLB,Rocket Lab' --rc 有诱因-多源 --note '回归:涨跌幅不符应拦' --pct 'RKLB=59.18/64.22')" != "0" ] && [ ! -s "$_V/ta.tsv" ] && [ ! -s "$_V/c.json" ] || { echo "❌ topic.py(v3.7.0): 涨跌幅不符应在写看板前拦下,台账与看板都不动"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_tp create --domain tradfi --title 'Neutron首飞推迟至2027年，RKLB收跌7.8%' --keywords 'RKLB,Rocket Lab' --rc 有诱因-多源 --note '回归:建题落真实id' --pct 'RKLB=59.18/64.22')" = "0" ] \
  && [ "$(awk -F'\t' '$2=="create"{print $3}' "$_V/ta.tsv")" = "10000090001" ] && grep -q '建后自推上线' "$_V/ta.tsv" && [ -z "$(awk -F'\t' '$2=="update" && $4=="状态修正"' "$_V/ta.tsv")" ] \
  || { echo "❌ topic.py(pubfold1105): 建题应落真实 id 10000090001、备注带自推上线标记、不另写状态修正行: $(cut -f2-5 "$_V/ta.tsv" | cut -c1-80 | tr '\n' ' ')"; fail=$((fail+1)); }
# pubfold1105:--no-publish 不带标记;上线调用抛异常→退出 5、create 行已落、unlogged 有行;单行 create 的送审清单计「同轮自推上线」
_n0=$(wc -l < "$_V/ta.tsv")
n=$((n+1)); [ "$(_tp create --domain tradfi --title '台积电10月营收创新高，TSM涨6.1%' --keywords 'TSM' --rc 有诱因-多源 --note '回归:不推上线' --pct 'TSM=106.1/100' --no-publish)" = "0" ] \
  && [ $(wc -l < "$_V/ta.tsv") -eq $((_n0+1)) ] && ! tail -1 "$_V/ta.tsv" | grep -q '建后自推上线' || { echo "❌ topic.py(pubfold1105): --no-publish 不应带自推标记"; fail=$((fail+1)); }
_n0=$(wc -l < "$_V/ta.tsv"); : > "$_V/tu.tsv"
n=$((n+1)); [ "$(CONSOLE_FAKE_RAISE=update _tp create --domain tradfi --title '英伟达财报超预期，NVDA涨6.2%' --keywords 'NVDA' --rc 有诱因-多源 --note '回归:上线抛异常' --pct 'NVDA=106.2/100')" = "5" ] \
  && [ $(wc -l < "$_V/ta.tsv") -eq $((_n0+1)) ] && grep -q '上线调用失败' "$_V/tu.tsv" || { echo "❌ topic.py(pubfold1105): 上线抛异常应退 5、create 行已落、unlogged 有行: $(cat "$_V/tu.tsv" | cut -c1-120)"; fail=$((fail+1)); }
: > "$_V/tu.tsv"
_n0=$(wc -l < "$_V/ta.tsv")
n=$((n+1)); [ "$(CONSOLE_FAKE_FAIL=create _tp create --domain crypto --title 'WAL 24小时涨48%，币安合约成交额7亿美元' --keywords 'WAL' --rc 纯行情-A定则 --desc '回归:WAL现价与市值' --note '回归:写失败不落账')" = "3" ] && [ "$(wc -l < "$_V/ta.tsv")" = "$_n0" ] || { echo "❌ topic.py(v3.7.0): 看板写失败应退出 3 且不落账"; fail=$((fail+1)); }
# retro1030:写看板后客户端抛异常(服务端已写)→退出 5、不落台账、actions-unlogged 有行(3377/3378 台账漏行且无回显)
_n0=$(wc -l < "$_V/ta.tsv")
n=$((n+1)); [ "$(CONSOLE_FAKE_RAISE=update _tp update --id 10000090001 --keywords 'RKLB,Rocket Lab' --rc tag修正 --note '回归:写后抛异常')" = "5" ] && [ "$(wc -l < "$_V/ta.tsv")" = "$_n0" ] && grep -q '写看板调用异常' "$_V/tu.tsv" 2>/dev/null || { echo "❌ topic.py(retro1030): 写看板调用抛异常应退出 5、记 actions-unlogged、不落台账"; fail=$((fail+1)); }
: > "$_V/tu.tsv"
# scope1031:建题 >8h 的题用承接更新改标题应拦(13691/13690),纠错-自纠放行
python3 - "$_V/c.json" <<'EOF2'
import json,sys,time
p=sys.argv[1]; st=json.load(open(p))
st['topics'].append({"id":13999001,"domain":"crypto","title":"FOO 24小时涨40%，币安合约成交2亿美元","keywords":"FOO","status":0,"created_at":time.strftime('%Y-%m-%d %H:%M:%S',time.localtime(time.time()-20*3600)),"closed_ts":int(time.time()*1000)+4*3600000})
json.dump(st,open(p,'w'),ensure_ascii=False)
EOF2
n=$((n+1)); [ "$(_tp update --id 13999001 --rc 承接更新 --title 'FOO 24小时涨45%，币安合约成交2亿美元' --note '回归:射程外改写应拦')" != "0" ] && tail -1 "$_V/tr.tsv" | grep -q '已出 8h 射程' || { echo "❌ topic.py(scope1031): 建题20h的题用承接更新改标题应被射程闸拦"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_tp update --id 13999001 --rc 纠错-自纠 --title 'FOO 24小时涨41%，币安合约成交2亿美元' --note '回归:纠错放行')" = "0" ] || { echo "❌ topic.py(scope1031): 纠错-自纠 不受射程闸限制,应放行"; fail=$((fail+1)); }
python3 - "$_V/c.json" <<'EOF'
import json,sys,time
p=sys.argv[1]; st=json.load(open(p))
st['topics'].append({"id":10000099999,"domain":"tradfi","title":"Samsung Electronics跌8.9%","keywords":"005930.KS","status":0,"created_at":time.strftime('%Y-%m-%d %H:%M:%S'),"closed_ts":int(time.time()*1000)+3600000})
json.dump(st,open(p,'w'),ensure_ascii=False)
EOF
# 12-24 Q35:system_edit 零拦截＋影子期 0 命中按默认删除——系统建 tradfi 窗口内改标题不再由工具拦(规则文字仍在 gates),锁定已删
n=$((n+1)); [ "$(_tp update --id 10000099999 --rc 改样式-命名 --title '三星电子跌8.9%' --note '用户点名建:回归;Q35 删 system_edit 后放行')" = "0" ] || { echo "❌ Q35: system_edit 已删,系统建 tradfi 窗口内改标题不应再被工具拦"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_tp cull --id 10000090001 --rc 反转错向 --note '回归:撤题备注带撤时标题')" = "0" ] && awk -F'\t' '$2=="cull"{print $5}' "$_V/ta.tsv" | grep -q '^『Neutron首飞推迟至2027年，RKLB收跌7.8%』' || { echo "❌ topic.py(v3.7.0): 撤题备注应以『撤时标题』开头"; fail=$((fail+1)); }
# ⑤ downstream:挂到本题之外的符号=错标(退出 2);同名代币化股票只记录
printf '%s' '[{"title":"Neutron delayed; RKLB closed down 7.8%.","asset_type":"tradfi","asset_types":["NTRN"],"content":"RKLB收跌7.8%"},{"title":"TSMC reports at 2 PM today; options price 4%.","asset_type":"tradfi","asset_types":["TSM"],"content":"TSM是Robinhood Chain上的台积电代币化股票,期权押注4%"}]' > "$_V/feed.json"
printf '%s' '[{"id":1,"domain":"tradfi","status":0,"title":"Neutron首飞推迟至2027年，RKLB收跌7.8%","title_en":"Neutron delayed; RKLB closed down 7.8%.","keywords":"RKLB,Rocket Lab,Neutron"},{"id":2,"domain":"tradfi","status":0,"title":"台积电今日14时发布三季报","title_en":"TSMC reports at 2 PM today; options price 4%.","keywords":"TSM,台积电"}]' > "$_V/tps.json"
_ds=$(DOWNSTREAM_FEED="$_V/feed.json" DOWNSTREAM_TOPICS="$_V/tps.json" DOWNSTREAM_LOG="$_V/ds.log" python3 "$D/downstream.py" --ids 1,2); _dsrc=$?
n=$((n+1)); [ "$_dsrc" = "2" ] && echo "$_ds" | grep -q '1 .*错标: 下游挂到 NTRN' && echo "$_ds" | grep -q '2 .*OK.*等效' && echo "$_ds" | grep -q '错标=1' || { echo "❌ downstream(v3.7.0): RKLB→NTRN 应判错标退出 2、TSM 同名代币化股票判等效(用户 10-15 定): $_ds"; fail=$((fail+1)); }
# ⑥ review-packet:计数从台账算;有撤题没给「留-撤对照」拒出
printf '%s\n' $'1795000000000\tcreate\t9101\t有诱因-多源\t回归:建\t-→甲' $'1795000000000\tupdate\t9101\t状态修正\t落此code因=建题后推status=0\t-' \
  $'1795000001000\tcull\t9102\t反转错向\t『乙』回归:撤\t' $'1795000002000\tupdate\t9103\t改数字-定稿\t回归:改\t丙1→丙2' $'1795000003000\tnote\t-\t留档\t回归:弃建\t' > "$_V/rp.tsv"
n=$((n+1)); ACTIONS="$_V/rp.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 >/dev/null 2>&1 && { echo "❌ review-packet(v3.7.0): 有撤题没给 --keep 应拒出"; fail=$((fail+1)); }
_rp=$(ACTIONS="$_V/rp.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 --keep '9104|丁|同型留')
# retro1127:留板块/概念股题理由须写「成分:」(10000004073「软件板块」实为AI云,18:45 --keep 没核板块名)
n=$((n+1)); ACTIONS="$_V/rp.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 --keep '9104|美股盘前软件板块集体走高，NBIS涨7.8%|≥4只同向' >/dev/null 2>&1 && { echo "❌ review-packet(retro1127): 留板块题理由没写「成分:」应拒出"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$_V/rp.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 --keep '9104|AI云服务板块走高|成分:NBIS/CRWV/IREN/ORCL 均为AI云' >/dev/null 2>&1 || { echo "❌ review-packet(retro1127): 留板块题写了「成分:」应放行"; fail=$((fail+1)); }
n=$((n+1)); echo "$_rp" | grep -q '建 1(其中 1 条同轮自推上线)/ 撤 1 / 改 1 / note 1(共 5 行)' && echo "$_rp" | grep -q '9102「乙」' || { echo "❌ review-packet(v3.7.0): 计数/撤时标题不对: $(echo "$_rp" | sed -n 3p)"; fail=$((fail+1)); }
printf '%s\n' $'1795000000000\tcreate\t9105\t有诱因-多源\t回归:建｜建后自推上线(发布三问已核)\t-→戊' $'1795000001000\tnote\t-\t留档\t回归:弃建\t' > "$_V/rp2.tsv"
_rp2=$(ACTIONS="$_V/rp2.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000)
n=$((n+1)); echo "$_rp2" | grep -q '建 1(其中 1 条同轮自推上线)/ 撤 0 / 改 0 / note 1(共 2 行)' || { echo "❌ review-packet(pubfold1105): 单行 create 带标记应计同轮自推上线: $(echo "$_rp2" | sed -n 3p)"; fail=$((fail+1)); }
# retro1101b:送审前复读本轮币题标题,与币安现读差≥10pp 拒出(13763 ESPORTS 70%→59%)
printf '%s\n' $'1795000000000\tcreate\t9201\t纯行情-A定则\t回归:建\t-→ESPORTS 24小时涨70%，币安合约成交1.4亿美元' > "$_V/rpd.tsv"
printf '%s' '{"ESPORTS": 59.0}' > "$_V/bnf.json"
n=$((n+1)); PCT_BN_FAKE="$_V/bnf.json" ACTIONS="$_V/rpd.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 >/dev/null 2>&1 || { echo "❌ review-packet(1103hold): 纯行情币题70%对现读59%同向过线应放行(用户定不动)"; fail=$((fail+1)); }
printf '%s' '{"ESPORTS": 25.0}' > "$_V/bnf.json"
n=$((n+1)); PCT_BN_FAKE="$_V/bnf.json" ACTIONS="$_V/rpd.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 >/dev/null 2>&1 && { echo "❌ review-packet(1103hold): 纯行情币题现读25%跌破30%线应拒出"; fail=$((fail+1)); }
printf '%s' '{"ESPORTS": -40.0}' > "$_V/bnf.json"
n=$((n+1)); PCT_BN_FAKE="$_V/bnf.json" ACTIONS="$_V/rpd.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 >/dev/null 2>&1 && { echo "❌ review-packet(1103hold): 纯行情币题方向反转应拒出"; fail=$((fail+1)); }
printf '%s\n' $'1795000000000\tcreate\t9202\t有诱因-多源\t回归:建\t-→XPL闪崩致HLP金库亏损56万美元，24小时跌13%' > "$_V/rpx.tsv"
printf '%s' '{"XPL": -1.0}' > "$_V/bnf.json"
n=$((n+1)); PCT_BN_FAKE="$_V/bnf.json" ACTIONS="$_V/rpx.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 >/dev/null 2>&1 && { echo "❌ review-packet(1103hold): 有诱因币题差12pp仍应拒出"; fail=$((fail+1)); }
printf '%s' '{"ESPORTS": 59.0}' > "$_V/bnf.json"
n=$((n+1)); PCT_BN_FAKE="$_V/bnf.json" ACTIONS="$_V/rpd.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 --ack-drift '回归' >/dev/null 2>&1 || { echo "❌ review-packet(retro1101b): --ack-drift 应放行"; fail=$((fail+1)); }
printf '%s' '{"ESPORTS": 66.0}' > "$_V/bnf.json"
n=$((n+1)); PCT_BN_FAKE="$_V/bnf.json" ACTIONS="$_V/rpd.tsv" CHECKLOG=/dev/null B0JSON="$_V/tb0.json" python3 "$D/review-packet.py" 1795000000000 >/dev/null 2>&1 || { echo "❌ review-packet(retro1101b): 差4pp<10 不应拦"; fail=$((fail+1)); }
rm -rf "$_V"

# ── v3.7.1(10-15 用户定:资格线四条/漏建对账/盘中自动挂复查/规则查询计数)──────────────
_Q=$(mktemp -d)
_now=$(python3 -c 'import time;print(int(time.time()*1000))')
# ① 资格线:没盲审=✗;盲审 18/20 + 其余三条干净 = 本周 ✓
_qa(){ BLIND_AUDIT="$_Q/b.tsv" DOWNSTREAM_LOG="$_Q/d.tsv" UNLOGGED="$_Q/u.tsv" CHECKLOG="$_Q/c.tsv" CHECKLIST_CUR="$_Q/cur.tsv" LARK_LOG="$_Q/l.tsv" ACTIONS="$_Q/a.tsv" python3 -c "import sys;sys.path.insert(0,'$D');import qualify;r=qualify.check(int(sys.argv[1])-3600000,int(sys.argv[1])+1);print(' '.join(('1' if x[1] else '0') for x in r))" "$_now"; }
touch "$_Q/a.tsv"
n=$((n+1)); [ "$(_qa)" = "0 1 1 1" ] || { echo "❌ qualify(v3.7.1): 当周没盲审应判 ✗(没测≠达标),得 $(_qa)"; fail=$((fail+1)); }
for k in $(seq 1 20); do printf '%s\tw\t%s\t留\t留\t%s\n' "$_now" "$k" "$([ $k -le 18 ] && echo 1 || echo 0)" >> "$_Q/b.tsv"; done
n=$((n+1)); [ "$(_qa)" = "1 1 1 1" ] || { echo "❌ qualify(v3.7.1): 盲审 18/20=90% 且其余干净应四条全过,得 $(_qa)"; fail=$((fail+1)); }
printf '%s\t\t9001\t错标\tx\n' "$_now" > "$_Q/d.tsv"
printf '%s\tupdate\t9002\t纠错-自纠\t回归\tA→B\n' "$_now" >> "$_Q/a.tsv"
n=$((n+1)); [ "$(_qa)" = "1 0 0 1" ] || { echo "❌ qualify(v3.7.1): 下游错标/纠错-自纠 应各判 ✗,得 $(_qa)"; fail=$((fail+1)); }
# 12-01 学习回路第 5 条:资格线①按判断一致率——抽样口径分歧(非我撤等,口径同 retro.classify_blind)不进分母;有效题 <12 道=没测够
_QB=$(mktemp -d); mkdir -p "$_QB/b"; touch "$_QB/a0.tsv"
for k in $(seq 1 15); do printf '%s\tw\t%s\t留\t留\t1\n' "$_now" "$((700+k))" >> "$_QB/b20.tsv"; done
for k in $(seq 1 5); do printf '%s\tw\t%s\t留\t撤\t0\n' "$_now" "$((800+k))" >> "$_QB/b20.tsv"; printf '1795000000000\tcull\t%s\t缺诱因-未达线\t『题%s』x\t\n' "$((800+k))" "$k" >> "$_QB/a5.tsv"; done
for k in $(seq 1 8); do printf '%s\tw\t%s\t留\t留\t1\n' "$_now" "$((900+k))" >> "$_QB/b8.tsv"; done
_qb(){ BLIND_AUDIT="$1" ACTIONS="$2" BLIND_DIR="$_QB/b" DOWNSTREAM_LOG=/dev/null UNLOGGED=/dev/null CHECKLOG=/dev/null CHECKLIST_CUR=/dev/null LARK_LOG=/dev/null python3 -c "import sys;sys.path.insert(0,'$D');import qualify;r=qualify.check(int(sys.argv[1])-3600000,int(sys.argv[1])+1);print([('1' if x[1] else '0') for x in r if x[0]=='盲审一致率'][0])" "$_now" 2>&1; }
n=$((n+1)); [ "$(_qb "$_QB/b20.tsv" "$_QB/a0.tsv") $(_qb "$_QB/b20.tsv" "$_QB/a5.tsv") $(_qb "$_QB/b8.tsv" "$_QB/a0.tsv")" = "1 0 0" ] || { echo "❌ qualify(学习回路5): 抽样口径不进分母应 ✓、真判断分歧 15/20 应 ✗、有效题 8<12 应 ✗,得 $(_qb "$_QB/b20.tsv" "$_QB/a0.tsv") $(_qb "$_QB/b20.tsv" "$_QB/a5.tsv") $(_qb "$_QB/b8.tsv" "$_QB/a0.tsv")"; fail=$((fail+1)); }
rm -rf "$_QB"
# retro1114:推送 run_ts 比清单开跑早 13 秒仍算同轮已推送;10 分钟外无推送仍判 ✗
_qs=$((_now-7200000)); printf '# mode=刷新 ts=%s src=x\n' "$_qs" > "$_Q/c.tsv"; printf '%s\t%s\tround\t0\t0\toc\tom_x\tok\t-\n' "$_now" "$((_qs-13000))" > "$_Q/l.tsv"
_q4=$(BLIND_AUDIT="$_Q/b.tsv" DOWNSTREAM_LOG=/dev/null UNLOGGED=/dev/null CHECKLOG="$_Q/c.tsv" CHECKLIST_CUR=/dev/null LARK_LOG="$_Q/l.tsv" ACTIONS=/dev/null python3 -c "import sys;sys.path.insert(0,'$D');import qualify;r=qualify.check(int(sys.argv[1])-10800000,int(sys.argv[1])+1);print([('1' if x[1] else '0') for x in r if x[0]=='跑挂没消息'][0])" "$_now")
n=$((n+1)); [ "$_q4" = "1" ] || { echo "❌ qualify(retro1114): 推送 run_ts 早于开跑 13 秒应算已推送,得 $_q4"; fail=$((fail+1)); }
printf '%s\t%s\tround\t0\t0\toc\tom_x\tok\t-\n' "$_now" "$((_qs-1800000))" > "$_Q/l.tsv"
_q4=$(BLIND_AUDIT="$_Q/b.tsv" DOWNSTREAM_LOG=/dev/null UNLOGGED=/dev/null CHECKLOG="$_Q/c.tsv" CHECKLIST_CUR=/dev/null LARK_LOG="$_Q/l.tsv" ACTIONS=/dev/null python3 -c "import sys;sys.path.insert(0,'$D');import qualify;r=qualify.check(int(sys.argv[1])-10800000,int(sys.argv[1])+1);print([('1' if x[1] else '0') for x in r if x[0]=='跑挂没消息'][0])" "$_now")
n=$((n+1)); [ "$_q4" = "0" ] || { echo "❌ qualify(retro1114): 30 分钟外才有推送应判无推送,得 $_q4"; fail=$((fail+1)); }
: > "$_Q/c.tsv"; : > "$_Q/l.tsv"
# ② 漏建对账:过线且无题无弃建=漏;有题/弃建按名字或 ticker 对上
_ct=$(python3 -c 'import time;print(time.strftime("%Y-%m-%d %H:%M:%S"))')
printf '%s' "[{\"id\":1,\"domain\":\"tradfi\",\"status\":0,\"created_at\":\"$_ct\",\"title\":\"巴克莱下调戴尔评级，DELL收跌11%\",\"keywords\":\"DELL,戴尔\"},{\"id\":2,\"domain\":\"tradfi\",\"status\":3,\"created_at\":\"$_ct\",\"title\":\"遭遇诉讼，AST SpaceMobile Inc.跌10%\",\"keywords\":\"ASTS,AST SpaceMobile Inc.\"},{\"id\":3,\"domain\":\"tradfi\",\"status\":3,\"created_at\":\"$_ct\",\"title\":\"x\",\"keywords\":\"NBIS\"}]" > "$_Q/b0.json"
printf '%s' '{"DELL":[507.93,572.47,"EQUITY"],"ASTS":[42.14,47.065,"EQUITY"],"NBIS":[186.01,206.86,"EQUITY"],"NVDA":[221.3,228.52,"EQUITY"]}' > "$_Q/q.json"
printf '%s' '[{"symbol":"ZEREBROUSDT","priceChangePercent":"45","quoteVolume":"150000000"},{"symbol":"DUSTUSDT","priceChangePercent":"60","quoteVolume":"1000"}]' > "$_Q/bn.json"
printf '%s\tnote\t-\t留档\t弃建|NBIS|跟随CRWV同跌,并入CRWV题|2026-10-15\t\n' "$_now" > "$_Q/ca.tsv"
printf '{"channels":[{"key":"板块矩阵6批","call":"B1[NVDA]"}]}' > "$_Q/ch.json"
_cv=$(COVERAGE_MEGACAP="$_Q/none" COVERAGE_BIGCAP="$_Q/none" B0JSON="$_Q/b0.json" COVERAGE_QUOTES="$_Q/q.json" COVERAGE_BN="$_Q/bn.json" ACTIONS="$_Q/ca.tsv" CHANNELS="$_Q/ch.json" COVERAGE_LOG="$_Q/cv.log" python3 "$D/coverage.py"); _cvrc=$?
n=$((n+1)); [ "$_cvrc" = "2" ] && echo "$_cv" | grep -q 'COVERAGE: 过线=4 有题=1 弃建=1 漏=2' && echo "$_cv" | grep -q '🚨 股 ASTS' && echo "$_cv" | grep -q '🚨 币 ZEREBRO' || { echo "❌ coverage(v3.7.1): 应 过线4(DELL有题/NBIS弃建/ASTS漏/ZEREBRO漏,DUST成交额不足不算),得: $(echo "$_cv" | tail -1)"; fail=$((fail+1)); }
# ②n 突发对账(11-10 用户定):news-alert 强关联(linkage=3)入选事件要么有题、要么有弃建;宽标的(指数/大宗/利率/汇率/BTC/ETH)不认有题
n=$((n+1)); echo "$_cv" | grep -q '突发' && { echo "❌ coverage-news(11-10): 没注入 NEWS_ALERT_DB 不得读生产突发库"; fail=$((fail+1)); }
python3 - "$_Q" <<'EOF2'
import sqlite3, sys, json, time, datetime as dt
q = sys.argv[1]; now = time.time()
iso = lambda h: dt.datetime.fromtimestamp(now - h * 3600, dt.timezone.utc).isoformat()
loc = lambda h: time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(now - h * 3600))
c = sqlite3.connect(f'{q}/news.db')
c.execute("CREATE TABLE items(uid TEXT, src TEXT, ts TEXT, text TEXT, keep INT, keep_ops INT, linkage INT, assets TEXT, event_key TEXT)")
c.execute("CREATE TABLE events(event_key TEXT, headline TEXT)"); c.execute("CREATE TABLE state(k TEXT, v TEXT)")
A = lambda *xs: json.dumps([{"symbol": s, "market": m, "mainstream": True} for s, m in xs])
for uid, h, k, ko, lk, a, ek in [('1', 1, 1, 0, 3, A(('NVDA', 'us_equity')), 'nvda-probe'), ('2', 1, 0, 1, 3, A(('SPX', 'index')), 'tariff-x'),
        ('3', 1, 1, 1, 3, A(('WTI', 'commodity')), 'oil-y'), ('4', 1, 1, 0, 3, A(('KKR', 'us_equity')), 'kkr-z'),
        ('5', 1, 1, 1, 2, A(('TSLA', 'us_equity')), 'low-l2'), ('6', 40, 1, 1, 3, A(('META', 'us_equity')), 'old-e'),
        ('7', 1, 1, 0, 3, A(('AMD', 'us_equity')), 'amd-ev')]:
    c.execute("INSERT INTO items VALUES(?,?,?,?,?,?,?,?,?)", (uid, 'jin10', iso(h), f'正文{uid}', k, ko, lk, a, ek))
c.execute("INSERT INTO events VALUES('kkr-z','KKR三季度EPS超预期')"); c.execute("INSERT INTO state VALUES('jin10_last_ts',?)", (iso(2),)); c.commit()
json.dump([{"id": 11, "domain": "tradfi", "status": 0, "created_at": loc(0), "title": "黄仁勋承认婚外情，NVDA跌4%", "keywords": "NVDA,英伟达"},
           {"id": 12, "domain": "tradfi", "status": 0, "created_at": loc(0), "title": "美股三大指数大涨，标普涨2%", "keywords": "SPX,标普"},
           {"id": 13, "domain": "tradfi", "status": 0, "created_at": loc(10), "title": "x", "keywords": "AMD"}], open(f'{q}/b0n.json', 'w'), ensure_ascii=False)
open(f'{q}/can.tsv', 'w').write(f"{int(now * 1000)}\tnote\t-\t留档\t弃建|CL=F|美油跌3.9%未过5%线|2026-11-10\t\n")
open(f'{q}/qn.json', 'w').write('{}'); open(f'{q}/bnn.json', 'w').write('[]')
EOF2
_cvn=$(B0JSON="$_Q/b0n.json" COVERAGE_QUOTES="$_Q/qn.json" COVERAGE_BN="$_Q/bnn.json" ACTIONS="$_Q/can.tsv" CHANNELS="$_Q/ch.json" COVERAGE_LOG="$_Q/cvn.log" NEWS_ALERT_DB="$_Q/news.db" python3 "$D/coverage.py" 2>&1); _cvnrc=$?
n=$((n+1)); [ "$_cvnrc" = "2" ] && echo "$_cvn" | grep -q 'COVERAGE: 过线=5 有题=1 弃建=1 漏=3' && echo "$_cvn" | grep -q '✔ 突发 nvda-probe → 有题 11' \
  && echo "$_cvn" | grep -q '🚨 突发 tariff-x → 漏' && echo "$_cvn" | grep -q '✔ 突发 oil-y → 弃建' && echo "$_cvn" | grep -q '🚨 突发 kkr-z → 漏 「KKR三季度EPS超预期」' \
  && echo "$_cvn" | grep -q '🚨 突发 amd-ev → 漏' && ! echo "$_cvn" | grep -qE 'low-l2|old-e' && echo "$_cvn" | grep -q '突发库已 1[12][0-9] 分钟没更新' \
  || { echo "❌ coverage-news(11-10): 应 nvda有题/指数宽匹配不算(tariff漏)/油认CL=F弃建/KKR漏/3h前旧题不算(amd漏)/L2与出窗不列/库停更提示,得: $(echo "$_cvn" | grep -E '突发|COVERAGE|Traceback')"; fail=$((fail+1)); }
# ②a retro1030:指数/板块 ETF 按各自的线对账(SOXX-7.4% 有「费半」题=有题,QQQ-3% 无题=漏,SPY-1.4% 未过 2% 线不列)
printf '%s' "[{\"id\":7,\"domain\":\"tradfi\",\"status\":0,\"created_at\":\"$_ct\",\"title\":\"英特尔亚马逊财报引发AI担忧，费半ETF盘中跌7.4%\",\"keywords\":\"费城半导体,半导体\"}]" > "$_Q/b0i.json"
printf '%s' '{"SOXX":[475.92,513.86,"ETF"],"QQQ":[694.25,715.34,"ETF"],"SPY":[758.34,769.36,"ETF"]}' > "$_Q/qi.json"
_cvi=$(B0JSON="$_Q/b0i.json" COVERAGE_QUOTES="$_Q/qi.json" COVERAGE_BN="$_Q/bn.json" ACTIONS="$_Q/ca.tsv" CHANNELS="$_Q/ch.json" COVERAGE_LOG="$_Q/cvi.log" python3 "$D/coverage.py")
n=$((n+1)); echo "$_cvi" | grep -q '✔ 指数 SOXX -7.4% → 有题 7' && echo "$_cvi" | grep -q '🚨 指数 QQQ' && ! echo "$_cvi" | grep -q '指数 SPY' || { echo "❌ coverage(retro1030): 指数层应 SOXX有题(费半)/QQQ漏/SPY不过线,得: $(echo "$_cvi" | grep -E '指数|COVERAGE')"; fail=$((fail+1)); }
# ②c scope1031:旧弃建按当时幅度写,幅度又扩大≥3pp不再算已处置(SNDK 盘后-8.9%弃建盖住收盘-13.5%);QCOM 进对账池
printf '%s' '{"SNDK":[1150.89,1330.05,"EQUITY"],"QCOM":[164.79,185.41,"EQUITY"]}' > "$_Q/qs.json"
printf '%s\tnote\t-\t留档\t弃建|SNDK|盘后跌8.9%%,毛利率不及预期,<10%%|2026-10-30\t\n' "$_now" > "$_Q/cs.tsv"
_cvs=$(B0JSON="$_Q/b0i.json" COVERAGE_QUOTES="$_Q/qs.json" COVERAGE_BN="$_Q/bn.json" ACTIONS="$_Q/cs.tsv" CHANNELS="$_Q/ch.json" COVERAGE_LOG="$_Q/cvs.log" python3 "$D/coverage.py")
n=$((n+1)); echo "$_cvs" | grep -q '🚨 股 SNDK' && echo "$_cvs" | grep -q '🚨 股 QCOM' || { echo "❌ coverage(scope1031): 旧弃建幅度差≥3pp应重报漏、QCOM应进池,得: $(echo "$_cvs" | grep -E 'SNDK|QCOM|COVERAGE')"; fail=$((fail+1)); }
# ②d retro1101:周末对账股票窗口延到最近一次美股收盘前 26h(周日 12:00 SGT 看周五收盘题不报漏)
n=$((n+1)); python3 - <<'EOF' || { echo "❌ coverage.stock_hours(retro1101): 周日应放宽到覆盖周五盘前/收盘题,工作日盘中不短于36h"; fail=$((fail+1)); }
import os,sys,importlib.util,datetime; sys.stdout=open(os.devnull,'w')
s=importlib.util.spec_from_file_location('cv',os.path.expanduser('~/.trend-scout/coverage.py')); C=importlib.util.module_from_spec(s); s.loader.exec_module(C)
ts=lambda y,mo,d,h: datetime.datetime(y,mo,d,h,tzinfo=datetime.timezone.utc).timestamp()
h=C.stock_hours(36, ts(2026,11,1,4))          # 周日 12:00 SGT
assert 55 <= h <= 60, h                        # 周五 20:00 UTC 收盘前 26h = 周四 18:00 UTC,距今 58h
assert C.stock_hours(36, ts(2026,10,29,4)) == 36   # 周四 12:00 SGT:前一收盘周三 20:00 UTC 前26h=34h<36 → 36
EOF
# ②b 10-21:下架结算的永续行情冻结(EPICUSDT SETTLING,closeTime 停在 10-20 17:11)不算过线;新鲜的照算
printf '%s' '[{"symbol":"ZEREBROUSDT","priceChangePercent":"45","quoteVolume":"150000000","closeTime":1792500000000},{"symbol":"EPICUSDT","priceChangePercent":"-33.7","quoteVolume":"35000000","closeTime":1792491060000}]' > "$_Q/bn2.json"
_cv2=$(COVERAGE_NOW_MS=1792500600000 B0JSON="$_Q/b0.json" COVERAGE_QUOTES="$_Q/q.json" COVERAGE_BN="$_Q/bn2.json" ACTIONS="$_Q/ca.tsv" CHANNELS="$_Q/ch.json" COVERAGE_LOG="$_Q/cv2.log" python3 "$D/coverage.py")
n=$((n+1)); echo "$_cv2" | grep -q '🚨 币 ZEREBRO' && ! echo "$_cv2" | grep -q '币 EPIC' && echo "$_cv2" | grep -q '⏸ 冻结合约不算过线.*EPIC(-33.7% 已 159 分钟没更新)' || { echo "❌ coverage(10-21): 冻结合约 EPIC 不该算过线、应单列 ⏸,新鲜的 ZEREBRO 照算: $(echo "$_cv2" | grep -E 'EPIC|ZEREBRO|COVERAGE')"; fail=$((fail+1)); }
n=$((n+1)); [ "$(cd "$D" && python3 -c 'import pct;print(pct.stale_min({"closeTime":1792491060000},1792500600000), pct.stale_min({"closeTime":1792500000000},1792500600000), pct.stale_min({},1792500600000))')" = "159 None None" ] || { echo "❌ pct.stale_min(10-21): 应 159 / None(10 分钟内新鲜) / None(没有 closeTime)"; fail=$((fail+1)); }
# ③ 盘中题自动挂复查时点(v3.7.46 新排班):韩股当日 15:15;美股晚间→次日 07:00;美股凌晨(未收盘)→当日 07:00;欧股→次日 07:00
_rv=$(cd "$D" && python3 -c 'import datetime as d,topic
for t,k,n in [("KOSPI盘中跌7.8%","KOSPI",d.datetime(2026,10,15,9,45)),("BAC盘中跌8.1%","BAC",d.datetime(2026,10,14,22,16)),("X盘中涨5%","X",d.datetime(2026,10,15,1,30)),("ASML盘中涨2.8%","ASML,阿斯麦",d.datetime(2026,10,14,16,10))]: print(topic.review_slot(t,k,n).strftime("%d-%H:%M"))')
n=$((n+1)); [ "$(echo $_rv)" = "15-15:15 15-07:00 15-07:00 15-07:00" ] || { echo "❌ topic.review_slot(v3.7.1): 得 $(echo $_rv)"; fail=$((fail+1)); }
# ④ gate.sh 查询计数落盘
GATE_USAGE="$_Q/gu.tsv" "$D/gate.sh" 时段 >/dev/null 2>&1
n=$((n+1)); grep -q $'\tgate\t时段$' "$_Q/gu.tsv" 2>/dev/null || { echo "❌ gate.sh(v3.7.1): 查闸应记一行 gate-usage"; fail=$((fail+1)); }
rm -rf "$_Q"

# ── v3.7.1 要你定异步化 / 每周盲审 ───────────────────────────────────────
_K=$(mktemp -d)
_ak(){ ASKS="$_K/a.tsv" ASK_NO_SEND=1 ASK_FAKE_MSGS="$_K/m.json" python3 "$D/ask.py" "$@" 2>&1; }
_ak open --q "回归问题一" --default "不做" --deadline "2099-01-01 09:40" >/dev/null
_ak open --q "回归问题二" --default "按默认撤" --deadline "2099-01-01 10:00" >/dev/null
sed -i.bak $'s/\tQ2\topen\t回归问题二\t按默认撤\t[0-9]*/\tQ2\topen\t回归问题二\t按默认撤\t1000/' "$_K/a.tsv"
echo '[["10-15 13:00","群主","Q1 做"],["10-15 13:01","张三","Q2 不同意"]]' > "$_K/m.json"
_as=$(_ak sync)
n=$((n+1)); echo "$_as" | grep -q 'Q1 .*按你的回复「做」' && echo "$_as" | grep -q 'Q2 .*到期没回,按默认「按默认撤」' && echo "$_as" | grep -q '张三.*非群主' \
  || { echo "❌ ask.py(v3.7.1): 群主回复算答复、到期按默认、非群主只作参考: $_as"; fail=$((fail+1)); }
printf '%s' "[{\"id\":1,\"domain\":\"crypto\",\"status\":0,\"title\":\"甲\"},{\"id\":2,\"domain\":\"crypto\",\"status\":3,\"title\":\"乙\"},{\"id\":3,\"domain\":\"crypto\",\"status\":3,\"title\":\"丙(后台隐藏)\"},{\"id\":4,\"domain\":\"tradfi\",\"status\":3,\"title\":\"丁(系统撤后重写)\"}]" > "$_K/pool.json"
printf '1\tcull\t2\t重复-同标的\tx\t-\n2\tcull\t4\t缺诱因-未达线\t『丁原题面跌15%%』判据=无诱因\t-\n' > "$_K/bact.tsv"
_bl(){ BLIND_ACTIONS="$_K/bact.tsv" BLIND_DIR="$_K/b" BLIND_AUDIT="$_K/ba.tsv" BLIND_DISAGREE="$_K/bd.tsv" BLIND_B0="$_K/pool.json" ASK_NO_SEND=1 ASK_FAKE_MSGS="$_K/bm.json" python3 "$D/blind-audit.py" "$@" 2>&1; }
_bl sample --week 2099-W01 >/dev/null
# v3.7.18:后台隐藏的 3 不进样本;12-05 用户定:重复/反转/事实错误撤的(2)不入样(附背景会泄露答案),样本里不再有附注
n=$((n+1)); python3 -c "import json;d=json.load(open('$_K/b/2099-W01.json'));ids=[x['id'] for x in d['items']];assert '3' not in ids and '2' not in ids and '4' in ids and not any(x['context'] for x in d['items'])" || { echo "❌ blind-audit(1205): 后台隐藏题与重复/事实错误撤题都不应入样,样本不得带附注"; fail=$((fail+1)); }
# 11-30 用户定:撤题出题用撤题时题面(系统重写后的新题面不算)
n=$((n+1)); python3 -c "import json;d=json.load(open('$_K/b/2099-W01.json'));x=[x for x in d['items'] if x['id']=='4'];assert x and x[0]['title']=='丁原题面跌15%', x" || { echo "❌ blind-audit(1130): 撤题应显示撤题时题面"; fail=$((fail+1)); }
_w=$(python3 -c "import json;d=json.load(open('$_K/b/2099-W01.json'));print([x['n'] for x in d['items'] if x['prod']=='留'][0])")
echo "[[\"10-15 13:00\",\"群主\",\"盲审 2099-W01 撤 $_w\"]]" > "$_K/bm.json"
_bs=$(_bl sync)
n=$((n+1)); echo "$_bs" | grep -q '一致 0/2' && [ "$(wc -l < "$_K/bd.tsv" | tr -d ' ')" = "2" ] || { echo "❌ blind-audit(v3.7.1): 把留判撤、撤没列(=留)应 0/2 且写 2 条不一致(12-05 起重复撤题不入样): $_bs"; fail=$((fail+1)); }
n=$((n+1)); echo "$(_bl sync)" | grep -q '已录过' || { echo "❌ blind-audit(v3.7.1): 同一周重复回复应忽略"; fail=$((fail+1)); }
rm -rf "$_K"

# 12-01 学习回路第 4 条:盲审拆成每天一组——一天只发一次、前一组没回会提醒;「盲审 <周>-<组>」只录这一组,整周回复录剩下的
_BK=$(mktemp -d); mkdir -p "$_BK/b"
printf '%s' '{"week":"2099-W02","items":[{"n":1,"id":"91","domain":"crypto","title":"甲","prod":"留","context":""},{"n":2,"id":"92","domain":"crypto","title":"乙","prod":"撤","context":""},{"n":3,"id":"93","domain":"tradfi","title":"丙","prod":"留","context":""},{"n":4,"id":"94","domain":"tradfi","title":"丁","prod":"撤","context":""}]}' > "$_BK/b/2099-W02.json"
_bk(){ BLIND_CHUNK=2 BLIND_DIR="$_BK/b" BLIND_AUDIT="$_BK/ba.tsv" BLIND_DISAGREE="$_BK/bd.tsv" ASK_NO_SEND=1 ASK_FAKE_MSGS="$_BK/m.json" python3 "$D/blind-audit.py" "$@" 2>&1; }
_bk1=$(BLIND_NOW_MS=1796100000000 _bk post --chunk); _bk2=$(BLIND_NOW_MS=1796100600000 _bk post --chunk); _bk3=$(BLIND_NOW_MS=1796186400000 _bk post --chunk)
n=$((n+1)); { echo "$_bk1" | grep -q '第 1/2 组' && echo "$_bk1" | grep -q '盲审 2099-W02-1' && echo "$_bk2" | grep -q '今天已发过一组' && echo "$_bk3" | grep -q '第 2/2 组' && echo "$_bk3" | grep -q '第 1 组还没回'; } || { echo "❌ blind-audit(学习回路4): 每天一组/一天一次/未回提醒不对: $_bk1 | $_bk2 | $_bk3"; fail=$((fail+1)); }
echo '[["12-01 10:00","群主","盲审 2099-W02-1 撤 1"]]' > "$_BK/m.json"; _bs1=$(_bk sync)
echo '[["12-01 10:00","群主","盲审 2099-W02-1 撤 1"],["12-02 10:00","群主","盲审 2099-W02 全留"]]' > "$_BK/m.json"; _bs2=$(_bk sync)
n=$((n+1)); { echo "$_bs1" | grep -q '盲审 2099-W02-1(群 12-01 10:00):一致 0/2' && echo "$_bs2" | grep -q '2099-W02-1 已录过' && echo "$_bs2" | grep -q '一致 1/2' && [ "$(wc -l < "$_BK/ba.tsv" | tr -d ' ')" = 4 ]; } || { echo "❌ blind-audit(学习回路4): 分组回复只录本组、整周回复录剩下的,得: $_bs1 | $_bs2"; fail=$((fail+1)); }
printf '%s' '{"week":"2099-W03","items":[{"n":1,"id":"71","domain":"crypto","title":"戊","prod":"留","context":""},{"n":2,"id":"72","domain":"crypto","title":"己","prod":"留","context":""}]}' > "$_BK/b/2099-W03.json"
printf '%s\n' $'1796000000000\t2099-W03\t71\t留\t留\t1' $'1796000000000\t2099-W03\t72\t留\t留\t1' >> "$_BK/ba.tsv"
n=$((n+1)); BLIND_NOW_MS=1796300000000 _bk post --chunk --week 2099-W03 | grep -q '全部答完' || { echo "❌ blind-audit(学习回路4): 整周已答过的组不应再发(W48 11-30 整批回复过)"; fail=$((fail+1)); }
rm -rf "$_BK"

# ── v3.7.2 学习闭环 retro.py:收错 → 分类 → 重犯/已修/修后又犯 → 次日 brief ──────────────
_R=$(mktemp -d)
_rt(){ ACTIONS="$_R/a.tsv" REJ="$_R/r.tsv" UNLOGGED="$_R/u.tsv" DOWNSTREAM_LOG="$_R/d.tsv" COVERAGE_LOG="$_R/c.tsv" ERRORS="$_R/e.tsv" FIXES="$_R/f.tsv" RETRO_DIR="$_R/rd" python3 "$D/retro.py" "$@" 2>&1; }
_d1=$(python3 -c 'import time;print(int((time.time()-3*86400)*1000))'); _d2=$(python3 -c 'import time;print(int(time.time()*1000)-60000)')
_today=$(date '+%Y-%m-%d')
printf '%s\tnote\t9001\t复审员挑战\t复审员挑战成立:撤因码不对,不该撤,四查幅度✓ 应恢复\t\n' "$_d1" > "$_R/a.tsv"
printf '%s\tnote\t9002\t复审员挑战\t复审员挑战成立:撤因码不对,撤错了,硬事件✓ 应恢复\t\n' "$_d2" >> "$_R/a.tsv"
printf '%s\tnote\t9003\t复审员挑战\t复审员挑战不成立(维持):理由「已核实数字为7.8」\t\n' "$_d2" >> "$_R/a.tsv"
printf '%s\t涨跌幅不符:「RKLB」标题写 7.9%%\tcreate\t-\t有诱因-多源\n' "$_d2" > "$_R/r.tsv"
printf '%s\t股\tASTS\t-10.5\t漏\t\n' "$_d2" > "$_R/c.tsv"
_rd=$(_rt day "$_today")
n=$((n+1)); echo "$_rd" | grep -q '复审挑战·撤因码·撤错 ×1  🟠 重犯(此前 1 次' && echo "$_rd" | grep -q '工具拦截·涨跌幅不符 ×1  🟡 首次出现' && echo "$_rd" | grep -q '漏建 ×1' && ! echo "$_rd" | grep -q '9003' \
  || { echo "❌ retro(v3.7.2): 应识别撤因码重犯、工具拦截首次、漏建,且「不成立」不算错: $(echo "$_rd" | grep '^## ' | tr '\n' ' ')"; fail=$((fail+1)); }
_rt fix "漏建" 脚本 "回归:coverage.py" >/dev/null
n=$((n+1)); _rt day "$_today" | grep -q '漏建 ×1  🟢 当天已修' || { echo "❌ retro(v3.7.2): 登记修复后应显示当天已修"; fail=$((fail+1)); }
printf '%s\t股\tNBIS\t-10.1\t漏\t\n' "$(python3 -c 'import time;print(int(time.time()*1000)+1000)')" >> "$_R/c.tsv"
sleep 1
n=$((n+1)); _rt day "$_today" | grep -q '漏建 ×2  🔴 修过' || { echo "❌ retro(v3.7.2): 修复之后又出现同类错应标 🔴 修过仍重犯"; fail=$((fail+1)); }
n=$((n+1)); _rt brief | grep -q '复审挑战·撤因码' || { echo "❌ retro(v3.7.2): brief 应读出未修错类"; fail=$((fail+1)); }
rm -rf "$_R"

# ── v3.7.3 每晚复盘 10-15 首次实跑:脚本层五处修复,各配一条拦同类错的用例 ──────────────
_W=$(mktemp -d)
# ① 承接更新的新标题没价格腿 → 拦;备注写「豁免价格腿:」放行(复审挑战·价格腿 重犯 5 次,病例 3138)
python3 - "$_W" <<'EOF'
import json,sys,time
d=sys.argv[1]; now=int(time.time()*1000)
json.dump({"topics":[{"id":10000088888,"domain":"tradfi","title":"台积电今日14时发布三季报","keywords":"TSM","status":0,"created_at":time.strftime('%Y-%m-%d %H:%M:%S'),"closed_ts":now+3600000}]},open(d+'/c.json','w'),ensure_ascii=False)
open(d+'/ta.tsv','w').write(f"{now-60000}\tcreate\t10000088888\t预告题\t回归\t-→台积电今日14时发布三季报\n")
EOF
echo '[]' > "$_W/tb0.json"
_tw(){ CONSOLE_FAKE="$_W/c.json" ACTIONS="$_W/ta.tsv" SNAPSHOTS="$_W/ts.tsv" REJ="$_W/tr.tsv" REJ_OK="$_W/tok.tsv" UNLOGGED="$_W/tu.tsv" B0JSON="$_W/tb0.json" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 python3 "$D/topic.py" "$@" >/dev/null 2>&1; echo $?; }
n=$((n+1)); [ "$(_tw update --id 10000088888 --rc 承接更新 --title '台积电三季营收与四季度指引均超预期' --note '回归:承接缺价格腿应拦')" != "0" ] || { echo "❌ topic.py(v3.7.3): 承接更新的新标题没有价格腿应拦(3138 型)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_tw update --id 10000088888 --rc 承接更新 --title '台积电三季营收与四季度指引均超预期' --note '豁免价格腿:回归放行')" = "0" ] || { echo "❌ topic.py(v3.7.3): 备注写「豁免价格腿:」应放行"; fail=$((fail+1)); }
# ② 盘中题自动挂收盘复查:时点已过的待关事件不算「已有复查」;未来的才算
n=$((n+1)); python3 - "$_W" <<'EOF' || { echo "❌ topic.py(v3.7.3): 盘中题挂收盘复查——时点已过的同题待关事件不应挡住,未来的应挡"; fail=$((fail+1)); }
import os,sys,datetime as dt
d=sys.argv[1]; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); os.environ['EVENT_WATCH']=d+'/ev.tsv'
import topic
sys.stdout=open(os.devnull,'w')   # 10-16 retro:测试输出别混进收尾日志
calls=[]; topic.subprocess.run=lambda *a,**k: (calls.append(a), type('R',(),{'stdout':'ok','stderr':''})())[1]
past=dt.datetime.now()-dt.timedelta(minutes=5); fut=dt.datetime.now()+dt.timedelta(hours=3)
def ev(t): open(d+'/ev.tsv','w').write(f"{t:%Y-%m-%d}\treview\t补价格腿\t{t:%H:%M}\t—\t777\tpending\tx\n")
ev(past); topic.auto_review(777,'台积电财报及指引超预期，TSM盘中仍跌4.3%','TSM','tradfi'); assert len(calls)==1, calls
ev(fut);  topic.auto_review(777,'台积电财报及指引超预期，TSM盘中仍跌4.3%','TSM','tradfi'); assert len(calls)==1, calls
EOF
# ③ coverage:对账池含矿企/算力托管;港股代码补零与否都认弃建
n=$((n+1)); (cd "$D" && python3 -c '
import coverage as c
u=c.universe([],36); assert {"IREN","CIFR","WULF","NBIS"}<=set(u), sorted(u)[:5]
assert c.covered("0992.HK",set(),[],["弃建|992.HK|港股AI同口径|2026-10-15"])[0]=="弃建"
assert c.covered("0992.HK",set(),[],["弃建|0992.HK|x|2026-10-15"])[0]=="弃建"
assert c.covered("AAPL",set(),[],["弃建|992.HK|x"])[0] is None') >/dev/null 2>&1 || { echo "❌ coverage(v3.7.3): 对账池应含 IREN/CIFR/WULF/NBIS,0992.HK 应认 992.HK 的弃建"; fail=$((fail+1)); }
# ④ lark-push send 前现拉看板:待审>0 拒推(16:30 13258、22:00 13269)
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lark-push(v3.7.3): 推送前待审计数解析不对"; fail=$((fail+1)); }
import importlib.util,os
D=os.path.expanduser('~/.trend-scout')
sp=importlib.util.spec_from_file_location('lp',os.path.join(D,'lark-push.py')); lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
os.environ['B0_AUDIT_CMD']="echo 'AUDIT: 在线=36 ≤8h=11 待审=1(s2=1,s1=0) 窗口题=0'"; assert lp._pending_b0()==1
os.environ['B0_AUDIT_CMD']="echo 'AUDIT: 在线=36 待审=0(s2=0,s1=0)'"; assert lp._pending_b0()==0
os.environ['B0_AUDIT_CMD']="false"; assert lp._pending_b0() is None
EOF
# ⑤ 大公司/机构合作=硬事件,机审⑥不给机械撤命令(13265 Stripe×Plasma);无名合作仍算灌水
_he=$(cd "$D" && python3 -c 'import lint
for t in ["PLASMA联手Stripe推出多币种加密卡","某项目宣布与某链达成合作"]: print(lint.hard_event(t) or "-")')
n=$((n+1)); [ "$(echo $_he)" = "Stripe·联手 -" ] || { echo "❌ lint(v3.7.3): 大公司合作应判硬事件、无名合作不判,得到 $(echo $_he)"; fail=$((fail+1)); }
# ⑥ retro:例行「自审七查」留痕不算错误
printf '%s\n' $'1795000000000\tnote\t-\t自审发现\t自审七查(22:00):①横向矛盾0 ④价格腿:无新建\t' $'1795000001000\tnote\t-\t自审发现\t漏建(首扫):矿企板块\t' > "$_W/ra.tsv"
_rg=$(cd "$D" && ACTIONS="$_W/ra.tsv" REJ=/dev/null UNLOGGED=/dev/null DOWNSTREAM_LOG=/dev/null COVERAGE_LOG=/dev/null python3 -c 'import retro; print(len(retro.gather()))' 2>/dev/null)
n=$((n+1)); [ "$_rg" = "1" ] || { echo "❌ retro(v3.7.3): 「自审七查」例行留痕不应计入错误,应只剩 1 条,得到 $_rg"; fail=$((fail+1)); }
rm -rf "$_W"

# ── v3.7.4 每晚复盘 10-16:推送门槛/限流重试/问号标题/收盘复查截止,各配一条用例 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lark-push(v3.7.4): 清单终验门槛或限流重试行为不符"; fail=$((fail+1)); }
import importlib.util,os,tempfile
D=os.path.expanduser('~/.trend-scout')
sp=importlib.util.spec_from_file_location('lp',os.path.join(D,'lark-push.py')); lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
T=tempfile.mkdtemp(); lp.REAL=T
assert lp._ck_passed(123)==False
open(os.path.join(T,'checklists.log.tsv'),'w').write("# mode=刷新 ts=123 src=channels.json\nB0\t✅(1)\n")
assert lp._ck_passed(123)==True and lp._ck_passed(123+16000)==True and lp._ck_passed(123+601000)==False   # 10-19:±10分钟容差
seq=[(1,{},'"type": "rate_limit", "code": 429'),(0,{'ok':1},'')]; calls=[]
lp._cli=lambda a,**k:(calls.append(a),seq[len(calls)-1])[1]
os.environ['LARK_RETRY_SCALE']='0'
rc,d,e=lp._cli_retry(['x']); assert rc==0 and len(calls)==2, (rc,len(calls))
EOF
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(v3.7.4): 盘中题收盘复查事件应写明有效期截止"; fail=$((fail+1)); }
import os,sys,tempfile
sys.path.insert(0,os.path.expanduser('~/.trend-scout')); os.environ['EVENT_WATCH']=tempfile.mktemp()
import topic
sys.stdout=open(os.devnull,'w')
got=[]; topic.subprocess.run=lambda a,**k:(got.append(a),type('R',(),{'stdout':'ok','stderr':''})())[1]
topic.auto_review(888,'X盘中涨5%','X','tradfi',closed_ms=1792115143000)
assert got and '有效期截止' in got[0][-1], got
EOF

# ── v3.7.6 周度规则通读 10-17(用户批 1→5):过期题闸合并 / 撤因码补废 ──────────────
n=$((n+1)); GG="$HOME/Desktop/FollowDAO-Trend-Topics/skills/create-trending-topic/references/gates.md"
{ grep -q '^## 闸:过期题' "$GG" && ! grep -q '^## 闸:窗口题' "$GG" && ! grep -q '改成当下事实或撤' "$GG" && "$D/gate.sh" 过期题 | grep -q '过期题处置表'; } \
  || { echo "❌ v3.7.6 闸:过期题: 应有处置表且窗口题「改成当下事实」死分支已删"; fail=$((fail+1)); }
n=$((n+1)); LT="/tmp/la376.$$"; mkdir -p "$LT"
printf '[{"id":99990106,"domain":"crypto","title":"X 本周将发布Y","keywords":"X","status":0}]' > "$LT/b0.json"
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json" "$D/log-action.sh" cull 99990106 预告题-准入不过 '预告题准入③影响面不足' >/dev/null 2>&1
[ "$?" = "0" ] || { echo "❌ v3.7.6 撤因码: 预告题-准入不过 应可落账"; fail=$((fail+1)); }
ACTIONS="$LT/a.tsv" SNAPSHOTS="$LT/s.tsv" REJ="$LT/rej.tsv" B0JSON="$LT/b0.json" "$D/log-action.sh" cull 99990106 灌水-悬念疑问 'x' >/dev/null 2>&1
[ "$?" = "1" ] || { echo "❌ v3.7.6 撤因码: 灌水-悬念疑问 已废,应拒写(问号题统一记 疑问句-悬念)"; fail=$((fail+1)); }
B0JSON="$LT/b0.json" "$D/b0-cull.py" --rc 灌水-悬念疑问 --note x --dry 99990106 >/dev/null 2>&1 \
  && { echo "❌ v3.7.6 撤因码: b0-cull 不应再接受 灌水-悬念疑问"; fail=$((fail+1)); }
rm -rf "$LT"
n=$((n+1)); { grep -q '定稿死线＝该题 `closed_ts`' "$GG" && grep -q '`overnight` 块＝\*\*正股夜盘价' "$GG"; } \
  || { echo "❌ v3.7.6 闸:时段/排班: 盘中题定稿死线按 closed_ts、长桥 overnight 为夜盘主通道 两句缺失"; fail=$((fail+1)); }


# ── v3.7.7 每晚复盘 10-17:撤前复测 / 漏建回落粘滞 / 当轮拦下分类 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(v3.7.7): 读数在准入线±3pp内未写复测应拦,写了复测或离线远应放行"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
assert topic.near_line('缺诱因-未达线','crypto','四查:幅度✗ 24h +28.6% 成交额✗')
assert not topic.near_line('缺诱因-未达线','crypto','四查:幅度✗ 复测:+28.6%/+28.1% 成交额✗')
assert not topic.near_line('缺诱因-未达线','crypto','四查:幅度✗ 24h +12% 成交额✗')
assert topic.near_line('已证伪','tradfi','收跌9.1%')
assert not topic.near_line('灌水-KOL观点','crypto','24h +29%')
assert not topic.near_line('缺诱因-未达线','tradfi','SNDK +5.8%,未过tradfi±10%')   # 10-19 误拦:阈值写法不是读数
assert not topic.near_line('缺诱因-未达线','tradfi','MU 盘中+1.06%,远低于 tradfi 10%,标题3.3%偏差')   # 10-26 影子跑 3270:门槛写法不是读数
assert topic.near_line('缺诱因-未达线','tradfi','盘中 -9.2% 低于 tradfi 10%')   # 读数照拦
EOF
n=$((n+1)); python3 - <<'EOF' || { echo "❌ coverage.py(v3.7.7): 今日早前报漏、现回落线内未处置的标的应继续算漏"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout'))
import importlib.util; s=importlib.util.spec_from_file_location('cov',os.path.expanduser('~/.trend-scout/coverage.py')); c=importlib.util.module_from_spec(s); s.loader.exec_module(c)
rows=[['1000','币','ZEREBRO','-30.0','漏',''],['1001','币','Q','+42','漏',''],['1002','币','Q','+42','有题','13325'],['500','币','OLD','-40','漏','']]
got=c.sticky_misses(rows,900,{('币','BTW')})
assert [g[1] for g in got]==['ZEREBRO'], got
assert c.sticky_misses(rows,900,{('币','ZEREBRO')})==[]
EOF
n=$((n+1)); python3 - <<'EOF' || { echo "❌ retro.py(v3.7.7): 对账报漏后同日补建/弃建应归「漏建·当轮拦下」"; fail=$((fail+1)); }
import os,sys,tempfile; d=tempfile.mkdtemp()
open(d+'/cov.tsv','w').write('1792240618898\t币\tEPIC\t+32.4\t漏\t\n1792240671282\t币\tEPIC\t+33.8\t有题\t13320\n1792240531000\t币\tZERO\t-30.0\t漏\t\n')
open(d+'/err.tsv','w').write('1792240618898\tx1\t漏建\tEPIC\tt\t漏建对账\t2026-10-17\n1792240531000\tx2\t漏建\tZERO\tt\t漏建对账\t2026-10-17\n')
os.environ['COVERAGE_LOG']=d+'/cov.tsv'; os.environ['ERRORS']=d+'/err.tsv'
sys.path.insert(0,os.path.expanduser('~/.trend-scout'))
import importlib.util; s=importlib.util.spec_from_file_location('retro',os.path.expanduser('~/.trend-scout/retro.py')); r=importlib.util.module_from_spec(s); s.loader.exec_module(r)
e=r.load_errors(); assert e['x1']['cls']=='漏建·当轮拦下' and e['x2']['cls']=='漏建', e
EOF


# ── v3.7.8 每晚复盘 10-19:被拦后的 publish / 线程回复限流重试 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(v3.7.8): 同题10分钟内被拦应挡 publish,超窗或别的题不挡"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
rows=[['1000000','标题闸FAIL(标题长度)','update','13349','改口径-时段']]
assert topic.recent_block(13349,rows,1000000+60000)
assert not topic.recent_block(13349,rows,1000000+700000)
assert not topic.recent_block(13350,rows,1000000+60000)
assert topic.meme_rc('缺价格腿','四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗ ——x') and not topic.meme_rc('缺诱因-未达线','四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗') and not topic.meme_rc('缺价格腿','无价格反应')   # 10-19 TRUMP 撤因码
assert topic.meme_rc_fix('缺价格腿','四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗ ——x')[0]=='缺诱因-未达线' and topic.meme_rc_fix('缺价格腿','无价格反应')==('缺价格腿',None) and topic.meme_rc_fix('缺诱因-未达线','四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗')==('缺诱因-未达线',None)   # 11-04 复盘 13833 LIT:四查全空自动改码
EOF
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lark-push(v3.7.8): 线程回复遇429应重试"; fail=$((fail+1)); }
import importlib.util,os
D=os.path.expanduser('~/.trend-scout')
sp=importlib.util.spec_from_file_location('lp',os.path.join(D,'lark-push.py')); lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
os.environ['LARK_RETRY_SCALE']='0'; calls=[]
def fake(a,**k):
    calls.append(a)
    if '+messages-send' in a: return 0,{'data':{'message_id':'om_x'}},''
    return (1,{},'"code": 429 rate_limit') if len([c for c in calls if '+messages-reply' in c])==1 else (0,{},'')
lp._cli=fake; lp._msg_id=lambda d:'om_x'
ok,mid,partial=lp.send_payload({'main':'m','threads':['r1'],'attach':[],'run_ts':1,'kind':'test','force':True},{'chat_id':'c'})
assert ok and partial=='', (ok,partial,len(calls))
EOF

n=$((n+1)); python3 - <<'EOF' || { echo "❌ lark-push(retro1211): 429 连续 4 次后第 5 次重试应成功;连续调用要错开≥1.2 秒"; fail=$((fail+1)); }
import importlib.util,os,time
D=os.path.expanduser('~/.trend-scout')
sp=importlib.util.spec_from_file_location('lp',os.path.join(D,'lark-push.py')); lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
os.environ['LARK_RETRY_SCALE']='0'; seq=[(1,{},'TAT endpoint rate limited (HTTP 429)')]*4+[(0,{'ok':1},'')]; calls=[]
real=lp._cli; lp._cli=lambda a,**k:(calls.append(a),seq[len(calls)-1])[1]
rc,d,e=lp._cli_retry(['x']); assert rc==0 and len(calls)==5, (rc,len(calls))
os.environ['LARK_RETRY_SCALE']='1'; ts=[]
lp.subprocess.run=lambda *a,**k:(ts.append(time.time()),type('P',(),{'stdout':'{}','stderr':'','returncode':0})())[1]
lp._cli=real; real(['a']); real(['b'])
assert ts[1]-ts[0]>=1.15, ts
EOF
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lark-push(retro1211b): 线程段 R2 失败应落 -partial 待补发,retry 只补 R2 到原消息、幂等键沿用 r2"; fail=$((fail+1)); }
import importlib.util,os,tempfile,glob,json
D=os.path.expanduser('~/.trend-scout')
sp=importlib.util.spec_from_file_location('lp',os.path.join(D,'lark-push.py')); lp=importlib.util.module_from_spec(sp); sp.loader.exec_module(lp)
os.environ['LARK_RETRY_SCALE']='0'; T=tempfile.mkdtemp(); lp.REAL=T; calls=[]; fail_r2=[True]
def fake(a,**k):
    calls.append(a)
    if '+messages-send' in a: return 0,{'data':{'message_id':'om_main'}},''
    if '+messages-reply' in a and a[a.index('--idempotency-key')+1].endswith('-r2') and fail_r2[0]: return 1,{},'TAT endpoint rate limited (HTTP 429)'
    return 0,{},''
lp._cli=fake; lp._msg_id=lambda d:'om_main'; lp.cfg_load=lambda:{'chat_id':'c'}; lp.log_push=lambda *a,**k:None
ok,mid,err=lp.send_payload({'main':'m','threads':['r1','r2','r3'],'attach':[],'run_ts':7,'kind':'round','force':True},{'chat_id':'c'})
assert ok and err.startswith('R2'), err
fs=glob.glob(os.path.join(T,'lark-pending','*-partial.json')); assert len(fs)==1, fs
p=json.load(open(fs[0])); assert p['threads']==['r2'] and p['thread_idx']==[2] and p['reply_to']=='om_main', p
fail_r2[0]=False; calls.clear()
import contextlib,io; _out=io.StringIO()   # 12-25:假数据的「✔ retry 补发 7-round」别漏到终验输出——多轮报告误当成真补发
with contextlib.redirect_stdout(_out): _rc=lp.cmd_retry([])
assert _rc==0 and 'retry 补发 7-round' in _out.getvalue(), (_rc,_out.getvalue())
assert not glob.glob(os.path.join(T,'lark-pending','*.json'))
assert len(calls)==1 and '+messages-reply' in calls[0] and calls[0][calls[0].index('--message-id')+1]=='om_main' and calls[0][calls[0].index('--idempotency-key')+1]=='ts-7-round-r2', calls
EOF
# 周报W50(12-12 用户「照草案改」):官方公告类权威事件(指数纳入/剔除、并购、监管裁决、CEO 任免)不分市值档 3%;须备注「权威事件:<类别>+<一手源>」,据报不算
n=$((n+1)); env -u TS_TRADFI_OTHER python3 - <<'EOF' || { echo "❌ topic.tradfi_floor(W50): 权威事件备注应按 3% 判,无标记/据报仍按三档,<3% 仍拦"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
t='签署并购协议，Rocket收涨3.4%'
assert topic.tradfi_floor('tradfi',t,'有诱因-多源')
assert topic.tradfi_floor('tradfi',t,'权威事件:并购+公司8-K公告') is None
assert topic.tradfi_floor('tradfi',t,'权威事件:据报洽谈')
assert topic.tradfi_floor('tradfi','签署并购协议，Rocket收涨2.4%','权威事件:并购+公司8-K公告')
assert topic.tradfi_floor('tradfi','FDA批准新药，Foo收涨3.1%','权威事件:FDA+FDA官网公告') is None
EOF
# 周报W50(12-12 用户「盲审题面附上关键事实，改吧」):留撤一律附中性实测读数;美股按美东交易日、周末归周五;created_at 是北京时间字符串
n=$((n+1)); python3 - <<'EOF' || { echo "❌ blind_facts(W50): 实测读数口径不对(交易日/前收/24h 窗口/无代码/取数失败对称)"; fail=$((fail+1)); }
import os,sys,datetime as dt; sys.path.insert(0,os.path.expanduser('~/.trend-scout'))
import blind_facts as bf
bars=lambda s,d:[(dt.date(2026,12,3),101.12),(dt.date(2026,12,4),102.46),(dt.date(2026,12,7),110.0)]
# 12-07 周一 10:51 北京 = 美东周日 → 归 12-04 周五
assert bf.facts_of('tradfi','2026-12-07 10:51:00',['SNDK','Sandisk'],bars_fn=bars)=='实测:SNDK 12-04 常规盘收盘 +1.3%(前收 12-03)', bf.facts_of('tradfi','2026-12-07 10:51:00',['SNDK'],bars_fn=bars)
kl=lambda s,st,n:[[0,'100',0,0,'100']]+[[0,'0',0,0,'100']]*23+[[0,'0',0,0,'150']]+[[0,'0',0,0,'150']]*7+[[0,'0',0,0,'120']]
assert bf.facts_of('crypto','2026-12-11 20:09:00',['EVAA'],kl_fn=kl)=='实测:EVAA 建题前24h +50%、建题后8h -20%'
assert bf.facts_of('tradfi','2026-12-09 17:06:00',['耐克森','Viakable'])=='实测:无可交易代码'
def boom(*a): raise RuntimeError('x')
assert bf.facts_of('crypto','2026-12-11 20:09:00',['ACE'],kl_fn=boom)=='实测:ACE 取数失败'
assert bf.tickers('tradfi',['AI','CEO','MU','000660.KS'])==['MU','000660.KS']
EOF
# 12-13 16:00 轻扫:review-packet.py 报错提示教的 --keep "-|无|…" 被 argparse 拒(以「-」开头);修后两种写法都收
n=$((n+1)); _rp=$(cd "$D" && python3 - <<'EOF' 2>&1
import sys, os, importlib.util
spec = importlib.util.spec_from_file_location('rp', os.path.join(os.getcwd(), 'review-packet.py'))
rp = importlib.util.module_from_spec(spec); spec.loader.exec_module(rp)
import argparse
seen = {}
orig = argparse.ArgumentParser.parse_args
def fake(self, args=None, ns=None):
    a = orig(self, args, ns); seen['keep'] = a.keep; raise SystemExit(0)
argparse.ArgumentParser.parse_args = fake
for argv in (['x', '1', '--keep', '-|无|本轮撤题无同类留题'], ['x', '1', '--keep=-|无|理由', '--keep', '123|标题|理由']):
    sys.argv = argv
    try: rp.main()
    except SystemExit: pass
    print(seen.get('keep'))
EOF
)
echo "$_rp" | grep -q "^\['-|无|本轮撤题无同类留题'\]$" && echo "$_rp" | grep -q "^\['-|无|理由', '123|标题|理由'\]$" || { echo "❌ review-packet(12-13): --keep 以「-」开头应被收下"; echo "$_rp" | tail -3; fail=$((fail+1)); }
# ── v3.7.9 每晚复盘 10-20:改样式-命名误用 / --pct 标签自带百分数 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(v3.7.9): 改样式-命名新增数字/价格腿应拦,纯措辞与「仅措辞」放行"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
R='改样式-命名'
assert topic.style_rc(R,'AXISROBOTICS入选路线图，Alpha空投将至','AXIS将于10月21日登陆币安Alpha与OKX永续','crypto','')        # 13403 新增日期事实
assert topic.style_rc(R,'Sophon 正式确定主网将于 11 月 30 日关停，用户需在 11 月 25 日前提取资产','Sophon宣布11月30日关停主网，SOPH跌11%','crypto','')  # 13384 补价格腿
assert not topic.style_rc(R,'分析师下调目标价，Cerebras Systems Inc.跌5.1%','分析师下调目标价，CBRS收跌5.1%','tradfi','')   # 法人全名换 ticker
assert not topic.style_rc(R,'上调营收指引，Vicor Corporation涨9.9%','Vicor上调营收指引，VICR盘中涨10%','tradfi','仅措辞:四舍五入')
assert not topic.style_rc('改数字-定稿','PEARL列入Coinbase路线图，正式上市仍待观察','PEARL列入Coinbase上币路线图，现报1.96美元','crypto','')
EOF
# ── retro1231b:ask.py post --dry 只预览,不许记 posted(Q39 被 dry 误记已发群) ──────────────
n=$((n+1)); _A31=$(mktemp)
ASKS="$_A31" python3 "$D/ask.py" open --q "测试问题" --default "不做" --deadline "2099-01-01 23:00" >/dev/null 2>&1
_D31=$(ASKS="$_A31" python3 "$D/ask.py" post --dry 2>&1); _P31=$(grep -c $'\tposted' "$_A31")
ASKS="$_A31" ASK_NO_SEND=1 python3 "$D/ask.py" post >/dev/null 2>&1; _Q31=$(grep -c $'\tposted' "$_A31")
{ echo "$_D31" | grep -q 测试问题 && [ "$_P31" = 0 ] && [ "$_Q31" = 1 ]; } || { echo "❌ ask.py(retro1231b): --dry 应只预览不记 posted(得 $_P31),真发才记(得 $_Q31)"; fail=$((fail+1)); }
rm -f "$_A31"
# ── retro1231:换时段口径误记「改样式-命名」(10000004526 夜盘→盘中) ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(retro1231): 改样式-命名换了时段标签应拦,同时段/补时段/改口径-时段/仅措辞放行"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
R='改样式-命名'
o='美征精炼铜关税15%，纽约铜涨15%，矿企FCX夜盘涨14%'; n='美征15%精炼铜关税，铜矿股盘中普涨，FCX涨14%'
assert '改口径-时段' in (topic.style_rc(R,o,n,'tradfi','') or '')
assert not topic.style_rc('改口径-时段',o,n,'tradfi','')
assert not topic.style_rc(R,o,n,'tradfi','仅措辞:核过同一读数')
assert not topic.style_rc(R,'美对精炼铜征15%关税，矿企FCX夜盘涨14%','美征精炼铜关税15%，铜矿商FCX夜盘涨14%','tradfi','')   # 时段没换
assert not topic.style_rc(R,'Cerebras跌5.1%','CBRS收跌5.1%','tradfi','')   # 原题没写时段,补上不拦
EOF
# ── retro1215:盘中题收盘定稿误记「纠错-自纠」(10000004364 MAQ 盘中+24%→收涨40%) ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(retro1215): 盘中→收盘定稿记纠错-自纠应拦,改数字-定稿/备注说明当时错放行"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
o='获Anthropic数据中心15年租约，MAQ盘中涨24%'; n='获Anthropic数据中心15年租约，MAQ收涨40%'
assert topic.settle_rc('纠错-自纠',o,n,'')
assert not topic.settle_rc('改数字-定稿',o,n,'')
assert not topic.settle_rc('纠错-自纠',o,n,'盘中数字当时错:前收取错')
assert not topic.settle_rc('纠错-自纠','MAQ收涨40%','MAQ收涨41%','')
EOF
# ── retro1227:撤题备注引用的池子比题还新(15012 量子猫:题 12:01 建、Robinhood 链池 13:40 才建) ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lint.pool_younger(retro1227): 备注池龄<题龄应拦,池龄≥题龄/已核放行"; fail=$((fail+1)); }
import os,sys,time; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import lint
ca='2026-12-27 12:01:00'; now=time.mktime(time.strptime('2026-12-27 16:15:00','%Y-%m-%d %H:%M:%S'))*1000
note='Robinhood链池 mc≈204万美元 24h+69%(池龄<3h,非滚动24h窗,未上币安)'
assert lint.pool_younger(note, ca, now)
assert not lint.pool_younger(note.replace('池龄<3h','池龄=6.5h'), ca, now)
assert not lint.pool_younger(note+' 池子晚于建题已核:官方迁移新池', ca, now)
assert not lint.pool_younger('币安永续 24h -2.4%', ca, now)
assert not lint.pool_younger(note, None, now)
EOF
n=$((n+1)); python3 - <<'EOF' || { echo "❌ pct.py(v3.7.9): --pct 标签自带百分数应按标签本身核对"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout'))
import pct
t='AI数据中心商Elice韩国上市首日收跌32%'
assert pct.check(t,['跌32%=61500/90500'])[0][0]=='OK'
assert pct.check(t,['收跌=61500/90500'])[0][0]=='OK'
assert pct.check('X报1美元，涨32%',['涨32%=61500/90500'])[0][0]=='FAIL'   # 方向反了
EOF

# ── v3.7.9 用户定 10-21:纯行情币成交额 <1 亿默认弃建 / 币安限流不崩 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(v3.7.9): 纯行情币成交 <1 亿应拦,≥1 亿/有诱因/豁免放行"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
A='纯行情-A定则'
assert topic.lowvol(A,'crypto','ARIA 24小时涨64%，币安合约成交0.7亿美元','')            # 10-21 ARIA 0.7 亿
assert topic.lowvol(A,'crypto','BIRB 24小时涨31%，资金费率-1.9%','成交0.5亿美元')        # 数字只在备注
assert topic.lowvol(A,'crypto','EPIC 24小时跌34%','成交3550万美元')
assert not topic.lowvol(A,'crypto','JCT 24小时涨125%，币安合约成交4.1亿美元','')
assert not topic.lowvol('有诱因-多源','crypto','X上线Upbit，成交0.3亿美元','')
assert not topic.lowvol(A,'crypto','Y 24小时涨40%，成交0.5亿美元','豁免成交额:上所首日')
assert not topic.lowvol(A,'tradfi','Z收涨12%，成交0.5亿美元','')
EOF
_Q9=$(mktemp -d); printf "[]" > "$_Q9/b0.json"; printf "{}" > "$_Q9/q.json"; : > "$_Q9/ca.tsv"; printf '{"channels":[]}' > "$_Q9/ch.json"
printf '%s' '[{"symbol":"LOWVUSDT","priceChangePercent":"40","quoteVolume":"50000000"},{"symbol":"HIVUSDT","priceChangePercent":"-35","quoteVolume":"150000000"}]' > "$_Q9/bn3.json"
_cv3=$(B0JSON="$_Q9/b0.json" COVERAGE_QUOTES="$_Q9/q.json" COVERAGE_BN="$_Q9/bn3.json" ACTIONS="$_Q9/ca.tsv" CHANNELS="$_Q9/ch.json" COVERAGE_LOG="$_Q9/cv3.log" python3 "$D/coverage.py")
n=$((n+1)); echo "$_cv3" | grep -q '✔ 币 LOWV +40.0% → 低量弃建' && echo "$_cv3" | grep -q '🚨 币 HIV' || { echo "❌ coverage(v3.7.9): 成交 <1 亿的 LOWV 应记低量弃建、1.5 亿的 HIV 仍算漏: $(echo "$_cv3" | grep -E 'LOWV|HIV')"; fail=$((fail+1)); }
printf '%s' '{"code":-1003,"msg":"Way too many requests"}' > "$_Q9/bn4.json"
_cv4=$(B0JSON="$_Q9/b0.json" COVERAGE_QUOTES="$_Q9/q.json" COVERAGE_BN="$_Q9/bn4.json" ACTIONS="$_Q9/ca.tsv" CHANNELS="$_Q9/ch.json" COVERAGE_LOG="$_Q9/cv4.log" python3 "$D/coverage.py" 2>&1)
n=$((n+1)); echo "$_cv4" | grep -q '半盲=币' && ! echo "$_cv4" | grep -q Traceback || { echo "❌ coverage(10-21): 币安限流返回字典应标半盲=币、不得崩: $(echo "$_cv4" | tail -2)"; fail=$((fail+1)); }
rm -rf "$_Q9"

# ── 12-21 Q32:price_only 零拦截满 30 天+影子 14 天 0 命中,到期按默认删除 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ Q32: price_only 已删,topic/card/retro 不得再引用"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic as T, retro as R
try: import card as C
except ModuleNotFoundError: C=type('C',(),{'HIT_CHECKS':()})   # card.py 不进 Evose 包,沙箱里只核 topic/retro
assert not hasattr(T,'price_only') and 'price_only' not in T.WAIVER_APPLIES
assert 'price_only' not in C.HIT_CHECKS and 'price_only' not in R.WAIVER_RC_OK
assert "check='price_only'" not in open(os.path.expanduser('~/.trend-scout/topic.py')).read()
EOF

# ── v3.7.11 每晚复盘 10-21:重复撤因须有在线留存题(恢复跨日题须同向 12-28 Q37 已删) ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py(v3.7.11): 重复对象已撤应拦、opposite_live 应已删"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic as T
db={10000003186:{'status':3},13427:{'status':0}}; g=db.get
assert T.dup_target('重复-同标的','与10000003186同日同一NBIS盘后行情的重复题',10000003190,g)    # 10-21 3190:留存题已撤
assert not T.dup_target('重复-同标的','与13427同AGT',13357,g)
assert T.dup_target('重复-同标的','同日重复',1,g)                                              # 没写留存题 id
assert not T.dup_target('重复-同标的','与13001重复',1,g)                                        # 查不到不拦
assert not T.dup_target('缺诱因-未达线','与10000003186',1,g)
# 12-28 Q37 用户定删:恢复时的反向检查锁定已删,建题后的反向老题提示保留
assert not hasattr(T,'opposite_live') and 'opposite_live' not in dict(T.WAIVERS).values() and hasattr(T,'opposite_after_create')
assert "check='opposite_live'" not in open(os.path.expanduser('~/.trend-scout/topic.py')).read()
EOF

# ── 10-22 复盘(13357/13358 两天被撤两次):跨交易日同向不算重复 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.py cross_day_dup(10-22): 留存题隔天同向应拦,同一天/反向/查不到/盘前对收盘不拦"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic as T
me={'id':13357,'title':'AGT 24小时跌32%','created_at':'2026-10-19 10:53:39'}
db={13427:{'status':0,'title':'AGT 24小时跌35%','created_at':'2026-10-21 14:20:00'},
    13500:{'status':0,'title':'AGT 24小时跌33%','created_at':'2026-10-19 16:00:00'},
    13501:{'status':0,'title':'AGT 24小时涨40%','created_at':'2026-10-21 14:20:00'},
    13502:{'status':3,'title':'AGT 24小时跌30%','created_at':'2026-10-21 14:20:00'}}; g=db.get
assert T.cross_day_dup('重复-同标的','闸:聚簇：与 13427 同 AGT，是超集；撤旧题',me,g)              # 10-21/10-22 原样
assert not T.cross_day_dup('重复-同标的','与13500同日同AGT',me,g)                                  # 同一天(相隔5小时)
assert not T.cross_day_dup('重复-同标的','与13501同AGT',me,g)                                      # 方向相反:过期题表要撤老题
assert not T.cross_day_dup('重复-同标的','与13427、13500重复',me,g)                                # 有一条同一天就算真重复
assert not T.cross_day_dup('重复-同标的','与13001重复',me,g)                                        # 查不到不拦
assert not T.cross_day_dup('重复-同标的','与13502重复',me,g)                                        # 不在线的交给 dup_target
assert not T.cross_day_dup('缺诱因-未达线','与13427',me,g)
pre={'id':10000003300,'title':'X盘前涨5%','created_at':'2026-10-21 16:00:00'}
assert not T.cross_day_dup('重复-同标的','被10000003301覆盖',pre,{10000003301:{'status':0,'title':'X收涨6%','created_at':'2026-10-22 04:05:00'}}.get)   # 盘前对同一时段收盘
assert not T.cross_day_dup('重复-同标的','与13427',{'id':1,'title':'AGT报0.04美元','created_at':'2026-10-19 10:00:00'},g)                               # 看不出方向不拦
# Q23(11-28 用户定):同一天按建题时刻 UTC+0 日期判——17:30 盘前题(UTC 09:30)对次日 05:30 系统收盘题(UTC 21:30 同日)不拦;相隔 14h 但跨 UTC 零点要拦
p2={'id':10000004075,'title':'RKLB盘前涨5.6%','created_at':'2026-11-27 17:31:00'}
assert not T.cross_day_dup('重复-同标的','被10000004092覆盖',p2,{10000004092:{'status':0,'title':'RKLB收涨8.2%','created_at':'2026-11-28 05:30:00'}}.get)
assert T.cross_day_dup('重复-同标的','被10000004093覆盖',{'id':9,'title':'X涨5%','created_at':'2026-11-27 07:00:00'},{10000004093:{'status':0,'title':'X涨6%','created_at':'2026-11-27 09:00:00'}}.get)
# 12-02:11-12 承接规则——备注写「承接」且留存题(承接题)晚于本题建,跨 UTC 零点也不拦;承接题若早于本题(写反了)照拦
old_t={'id':10000004140,'title':'SOXX涨5.3%','created_at':'2026-12-02 03:36:00'}
new_g={10000004155:{'status':0,'title':'SOXX涨5%','created_at':'2026-12-02 09:55:00'}}.get
assert not T.cross_day_dup('重复-同标的','承接:已由 10000004155 承接',old_t,new_g)
assert T.cross_day_dup('重复-同标的','已由 10000004155 覆盖',old_t,new_g)
assert T.cross_day_dup('重复-同标的','承接:已由 10000004155 承接',{'id':1,'title':'SOXX涨5%','created_at':'2026-12-03 09:00:00'},new_g)
# us1205(12-05 用户定):美股题按同一美东交易日判——SNOW 盘后碎片 05:24 与 08:01(跨 UTC 零点、同属 12-02 美东)不拦;
#   09:40 首扫题对前一晚 23:20 盘中题同属前一美东交易日不拦;隔一个美东交易日同向照拦;crypto/大宗仍按 UTC
snow={'id':10000004185,'domain':'tradfi','title':'SNOW盘后涨7%','created_at':'2026-12-03 05:24:00'}
assert not T.cross_day_dup('重复-同标的','与10000004187重复',snow,{10000004187:{'status':0,'domain':'tradfi','title':'SNOW盘后涨8%','created_at':'2026-12-03 08:01:00'}}.get)
am={'id':2,'domain':'tradfi','title':'NBIS收跌11%','created_at':'2026-12-05 09:40:00'}
assert not T.cross_day_dup('重复-同标的','与14003重复',am,{14003:{'status':0,'domain':'tradfi','title':'NBIS盘中跌9%','created_at':'2026-12-04 23:20:00'}}.get)
assert T.cross_day_dup('重复-同标的','与14004重复',am,{14004:{'status':0,'domain':'tradfi','title':'NBIS跌8%','created_at':'2026-12-03 23:20:00'}}.get)
assert T.cross_day_dup('重复-同标的','与14005重复',{'id':14006,'domain':'crypto','title':'ZEC 24小时跌12%','created_at':'2026-12-03 05:24:00'},{14005:{'status':0,'domain':'crypto','title':'ZEC 24小时跌14%','created_at':'2026-12-03 08:01:00'}}.get)
assert T.cross_day_dup('重复-同标的','与14007重复',{'id':14008,'domain':'tradfi','title':'布伦特跌3%','created_at':'2026-12-03 05:24:00'},{14007:{'status':0,'domain':'tradfi','title':'布伦特跌4%','created_at':'2026-12-03 08:01:00'}}.get)
assert T._us_day(1796419200) == '2026-12-04'   # 12-05 周六 00:00 CST → 周五
EOF

# ── v3.7.12 10-22:coverage 前收在 Yahoo 缺当日 K 线时不得取到前天 ──────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ coverage.prev_close(10-22 CRCL): 缺当日K线时最后一根即前收"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import coverage as C
m={'gmtoffset':-14400,'regularMarketTime':1792612800}                       # 10-21 16:00 ET
rows=[(1792330200,82.22),(1792416600,81.37),(1792503000,85.87)]             # 最后一根=10-20
assert C.prev_close(rows,m)==85.87                                           # 原逻辑取 81.37 → CRCL 误报 +10.2%
assert C.prev_close(rows+[(1792589400,89.71)],m)==85.87                      # 含 10-21 K 线时取倒数第二根
EOF

# ── 10-22 复盘:coverage 匹配在线题要比方向,反向旧题不算「有题」────────────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ coverage.covered(10-22 AGT): 当日 +34% 不该被 10-21『AGT 24小时跌35%』算有题"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import coverage as C
old=[{'id':13427,'keywords':'AGT','title':'AGT 24小时跌35%，现报0.0434美元'}]
assert C.covered('AGT',set(),old,[],33.6)[0] is None                         # 反向:漏建不得被盖住
assert C.covered('AGT',set(),old,[],-40.0)==('有题','13427')                 # 同向照算
assert C.covered('AGT',set(),old,[])==('有题','13427')                       # 不给涨跌幅时行为不变
mix=[{'id':1,'keywords':'SVRN','title':'加密财库股收涨，SVRN涨41%、SDEV跌3%'}]
assert C.covered('SVRN',set(),mix,[],-20.0)==('有题','1')                    # 涨跌都含的标题不判方向
EOF

# ── 10-22 复盘:推送 summary 手写计数与标题行不符要在 send 前拦(同类第 3 次)────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lark-push.summary_count_mismatch(10-22): 手写『改1撤8』而台账改3撤12 应判不符"; fail=$((fail+1)); }
import os,sys,importlib.util; sys.stdout=open(os.devnull,'w')
s=importlib.util.spec_from_file_location('lp',os.path.expanduser('~/.trend-scout/lark-push.py')); L=importlib.util.module_from_spec(s); s.loader.exec_module(L)
class R:
    def __init__(s,sm): s.summary=sm
    def counts(s): return {'create':4,'update':3,'cull':12}
assert len(L.summary_count_mismatch(R('14:40刷新：建4改1撤8。韩日收盘定稿')))==2
assert L.summary_count_mismatch(R('韩日收盘定稿,布油涨2.5%'))==[]            # 不写计数不拦
assert L.summary_count_mismatch(R('建4改3撤12'))==[]
EOF

# ── 10-23 复盘:非美股盘中题的收盘复查被挂到次日(Zip .AX / 宇树 .SH / 沃尔沃 .ST)────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ topic.review_slot(10-23): .AX/.SH/.ST 后缀未识别,复查挂错日"; fail=$((fail+1)); }
import os,sys,importlib.util,datetime as d; sys.stdout=open(os.devnull,'w')
s=importlib.util.spec_from_file_location('tp',os.path.expanduser('~/.trend-scout/topic.py')); T=importlib.util.module_from_spec(s); s.loader.exec_module(T)
f=lambda t,k,n: T.review_slot(t,k,n).strftime('%d-%H:%M')
assert f('Zip披露美国欺诈事件损失，盘中跌30%','ZIP.AX,Zip Co',d.datetime(2026,10,23,10,1))=='23-15:15'
assert f('人形机器人股走强，宇树科技盘中涨20%','宇树科技,688836.SH',d.datetime(2026,10,23,14,43))=='23-15:15'          # v3.7.46:A股随 15:15 轮
assert f('腾讯盘中涨6%','700.HK,腾讯',d.datetime(2026,10,23,10,5))=='23-17:00'                                  # v3.7.46:港股挂 17:00 轻扫
assert f('沃尔沃汽车盘中跌27%','VOLCAR-B.ST,沃尔沃汽车',d.datetime(2026,10,23,16,36))=='24-07:00'
assert f('LKQ盘中跌19%','LKQ',d.datetime(2026,10,23,22,9))=='24-07:00'           # v3.7.46:美股收盘复查挂 07:00 轻扫
EOF

# ── 10-23 复盘:coverage 前收取错(Yahoo 日线缺中间一天)+ 弃建记录不比方向(AKE)────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ coverage.prev_close/_note_dir(10-23): 缺天应返回 None、反向弃建不得算覆盖"; fail=$((fail+1)); }
import os,sys,importlib.util; sys.stdout=open(os.devnull,'w')
s=importlib.util.spec_from_file_location('cv',os.path.expanduser('~/.trend-scout/coverage.py')); C=importlib.util.module_from_spec(s); s.loader.exec_module(C)
rmt=1792713600+3600; m={'gmtoffset':-14400,'regularMarketTime':rmt}
assert C.prev_close([(1792540800,262.93),(1792713600,229.73)],m) is None          # 10-20、10-22 两根,缺 10-21 → 不许拿前天收
assert C.prev_close([(1792627200,273.05),(1792713600,229.73)],m)==273.05          # 10-21、10-22 相邻 → 正常
assert C._weekday_gap('2026-10-23','2026-10-26')==1                               # 周五→周一不算缺
note=['弃建|AKE|币安永续三次读数-30.63%/-30.04%/-29.98%跨线,成交1.02亿;无诱因|2026-10-22']
assert C.covered('AKE',set(),[],note,40.8)==(None,None)                          # 反向弃建不盖漏建
assert C.covered('AKE',set(),[],note,-35.0)[0]=='弃建'                            # 同向照算
assert C.covered('AKE',set(),[],['弃建|AKE|无诱因|x'],40.8)[0]=='弃建'             # 备注无方向不判
EOF

# ── 10-23 复盘:前收以官方 chartPreviousClose 为准(日线缺天/小时线不含收盘竞价,KER.PA 215.10 vs 213.50)────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ pct.pick_prev(10-23): 日线前收与官方前收不一致时应以官方为准"; fail=$((fail+1)); }
import os,sys,importlib.util; sys.stdout=open(os.devnull,'w')
s=importlib.util.spec_from_file_location('pc',os.path.expanduser('~/.trend-scout/pct.py')); P=importlib.util.module_from_spec(s); s.loader.exec_module(P)
assert P.pick_prev(215.10,213.50)[0]==213.50 and P.pick_prev(215.10,213.50)[1]       # 不一致 → 官方 + 提示
assert P.pick_prev(14.27,14.115)[0]==14.115                                          # 日线缺 10-22,拿到的是 10-21
assert P.pick_prev(217.77,217.77)==(217.77,None)                                     # 一致不提示
assert P.pick_prev(217.77,None)==(217.77,None)                                       # 取不到官方前收保持原值
EOF

# ── 10-23 复盘:预告形态的题被记成「灌水-产品公告」(13473/13495,同日两次)────────
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lint.preview_misfiled(10-23): 预告形态+产品公告码应判错码"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import lint
assert lint.preview_misfiled('灌水-产品公告','ARBITRUM DAO支持1亿ARB计划，本月将进行链上表决')
assert lint.preview_misfiled('灌水-产品公告','PTAH十枚NFT合成矿机，挖矿规则待揭晓')
assert not lint.preview_misfiled('灌水-产品公告','JUPITER接入Decrypt，阅读页可直接交易')   # 已发生的产品接入照常
assert not lint.preview_misfiled('预告题-准入不过','PTAH十枚NFT合成矿机，挖矿规则待揭晓')
EOF

# retro1031:🔔 盘中进行时只列美股收盘题(亚股收盘题美股盘中拉不到价)
n=$((n+1)); python3 - <<'EOF' || { echo "❌ lint.us_close(retro1031): KOSPI/创业板/日股/.T 关键词应排除,美股照列"; fail=$((fail+1)); }
import os,sys;sys.path.insert(0,os.path.expanduser('~/.trend-scout'));import lint
assert not lint.us_close({'title':'谷歌财报重挫拖累芯片股，KOSPI收跌3.5%','keywords':'KOSPI'})
assert not lint.us_close({'title':'全球AI股抛售拖累科技股，创业板指收跌4.1%','keywords':'创业板'})
assert not lint.us_close({'title':'售价下滑且警惕客户提前下单，村田制作所收跌7.7%','keywords':'6981,村田制作所,Murata'})
assert not lint.us_close({'title':'村田收跌7.7%','keywords':'6981.T'})
assert lint.us_close({'title':'财报后遭抛售，闪迪SNDK收跌13%','keywords':'SNDK,Sandisk,闪迪'})
# retro1126:标题无市场词、关键词含「日经」的日股收盘题也要排除(10000004064)
assert not lint.us_close({'title':'AI芯片股反弹，铠侠收涨13%、软银涨7.3%','keywords':'软银,铠侠,日经'})
assert lint.us_close({'title':'中东冲突威胁原油出口，布油收涨3.5%、美油涨2%','keywords':'原油,布油,美油,WTI'})
EOF

# retro1031:crypto「24小时涨跌X%」标题与币安现读差>1pp 拦(13732 写41%、现读-42.18%)
n=$((n+1)); python3 - <<'EOF' || { echo "❌ pct.bn_title_mismatch(retro1031): 差>1pp应拦、≤1pp放行、无代码不判"; fail=$((fail+1)); }
import os,sys,json,tempfile;sys.path.insert(0,os.path.expanduser('~/.trend-scout'));import pct
f=tempfile.mktemp(); json.dump({"Q":-42.178,"AKE":-37.93},open(f,'w')); os.environ['PCT_BN_FAKE']=f
assert pct.bn_title_mismatch('Quack AI 24小时跌41%，币安合约成交1.9亿美元',['Quack AI','Q'])
assert pct.bn_title_mismatch('Quack AI 24小时跌42%，币安合约成交1.9亿美元',['Quack AI','Q']) is None
assert pct.bn_title_mismatch('AKE 24小时跌38%，币安合约成交1.5亿美元',['AKE']) is None
assert pct.bn_title_mismatch('AKE 24小时涨38%，币安合约成交1.5亿美元',['AKE'])
assert pct.bn_title_mismatch('Aave解除全网市场冻结，AAVE报124美元',['AAVE']) is None
EOF

# ── 10-24 复盘:checklist 未 verify 就写了 refresh(18:07 轮)────────
n=$((n+1)); _T=$(mktemp -d); : > "$_T/cl.tsv"; : > "$_T/rf.txt"
# scope1031:set -u 下 REFRESH_FORCE 未设时应打印「本轮清单未 verify」而不是「unbound variable」(10-31 首扫收尾实测)
n=$((n+1)); CHECKLIST_FILE="$_T/cl.tsv" REFRESH_FILE="$_T/rf.txt" "$HOME/.trend-scout/log-snapshot.sh" refresh 2>&1 | grep -q '本轮清单未 verify' || { echo "❌ log-snapshot refresh(scope1031): 未设 REFRESH_FORCE 时应给出拒写说明,不是 unbound variable"; fail=$((fail+1)); }
if CHECKLIST_FILE="$_T/cl.tsv" REFRESH_FILE="$_T/rf.txt" "$HOME/.trend-scout/log-snapshot.sh" refresh >/dev/null 2>&1 || [ -s "$_T/rf.txt" ]; then echo "❌ log-snapshot refresh(10-24): 清单未归档时应拒写"; fail=$((fail+1))
else rm -f "$_T/cl.tsv"; CHECKLIST_FILE="$_T/cl.tsv" REFRESH_FILE="$_T/rf.txt" "$HOME/.trend-scout/log-snapshot.sh" refresh >/dev/null 2>&1 && [ -s "$_T/rf.txt" ] || { echo "❌ log-snapshot refresh(10-24): 清单已归档时应放行"; fail=$((fail+1)); }; fi; rm -rf "$_T"

# ── 12-19 周报 W51 用户定:vol_only_exempt / cross_midnight_word / ratio_like_time / tier_override 影子满 0 命中,删检查 ──
n=$((n+1)); python3 - <<'PYV' || { echo "❌ shadow-del1219: 四项已删检查不应再存在/再拦"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic, lint
assert not hasattr(topic,'vol_only_exempt')
assert not hasattr(lint,'cross_midnight_word') and not hasattr(lint,'ratio_like_time')
src=open(os.path.expanduser('~/.trend-scout/topic.py'),encoding='utf-8').read()
assert "check='tier_override'" not in src and "check='vol_only_exempt'" not in src
PYV

# ── 10-26 复盘:-T 备注漏读 / 同品种族反向题 / note 枚举提示 ────────────────────────────
n=$((n+1)); python3 - <<'PYR' || { echo "❌ topic(10-26 复盘): note_of 须读 -T;同品种族反向题须列出"; fail=$((fail+1)); }
import os,sys,argparse; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import topic
NS=argparse.Namespace
assert topic.note_of(NS(T='判据|留存10000003263|因', note=None)).startswith('判据|留存')
assert topic.note_of(NS(T=None, note='x')) == 'x'
src=open(os.path.expanduser('~/.trend-scout/topic.py'),encoding='utf-8').read()
assert src.count("getattr(a, 'note', '') or ''") == 1, '检查处须走 note_of'
assert topic.dup_target('重复-同标的', topic.note_of(NS(T='判据|留存题10000003263同切面|因', note=None)), 1, lambda i: None) is None
old=[{'id':3262,'status':0,'title':'伊朗局势升温，布油收涨3.3%','keywords':'Brent,布油,原油'},
     {'id':3,'status':3,'title':'布油收涨','keywords':'Brent'},
     {'id':4,'status':0,'title':'油价走低','keywords':'OIL'},
     {'id':5,'status':0,'title':'黄金收涨2%','keywords':'XAUT,黄金'}]
r=[o['id'] for o in topic.opposite_after_create({'title':'特朗普称暂不打击伊朗，WTI盘中跌1.7%','keywords':'WTI,CL,原油'},old)]
assert r==[3262], r
assert [o['id'] for o in topic.opposite_after_create({'title':'WTI盘中涨2%','keywords':'WTI'},old)]==[4]
assert topic.opposite_after_create({'title':'CL概念股跌5%','keywords':'CL'},old)==[]
# 11-14 用户定 Q18:已过期的反向老题不提示撤(前台按日期分组,过期题不与新题同列)
_o=[{'id':7,'status':0,'title':'KOSPI收跌7.6%','keywords':'KOSPI','closed_ts':1000},{'id':8,'status':0,'title':'KOSPI收跌3%','keywords':'KOSPI','closed_ts':9e15}]
assert [o['id'] for o in topic.opposite_after_create({'title':'KOSPI收涨4.4%','keywords':'KOSPI'},_o)]==[8]
# 11-12 用户令修:中文关键词的指数题认不出同标的(3767 台股收跌 vs 3739 台股加权指数收涨)
tw=[{'id':3739,'status':0,'title':'台股加权指数收涨3.6%，台积电涨4.8%','keywords':'台股,台湾加权指数,台积电,TSMC'},
    {'id':3746,'status':0,'title':'光通信股大涨，剑桥科技港股收涨23%、中际旭创A股涨15%','keywords':'光通信,剑桥科技'},
    {'id':9,'status':0,'title':'KOSPI收涨3.1%','keywords':'韩国综合指数'}]
r=[o['id'] for o in topic.opposite_after_create({'title':'英伟达高层风波冲击供应链，台股收跌2.6%、纬颖跌6.5%','keywords':'台股,台湾加权指数,6669.TW,2382.TW'},tw)]
assert r==[3739], r
assert [o['id'] for o in topic.opposite_after_create({'title':'恒指收跌3%','keywords':'恒生指数'},tw)]==[], '港股个股题不得算恒指同标的'
assert [o['id'] for o in topic.opposite_after_create({'title':'韩股收跌3%，三星跌5%','keywords':'^KS11,三星电子'},tw)]==[9]
PYR
n=$((n+1)); _o=$(ACTIONS="$(mktemp)" SNAPSHOTS=/dev/null REJ="$(mktemp)" "$D/log-action.sh" note - 随手写的码 '判据=x；实测=y；落此code因=z' 2>&1); echo "$_o" | grep -q 'note 可用: .*留档' || { echo "❌ log-action(10-26 复盘): note rc 非枚举须列出可用码"; fail=$((fail+1)); }
# retro1129:note rc 写成 系统建放行/系统题放行/弃建 → 自动记「留档」+备注首段,不再拒写
_RA="$(mktemp)"; n=$((n+1)); ACTIONS="$_RA" SNAPSHOTS=/dev/null REJ="$(mktemp)" "$D/log-action.sh" note 99990129 系统题放行 'IBS被黑硬事件放行' >/dev/null 2>&1; awk -F'\t' '$2=="note" && $3=="99990129" && $4=="留档" && index($5,"系统建放行|IBS")==1' "$_RA" | grep -q . || { echo "❌ log-action(retro1129): note rc 系统题放行 应自动记 留档+备注首段 系统建放行|"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$_RA" SNAPSHOTS=/dev/null REJ="$(mktemp)" "$D/log-action.sh" note - 弃建 '弃建|THE|未达线|2026-11-29' >/dev/null 2>&1; awk -F'\t' '$2=="note" && $4=="留档" && $5=="弃建|THE|未达线|2026-11-29"' "$_RA" | grep -q . || { echo "❌ log-action(retro1129): note rc 弃建 且备注已带首段时不得重复拼接"; fail=$((fail+1)); }
# retro1220:弃建写「没有可交易合约」但该币有交易证据 → 拒写;无证据的放行(12-19 EVAA 有币安永续却写无合约)
_RX="$(mktemp)"; printf '{"ZZEVAA": true, "ZZNONE": false}' > "$_RX"
n=$((n+1)); TOKEN_EXISTS_JSON="$_RX" ACTIONS="$(mktemp)" SNAPSHOTS=/dev/null REJ="$(mktemp)" CHECK_HITS=/dev/null "$D/log-action.sh" note - 留档 '弃建|ZZEVAA|被盗121万美元,没有可交易合约|2026-12-19' >/dev/null 2>&1 && { echo "❌ log-action(retro1220): 弃建称无可交易合约但有交易证据应拒写"; fail=$((fail+1)); }
n=$((n+1)); TOKEN_EXISTS_JSON="$_RX" ACTIONS="$(mktemp)" SNAPSHOTS=/dev/null REJ="$(mktemp)" CHECK_HITS=/dev/null "$D/log-action.sh" note - 留档 '弃建|ZZNONE|没有可交易合约|2026-12-19' >/dev/null 2>&1 || { echo "❌ log-action(retro1220): 确无交易证据的弃建应放行"; fail=$((fail+1)); }

# ── 10-27 复盘:报道前缀冒号题不判 KOL 观点 / 四查成交额格按题面判 ──────────────────────
n=$((n+1)); python3 - <<'PYQ' || { echo "❌ lint(10-27 复盘): 报道前缀不判KOL观点;成交额格须题面主张"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import lint
r=lint.junk_class('10/26报道：XRP Ledger增1.5亿美元基金份额'); assert not r or r[0]!='灌水-KOL观点', r
assert lint.junk_class('Ansem：转向看空比特币和以太坊')[0]=='灌水-KOL观点'
assert lint.vol_claim_unsupported('BTW一小时跌12.2%，未平仓量反增17.3%','四查:幅度✗ 成交额✓ 市值关口✗ 硬事件✗')
assert not lint.vol_claim_unsupported('JCT 24小时涨31%，币安合约成交2.8亿美元','四查:幅度✗ 成交额✓ 市值关口✗ 硬事件✗')
assert not lint.vol_claim_unsupported('BTW一小时跌12.2%','四查:幅度✗ 成交额✓;来源主张成交额:Odaily')
assert not lint.vol_claim_unsupported('BTW一小时跌12.2%','四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗')
PYQ
_VT=$(mktemp -d); printf '%s' '{"topics":[{"id":99990777,"status":0,"title":"BTW一小时跌12.2%，未平仓量反增17.3%"}]}' > "$_VT/b0.json"
n=$((n+1)); ACTIONS="$_VT/a.tsv" SNAPSHOTS="$_VT/s.tsv" REJ="$_VT/r.tsv" B0JSON="$_VT/b0.json" "$D/log-action.sh" note 99990777 留档 '系统建放行|判据=meme豁免②；实测=合约2.8亿；四查:幅度✗ 成交额✓ 市值关口✗ 硬事件✗' >/dev/null 2>&1 && { echo "❌ log-action(10-27 复盘): 题面未主张成交额却记成交额✓,应拦"; fail=$((fail+1)); }

# ── 10-28 复盘:涨跌幅核对跳过非涨跌百分数 / 跨午夜时间词 / 待审提示 / tradfi 关键词撞现货代币 ──────────
n=$((n+1)); python3 - <<'PYS' || { echo "❌ retro1028: pct 跳净利增幅/跨午夜词/待审提示/现货同名"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import pct, lint, topic
r=pct.check('恒瑞医药三季度净利增89%，港股收涨11%',['恒瑞医药=49.56/44.72']); assert r[0][0]=='OK', r
r=pct.check('恒瑞医药三季度净利增89%，港股收涨15%',['恒瑞医药=49.56/44.72']); assert r[0][0]=='FAIL', r
r=pct.check('恒瑞医药三季度净利增89%，港股收跌11%',['恒瑞医药=49.56/44.72']); assert r[0][0]=='FAIL', r
assert topic.pending_hint(2,'13624') and 'publish' in topic.pending_hint(2,'13624')
assert topic.pending_hint(0,'13624') is None
assert topic.spot_clash(['ULBI','Ultralife','ENS','EnerSys'],{'ENS','BTC'})==['ENS']
assert topic.spot_clash(['VRT','Vertiv'],{'ENS'})==[]
PYS

# ── 10-29 复盘:票数冒号写法 / 四查市值关口判据 ──────────
n=$((n+1)); python3 - <<'PYT' || { echo "❌ retro1029: 票数冒号写法/市值关口判据"; fail=$((fail+1)); }
import os,sys; sys.path.insert(0,os.path.expanduser('~/.trend-scout')); sys.stdout=open(os.devnull,'w')
import lint
assert lint.mcap_gate_misjudged('四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗(+25%<30%;182万美元;现1440万已回1500万下;转发非事件)')
assert lint.mcap_gate_misjudged('四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗(30天高点1320万,未触及1500万)') is None
assert lint.mcap_gate_misjudged('四查:幅度✗ 成交额✗ 市值关口✓ 硬事件✗') is None
PYT
_VT=$(mktemp -d); printf '%s' '{"topics":[{"id":99990779,"status":0,"title":"Robinhood转发，PRIORS市值越过1500万美元"}]}' > "$_VT/b0.json"
n=$((n+1)); ACTIONS="$_VT/a.tsv" SNAPSHOTS="$_VT/s.tsv" REJ="$_VT/r.tsv" B0JSON="$_VT/b0.json" "$D/log-action.sh" cull 99990779 缺诱因-未达线 '判据=meme四查;实测=dex mcap 1440万;四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗(现1440万已回1500万下)' >/dev/null 2>&1 && { echo "❌ log-action(10-29 复盘): 市值关口以已跌回记✗应拦"; fail=$((fail+1)); }

# retro1102:周一早上现拉看板起始日须覆盖股票窗口(周五建的题),不能只拉近2天
_bs=$(cd "$D" && python3 -W ignore -c "import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c);import calendar,time;print(c.b0_start(calendar.timegm((2026,11,2,1,55,0))))")
n=$((n+1)); [ "$_bs" \< "2026-10-31" ] || { echo "❌ coverage(retro1102): 周一 01:55 UTC 现拉看板起始日应早于 10-31(覆盖周五),得 $_bs"; fail=$((fail+1)); }
_bs2=$(cd "$D" && python3 -W ignore -c "import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c);import calendar;print(c.b0_start(calendar.timegm((2026,11,4,3,0,0))))")
n=$((n+1)); [ "$_bs2" = "2026-11-02" ] || { echo "❌ coverage(retro1102): 周三起始日应为今天-2天 2026-11-02,得 $_bs2"; fail=$((fail+1)); }

# 1102tier1:tradfi 单名有诱因门槛 5%(用户 11-02 定)
_tf=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
print(bool(t.tradfi_floor('tradfi','F5新品发布，FFIV盘中涨3.2%','x')), bool(t.tradfi_floor('tradfi','Marvell洽谈收购Lumentum，LITE盘前涨5.1%','x')),
      bool(t.tradfi_floor('tradfi','韩国明年AI预算拟增近一倍，KOSPI收涨2.2%','x')), bool(t.tradfi_floor('tradfi','美联储维持利率不变，BTC报8.01万美元','x')),
      bool(t.tradfi_floor('tradfi','F5新品发布，FFIV盘中涨3.2%','低于5%仍建:回归')), bool(t.tradfi_floor('crypto','X 24小时涨3%','x')))")
n=$((n+1)); [ "$_tf" = "True False False False False False" ] || { echo "❌ topic.py(1102tier1): tradfi 单名<5%应拦、≥5%/指数/无百分数/例外/币题放行,得 $_tf"; fail=$((fail+1)); }

# mkt1105:对账池补全市场榜——EQUITY、市值≥10亿、|涨跌|≥10% 才进;ETF/小票/幅度不够剔掉;亚洲指数进 IDX
_YH=$(mktemp); printf '%s' '[["DJT",-24.5,1.2e9,"EQUITY"],["XYZQ",-30,5e8,"EQUITY"],["SOXL",-19,9e9,"ETF"],["AAPL",5.3,3e12,"EQUITY"],["DOX",-30.1,4.5e9,"EQUITY"],["CVS",-12.5,1.02e11,"EQUITY"]]' > "$_YH"
_ymd=$(cd "$D" && COVERAGE_YH="$_YH" python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
print(','.join(c.yh_movers()))")
n=$((n+1)); [ "$_ymd" = "CVS" ] || { echo "❌ coverage(mkt1105): 默认门槛 200 亿美元应只留 CVS,得 $_ymd"; fail=$((fail+1)); }
_ym=$(cd "$D" && COVERAGE_YH_MINCAP=1e9 COVERAGE_YH="$_YH" python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
print(','.join(c.yh_movers()), '^KS11' in c.IDX, '7203.T' in c.EXTRA)"); rm -f "$_YH"
n=$((n+1)); [ "$_ym" = "DJT,DOX,CVS True True" ] || { echo "❌ coverage(mkt1105): 门槛 10 亿时应为 DJT,DOX,CVS 且亚洲指数/大票入池,得 $_ym"; fail=$((fail+1)); }
# twii1109:台股加权进指数对账(±3%),台股题标题能认作有题、crypto 题不算
_tw=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
thr,nm=c.IDX['^TWII']
live=[{'id':10000003677,'domain':'tradfi','title':'台股加权指数收涨4.9%，单日涨近2000点','keywords':'台股,台湾加权指数,台积电'}]
cr=[{'id':1,'domain':'crypto','title':'台股代币化上线','keywords':''}]
print(thr, c.covered('^TWII',nm,live,[],4.94,thr,idx=True)[0], c.covered('^TWII',nm,cr,[],4.94,thr,idx=True)[0])" 2>&1)
n=$((n+1)); [ "$_tw" = "3.0 有题 None" ] || { echo "❌ coverage(twii1109): ^TWII 应为 ±3% 线、台股题算有题、crypto 题不算,得 $_tw"; fail=$((fail+1)); }

# cov1105b:弃建前缀误配(P≠PWR)、建题备注样本算有题(仅股票)
_cvb=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
live=[{'id':1,'keywords':'SNDK,AMD','title':'AI芯片股盘中暴跌，SNDK跌17%'},{'id':2,'keywords':'DoorDash','title':'DoorDash盘中跌13%'}]
cn={'1':'样本 ALAB 188.36/223.27=-15.6%','2':'实测长桥DASH 172.4/198.6'}
print(c.covered('P',set(),[],['弃建|PWR|11-04收-11.7%'],-14.8,10)[0], c.covered('ALAB',set(),live,[],-15.6,10,cn)[0], c.covered('DASH',set(),live,[],-13.2,10,cn)[0], c.covered('ALAB',set(),live,[],-15.6,10)[0])")
n=$((n+1)); [ "$_cvb" = "None 有题 有题 None" ] || { echo "❌ coverage(cov1105b): 应为 None 有题 有题 None,得 $_cvb"; fail=$((fail+1)); }
# idx1106:指数弃建在行情明显扩大后不再算已处置(SPY 盘中-2.7%弃建被收盘-4.4%沿用);个股不受影响;DIA 进指数表
_cvi=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
nt=['弃建|SPY|标普500盘中-2.7%,由纳指题承载|2026-11-05']
print(c.covered('SPY',{'标普'},[],nt,-4.4,2.0,idx=True)[0], c.covered('SPY',{'标普'},[],nt,-3.1,2.0,idx=True)[0], c.covered('SPY',{'标普'},[],nt,-4.4,2.0)[0], 'DIA' in c.IDX)")
n=$((n+1)); [ "$_cvi" = "None 弃建 弃建 True" ] || { echo "❌ coverage(idx1106): 应为 None 弃建 弃建 True,得 $_cvi"; fail=$((fail+1)); }
# retro1106:指数对账只认 tradfi 题(QQQ 曾被 crypto 题「纳斯达克批准INJ质押ETF」算有题),中文名后接数字也要认(「纳指100」)
_rc6=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
inj={'id':1,'domain':'crypto','title':'纳斯达克批准INJ质押ETF上市，INJ报8.02美元','keywords':'INJ'}
ndx={'id':2,'domain':'tradfi','title':'芯片股重挫后反弹，费半ETF盘中涨6%、纳指100涨2.4%','keywords':'SOXX'}
nm=c.IDX['QQQ'][1]
print(c.covered('QQQ',nm,[inj],[],2.6,2.5,idx=True)[0], c.covered('QQQ',nm,[inj,ndx],[],2.6,2.5,idx=True)[1])")
n=$((n+1)); [ "$_rc6" = "None 2" ] || { echo "❌ coverage(retro1106): 应为 None 2,得 $_rc6"; fail=$((fail+1)); }
# retro1106b:keywords 传合法 JSON 数组自动转逗号串;一个 --pct 塞两组按「,标签=」拆开;rc 非枚举时列出该 action 合法码
_rk6=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
import re
a=t.norm_kw('[\"非农\",\"美联储\"]'); b=t.norm_kw('[非农'); c=t.norm_kw('非农,美联储')
p=['费半ETF=139.765/131.9,纳指100=27281.698/26629.809']
q=[x.strip() for p0 in p for x in re.split(r'[,，](?=[^,，=]+=)', p0) if x.strip()]
import pct
r=pct.check('芯片股反弹，费半ETF盘中涨6%、纳指100涨2.4%',q)
print(a, b, c==a, len(q), all(lv!='FAIL' for lv,_ in r), 'cull 可用' in open('log-action.sh').read())")
n=$((n+1)); [ "$_rk6" = "['非农', '美联储'] [] True 2 True True" ] || { echo "❌ retro1106b: 得 $_rk6"; fail=$((fail+1)); }
# fix1107(用户 11-07 点名修三项):①指数按 IDX 线判幅度不套个股 10% ②5% 门槛不再被「指引/指控」里的「指」放行 ③监管/执法动作算硬事件、不进⑥机械撤
_f7=$(cd "$D" && python3 -W ignore -c "
import sys;sys.path.insert(0,'.');import lint,importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
g=lambda x:[gg for lv,gg,_,_ in lint.lint_title(x,'tradfi') if gg.startswith('双要素')]
a=g('纳指收跌2.6%'); b=g('标普收跌1.2%'); c=g('RKLB收涨8%')
d=bool(t.tradfi_floor('tradfi','AAPL上调业绩指引，盘后涨2.6%','')); e=bool(t.tradfi_floor('tradfi','司法部指控XX，跌2%','')); f=t.tradfi_floor('tradfi','AI股抛售拖累美股，标普500收跌1.4%','') is None
h=bool(lint.hard_event('FinCEN切断MEXC美国金融接入，指其涉160亿美元交易')); i=bool(lint.hard_event('美国财政部宣布制裁伊朗加密交易所BitBank')); j=lint.hard_event('OKX Boost联动KNTQ，百万枚奖励进行中') is None
print(a,b,c,d,e,f,h,i,j)")
n=$((n+1)); [ "$_f7" = "['双要素-指数过线'] ['双要素-缺诱因'] ['双要素-缺诱因'] True True True True True True" ] || { echo "❌ fix1107: 得 $_f7"; fail=$((fail+1)); }
# q1107(用户 11-07 拍板 Q11/Q12/Q13/Q15):隔夜补射程、A/港复查 17:30+美股冬令时收盘、meme 幅度路径要成交额≥1亿、建题前须有本轮 B0
_q7=$(cd "$D" && env -u TS_NO_B0CHECK python3 -W ignore -c "
import importlib.util as u,datetime as d,json,tempfile
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
m=d.datetime(2026,11,7,9,45).timestamp()*1000
a=t.out_of_scope({'id':1,'created_at':'2026-11-06 23:02:00'},'改归因','',m) is None
b=t.out_of_scope({'id':2,'created_at':'2026-11-06 21:00:00'},'改归因','',m) is not None
c=t.us_close_cst(d.datetime(2026,11,9))=='05:00' and t.us_close_cst(d.datetime(2026,7,9))=='04:00'
e=t.lowvol('meme豁免','crypto','X 24小时涨60%','币安合约成交0.5亿美元') is not None and t.lowvol('meme豁免','crypto','X上线币安','硬事件✓') is None
D=tempfile.mkdtemp(); json.dump({'fetched_at':'2026-11-07T10:09:45'},open(D+'/b0-latest.json','w'))
f=t.b0_stale('',d.datetime(2026,11,7,13,0),D) is not None and t.b0_stale('',d.datetime(2026,11,7,11,0),D) is None
print(a,b,c,e,f)")
n=$((n+1)); [ "$_q7" = "True True True True True" ] || { echo "❌ q1107: 得 $_q7"; fail=$((fail+1)); }
# line50-1106 → line60-1209 → line70-1216(60～70% 建的 8 道撤 4 道,SHELL/POWER/BARD/TAIKO):用户定 crypto 纯行情/meme 豁免①幅度线 30→50(11-06)→60(12-09,ZETA 12-08 涨54%/12-09 跌53% 都按 50% 线建)(默认值,不设 TS_CRYPTO_LINE)
_l50=$(cd "$D" && env -u TS_CRYPTO_LINE python3 -W ignore -c "
import importlib.util as u
def L(n,f):
    s=u.spec_from_file_location(n,f);m=u.module_from_spec(s);s.loader.exec_module(m);return m
t=L('t','topic.py');c=L('c','coverage.py');l=L('l','lint.py')
a=t.crypto_amp('纯行情-A定则','crypto','AIN 24小时跌35%，币安合约成交3亿美元','')
b=t.crypto_amp('纯行情-A定则','crypto','AIN 24小时跌71%，币安合约成交3亿美元','')
e=t.crypto_amp('纯行情-A定则','crypto','TAIKO 24小时涨63%，币安合约成交1.5亿美元','')
d=t.crypto_amp('有诱因-多源','crypto','X上线币安，24小时涨35%','')
print(bool(a), b is None, d is None, bool(e), t.CRYPTO_LINE, c.COIN_LINE, l.CRYPTO_LINE)")
n=$((n+1)); [ "$_l50" = "True True True True 70.0 70.0 70.0" ] || { echo "❌ line70-1216: 应为 True True True True 70.0 70.0 70.0,得 $_l50"; fail=$((fail+1)); }
# volamp1106:用户定豁免②(成交额>2亿)单独成立所需幅度 15→50;JCT -47% 成交4亿不再算豁免
_va=$(cd "$D" && env -u TS_VOL_AMP -u TS_CRYPTO_LINE python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
import sys;sys.path.insert(0,'.');import lint;lint.meme_scope=lambda *a,**k:True
r=lambda sym:(-47.3,4.0,'币安永续')
a=t.sicha_auto({'title':'JCT 24小时跌34%，币安合约成交3.7亿美元','keywords':'JCT'},'缺诱因-未达线','硬事件✗',reader=r)
print(a[0], t.VOL_EXEMPT_AMP)")
n=$((n+1)); [ "$_va" = "fill 70.0" ] || { echo "❌ volamp1106: 应为 fill 70.0(12-16 随纯行情线),得 $_va"; fail=$((fail+1)); }

# retro1105:主网上线/TGE 算硬事件不进机械撤;亚洲业绩题配收盘涨跌须写公告时间、晚于收盘拦
_r5=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
def L(n):
    s=u.spec_from_file_location(n,n+'.py');m=u.module_from_spec(s);s.loader.exec_module(m);return m
li,t=L('lint'),L('topic')
print(bool(li.hard_event('ELYSIUM主网11月9日上线，生态能否起势？')), bool(li.hard_event('硅谷大佬态度变了：AI发展还能只靠特朗普吗？')),
  bool(t.asia_earn_time('tradfi','索尼二季度利润增45%超预期，股价收涨7.1%','x',['6758.T'])),
  bool(t.asia_earn_time('tradfi','丰田上调全年利润预期，股价收涨17%','公告时间:13:30 JST,早于收盘',['7203.T'])),
  bool(t.asia_earn_time('tradfi','索尼二季度利润增45%超预期，股价收涨7.1%','公告时间:15:37 JST,晚于收盘',['6758.T'])),
  bool(t.asia_earn_time('tradfi','日本芯片股重挫，爱德万收跌15%','x',['6857.T'])), bool(t.asia_earn_time('tradfi','苹果财报超预期，AAPL收涨5%','x',['AAPL'])))")
n=$((n+1)); [ "$_r5" = "True False True False True False False" ] || { echo "❌ retro1105: 应为 True False True False True False False,得 $_r5"; fail=$((fail+1)); }

# tokexist1105:dex 判据——成交额单独成立;市值须配日成交≥1 万(BLAST polygon 死池 mcap 149 万/日成交 0.5 美元误判是代币)
_te=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','token_exist.py');t=u.module_from_spec(s);s.loader.exec_module(t)
print(t._dex_ok([{'chain':'polygon','vol24h':0.5,'mcap':1489939}])[0], t._dex_ok([{'chain':'bsc','vol24h':150000,'mcap':0}])[0],
      t._dex_ok([{'chain':'bsc','vol24h':20000,'mcap':3e6}])[0], t._dex_ok([{'chain':'bsc','vol24h':5000,'mcap':3e6}])[0], t._dex_ok([])[0])")
n=$((n+1)); [ "$_te" = "False True True False False" ] || { echo "❌ token_exist(tokexist1105): 应为 False True True False False,得 $_te"; fail=$((fail+1)); }
# spotclash1105:tradfi 建题关键词与现货代币同名改成拦,备注「同名代币已核」放行
_S=$(mktemp -d); : > "$_S/ta.tsv"; echo '[]' > "$_S/tb0.json"
_tps(){ CONSOLE_FAKE="$_S/c.json" ACTIONS="$_S/ta.tsv" SNAPSHOTS="$_S/ts.tsv" REJ="$_S/tr.tsv" REJ_OK="$_S/tok.tsv" UNLOGGED="$_S/tu.tsv" B0JSON="$_S/tb0.json" TOPIC_NO_DOWNSTREAM=1 python3 "$D/topic.py" "$@" >/dev/null 2>&1; echo $?; }
n=$((n+1)); [ "$(_tps create --domain tradfi --title '希捷财报超预期，STX收涨8.1%' --keywords 'STX,Seagate' --rc 有诱因-多源 --note '回归:同名代币应拦' --pct 'STX=108.1/100')" != "0" ] \
  && [ "$(_tps create --domain tradfi --title '希捷财报超预期，STX收涨8.1%' --keywords 'STX,Seagate' --rc 有诱因-多源 --note '回归:放行;同名代币已核:公司名在关键词' --pct 'STX=108.1/100')" = "0" ] \
  || { echo "❌ topic.py(spotclash1105): STX 同名代币应拦、备注核过放行"; fail=$((fail+1)); }
rm -rf "$_S"

# sicha1105:撤 meme 题四查前三格工具算,硬事件人判(11-05 用户定「交给工具」)
_sc=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
T=lambda ti:{'domain':'crypto','title':ti,'keywords':'AKE'}
R=lambda x,qv=None:(lambda sym:(x,qv,'注入'))
a=lambda r:r[0]
print(a(t.sicha_auto(T('AKE 24小时跌12%'),'缺价格腿','',R(-12))),
      a(t.sicha_auto(T('AKE 24小时跌12%'),'缺价格腿','硬事件✗',R(-12))),
      t.sicha_auto(T('AKE 24小时跌12%'),'缺价格腿','硬事件✗',R(-12))[1].startswith('四查:幅度✗ 成交额✗ 市值关口✗ 硬事件✗'),
      a(t.sicha_auto(T('AKE 24小时涨45%'),'缺价格腿','硬事件✗',R(45))),
      a(t.sicha_auto(T('AKE 24小时跌12%'),'缺价格腿','与3820重复',R(-12))),
      a(t.sicha_auto({'domain':'tradfi','title':'X跌12%','keywords':'X'},'缺价格腿','',R(-12))),
      a(t.sicha_auto(T('AKE 24小时跌16%，币安合约成交3亿美元'),'缺价格腿','硬事件✗',R(-16,3.2))),
      a(t.sicha_auto(T('AKE 24小时跌10%，币安合约成交3亿美元'),'缺价格腿','硬事件✗',R(-10,3.2))),
      a(t.sicha_auto(T('AKE 24小时跌12%'),'缺价格腿','硬事件✓',R(-12))),
      a(t.sicha_auto(T('AKE 24小时跌12%'),'缺价格腿','硬事件✗',lambda s:None)))")
n=$((n+1)); [ "$_sc" = "block fill True block skip skip fill fill block block" ] || { echo "❌ topic.py(sicha1105): 四查自动算应为 block fill True block skip skip fill fill block block(v3.7.38 成交额格只记录不放行,第7条由 block 改 fill),得 $_sc"; fail=$((fail+1)); }

# retro1104:跌幅收窄至X%算价格腿;--pct 标签去时段前缀再找;crypto 关键词首词是他币拦;拦截错类去题号/数字
_r4=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
def L(n):
    s=u.spec_from_file_location(n,n+'.py');m=u.module_from_spec(s);s.loader.exec_module(m);return m
li,pc,t,r=L('lint'),L('pct'),L('topic'),L('retro')
g=lambda x:[g for _,g,_,_ in li.lint_title(x,'tradfi')]
print('双要素-缺价格' in g('民主党横扫国会两院，纳指期货跌幅收窄至0.2%'), '双要素-缺价格' in g('民主党横扫国会两院，纳指期货'),
      [lv for lv,_ in pc.check('日股盘中重挫，日经225跌3.1%、铠侠跌13%',['盘中跌=61123.98/63081.86'])][0],
      [lv for lv,_ in pc.check('日股盘中重挫，日经225跌3.1%',['盘前涨=1/2'])][0],
      t.token_word_clash(['CLANKER','Clanker','Mask Network'],{'MASK','CLANKER'}), t.token_word_clash(['NEAR','NEAR Intents'],{'NEAR'}),
      r._kind('13827 10 分钟内有写操作被拦:x')==r._kind('13776 10 分钟内有写操作被拦:y'), r._kind('tradfi 单名涨跌 4.8% < 5%')==r._kind('tradfi 单名涨跌 3.2% < 5%'))")
n=$((n+1)); [ "$_r4" = "False True OK FAIL ['Mask Network'] [] True True" ] || { echo "❌ retro1104: 价格腿/标签前缀/他币关键词/错类归一应为 False True OK FAIL ['Mask Network'] [] True True,得 $_r4"; fail=$((fail+1)); }

# retro1103c:板块聚合题首句须是板块播报或价格句(3450 选举概率+太阳能股);纠错缺标题变更提示改用留档
_sl=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
print(bool(t.sector_lead('板块聚合','民主党胜选概率走高，太阳能股NXT收涨15%、RUN涨10%')), bool(t.sector_lead('板块聚合','太阳能股普涨，NXT收涨15%、RUN涨10%')),
      bool(t.sector_lead('板块聚合','比特币一度跌破8.05万美元，NEAR、ZEC跌超10%')), bool(t.sector_lead('板块聚合','费半八连跌创2008年来最长，累计收跌16%')),
      bool(t.sector_lead('有诱因-多源','民主党胜选概率走高，太阳能股NXT收涨15%')))")
n=$((n+1)); [ "$_sl" = "True False False False False" ] || { echo "❌ topic.py(retro1103c): 板块聚合首句事件句应拦、板块/价格/指数首句与非板块rc放行,得 $_sl"; fail=$((fail+1)); }
n=$((n+1)); grep -q '用 note <id> 留档' "$D/log-action.sh" || { echo "❌ log-action.sh(retro1103c): 纠错缺标题变更提示应指向 note 留档"; fail=$((fail+1)); }

# 12-22 Q34:close_too_early 影子期满按默认删除(14 天 4 次命中全是 12-07 台股定稿重试的误报)——锁定已删
n=$((n+1)); python3 - <<'EOF2' || { echo "❌ Q34: close_too_early 已删,topic/card 不得再引用"; fail=$((fail+1)); }
import importlib.util as u,os
d=os.path.expanduser('~/.trend-scout')
s=u.spec_from_file_location('t',d+'/topic.py');T=u.module_from_spec(s);s.loader.exec_module(T)
if os.path.exists(d+'/card.py'): s=u.spec_from_file_location('c',d+'/card.py');C=u.module_from_spec(s);s.loader.exec_module(C)
else: C=type('C',(),{'HIT_CHECKS':()})   # card.py 不进 Evose 包,沙箱里只核 topic
assert not hasattr(T,'close_too_early') and not hasattr(T,'CLOSE_MKT') and 'close_too_early' not in C.HIT_CHECKS
assert all(w[1]!='close_too_early' for w in T.WAIVERS) and hasattr(T,'close_quote_stale')
EOF2
# retro1222:反转错向撤题的盘中读数贴 2% 门槛(±0.5pp)须复测(10000004460 RIVN -2.29% 撤后回到 -1.48% 又恢复)
_rv=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
print(bool(t.reversal_near_line('反转错向','标题收涨10%,长桥 RIVN 13.543/13.86=-2.29% 方向相反且≥2%')),
      bool(t.reversal_near_line('反转错向','收涨10%,复测:-2.29%/-2.21%')),
      bool(t.reversal_near_line('反转错向','收涨10%,盘中-4.5%')),
      bool(t.reversal_near_line('缺价格腿','盘中-2.1%')))")
n=$((n+1)); [ "$_rv" = "True False False False" ] || { echo "❌ topic.py(retro1222): 反转错向贴线读数未复测应拦、复测/远离线/非反转rc放行,得 $_rv"; fail=$((fail+1)); }
n=$((n+1)); grep -q "('reversal_near_line'," "$D/topic.py" || { echo "❌ topic.py(retro1222): cmd_cull 未接 reversal_near_line"; fail=$((fail+1)); }
n=$((n+1)); grep -q '改数字-回落' "$D/log-action.sh" || { echo "❌ log-action.sh(retro1102b): 枚举缺 改数字-回落"; fail=$((fail+1)); }
# retro1202(用户 12-02 批):收盘后读到的延迟价不得写「收涨/收跌」——10000004165 沐曦 15:02 读到 14:47 时间戳的价
_cq=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,calendar;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
T=lambda *a:calendar.timegm(a)
ti='A股算力芯片股收涨，燧原科技涨20%、沐曦涨8.9%'
print(bool(t.close_quote_stale(ti,'长桥 688802.SH 时间戳 14:47',['688802.SH'],T(2026,12,2,7,2,0))),
      bool(t.close_quote_stale(ti,'长桥 688802.SH 15:02 读',['688802.SH'],T(2026,12,2,7,2,0))),
      bool(t.close_quote_stale(ti,'长桥 688802.SH 时间戳 15:00',['688802.SH'],T(2026,12,2,7,5,0))),
      bool(t.close_quote_stale(ti,'x',['688802.SH'],T(2026,12,2,9,40,0))),
      bool(t.close_quote_stale('蔚来公布三季报，09866.HK收跌8.5%','长桥 9866.HK 收盘 20.46(时间戳 16:08:09)',['09866.HK'],T(2026,12,2,9,15,0))),
      bool(t.close_quote_stale('蔚来公布三季报，09866.HK收跌8.5%','长桥 时间戳 15:52',['09866.HK'],T(2026,12,2,8,5,0))),
      bool(t.close_quote_stale(ti,'时间戳 14:47 非当日收盘',['688802.SH'],T(2026,12,2,7,2,0))),
      bool(t.close_quote_stale('苹果财报超预期，AAPL收涨3%','x',['AAPL'],T(2026,12,2,21,30,0))))")
n=$((n+1)); [ "$_cq" = "True True False False False True False False" ] || { echo "❌ topic.py(retro1202): 收盘后 90 分钟内写收涨须带不早于收盘的报价时间戳,得 $_cq"; fail=$((fail+1)); }
n=$((n+1)); grep -q "close_quote_stale(a.title" "$D/topic.py" && grep -q "close_quote_stale(new_title" "$D/topic.py" || { echo "❌ topic.py(retro1202): create/update 都要调 close_quote_stale"; fail=$((fail+1)); }
# retro1114b:b0-fetch 翻页上限由 21 页提到可配(默认60),存量全审 09-01 起 3184 条曾只拉到 2100
n=$((n+1)); grep -q "MAX_PAGES=int(os.environ.get('B0_MAX_PAGES','60'))" "$D/b0-fetch.py" && ! grep -q "pages>20" "$D/b0-fetch.py" || { echo "❌ b0-fetch(retro1114b): 翻页上限仍是 21 页"; fail=$((fail+1)); }
# 11-14 Q19 第一步:复审员手册与判据卡须带宏观资产例外与美股期货线(漏了复审员会误判)
_RA="$(dirname "$D")/skills/create-trending-topic/references"; [ -d "$_RA" ] || _RA="$HOME/Desktop/FollowDAO-Trend-Topics/skills/create-trending-topic/references"
# 12-01:cards.md 不进 Evose 包(判据卡本机试跑,card.py 也不进)——沙箱里没有 cards.md 只核 review-agent.md 那半
n=$((n+1)); grep -q 'TF_MACRO' "$_RA/review-agent.md" && grep -q 'ES/YM' "$_RA/review-agent.md" && { [ ! -f "$_RA/cards.md" ] || { grep -q '宏观资产不受这条个股门槛' "$_RA/cards.md" && grep -q '美股期货同现货线' "$_RA/cards.md"; }; } || { echo "❌ review-agent/cards(Q19-1114): 缺宏观资产例外或期货线"; fail=$((fail+1)); }
# retro1114c:稳定币撤题不走 meme 四查;有事件诱因后并列第二标的给 WARN
n=$((n+1)); python3 -c "
import sys,importlib.util as u;sys.path.insert(0,'$D')
s=u.spec_from_file_location('tp','$D/topic.py');tp=u.module_from_spec(s);s.loader.exec_module(tp)
assert tp.sicha_auto({'title':'RLUSD市值反超PYUSD，稳定币格局生变','keywords':'PYUSD,RLUSD'},'缺价格腿','x',reader=lambda s:None)==('skip',None)
import lint
w=lambda t:'并列暗示因果' in [x[1] for x in lint.lint_title(t,'tradfi')]
assert w('NBIS财报后续跌，收跌9.9%、CRWV跌6.1%') and w('美国调查超微电脑涉服务器走私，IONQ跌6.8%、SMCI跌3%')
assert not w('费半指数收跌3.4%，AMD跌8.8%、MRVL跌4.7%') and not w('光通信股大涨，COHR收涨17%、LITE涨11%')
" 2>/dev/null || { echo "❌ topic/lint(retro1114c): 稳定币四查豁免或并列暗示因果 WARN 失效"; fail=$((fail+1)); }
# retro1114d:route.sh 强撤边界与 gates:104「>50pp」对齐(正好 50 不算强撤)
n=$((n+1)); "$D/route.sh" 0 2 50 2>/dev/null | grep -q '强撤' && { echo "❌ route.sh(retro1114d): 偏差正好 50pp 不应判强撤"; fail=$((fail+1)); }
n=$((n+1)); "$D/route.sh" 0 2 51 2>/dev/null | grep -q '强撤' || { echo "❌ route.sh(retro1114d): 偏差 51pp 应判强撤"; fail=$((fail+1)); }
# retro1116:批量预检拦双引号内 $数字(eval 真写会吞字)
_DQ=$(mktemp); printf '%s\n' 'create --domain tradfi --title "X涨10%" --keywords "X" --rc 有诱因-多源 --note "营收到$109B"' > "$_DQ"
n=$((n+1)); "$D/topic.py" check "$_DQ" 2>&1 | grep -q '双引号里有' || { echo "❌ topic.py check(retro1116): 双引号内 \$数字 应被拦"; fail=$((fail+1)); }
rm -f "$_DQ"
# retro1116b:传了 --pct 却漏核标题里另一处「涨/跌X%」(11-16 3814 海力士 -7.89% 写成「跌8%」只核了 KOSPI)
n=$((n+1)); python3 -c "import sys;sys.path.insert(0,'$D');import topic as t
assert t.uncovered_move('英伟达财报前芯片股承压，KOSPI跌3.6%、海力士跌8%',['KOSPI=5100.5/5290.5'])
assert not t.uncovered_move('英伟达财报前韩股承压，KOSPI跌3.6%、海力士跌7.9%',['KOSPI=5100.5/5290.5,海力士=1120000/1216000'])
assert not t.uncovered_move('黄仁勋辞任，NVDA一度跌14%、收跌4.3%',['NVDA=1/1'])
assert not t.uncovered_move('F5新品发布，FFIV盘中涨3.2%',None)
assert not t.uncovered_move('A涨5%、B跌6%',['A=1.05/1'],old_title='A涨4%、B跌6%')
assert not t.uncovered_move('A涨5%、B跌6%',['A=1.05/1'],note='豁免涨跌幅核对:B为盘中极值')" 2>/dev/null || { echo "❌ topic.py(retro1116b): 漏核涨跌幅判定不对"; fail=$((fail+1)); }
# retro1117:note+纠错-自纠 且标题不动 → 自动转记留档(不再拦);update 不带标题变更仍拦
_T7=$(mktemp -d); printf '[]' > "$_T7/b0.json"
n=$((n+1)); ACTIONS="$_T7/a.tsv" SNAPSHOTS="$_T7/s.tsv" REJ="$_T7/r.tsv" B0JSON="$_T7/b0.json" "$D/log-action.sh" note 9901 纠错-自纠 "回归用例:撤因更正" >/dev/null 2>&1; { [ -s "$_T7/a.tsv" ] && cut -f4 "$_T7/a.tsv" | grep -qx '留档' && cut -f5 "$_T7/a.tsv" | grep -q '^自纠:' && [ ! -s "$_T7/r.tsv" ]; } || { echo "❌ log-action.sh(retro1117): note+纠错-自纠无标题变更应转记留档"; fail=$((fail+1)); }
n=$((n+1)); ACTIONS="$_T7/a2.tsv" SNAPSHOTS="$_T7/s.tsv" REJ="$_T7/r2.tsv" B0JSON="$_T7/b0.json" "$D/log-action.sh" update 9901 纠错-自纠 "回归用例" - >/dev/null 2>&1 && { echo "❌ log-action.sh(retro1117): update+纠错-自纠无标题变更仍应拦"; fail=$((fail+1)); }
rm -rf "$_T7"
# retro1117:「标题与币安现读差」工具拦截=真写前拦下行情漂移,归 🟢「行情漂移·当轮拦下」
n=$((n+1)); python3 - <<'PYEOF' || { echo "❌ retro.py(retro1117): 币安现读差拦截应归「行情漂移·当轮拦下」"; fail=$((fail+1)); }
import os,sys,tempfile; d=tempfile.mkdtemp()
open(d+'/err.tsv','w').write('1794880000000\ty1\t工具拦截·标题「…」与币安现读 N% 差 N 个百\t-\tt\t工具拦截\t2026-11-17\n1794880000001\ty2\t工具拦截·纠错缺标题变更\t-\tt\t工具拦截\t2026-11-17\n')
open(d+'/cov.tsv','w').write('')
os.environ['COVERAGE_LOG']=d+'/cov.tsv'; os.environ['ERRORS']=d+'/err.tsv'
import importlib.util; s=importlib.util.spec_from_file_location('retro',os.path.expanduser('~/.trend-scout/retro.py')); r=importlib.util.module_from_spec(s); s.loader.exec_module(r)
e=r.load_errors(); assert e['y1']['cls']=='行情漂移·当轮拦下' and e['y2']['cls']=='工具拦截·纠错缺标题变更', e
PYEOF
# retro1118a:Yahoo 亚洲指数前收——今天日线缺失时按日期取「今天之前最后一根」;官方前收等于更早某天收盘=旧值弃用(11-17 台股误读 -8.2%)
n=$((n+1)); python3 -c "import sys;sys.path.insert(0,'$D');import importlib.util as u;s=u.spec_from_file_location('p','$D/pct.py');p=u.module_from_spec(s);s.loader.exec_module(p)
b=[('2026-11-13',43675.1),('2026-11-16',41040.1),('2026-11-17',40092.1)]
d,v,w=p.prev_from_bars(b,'2026-11-18',43675.1); assert (d,v)==('2026-11-17',40092.1) and w and '旧值' in w,(d,v,w)
d,v,w=p.prev_from_bars(b,'2026-11-17',None); assert (d,v)==('2026-11-16',41040.1),(d,v)
d,v,w=p.prev_from_bars(b,'2026-11-18',40500.0); assert v==40500.0 and w and '不一致' in w and d!='2026-11-17' and '之后' in d,(d,v,w)" 2>/dev/null || { echo "❌ pct.py(retro1118a): 亚洲指数前收取法不对"; fail=$((fail+1)); }
# fix1223:台股/恒指 12-22 日线收盘为空+官方前收是旧值 → 不许拿 12-21 当前收(-3.6% 被算成 -5.7%);官方前收有效或没有缺天照常放行
n=$((n+1)); python3 -c "import sys;sys.path.insert(0,'$D');import importlib.util as u;s=u.spec_from_file_location('p','$D/pct.py');p=u.module_from_spec(s);s.loader.exec_module(p)
D=['2026-12-18','2026-12-21','2026-12-22','2026-12-23'];C=[38437.38,39520.69,None,37271.13]
def hit(c,off):
    b=[(d,x) for d,x in zip(D,c) if x is not None]; d0,v,w=p.prev_from_bars(b,D[-1],off)
    try: p.gap_check('^TWII',D,c,D[-1],d0,w,off)
    except SystemExit as e: return '2026-12-22' in str(e)
    return False
assert hit(C,38437.4) and hit(C,None)
assert not hit(C,38667.49) and not hit([38437.38,39520.69,38667.49,37271.13],38437.4)" 2>/dev/null || { echo "❌ pct.py(fix1223): 缺前一天收盘时不许拿更早一天当前收"; fail=$((fail+1)); }
# fix1224:coverage.py 日线缺前一天+官方前收是旧值 → 不给数并列入 NOPREV;官方前收有效/没缺天照常
n=$((n+1)); python3 -W ignore -c "import sys,calendar;sys.path.insert(0,'$D');import coverage as c
T=[calendar.timegm((2026,12,d,1,0,0)) for d in (18,21,22,23)]
def q(cl,off):
    c.NOPREV.clear()
    c._curl=lambda u:{'chart':{'result':[{'meta':{'chartPreviousClose':off,'gmtoffset':28800,'regularMarketTime':T[-1]+9000,'regularMarketPrice':37271.13},'timestamp':T,'indicators':{'quote':[{'close':cl}]}}]}}
    r=c.quote('^TWII'); return r and r[1],list(c.NOPREV)
C=[38437.38,39520.69,None,37271.13]
assert q(C,38437.4)==(None,['^TWII']) and q(C,None)==(None,['^TWII'])
assert q(C,38667.49)==(38667.49,[]) and q([38437.38,39520.69,38667.49,37271.13],38437.4)==(38667.49,[])" 2>/dev/null || { echo "❌ coverage.py(fix1224): 前收是旧值时不许拿来算"; fail=$((fail+1)); }
# fix1224:弃建备注的读价时间晚于写入时刻 → 拦;早于 → 放行
_FT=$(mktemp -d); _fc=$(python3 -c 'import time;print(time.mktime((2026,12,24,7,11,32,0,0,-1)))')
_fn(){ TOPIC_CLOCK=$_fc LA_CHECK=1 ACTIONS="$_FT/a" SNAPSHOTS="$_FT/s" REJ="$_FT/r" CHECK_HITS="$_FT/h" bash "$D/log-action.sh" note - 留档 "$1" >/dev/null 2>&1; echo $?; }
_f1=$(_fn '弃建|ZEC|币安ZECUSDT 07:35读数 -9.8%,未过10%线|2026-12-24'); _f2=$(_fn '弃建|ZEC|币安ZECUSDT 07:10读数 -9.8%,未过10%线|2026-12-24')
n=$((n+1)); [ "$_f1" != 0 ] && [ "$_f2" = 0 ] && grep -q '读价时间晚于现在' "$_FT/r" || { echo "❌ log-action.sh(fix1224): 弃建备注读价时间检查,得 $_f1/$_f2"; fail=$((fail+1)); }
rm -rf "$_FT"
# fix1224b:连续期货换月——日线前一根是旧合约,官方前收是现价那张合约 → 用官方前收;官方是旧值/没取到/没换月照常用日线
n=$((n+1)); python3 -W ignore -c "import sys,calendar;sys.path.insert(0,'$D');import coverage as c
T=[calendar.timegm((2026,12,d,5,0,0)) for d in (21,22,23,24)]
def q(sym,off):
    c._curl=lambda u:{'chart':{'result':[{'meta':{'chartPreviousClose':off,'gmtoffset':0,'regularMarketTime':T[-1]+9000,'regularMarketPrice':87.7},'timestamp':T,'indicators':{'quote':[{'close':[90.61,93.90,90.65,87.7]}]}}]}}
    return c.quote(sym)[1]
assert q('BZ=F',88.45)==88.45 and q('BZ=F',93.90)==90.65 and q('BZ=F',None)==90.65 and q('BZ=F',90.65)==90.65
assert q('NVDA',88.45)==90.65" 2>/dev/null || { echo "❌ coverage.py(fix1224b): 期货换月时前收要用同一合约"; fail=$((fail+1)); }
# fix1224b:okx.py movers 单列股票合约(±8% 起),山寨币不进;合约分类取不到要明说
_FT=$(mktemp -d); python3 -c "
import json,sys
t=lambda i,l:{'instId':i,'open24h':'100','last':str(l),'volCcy24h':'1000000','high24h':'1','low24h':'1'}
json.dump({'data':[t('GPRO-USDT-SWAP',144),t('NVDA-USDT-SWAP',104),t('MSTR-USDT-SWAP',91),t('INIT-USDT-SWAP',135)]},open(sys.argv[1]+'/t','w'))
json.dump({'data':[{'instId':i+'-USDT-SWAP','instCategory':k} for i,k in (('GPRO','3'),('NVDA','3'),('MSTR','3'),('INIT','1'))]},open(sys.argv[1]+'/i','w'))" "$_FT"
_s1=$(OKX_TICKERS_JSON="$_FT/t" OKX_INST_JSON="$_FT/i" "$D/okx.py" movers --top 1 2>&1 | sed -n '/股票合约/,$p'); _s2=$(OKX_TICKERS_JSON="$_FT/t" "$D/okx.py" movers --top 1 2>&1)
n=$((n+1)); echo "$_s1" | grep -q ':2 个' && echo "$_s1" | grep -q GPRO && echo "$_s1" | grep -q MSTR && ! echo "$_s1" | grep -qE 'INIT|NVDA' && echo "$_s2" | grep -q '没取到合约分类' || { echo "❌ okx.py(fix1224b): 股票合约没按个股线单列: $_s1"; fail=$((fail+1)); }
rm -rf "$_FT"
# retro1118b:near_line 不把「10%线/准入线」当读数(09:40 轮误拦 11 条),真实读数 +8.5% 仍拦
n=$((n+1)); python3 -c "import sys;sys.path.insert(0,'$D');import topic as t
assert t.near_line('缺诱因-未达线','tradfi','DELL +6.25%未过tradfi无诱因10%线') is None
assert t.near_line('缺诱因-未达线','tradfi','均未过10%准入线') is None
assert t.near_line('缺诱因-未达线','tradfi','实测 DELL +8.5%,未过线')" 2>/dev/null || { echo "❌ topic.py(retro1118b): 近线复测闸门槛写法/真实读数判定不对"; fail=$((fail+1)); }
# retro1118c:--pct「标签=bn」自动取币安合约 24h 现价/开盘(离线:假 _curl);冻结行情原样留着由 pct.check 拦
n=$((n+1)); python3 -c "import sys,time;sys.path.insert(0,'$D');import topic as t,pct
pct._curl=lambda u:{'lastPrice':'0.24','openPrice':'0.12','closeTime':int(time.time()*1000)}
assert t.expand_bn(['MMT 24小时=bn'])==['MMT 24小时=0.24/0.12']
assert t.expand_bn(['MMT 24小时=0.2/0.1'])==['MMT 24小时=0.2/0.1']
pct._curl=lambda u:{'lastPrice':'1','openPrice':'2','closeTime':1}
assert t.expand_bn(['EPIC 24小时=bn'])==['EPIC 24小时=bn']" 2>/dev/null || { echo "❌ topic.py(retro1118c): --pct =bn 自动取数不对"; fail=$((fail+1)); }
# retro1207:--pct「标签=yahoo:代码」按前一交易日收盘自动取数;官方前收是更早某天收盘(12-07 Metaplanet 160=12-03 收)时弃用,取 12-04 的 140
n=$((n+1)); python3 -c "import sys;sys.path.insert(0,'$D');import topic as t,pct
D3,D4,D7=1796342400-32400,1796428800-32400,1796688000-32400
def fake(u):
    if 'range=1d' in u: return {'chart':{'result':[{'meta':{'chartPreviousClose':160.0}}]}}
    return {'chart':{'result':[{'meta':{'gmtoffset':32400,'regularMarketTime':D7+3600,'regularMarketPrice':127.0},'timestamp':[D3,D4,D7],'indicators':{'quote':[{'close':[160.0,140.0,127.0]}]}}]}}
pct._curl=fake
assert t.expand_yahoo(['收跌=yahoo:3350.T'])==['收跌=127/140'], t.expand_yahoo(['收跌=yahoo:3350.T'])
assert t.expand_yahoo(['台股=1/2'])==['台股=1/2']
pct._curl=lambda u:(_ for _ in ()).throw(OSError())
assert t.expand_yahoo(['收跌=yahoo:X.T'])==['收跌=yahoo:X.T']" 2>/dev/null || { echo "❌ topic.py(retro1207): --pct =yahoo: 自动取数/旧前收弃用不对"; fail=$((fail+1)); }
# retro1118d:crypto 纯行情题关键词只留代币代码(14129「Momentum」把下游挂到 MASS)
n=$((n+1)); python3 -c "import sys;sys.path.insert(0,'$D');import topic as t
assert t.pure_kw_ticker_only('crypto','纯行情-A定则',['MMT','Momentum'])
assert t.pure_kw_ticker_only('crypto','纯行情-A定则',['PIPPIN','比特币']) is None
assert t.pure_kw_ticker_only('crypto','有诱因-多源',['Backpack','BP']) is None
assert t.pure_kw_ticker_only('tradfi','纯行情-A定则',['BTDR','Bitdeer']) is None
assert t.pure_kw_ticker_only('crypto','纯行情-A定则',['ZEC','Zcash'],'关键词已核:同名唯一') is None" 2>/dev/null || { echo "❌ topic.py(retro1118d): 纯行情币题关键词判定不对"; fail=$((fail+1)); }
# retro1113:伪诱因无撤因码,系统题「板块集体下挫」作诱因被迫借「缺诱因-未达线」(3778 复审挑战成立,撤因码重犯22次)
n=$((n+1)); grep -q '归因-伪诱因' "$D/log-action.sh" || { echo "❌ log-action.sh(retro1113): 撤因枚举缺 归因-伪诱因"; fail=$((fail+1)); }
n=$((n+1)); python3 -c "import sys;sys.path.insert(0,'$D');import importlib.util as u;s=u.spec_from_file_location('lp','$D/lark-push.py');m=u.module_from_spec(s);s.loader.exec_module(m);assert '归因-伪诱因' in m.enum_rcs() and '归因-伪诱因' in m.RC_HUMAN" 2>/dev/null || { echo "❌ lark-push.py(retro1113): 归因-伪诱因 未解析进枚举或缺人话映射"; fail=$((fail+1)); }

# v3.7.22 检查计数 + 减法候选(用户 11-03 定):拦截/豁免都要记得上检查名,retro 才能列退役候选
_K=$(mktemp -d); echo '[]' > "$_K/b0.json"
_tk(){ CONSOLE_FAKE="$_K/c.json" ACTIONS="$_K/a.tsv" SNAPSHOTS="$_K/s.tsv" REJ="$_K/r.tsv" REJ_OK="$_K/ok.tsv" UNLOGGED="$_K/u.tsv" B0JSON="$_K/b0.json" CHECK_HITS="$_K/h.tsv" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 python3 "$D/topic.py" "$@" >/dev/null 2>&1; echo $?; }
n=$((n+1)); [ "$(_tk create --domain crypto --title 'WAL 24小时涨48%，币安合约成交额7亿美元，现货与永续同步放量创三个月新高' --keywords 'WAL' --rc 纯行情-A定则 --note '回归:超长标题')" = "1" ] \
  && grep -qF $'\tlint:标题长度\t拦\tcreate\t' "$_K/h.tsv" || { echo "❌ topic.py(v3.7.22): 标题闸 FAIL 应记 check-hits「lint:标题长度 拦」: $(cat "$_K/h.tsv" 2>/dev/null)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_tk create --domain tradfi --title 'F5新品发布，FFIV盘中涨3.2%' --keywords 'FFIV' --rc 有诱因-多源 --note '低于5%仍建:回归')" = "0" ] \
  && grep -qF $'\ttradfi_floor\t豁免\tcreate\t10000090001\t' "$_K/h.tsv" || { echo "❌ topic.py(v3.7.22): 写入成功且备注用了「低于5%仍建」应记 tradfi_floor 豁免: $(cat "$_K/h.tsv" 2>/dev/null)"; fail=$((fail+1)); }
CHECK_HITS="$_K/h.tsv" ACTIONS="$_K/a.tsv" SNAPSHOTS="$_K/s.tsv" REJ="$_K/r.tsv" B0JSON="$_K/b0.json" "$D/log-action.sh" note 99990001 不存在的码 '回归' >/dev/null 2>&1
n=$((n+1)); grep -qF $'\tlog-action:rc非枚举\t拦\tnote\t99990001\t' "$_K/h.tsv" || { echo "❌ log-action.sh(v3.7.22): 拒写应同时记 check-hits「log-action:rc非枚举 拦」"; fail=$((fail+1)); }
n=$((n+1)); python3 - "$_K" <<'EOF' || { echo "❌ retro.py(v3.7.22): 减法候选四类判据不对(见上)"; fail=$((fail+1)); }
import os,sys,time,importlib.util
d=sys.argv[1]; now=time.time(); ms=lambda dd:int((now-dd*86400)*1000)
os.environ.update(CHECK_HITS=d+'/kh.tsv', GATE_USAGE=d+'/gu.tsv', GATES=d+'/nogates', USER_PINNED=d+'/nopin.tsv', CHECK_SINCE=d+'/since.tsv')
open(d+'/nopin.tsv','w').write('')   # 12-19 W51:prune 与影子同口径(亲定名单+各检查首次在册),夹具隔离真名单
open(d+'/since.tsv','w').write(''.join(f"{ms(40)}\t{c}\n" for c in ('lint:疑问句','price_only','tradfi_floor')))
open(d+'/kh.tsv','w').write(f"{ms(40)}\tprice_only\t拦\tcreate\t-\tx\n{ms(2)}\tprice_only\t拦\tcreate\t-\tx\n{ms(2)}\ttradfi_floor\t拦\tcreate\t-\tx\n"
                            + ''.join(f"{ms(1)}\ttradfi_floor\t豁免\tcreate\t1\tx\n" for _ in range(3)))
s=importlib.util.spec_from_file_location('retro',os.path.expanduser('~/.trend-scout/retro.py')); r=importlib.util.module_from_spec(s); s.loader.exec_module(r)
E=lambda c,dd,i:{'ts':ms(dd),'eid':f'{c}{i}','cls':c,'tid':'-','text':'','src':'','day':''}
errs={f'a{i}':E('工具拦截·标题闸FAIL(标题长度)',1,i) for i in range(5)}
errs.update({f'b{i}':E('工具拦截·涨跌幅不符',1,i) for i in range(5)})
errs.update({'c0':E('复审挑战·归因',0.5,0)})
fixes={'工具拦截·涨跌幅不符':[{'ts':ms(3),'layer':'脚本','desc':''}],'复审挑战·归因':[{'ts':ms(5-i),'layer':'脚本','desc':''} for i in range(3)]}
out='\n'.join(r.prune(errs=errs,fixes=fixes,now=now))
ok=[('① 零拦截检查' in out and 'lint:疑问句' in out.split('① 零拦截检查')[1].split('\n')[0] and 'price_only' not in out.split('① 零拦截检查')[1].split('\n')[0]),
    '② tradfi_floor:拦 1 次、靠豁免过 3 次' in out, '③ 工具拦截·标题闸FAIL(标题长度):近 30 天拦 5 次' in out,
    '工具拦截·涨跌幅不符' not in out, '④ 复审挑战·归因:修了 3 次' in out]
open(d+'/kh.tsv','w').write(f"{ms(2)}\tprice_only\t拦\tcreate\t-\tx\n")
out2='\n'.join(r.prune(errs={},fixes={},now=now))
ok+=['① 检查计数第 2 天' in out2 and '零拦截检查' not in out2, '本晚无达标候选' in out2]
if not all(ok): print(ok); print(out); print(out2); sys.exit(1)
EOF

# scope1103:scatter 概念零命中=指纹失效,须判失败(此前报 ✅,主流标的白名单指纹失效无人发现)
_SW=$(mktemp); python3 -c "
import json,sys;d=json.load(open('$D/scatter-watch.json'))
[c.update(fingerprint='NEVER_MATCHES_XYZ') for c in d['concepts'] if c['name']=='主流标的白名单'];json.dump(d,open(sys.argv[1],'w'),ensure_ascii=False)" "$_SW"
n=$((n+1)); SCATTER_WATCH="$_SW" python3 "$D/scatter.py" >/dev/null 2>&1 && { echo "❌ scatter.py(scope1103): 概念零命中(指纹失效)应退出 1"; fail=$((fail+1)); }
n=$((n+1)); python3 "$D/scatter.py" | grep -q '主流标的白名单: 1 处定义' || { echo "❌ scatter.py(scope1103): 白名单指纹应命中 majors.json 一处"; fail=$((fail+1)); }

# retro1103b:币安 TradFi 股票永续(MVLL)不进币侧对账
_cb=$(mktemp); printf '%s' '[{"symbol":"MVLLUSDT","priceChangePercent":"-30.4","quoteVolume":"126000000","closeTime":9999999999999},{"symbol":"AKEUSDT","priceChangePercent":"-36.5","quoteVolume":"170000000","closeTime":9999999999999}]' > "$_cb"
_bm=$(cd "$D" && COVERAGE_BN="$_cb" COVERAGE_BN_EQUITY=MVLLUSDT python3 -W ignore -c "import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c);print(','.join(x[0] for x in c.bn_movers()))")
n=$((n+1)); [ "$_bm" = "AKE" ] || { echo "❌ coverage(retro1103b): 股票永续 MVLL 应剔除、AKE 保留,得 $_bm"; fail=$((fail+1)); }
rm -f "$_cb"

# retro1107:①下游「$HUT」带美元号不算错标(Hut 8 股票永续=等效) ②撤题闸拦截进 actions-rejected ③>7 天老题按台账建题日找得到 ④宏观定价读数算价格腿 ⑤TG 0 条不许 ✅
_R7=$(mktemp -d)
n=$((n+1)); _d7=$(cd "$D" && python3 -c "
import downstream as d
t={'domain':'tradfi','keywords':'比特币矿企,CIFR,HUT','original_title':'比特币矿企股反弹，CIFR收涨18%、HUT涨15%'}
print(d.judge(t,{'asset_type':'tradfi','asset_types':['\$HUT','CIFR'],'content':''})[0][0], d.judge(t,{'asset_type':'tradfi','asset_types':['\$MASK'],'content':''})[0][0])")
[ "$_d7" = "OK 错标" ] || { echo "❌ retro1107①: \$HUT 应 OK、\$MASK 应错标,得 $_d7"; fail=$((fail+1)); }
python3 - "$_R7" <<'EOF'
import json,sys,time,datetime as D
d=sys.argv[1]; now=D.datetime.now()
f=lambda h:(now-D.timedelta(hours=h)).strftime('%Y-%m-%d %H:%M:%S')
json.dump({"next_crypto":90001,"next_tradfi":10000090003,"topics":[
 {"id":10000090001,"domain":"tradfi","title":"Expedia四季度指引偏弱，EXPE盘后跌8.2%","keywords":"EXPE","status":0,"created_at":f(48),"closed_ts":0},
 {"id":10000090002,"domain":"tradfi","title":"Expedia四季度指引偏弱，EXPE收跌14%","keywords":"EXPE","status":0,"created_at":f(24),"closed_ts":0},
 {"id":10000090009,"domain":"tradfi","title":"老题十天前","keywords":"OLD","status":0,"created_at":f(240),"closed_ts":0}]},open(d+'/c.json','w'),ensure_ascii=False)
open(d+'/ta.tsv','w').write(f"{int((time.time()-240*3600)*1000)}\tcreate\t10000090009\t有诱因-多源\tx\t-\n")
json.dump([],open(d+'/tb0.json','w'))
EOF
_t7(){ CONSOLE_FAKE="$_R7/c.json" ACTIONS="$_R7/ta.tsv" SNAPSHOTS="$_R7/ts.tsv" REJ="$_R7/tr.tsv" REJ_OK="$_R7/tok.tsv" UNLOGGED="$_R7/tu.tsv" B0JSON="$_R7/tb0.json" CHECK_HITS="$_R7/kh.tsv" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 python3 "$D/topic.py" "$@" >/dev/null 2>&1; echo $?; }
n=$((n+1)); [ "$(_t7 cull --id 10000090001 --rc 重复-同标的 --note '回归:与10000090002同EXPE重复')" = "1" ] && grep -q 'cull	10000090001' "$_R7/tr.tsv" \
  || { echo "❌ retro1107②: 跨交易日同向撤题应拦且进 actions-rejected: $(cat "$_R7/tr.tsv" 2>/dev/null | cut -c1-120)"; fail=$((fail+1)); }
n=$((n+1)); _o7=$(cd "$D" && CONSOLE_FAKE="$_R7/c.json" ACTIONS="$_R7/ta.tsv" B0JSON="$_R7/tb0.json" python3 -c "
import console;c=console.Console();t=c.get(10000090009);print(t and t['id'])")
[ "$_o7" = "10000090009" ] || { echo "❌ retro1107③: 10 天前的题按台账 create 行应找得到,得 $_o7"; fail=$((fail+1)); }
n=$((n+1)); _m7=$(cd "$D" && python3 -c "
import lint
f=lambda t:[x[1] for x in lint.lint_title(t,'tradfi')]
print('双要素-缺价格' not in f('10月非农新增16.5万远超预期，12月加息概率升至近八成'), '双要素-缺价格' not in f('10年期美债收益率升至4.8%'), '双要素-缺价格' in f('日本央行加息至1%，日元走强'))")
[ "$_m7" = "True True True" ] || { echo "❌ retro1107④: 宏观定价腿判定得 $_m7"; fail=$((fail+1)); }
_C7=$(mktemp); printf '# mode=刷新\nTG探针或兜底\tTODO\n' > "$_C7"
n=$((n+1)); { CHECKLIST="$_C7" "$D/checklist.sh" mark TG探针或兜底 "✅(0:全源 news 无 TG 条目)" >/dev/null 2>&1 && grep -q '✅(0' "$_C7"; } && { echo "❌ retro1107⑤: TG 0 条记 ✅ 应拒"; fail=$((fail+1)); }
n=$((n+1)); { CHECKLIST="$_C7" "$D/checklist.sh" mark TG探针或兜底 "⚠️(0:全源 news 无 TG 条目)" >/dev/null 2>&1 && grep -q '⚠️(0' "$_C7"; } || { echo "❌ retro1107⑤b: TG 0 条记 ⚠️ 应写进注入的清单(CHECKLIST)"; fail=$((fail+1)); }
rm -rf "$_R7" "$_C7"
_W7=$(mktemp -d); mkdir -p "$_W7/references"; : > "$_W7/references/gates.md"; : > "$_W7/references/review-agent.md"; : > "$_W7/references/x.md.bak-1"
printf '## ① 用户点名\n## ② 团队打回率\n## ③ 撤题\n## ④ 复审员挑战\n## ⑤ 返工率\n## 规则体积\n## 规则卫生\n## ① 过期\n## ② 矛盾\n## ③ 被实践推翻\n## ④ 冗余\n## 行数体检\n- 散点总数 0\n排序建议\n' > "$_W7/w.md"
n=$((n+1)); RULES_DIR="$_W7" ACTIONS=/dev/null "$D/weekly-verify.sh" "$_W7/w.md" >/dev/null 2>&1 && { echo "❌ retro1107⑦: 周报缺「通读完成:」行应拦"; fail=$((fail+1)); }
echo '> 通读完成: SKILL.md 98 行｜gates.md 458｜review-agent.md 60｜channels.json 167' >> "$_W7/w.md"
n=$((n+1)); RULES_DIR="$_W7" ACTIONS=/dev/null "$D/weekly-verify.sh" "$_W7/w.md" >/dev/null 2>&1 || { echo "❌ retro1107⑦b: 通读行列全(.bak 不算)应放行: $(RULES_DIR="$_W7" ACTIONS=/dev/null "$D/weekly-verify.sh" "$_W7/w.md" | head -3)"; fail=$((fail+1)); }
rm -rf "$_W7"
n=$((n+1)); python3 - <<'EOF' || { echo "❌ retro1107⑥: 漏建·当轮拦下(🟢)不应进减法④"; fail=$((fail+1)); }
import importlib.util as u,os,time
s=u.spec_from_file_location('retro',os.path.expanduser('~/.trend-scout/retro.py'));r=u.module_from_spec(s);s.loader.exec_module(r)
now=time.time()*1000;ms=lambda d:int(now-d*86400000)
E=lambda c,dd,i:{'ts':ms(dd),'eid':f'{c}{i}','cls':c,'tid':'-','text':'','src':'','day':''}
errs={f'a{i}':E('漏建·当轮拦下',0.5,i) for i in range(4)}; errs.update({f'b{i}':E('下游错标',0.5,i) for i in range(2)})
fx=lambda c:[{'ts':ms(5-i),'layer':'脚本','desc':''} for i in range(3)]
out='\n'.join(r.prune(errs=errs,fixes={'漏建·当轮拦下':fx(1),'下游错标':fx(2)},now=now/1000))   # prune 的 now 是秒(12-01)
assert '④ 漏建·当轮拦下' not in out and '④ 下游错标' in out, out
EOF

# megacap1109(用户 11-09 定):市值前10超大盘股有诱因门槛 3%,其余单名 5%(12-09 起非 bigcap 的为 8%,见 bigcap1209);名单读不到时全按 5%
_mc=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
f=lambda ti,k='':bool(t.tradfi_floor('tradfi',ti,'x',k))
print(f('黄仁勋承认婚外情、董事会启动独立调查，NVDA夜盘跌3.2%','NVDA,英伟达'), f('苹果下调指引，盘后跌2.6%','AAPL'), f('台积电10月营收创新高，TSM涨3.4%','TSM'),
      f('F5新品发布，FFIV盘中涨3.2%','FFIV'), f('Meta Platforms裁员，盘前跌4%','META'), f('AMD新品发布，盘中涨4.5%','AMD'))")
n=$((n+1)); [ "$_mc" = "False True False True False True" ] || { echo "❌ megacap1109: 超大盘≥3%放行/<3%拦、非超大盘<5%拦,得 $_mc"; fail=$((fail+1)); }
_mc2=$(cd "$D" && MEGACAP_JSON=/nonexistent python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
print(bool(t.tradfi_floor('tradfi','NVDA夜盘跌3.2%','x','NVDA')))")
n=$((n+1)); [ "$_mc2" = "True" ] || { echo "❌ megacap1109b: megacap.json 读不到时应回落 5% 线,得 $_mc2"; fail=$((fail+1)); }
# bigcap1209(用户 12-09 定 B,新思科技盘前涨5.9%「不知名、涨幅也不大」上榜):市值前10 3% / bigcap.json(≥2000亿美元)5% / 其余 8%
_bc=$(cd "$D" && env -u TS_TRADFI_OTHER python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
f=lambda ti,k='':bool(t.tradfi_floor('tradfi',ti,'x',k))
print(f('Q4营收与指引超预期，新思科技盘前涨5.9%','SNPS,新思科技'), f('Q4营收与指引超预期，新思科技盘前涨8.2%','SNPS'),
      f('伯恩斯坦下调美光评级，MU盘中跌7.5%','MU'), f('思科财报超预期涨5.5%','思科'), f('V字反弹，某公司涨6%','XYZ'), f('Visa财报超预期涨5.5%','V'),
      f('腾讯音乐涨6%','TME'), f('三星电子盘中跌5.2%','三星电子'), f('AMD新品发布，盘中涨4.5%','AMD'))")
n=$((n+1)); [ "$_bc" = "True False False False True False True False True" ] || { echo "❌ bigcap1209: 三档门槛/简称误中排除,得 $_bc"; fail=$((fail+1)); }
_bc2=$(cd "$D" && env -u TS_TRADFI_OTHER BIGCAP_JSON=/nonexistent python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
print(bool(t.tradfi_floor('tradfi','新思科技盘前涨5.9%','x','SNPS')), bool(t.tradfi_floor('tradfi','新思科技盘前涨4.9%','x','SNPS')))")
n=$((n+1)); [ "$_bc2" = "False True" ] || { echo "❌ bigcap1209b: bigcap.json 读不到时其余单名回落 5%,得 $_bc2"; fail=$((fail+1)); }

# major1109(用户 11-09 定):BTC/ETH 纯行情不走 50% 线——24h BTC±5%/ETH±7%,或关口+阶段新高低(备注须「阶段高低已核」);对账按同线与 60 天新高低
_mj=$(cd "$D" && env -u TS_CRYPTO_LINE python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
import lint
f=lambda ti,n='x',k='':t.crypto_amp('纯行情-A定则','crypto',ti,n,k) is None
print(f('BTC 24小时跌6%，币安合约成交90亿美元'), f('BTC 24小时跌3%','x'), f('ETH 24小时跌6%','x'), f('ETH 24小时跌7.5%','x'),
      f('BTC凌晨一度跌破7.4万，创8月下旬以来新低','阶段高低已核:币安日线'), f('BTC凌晨一度跌破7.4万，创8月下旬以来新低','x'),
      f('ONE 24小时涨37%','x'), f('ONE 24小时涨71%','x'),
      [g for _,g,_,_ in lint.lint_title('BTC凌晨一度跌破7.4万，创8月下旬以来新低','crypto') if g.startswith('双要素')],
      [g for _,g,_,_ in lint.lint_title('某项目注册用户突破100万','crypto') if g.startswith('双要素')])")
n=$((n+1)); [ "$_mj" = "True False False True True False False True ['双要素-关口价格腿'] ['双要素-缺价格']" ] || { echo "❌ major1109: 主流币线判定得 $_mj"; fail=$((fail+1)); }
_KL=$(mktemp); python3 - "$_KL" <<'EOF'
import json,sys
def k(n,lo_last):
    rows=[[1790000000000+i*86400000,'0','80000','76000','78000'] for i in range(n)]
    rows[-1][3]=str(lo_last); return rows
json.dump({'BTC':k(62,73333),'ETH':k(62,76500)},open(sys.argv[1],'w'))
EOF
_mm=$(cd "$D" && COVERAGE_KLINES="$_KL" python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
print([(a,b) for a,b,_,_ in c.major_milestones()])")
n=$((n+1)); [ "$_mm" = "[('BTC', '新低')]" ] || { echo "❌ major1109b: BTC 跌破 60 天低点应报新低、ETH 未破不报,得 $_mm"; fail=$((fail+1)); }
_cb7=$(mktemp); printf '%s' '[{"symbol":"BTCUSDT","priceChangePercent":"-5.6","quoteVolume":"9000000000","closeTime":9999999999999},{"symbol":"ETHUSDT","priceChangePercent":"-6.0","quoteVolume":"5000000000","closeTime":9999999999999}]' > "$_cb7"
_bm7=$(cd "$D" && COVERAGE_BN="$_cb7" COVERAGE_BN_EQUITY=X python3 -W ignore -c "import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c);print(','.join(x[0] for x in c.bn_movers()))")
n=$((n+1)); [ "$_bm7" = "BTC" ] || { echo "❌ major1109c: BTC -5.6% 应进对账、ETH -6% 未过 7% 不进,得 $_bm7"; fail=$((fail+1)); }
rm -f "$_KL" "$_cb7"
# macro1118(用户 11-18 点名:现货黄金失守 3800 创逾一年新低只跌 1.3%,无线触发而漏):大宗「破整数关口+创 60 天新低/新高」进对账
_MK=$(mktemp); python3 - "$_MK" <<'PYEOF'
import json,sys
def k(n,base_lo,base_hi,ref_close,last_lo,last_hi):
    r=[[1790000000000+i*86400000,'0',str(base_hi),str(base_lo),str((base_lo+base_hi)/2)] for i in range(n)]
    r[-3][4]=str(ref_close); r[-1][3]=str(last_lo); r[-1][2]=str(last_hi); return r
json.dump({'GC=F':k(63,3835,4200,3853,3793,3860),   # 破3800且低于60天最低3835 → 报新低
           'SI=F':k(63,46.0,52,47.2,45.8,47.5),     # 新低45.8但(45.8,47.2]无5的整数倍 → 不报
           'CL=F':k(63,79.0,95,81.0,79.5,82.0),     # 破80关口但未低于60天最低79 → 不报
           'BZ=F':k(63,80.0,99,98.0,97.0,100.5)},   # 站上100关口且创新高 → 报新高
          open(sys.argv[1],'w'))
PYEOF
_mc=$(cd "$D" && COVERAGE_MACRO_KLINES="$_MK" python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
print([(a,b,int(lv)) for a,b,lv,_,_ in c.macro_milestones()])")
n=$((n+1)); [ "$_mc" = "[('GC=F', '新低', 3800), ('BZ=F', '新高', 100)]" ] || { echo "❌ macro1118: 大宗破关口+60天新低/新高判定不对,得 $_mc"; fail=$((fail+1)); }
# retro1119:一次击穿两档(11-19 金价 3853→3694 同破 3800/3700)报最深一档 3700;站上同理报最高一档
python3 - "$_MK" <<'PYEOF'
import json,sys
def k(n,base_lo,base_hi,ref_close,last_lo,last_hi):
    r=[[1790000000000+i*86400000,'0',str(base_hi),str(base_lo),str((base_lo+base_hi)/2)] for i in range(n)]
    r[-3][4]=str(ref_close); r[-1][3]=str(last_lo); r[-1][2]=str(last_hi); return r
json.dump({'GC=F':k(63,3835,4200,3853,3694.5,3860),'SI=F':k(63,40,52,47.2,46.9,47.5),
           'CL=F':k(63,60,80,79.0,78.5,91.2),'BZ=F':k(63,80,99,98.0,97.0,98.5)},open(sys.argv[1],'w'))
PYEOF
_mc2=$(cd "$D" && COVERAGE_MACRO_KLINES="$_MK" python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
print([(a,b,int(lv)) for a,b,lv,_,_ in c.macro_milestones()])")
n=$((n+1)); [ "$_mc2" = "[('GC=F', '新低', 3700), ('CL=F', '新高', 90)]" ] || { echo "❌ retro1119: 一次击穿多档应报最深一档(金 3700、油 90),得 $_mc2"; fail=$((fail+1)); }
rm -f "$_MK"

# hot1111(用户 11-11 定「ZEC这种热点主流币大跌，可以留」):币安合约 24h 成交 ≥10 亿美元的加密币纯行情线 ±10%;非 COIN 永续(韩股/商品)不进币侧对账
_ht=$(cd "$D" && env -u TS_CRYPTO_LINE python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
f=lambda ti,n='x':t.crypto_amp('纯行情-A定则','crypto',ti,n) is None
print(f('ZEC 24小时跌14.8%','币安合约成交30亿美元,市值165亿美元'), f('ZEC 24小时跌14.8%','币安合约成交30亿美元'), f('ZEC 24小时跌8%','币安合约成交30亿美元,市值165亿美元'), f('XYZ 24小时跌15%','币安合约成交5亿美元,市值20亿美元'), f('INIT 24小时涨16%','币安合约成交15亿美元,市值0.5亿美元'))")
n=$((n+1)); [ "$_ht" = "True False False False False" ] || { echo "❌ hot1111a: 热点主流币线判定得 $_ht"; fail=$((fail+1)); }
_cbh=$(mktemp); printf '%s' '[{"symbol":"ZECUSDT","priceChangePercent":"-14.9","quoteVolume":"3000000000","closeTime":9999999999999},{"symbol":"SOLUSDT","priceChangePercent":"-9.0","quoteVolume":"1800000000","closeTime":9999999999999},{"symbol":"XYZUSDT","priceChangePercent":"-15.0","quoteVolume":"500000000","closeTime":9999999999999},{"symbol":"SKHYNIXUSDT","priceChangePercent":"12.0","quoteVolume":"1400000000","closeTime":9999999999999},{"symbol":"INITUSDT","priceChangePercent":"16.2","quoteVolume":"1500000000","closeTime":9999999999999}]' > "$_cbh"
_mch=$(mktemp); printf '%s' '{"ZEC":16500000000,"INIT":54000000}' > "$_mch"
_bmh=$(cd "$D" && COVERAGE_BN="$_cbh" COVERAGE_MCAP="$_mch" COVERAGE_BN_EQUITY=SKHYNIXUSDT python3 -W ignore -c "import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c);print(','.join(x[0] for x in c.bn_movers()), c.HOT_VOL, c.HOT_LINE, c.HOT_MCAP)")
n=$((n+1)); [ "$_bmh" = "ZEC 1000000000.0 10.0 1000000000.0" ] || { echo "❌ hot1111b: ZEC(成交30亿 -14.9% 市值165亿)应进对账,SOL(-9%)/XYZ(成交5亿)/SKHYNIX(非币)/INIT(市值0.5亿)不进,得 $_bmh"; fail=$((fail+1)); }
_bmu=$(cd "$D" && COVERAGE_BN="$_cbh" COVERAGE_BN_EQUITY=SKHYNIXUSDT python3 -W ignore -c "import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c);r=','.join(x[0] for x in c.bn_movers());print(r, any('市值取不到' in b for b in c.BLIND))")
n=$((n+1)); [ "$_bmu" = "ZEC,INIT True" ] || { echo "❌ hot1111c: 市值取不到时热点币应按过线报并记半盲,得 $_bmu"; fail=$((fail+1)); }
rm -f "$_cbh" "$_mch"

# retro1111:①亚洲指数弃建只认备注日期=今天(台股 11-10 弃建备注引了错读数 +7.6%,盖住 11-11 收涨 3.6%)②restore 可用「用户点名」
_r11=$(cd "$D" && COVERAGE_NOW_MS=1794379446000 python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
old='弃建|台股加权|Yahoo ^TWII 显示+7.6%系前收取错;按11-09收算今收=+2.5%,未过±3%线|2026-11-10'
new='弃建|台股加权|今收+3.3%,测试|2026-11-11'
print(c.covered('^TWII',{'台股'},[],[old],pct=3.6,line=3.0,idx=True)[0], c.covered('^TWII',{'台股'},[],[new],pct=3.6,line=3.0,idx=True)[0], c.covered('SPY',{'标普'},[],['弃建|SPY|盘中-2.5%|2026-11-10'],pct=-2.6,line=2.0,idx=True)[0])")
n=$((n+1)); [ "$_r11" = "None 弃建 弃建" ] || { echo "❌ retro1111①: 亚洲指数弃建应只认当天备注(美股不受影响),得 $_r11"; fail=$((fail+1)); }
_R11=$(mktemp -d)
ACTIONS="$_R11/a.tsv" SNAPSHOTS="$_R11/s.tsv" REJ="$_R11/r.tsv" bash "$D/log-action.sh" restore 99990001 用户点名 "测试:用户点名恢复,回归用例" >/dev/null 2>&1
n=$((n+1)); grep -q '用户点名' "$_R11/a.tsv" 2>/dev/null || { echo "❌ retro1111②: restore+用户点名 应放行"; fail=$((fail+1)); }
rm -rf "$_R11"

# weight1112(用户 11-12 批):①判档三修——DIA 词边界/点名公司认发行价与估值金额/加密域认美股代码 ②系统建美股题窗口短且属 A/B 档→机审⑤提示自建承接
_w12=$(cd "$D" && python3 -W ignore -c "
import sys;sys.path.insert(0,'.');import weight as W
c=lambda d,t,k='':W.classify(d,t,k)[0]
print(c('tradfi','MEDIA板块走强，PARA涨8%'),c('tradfi','印度Sensex收跌3%，INDIA ETF跌2.8%'),c('tradfi','董事会据报准备罢免黄仁勋，NVIDIA Corporation盘后跌7.3%','NVDA'),c('tradfi','美股三大指数收涨，SPY涨1.3%、QQQ涨2.3%'),c('crypto','MSCI将Strategy剔出指数，MSTR夜盘跌2.2%'),c('crypto','Coinbase永续新增GRAM、GRASS、QNT、ZRO','GRAM'),c('tradfi','FT称Anthropic拟上调发行价，估值或超1.5万亿美元'),c('tradfi','Anthropic发布新模型，估值传闻不改'))")
n=$((n+1)); [ "$_w12" = "B C A A B C A C" ] || { echo "❌ weight1112①: 判档得 $_w12"; fail=$((fail+1)); }
_s12=$(cd "$D" && python3 -W ignore -c "
import sys;sys.path.insert(0,'.');import lint
N=1794448000000
a=lint.short_window({'domain':'tradfi','created_at':'2026-11-12 08:02:36','closed_ts':1794441922537,'title':'董事会据报准备罢免黄仁勋，NVIDIA Corporation盘后跌7.3%','keywords':'NVDA'},N) or ''
b=lint.short_window({'domain':'tradfi','created_at':'2026-11-12 08:02:36','closed_ts':1794441922537,'title':'拟通过优质贷款融资，CoreWeave Inc.盘后跌6.8%','keywords':'CRWV'},N) or ''
d=lint.short_window({'domain':'tradfi','created_at':'2026-11-12 09:48:20','closed_ts':1794534500000,'title':'CoreWeave重燃AI交易，费半收涨5.7%'},N)
print('自建' in a, '不必承接' in b, d is None)")
n=$((n+1)); [ "$_s12" = "True True True" ] || { echo "❌ weight1112②: 窗口短提示得 $_s12"; fail=$((fail+1)); }

# retro1112(11-12 每晚复盘):①大宗/宏观资产不进 tradfi 单名 5% 门槛(金价两次靠例外放行) ②--pct 写成 bn:/yahoo: 时提示先跑 pct.py 拿数字
_r12=$(cd "$D" && python3 -W ignore -c "
import sys;sys.path.insert(0,'.');import topic,pct
a=topic.tradfi_floor('tradfi','美联储加息押注升温，COMEX金价跌2.8%失守3900美元','x')
b=topic.tradfi_floor('tradfi','订单不及预期，ABCD跌2.8%','x')
c=pct.check('JCT 24小时跌50%',['JCT=bn:JCTUSDT'])
print(a is None, b is not None, 'pct.py bn' in c[0][1])")
n=$((n+1)); [ "$_r12" = "True True True" ] || { echo "❌ retro1112: 大宗豁免/--pct 提示得 $_r12"; fail=$((fail+1)); }

# monday1109(用户 11-09 定):美股期货进指数对账线(ES 2%/NQ 2.5%/YM 2%);首扫通道含期货夜盘与周一前瞻
_fq=$(mktemp); printf '%s' '{"ES=F":[7200,7402,"FUTURE"],"NQ=F":[27000,27085,"FUTURE"]}' > "$_fq"
_fu=$(cd "$D" && COVERAGE_QUOTES="$_fq" python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
print(sorted(k for k in ('ES=F','NQ=F','YM=F') if k in c.IDX), c.IDX['ES=F'][0], c.IDX['NQ=F'][0])")
n=$((n+1)); [ "$_fu" = "['ES=F', 'NQ=F', 'YM=F'] 2.0 2.5" ] || { echo "❌ monday1109: 期货应进 IDX,得 $_fu"; fail=$((fail+1)); }
n=$((n+1)); python3 -c "
import json;d=json.load(open('$D/channels.json'));k={c['key']:c['mode'] for c in d['channels']}
assert k.get('美股期货+夜盘')=='首扫' and k.get('本周前瞻(周一)')=='首扫'" || { echo "❌ monday1109b: channels.json 缺首扫通道 美股期货+夜盘/本周前瞻(周一)"; fail=$((fail+1)); }
rm -f "$_fq"

# weight1109(用户 11-09 定 v3.7.30,当日 review 修订):四档全部非负(score≤0 会从榜上消失);A 美股宏观大事件/B 核心池·板块·宏观资产/C 主流币·亚股·其余美股/D 小币
_wc=$(cd "$D" && python3 -c "
import weight
for d,t,k,n in [('tradfi','美国10月CPI将于周二21:30公布，前值3.7%','美国CPI',''),('tradfi','AI监管担忧拖累美股，标普500收跌4.4%、道指跌3.4%','',''),
  ('tradfi','黄仁勋承认婚外情、董事会启动独立调查，NVDA夜盘跌3.2%','NVDA',''),('tradfi','Wayfair第三季度增长创疫情后最强，CPNG涨12%、W涨11%','零售,CPNG,W,AMZN',''),
  ('tradfi','电池股重挫，三星SDI收跌11.3%、LG新能源跌5.8%','三星SDI',''),('tradfi','Anthropic本周将启动IPO路演，拟下周上市','Anthropic',''),
  ('crypto','BTC凌晨一度跌破7.4万，创8月下旬以来新低','BTC',''),('crypto','JCT 24小时涨254%，币安合约成交19亿美元','JCT',''),
  ('crypto','FinCEN切断MEXC美国金融接入，指其涉160亿美元交易','MEXC',''),('crypto','纳斯达克批准INJ质押ETF上市，INJ报8.02美元','INJ',''),
  ('crypto','b14g称5至7天内启动偿还被盗CORE，CORE跌2.3%','CORE','')]:
    print(weight.classify(d,t,k,n)[0],end='')")
n=$((n+1)); [ "$_wc" = "AAABCACDCCD" ] || { echo "❌ weight1109: 判档应为 AAABCACDCCD(CPI/标普/NVDA→A,Wayfair 多股→B,三星→C,Anthropic IPO→A,BTC→C,JCT→D,FinCEN/ETF→C,被盗<1亿→D),得 $_wc"; fail=$((fail+1)); }
# review 修订用例:杂股归 C、政策次切面 B、主切面 A、建题备注带 .T 判亚股、核心池 B、宏观资产 B、央行决议 A、中国 CPI 不算美国宏观、英文逗号公司名、「每股2美元」不算宏观资产、前 20 币与头部机构 C、币安合约成交额与币安上线不算头部机构
_wc2=$(cd "$D" && python3 -c "
import weight
for d,t,k,n in [('tradfi','Black Rifle Coffee收跌23%','BRCC',''),('tradfi','民主党拿下国会，DJT收跌25%','DJT',''),
  ('tradfi','民主党横扫国会压低美元，金价重回4000美元、白银涨4.8%','黄金',''),('tradfi','激进基金Farallon入股，雅玛多收涨11.5%','雅玛多','Yahoo 9064.T 收盘'),
  ('tradfi','美国商业收入未达高预期，PLTR盘前跌8.1%','PLTR',''),('tradfi','金价创历史新高，报4200美元','黄金',''),
  ('tradfi','日本央行加息25基点，日经跌2%','日本央行',''),('tradfi','国家统计局公布10月CPI同比0.7%，沪深300跌1%','CPI',''),
  ('tradfi','InP激光器产能售罄且客户订单延至远期，Coherent, Inc.涨12%','COHR',''),('tradfi','LS Power据报提议每股2美元收购，EVGO收涨47%','EVGO',''),
  ('crypto','SOL 24小时涨55%，币安合约成交3亿美元','SOL',''),('crypto','参议员索要TETHER调查材料，合作期限至2027年1月4日','TETHER',''),
  ('crypto','币安Alpha上线XYZ，24小时涨80%','XYZ',''),('tradfi','特朗普将于周三公布对华关税新政','关税',''),
  ('tradfi','日本央行干预汇市，日元急涨2%','日元',''),('tradfi','欧元兑美元跌破1.05，创两年新低','欧元',''),('tradfi','韩国国会通过加密法案，KOSPI涨1%','KOSPI','')]:
    print(weight.classify(d,t,k,n)[0],end='')")
n=$((n+1)); [ "$_wc2" = "CBACBBACBCCCDAABC" ] || { echo "❌ weight1109e: review 修订判档应为 CBACBBACBCCCDAABC(末四条:无价格腿的政策预告→A、日本央行干预→A、汇率→B、韩国政策题→C),得 $_wc2"; fail=$((fail+1)); }
_wneg=$(cd "$D" && python3 -c "import weight;print(min(weight.tier_weight(x) for x in 'ABCD')>0)")
n=$((n+1)); [ "$_wneg" = "True" ] || { echo "❌ weight1109g: 四档权重必须全部>0(实测 score≤0 的题会从榜上消失)"; fail=$((fail+1)); }
_W9=$(mktemp -d); echo '[]' > "$_W9/tb0.json"
_tw9(){ CONSOLE_FAKE="$_W9/c.json" ACTIONS="$_W9/ta.tsv" SNAPSHOTS="$_W9/ts.tsv" REJ="$_W9/tr.tsv" REJ_OK="$_W9/tok.tsv" UNLOGGED="$_W9/tu.tsv" B0JSON="$_W9/tb0.json" WEIGHTS_TIER="$_W9/wt.tsv" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 python3 "$D/topic.py" "$@" >/dev/null 2>&1; echo $?; }
_wA=$(cd "$D" && python3 -c "import weight;print(format(weight.tier_weight('A'),'g'))")
n=$((n+1)); [ "$(_tw9 create --domain tradfi --title '美国10月CPI将于周二21:30公布，前值3.7%' --keywords '美国CPI,通胀' --rc 预告题 --note '回归:建题带权重')" = "0" ] \
  && python3 -c "import json,sys;t=json.load(open('$_W9/c.json'))['topics'][-1];sys.exit(0 if t.get('score_weight')==$_wA else 1)" && grep -q "权重:A+$_wA" "$_W9/ta.tsv" \
  && awk -F'\t' -v id="$(python3 -c "import json;print(json.load(open('$_W9/c.json'))['topics'][-1]['id'])")" '$2==id && $3=="A" && $4=="auto"' "$_W9/wt.tsv" | grep -q . \
  || { echo "❌ weight1109b: CPI 预告题建题应传 score_weight=A 档值、台账备注带「权重:A+$_wA」、weights-tier.tsv 记 auto 档"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_tw9 create --domain crypto --title 'JCT 24小时涨254%，币安合约成交19亿美元' --keywords 'JCT' --rc 纯行情-A定则 --note '回归:人工档非法字母' --tier E)" != "0" ] \
  || { echo "❌ weight1109c: --tier 非 A/B/C/D 应拒(12-19 起 --tier-why 可选)"; fail=$((fail+1)); }
_now9=$(python3 -c 'import time;print(int(time.time()*1000))')
cat > "$_W9/sb0.json" <<EOF9
{"fetched_at":"$(date '+%Y-%m-%dT%H:%M:%S')","topics":[
 {"id":1,"domain":"crypto","status":0,"title":"JCT 24小时涨254%","keywords":"JCT","score":250,"score_weight":1,"closed_ts":$((_now9+3600000))},
 {"id":2,"domain":"tradfi","status":0,"title":"SHOP收跌8.7%","keywords":"SHOP","score":700,"score_weight":200,"closed_ts":$((_now9-3600000))},
 {"id":3,"domain":"crypto","status":0,"title":"AKE 24小时涨89%","keywords":"AKE","score":100,"score_weight":1,"closed_ts":$((_now9+3600000))},
 {"id":4,"domain":"crypto","status":3,"title":"VLX资格查询开放","keywords":"VLX","score":1,"score_weight":1,"closed_ts":$((_now9+3600000))},
 {"id":5,"domain":"tradfi","status":0,"title":"存储芯片股普跌，KIOXIA收跌16%、SANKEN跌9%","keywords":"x","score":90,"score_weight":1,"closed_ts":$((_now9+3600000))}]}
EOF9
printf '%s\t3\tA\tmanual\t回归:大热点\n%s\t5\tC\tauto\t亚股(建题备注9064.T)\n' "$_now9" "$_now9" > "$_W9/wt.tsv"
_ws=$(cd "$D" && B0JSON="$_W9/sb0.json" WEIGHTS_TIER="$_W9/wt.tsv" python3 -c "
import importlib.util as u;s=u.spec_from_file_location('w','weight-sync.py');m=u.module_from_spec(s);s.loader.exec_module(m)
print(' '.join(f'{t[\"id\"]}:{tier}:{k}' for t,w,tier,_,k in m.plan(m._load_b0(refetch=False))))")
n=$((n+1)); [ "$_ws" = "1:D:now 3:A:manual 5:C:auto" ] || { echo "❌ weight1109d: 同步计划应为 只管在期上线题(过期/隐藏不管)、记过档的以记档为准(人工 A、建题时亚股 C)、没记过的现判,得 $_ws"; fail=$((fail+1)); }
rm -rf "$_W9"

# retro1109(11-09 复盘):②c 开盘后把盘前/夜盘口径换盘中/收盘不受 8h 射程闸拦;换成别的事件或超 24h 仍拦
_oc=$(cd "$D" && python3 -c "
import importlib.util as u,time;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
m=time.mktime(time.strptime('2026-11-09 23:00:00','%Y-%m-%d %H:%M:%S'))*1000
o={'id':1,'created_at':'2026-11-09 10:38:36','title':'黄仁勋承认婚外情、董事会启动独立调查，NVDA盘前跌4.5%'}
a=t.out_of_scope(o,'改口径-时段','',m,new_title='黄仁勋承认婚外情、董事会启动独立调查，NVDA盘中跌5%') is None
b=t.out_of_scope(o,'改归因','',m,new_title='英伟达发布新品，NVDA盘中跌5%') is not None
c=t.out_of_scope(dict(o,created_at='2026-11-08 10:38:36'),'改口径-时段','',m,new_title='黄仁勋…，NVDA盘中跌5%') is not None
d=t.out_of_scope(o,'改口径-时段','',m,new_title='黄仁勋…，NVDA夜盘跌5%') is not None
print(a,b,c,d)")
n=$((n+1)); [ "$_oc" = "True True True True" ] || { echo "❌ retro1109: ②c 盘前→盘中改口径应放行,改归因/超24h/仍是夜盘应拦,得 $_oc"; fail=$((fail+1)); }

# ── arch1110(11-10 架构 review,用户「做」):回归不污染查闸计数 / 下游错标误报 / 撞名表 / 批量预检 / 最接近撤因码 ──────────────
_A=$(mktemp -d)
# ① 标题里紧贴中文的代码要能抽出来(VRT涨9.6%);AI/ETF 这类缩写不当标的
printf '%s' '[{"title":"AI power stocks surge","asset_type":"tradfi","asset_types":["VRT"],"content":"x"},{"title":"AI sector up","asset_type":"tradfi","asset_types":["AI"],"content":"x"},{"title":"Crypto stocks fall","asset_type":"tradfi","asset_types":["ROBINHOOD"],"content":"x"}]' > "$_A/feed.json"
printf '%s' '[{"id":1,"domain":"tradfi","status":0,"title":"AI电力设备股大涨，BE收涨12%、VRT涨9.6%","title_en":"AI power stocks surge","keywords":"GE,Vertiv,电力设备"},{"id":2,"domain":"tradfi","status":0,"title":"AI板块走强，XYZ收涨12%","title_en":"AI sector up","keywords":"XYZ"},{"id":3,"domain":"tradfi","status":0,"title":"加密概念股收跌，HOOD跌10%","title_en":"Crypto stocks fall","keywords":"加密概念股"}]' > "$_A/tps.json"
_dsa(){ DOWNSTREAM_FEED="$_A/feed.json" DOWNSTREAM_TOPICS="$_A/tps.json" DOWNSTREAM_LOG="$_A/ds.log" DS_CLASH="$_A/clash.tsv" DS_NAMES="$_A/names.json" python3 "$D/downstream.py" "$@" 2>&1; }
echo '{}' > "$_A/names.json"
_d1=$(_dsa --ids 1,2,3)
n=$((n+1)); echo "$_d1" | grep -q '^✔ 1 ' || { echo "❌ arch1110[错标误报]: 标题明写 VRT(紧贴中文)、下游挂 VRT 应判 OK(10000003686 误报): $_d1"; fail=$((fail+1)); }
n=$((n+1)); echo "$_d1" | grep -q '2 .*错标: 下游挂到 AI' || { echo "❌ arch1110[缩写]: 标题里的 AI 不是标的,下游挂到 AI 仍应报错标"; fail=$((fail+1)); }
n=$((n+1)); echo "$_d1" | grep -q '3 .*错标: 下游挂到 ROBINHOOD' || { echo "❌ arch1110[等效]: 没登记等效时 ROBINHOOD 应报错标"; fail=$((fail+1)); }
_dsa equiv ROBINHOOD HOOD "回归:代币化股票等效" >/dev/null
n=$((n+1)); _dsa --ids 3 | grep -q '^✔ 3 ' || { echo "❌ arch1110[等效]: 登记 ROBINHOOD=HOOD 后应判 OK"; fail=$((fail+1)); }
# ② 撞名表:错标时自动定位触发词(整词 Lab→LAB、前缀 FERG→FER);建题前关键词命中拦、只在标题里出现不拦、撞名已核放行、题本身说的就是该符号不拦
printf '%s' '[{"title":"Rocket Lab Q3 loss","asset_type":"tradfi","asset_types":["LAB"],"content":"x"},{"title":"Ferguson beats","asset_type":"tradfi","asset_types":["FER"],"content":"x"}]' > "$_A/feed.json"
printf '%s' '[{"id":11,"domain":"tradfi","status":0,"title":"Rocket Lab三季度亏损超预期，RKLB夜盘跌7%","title_en":"Rocket Lab Q3 loss","keywords":"RKLB,Rocket Lab"},{"id":12,"domain":"tradfi","status":0,"title":"弗格森三季报强劲，FERG收涨11%","title_en":"Ferguson beats","keywords":"FERG,弗格森"}]' > "$_A/tps.json"
_dsa --ids 11,12 >/dev/null
n=$((n+1)); { grep -q $'\tLAB\tLAB\t整词' "$_A/clash.tsv" && grep -q $'\tFERG\tFER\t前缀' "$_A/clash.tsv"; } || { echo "❌ arch1110[撞名表]: 错标后应自动登记 LAB→LAB(整词)、FERG→FER(前缀): $(cat "$_A/clash.tsv" 2>/dev/null)"; fail=$((fail+1)); }
_dc=$(cd "$D" && DS_CLASH="$_A/clash.tsv" python3 -c "
import importlib.util as u;s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
T='Rocket Lab三季度亏损超预期，RKLB夜盘跌7%'
print(t.ds_clash(T,['RKLB','Rocket Lab']) is not None, t.ds_clash(T,['RKLB','火箭实验室']) is None,
      t.ds_clash(T,['RKLB','Rocket Lab'],'撞名已核:回归') is None, t.ds_clash('LAB 24小时涨60%',['LAB']) is None,
      t.ds_clash('弗格森三季报强劲',['FERG','弗格森']) is not None)" 2>/dev/null | tail -1)
n=$((n+1)); [ "$_dc" = "True True True True True" ] || { echo "❌ arch1110[撞名表]: 关键词命中应拦/仅标题不拦/撞名已核放行/本题即该符号不拦/前缀词应拦,得 $_dc"; fail=$((fail+1)); }
# retro1130:撞名表中文触发词按子串比(11-30「比特币矿企」把 10000004110 下游挂到 BTC,登记后 clash_hits 仍返回空)
printf '1796051000000\t比特币矿企\tBTC\t手工\t10000004110\t\n' > "$_A/clash_zh.tsv"
_dz=$(cd "$D" && DS_CLASH="$_A/clash_zh.tsv" python3 -c "
import downstream as d
a=d.clash_hits('比特币矿企股盘中走强，BTDR涨15%',['BTDR','IREN']); b=d.clash_hits('矿企算力股盘中走强',['BTDR','比特币矿企']); c=d.clash_hits('矿企算力股盘中走强',['BTDR']); e=d.clash_hits('比特币矿企股走强',['BTC'])
print([x[2] for x in a]==['标题'], [x[2] for x in b]==['关键词'], c==[], e==[])" 2>/dev/null | tail -1)
n=$((n+1)); [ "$_dz" = "True True True True" ] || { echo "❌ retro1130[撞名表中文]: 中文触发词应按子串命中标题/关键词、未出现不命中、本题即该符号不算,得 $_dz"; fail=$((fail+1)); }
# retro1130:错标修法按触发词位置逐题给(标题里的中文词/关键词/定位不到三种),且不再说「或清 tags」二选一
_DH="$(mktemp -d)"; echo '{}' > "$_DH/names.json"
printf '1796051000000\t比特币矿企\tBTC\t手工\t10000004110\t\n' > "$_DH/clash.tsv"
printf '%s' '[{"title":"Bitcoin mining stocks rallied, BTDR up 15%","asset_type":"tradfi","asset_types":["BTC"],"content":"x"},{"title":"Rocket Lab Q3 loss","asset_type":"tradfi","asset_types":["LAB"],"content":"x"},{"title":"Quiet topic","asset_type":"tradfi","asset_types":["NTRN"],"content":"x"}]' > "$_DH/feed.json"
printf '%s' '[{"id":21,"domain":"tradfi","status":0,"title":"比特币矿企股盘中走强，BTDR涨15%","title_en":"Bitcoin mining stocks rallied, BTDR up 15%","keywords":"BTDR,IREN"},{"id":22,"domain":"tradfi","status":0,"title":"Rocket Lab三季度亏损超预期，RKLB夜盘跌7%","title_en":"Rocket Lab Q3 loss","keywords":"RKLB,Rocket Lab"},{"id":23,"domain":"tradfi","status":0,"title":"某公司公告","title_en":"Quiet topic","keywords":"XYZ"}]' > "$_DH/tps.json"
_dho=$(DOWNSTREAM_FEED="$_DH/feed.json" DOWNSTREAM_TOPICS="$_DH/tps.json" DOWNSTREAM_LOG="$_DH/ds.log" DS_CLASH="$_DH/clash.tsv" DS_NAMES="$_DH/names.json" python3 "$D/downstream.py" --ids 21,22,23 2>&1)
n=$((n+1)); { echo "$_dho" | grep -q '修法 21: .*标题里的「比特币矿企」' && echo "$_dho" | grep -q '修法 22: 关键词里的「Rocket Lab」' && echo "$_dho" | grep -q '修法 23: 没定位到' && echo "$_dho" | grep -q '只清 tags 不够' && ! echo "$_dho" | grep -q '宁空不错标'; } || { echo "❌ retro1130[错标修法]: 应逐题按位置给修法(标题中文词/关键词/定位不到)且不再提「或清 tags」二选一,得: $(echo "$_dho" | grep -E '修法|错标' | head -6)"; fail=$((fail+1)); }
# retro1130:盲审分歧接进复盘——先分出抽样口径(非我撤/撤后题面被改写/撤因要背景但没附),其余按撤因码记「盲审·多撤·<码>」
_RB="$(mktemp -d)"; mkdir -p "$_RB/b"
printf '%s\n' $'1795000000000\tcull\t901\t缺诱因-未达线\t『题A涨6%』判据=未达线\t' $'1795000000001\tcull\t903\t归因-借源造因\t『旧题面』判据=借源\t' $'1795000000002\tcull\t905\t事实错误-数字\t『题E跌88%』判据=数字\t' $'1795000000003\tcull\t906\t事实错误-数字\t『题F跌9%』判据=数字\t' > "$_RB/a.tsv"
printf '%s\n' $'1795100000000\t2026-W99\t901\t你=留\t生产=撤\ttradfi\t题A涨6%\tA' $'1795100000000\t2026-W99\t902\t你=留\t生产=撤\ttradfi\t非我撤题\tB' $'1795100000000\t2026-W99\t903\t你=留\t生产=撤\ttradfi\t新题面\tC' $'1795100000000\t2026-W99\t904\t你=撤\t生产=留\tcrypto\t留着的题\tD' $'1795100000000\t2026-W99\t905\t你=留\t生产=撤\ttradfi\t题E跌88%\tE' $'1795100000000\t2026-W99\t906\t你=留\t生产=撤\ttradfi\t题F跌9%\tF' > "$_RB/bd.tsv"
printf '%s' '{"week":"2026-W99","items":[{"n":1,"id":"901","title":"题A涨6%","context":""},{"n":2,"id":"902","title":"非我撤题","context":""},{"n":3,"id":"903","title":"新题面","context":""},{"n":4,"id":"904","title":"留着的题","context":""},{"n":5,"id":"905","title":"题E跌88%","context":""},{"n":6,"id":"906","title":"题F跌9%","context":"附:撤时实测数字与标题不符"}]}' > "$_RB/b/2026-W99.json"
_rbo=$(cd "$D" && ACTIONS="$_RB/a.tsv" BLIND_DISAGREE="$_RB/bd.tsv" BLIND_DIR="$_RB/b" python3 -c 'import retro; print(";".join(f"{e[3]}={e[2]}" for e in sorted(retro.blind_errors(), key=lambda e: e[3])))' 2>&1)
n=$((n+1)); [ "$_rbo" = "901=盲审·多撤·缺诱因-未达线;902=盲审·抽样口径;903=盲审·抽样口径;904=盲审·少撤;905=盲审·抽样口径;906=盲审·多撤·事实错误-数字" ] || { echo "❌ retro1130[盲审接入]: 分类不对,得 $_rbo"; fail=$((fail+1)); }
# retro1130:工具拦截类登记「预期」(或旧写法「不加层…」)后记 🟢 不计重犯、不进今天注意;非工具拦截类不认预期
printf '%s\n' $'1796000000000\t工具拦截·标题闸FAIL(标题长度)\t预期\t写前当轮拦下并给出删几字' $'1796000000000\t工具拦截·涨跌幅不符\t用例\t不加层:行情漂移' $'1796000000000\t复审挑战·归因\t用例\t不加层:误写' > "$_RB/f.tsv"
printf '%s\n' $'1797000000000\te1\t工具拦截·标题闸FAIL(标题长度)\t1\tx\t工具拦截\t2026-12-25' $'1797000000001\te2\t工具拦截·涨跌幅不符\t2\tx\t工具拦截\t2026-12-25' $'1797000000002\te3\t复审挑战·归因\t3\tx\t复审员\t2026-12-25' > "$_RB/e.tsv"
_rdo=$(cd "$D" && ACTIONS=/dev/null REJ=/dev/null UNLOGGED=/dev/null DOWNSTREAM_LOG=/dev/null COVERAGE_LOG=/dev/null BLIND_DISAGREE=/dev/null ERRORS="$_RB/e.tsv" FIXES="$_RB/f.tsv" RETRO_DIR="$_RB/rd" python3 retro.py day 2026-12-25 2>&1)
_rdn=$(echo "$_rdo" | awk '/^## 今天注意/{f=1;next} /^## /{f=0} f')
n=$((n+1)); { echo "$_rdo" | grep -q '工具拦截·标题闸FAIL(标题长度) ×1  🟢 预期拦截' && echo "$_rdo" | grep -q '工具拦截·涨跌幅不符 ×1  🟢 预期拦截' && echo "$_rdo" | grep -q '复审挑战·归因 ×1  🔴' && echo "$_rdn" | grep -q '复审挑战·归因' && ! echo "$_rdn" | grep -q '工具拦截'; } || { echo "❌ retro1130[预期拦截]: 工具拦截类判预期应记 🟢 且不进今天注意,复审挑战不认预期,得: $(echo "$_rdo" | grep -E '^## ' | head -5)"; fail=$((fail+1)); }
(cd "$D" && FIXES="$_RB/f2.tsv" python3 retro.py fix 复审挑战·归因 预期 "x" >/dev/null 2>&1); _rfx=$?
n=$((n+1)); { [ "$_rfx" -ne 0 ] && [ ! -s "$_RB/f2.tsv" ]; } || { echo "❌ retro1130[预期拦截]: 非工具拦截类登记「预期」应被拒,退出码 $_rfx"; fail=$((fail+1)); }
# retro1130:周报 ⑨ 用的 week() 也不把当轮拦下类算修后又犯(原来报「漏建·当轮拦下×371」)
printf '%s\n' $'1796000000000\t漏建·当轮拦下\t脚本\t对账' >> "$_RB/f.tsv"; printf '%s\n' $'1797000000003\te4\t漏建·当轮拦下\tX\tx\t漏建对账\t2026-12-25' >> "$_RB/e.tsv"
_rwk=$(cd "$D" && RETRO_COLLECT=0 ERRORS="$_RB/e.tsv" FIXES="$_RB/f.tsv" python3 -c 'import retro; n,c,rows=retro.week(3650); print(",".join(sorted(r[0] for r in rows if r[2]>0 and r[3]!="预期")))' 2>&1)
n=$((n+1)); [ "$_rwk" = "复审挑战·归因" ] || { echo "❌ retro1130[周报⑨]: 修后又犯只应剩 复审挑战·归因,得 $_rwk"; fail=$((fail+1)); }
rm -rf "$_RB"
# 12-01 学习回路第 6 条:复审挑战按复审输出里的依据标签分错类(备注里抄了标签优先),取不到才退回备注正则
_RT6="$(mktemp -d)"; mkdir -p "$_RT6/reports"
printf '901|处置有误|[闸2] 伪诱因\n902|处置OK|x\n' > "$_RT6/reports/review-1795000000000.md"
printf '%s\n' $'1795000001000\tnote\t901\t复审员挑战\t成立:伪诱因,已撤\t' $'1795000002000\tnote\t903\t复审员挑战\t成立:[撤因码] 应记缺价格腿\t' $'1795000003000\tnote\t904\t复审员挑战\t成立:时段写成收盘\t' > "$_RT6/a.tsv"
_rt6=$(cd "$D" && ACTIONS="$_RT6/a.tsv" REJ=/dev/null UNLOGGED=/dev/null DOWNSTREAM_LOG=/dev/null COVERAGE_LOG=/dev/null BLIND_DISAGREE=/dev/null REPORTS_DIR="$_RT6/reports" python3 -c 'import retro; print(";".join(f"{e[3]}={e[2]}" for e in sorted(retro.gather(), key=lambda e: e[3])))' 2>&1)
n=$((n+1)); [ "$_rt6" = "901=复审挑战·闸2双要素;903=复审挑战·撤因码;904=复审挑战·时效口径" ] || { echo "❌ retro(学习回路6): 复审挑战应按依据标签分错类,得 $_rt6"; fail=$((fail+1)); }
rm -rf "$_RT6"
# 12-01 学习回路第 2 条:影子退役——影子期内的检查命中只提示不拦(fatal 照拦);零拦截满 30 天自动进影子期;满 14 天 0 命中开问默认删除
_SH="$(mktemp -d)"
printf '1795000000000\t影子\tkw_count\tx\n' > "$_SH/s.tsv"
_sh1=$(cd "$D" && SHADOW_RETIRE="$_SH/s.tsv" CHECK_HITS="$_SH/h.tsv" REJ="$_SH/r.tsv" python3 -c '
import topic
topic.block("关键词超 4 个", "create", "-", "x", check="kw_count")
print("继续往下走")
try:
    topic.block("别的检查", "create", "-", "x", check="other_chk")
except SystemExit as e:
    print("拦下", e.code)
' 2>&1)
n=$((n+1)); { echo "$_sh1" | grep -q '影子退役中的检查命中' && echo "$_sh1" | grep -q '继续往下走' && echo "$_sh1" | grep -q '拦下 1' && grep -q $'\tkw_count\t影子\t' "$_SH/h.tsv"; } || { echo "❌ topic.block(学习回路2): 影子期检查应只提示并记「影子」命中、其它检查照拦,得: $_sh1"; fail=$((fail+1)); }
_old=$(( $(date +%s) - 40*86400 ))000; _now2=$(date +%s)000
printf '%s\tlint:疑问句\t拦\tcreate\t-\tx\n' "$_old" > "$_SH/h2.tsv"; printf '%s\tkw_count\t拦\tcreate\t-\tx\n' "$_now2" >> "$_SH/h2.tsv"
: > "$_SH/s2.tsv"
for _c in kw_count "lint:疑问句" zero_chk pin_chk; do printf '%s\t%s\n' "$_old" "$_c"; done > "$_SH/since.tsv"   # 周报W50:零拦截按各检查首次在册日算,旧用例的检查都设为 40 天前在册
: > "$_SH/nopin.tsv"
_sh2=$(cd "$D" && USER_PINNED="$_SH/nopin.tsv" CHECK_SINCE="$_SH/since.tsv" CHECK_HITS="$_SH/h2.tsv" SHADOW_RETIRE="$_SH/s2.tsv" ASKS="$_SH/asks.tsv" python3 -c '
import retro
retro.check_inventory = lambda: {"kw_count", "lint:疑问句", "zero_chk"}
print("\n".join(retro.shadow_cycle()))' 2>&1)
n=$((n+1)); { echo "$_sh2" | grep -q '新进影子期 2 个:lint:疑问句、zero_chk' && grep -q $'\t影子\tzero_chk\t' "$_SH/s2.tsv" && ! grep -q 'kw_count' "$_SH/s2.tsv"; } || { echo "❌ retro.shadow_cycle(学习回路2): 近 30 天零拦截的应自动进影子期、有拦截的不进,得: $_sh2"; fail=$((fail+1)); }
printf '%s\t影子\tzero_chk\tx\n' "$(( $(date +%s) - 15*86400 ))000" > "$_SH/s3.tsv"
_sh3=$(cd "$D" && CHECK_SINCE="$_SH/since.tsv" CHECK_HITS="$_SH/h2.tsv" SHADOW_RETIRE="$_SH/s3.tsv" ASKS="$_SH/asks.tsv" ASK_NO_SEND=1 python3 -c '
import retro
retro.check_inventory = lambda: {"kw_count", "zero_chk"}
print("\n".join(retro.shadow_cycle()))' 2>&1)
n=$((n+1)); { echo "$_sh3" | grep -q 'zero_chk:影子期满 0 命中 → 已开「要你定」Q' && grep -q $'\t待删问\tzero_chk\tQ' "$_SH/s3.tsv" && grep -q '删除检查 zero_chk' "$_SH/asks.tsv"; } || { echo "❌ retro.shadow_cycle(学习回路2): 影子期满 0 命中应开问默认删除并记「待删问」,得: $_sh3"; fail=$((fail+1)); }
# pinned1205(12-05 用户「按你的建议」):用户亲定门槛零拦截也不进影子;已在影子的自动恢复
printf 'pin_chk\t用户定\n' > "$_SH/pin.tsv"; printf '%s\t影子\tpin_chk\tx\n' "$_now2" > "$_SH/s4.tsv"
_sh4=$(cd "$D" && CHECK_SINCE="$_SH/since.tsv" CHECK_HITS="$_SH/h2.tsv" SHADOW_RETIRE="$_SH/s4.tsv" USER_PINNED="$_SH/pin.tsv" ASKS="$_SH/asks.tsv" python3 -c '
import retro
retro.check_inventory = lambda: {"kw_count", "zero_chk", "pin_chk"}
print("\n".join(retro.shadow_cycle()))' 2>&1)
n=$((n+1)); { echo "$_sh4" | grep -q '用户亲定门槛恢复拦截 1 个:pin_chk' && echo "$_sh4" | grep -q '新进影子期 1 个:zero_chk' && [ "$(tail -1 "$_SH/s4.tsv" | cut -f2,3)" != "$(printf '影子\tpin_chk')" ] && grep -q $'\t恢复\tpin_chk\t' "$_SH/s4.tsv"; } || { echo "❌ pinned1205: 用户亲定门槛应恢复且不再进影子,得: $_sh4"; fail=$((fail+1)); }
# 周报W50(12-12):新上线的检查不能因「计数日志最早一行满 30 天」就进影子——macro_expect 12-10 上线、12-11 进了影子
: > "$_SH/s5.tsv"; printf '%s\tkw_count\n%s\tnew_chk\n' "$_old" "$_now2" > "$_SH/since5.tsv"
_sh5=$(cd "$D" && CHECK_SINCE="$_SH/since5.tsv" CHECK_HITS="$_SH/h2.tsv" SHADOW_RETIRE="$_SH/s5.tsv" ASKS="$_SH/asks.tsv" python3 -c '
import retro
retro.check_inventory = lambda: {"kw_count", "new_chk", "unreg_chk"}
print(retro.zero_hit_checks())' 2>&1)
n=$((n+1)); { [ "$_sh5" = "[]" ] && grep -q $'\tunreg_chk$' "$_SH/since5.tsv"; } || { echo "❌ retro(W50): 刚上线/未登记的检查不应判零拦截满30天,未登记的应自动登记,得: $_sh5"; fail=$((fail+1)); }
rm -rf "$_SH"
# 12-01 起 eval-build.py 不进 Evose 包(本机题库回放):沙箱里没有这个脚本就整段跳过、不计数
if [ -f "$D/eval-build.py" ]; then
# 12-01 学习回路第 1、3 条:盲审题库 eval-build.py——盲审答案配题面(带背景)、复审推翻的处置(恢复→留/我建被挑战后撤→撤);记分解析;判据卡默认静默
_EB="$(mktemp -d)"; mkdir -p "$_EB/blind" "$_EB/base"; touch "$_EB/base/run.py" "$_EB/base/grade.py" "$_EB/base/prompt.md"
printf '%s' '{"week":"2026-W90","items":[{"n":1,"id":"801","domain":"crypto","title":"甲涨60%","keywords":"AAA","created_at":"2026-11-01 10:00:00","prod":"留","context":""},{"n":2,"id":"802","domain":"crypto","title":"乙上线","keywords":"BBB","created_at":"2026-11-01 11:00:00","prod":"撤","context":"附:同期已有同标的同切面的题,本条与之重复"},{"n":3,"id":"803","domain":"crypto","title":"丙","keywords":"CCC","created_at":"2026-11-01 12:00:00","prod":"留","context":""}]}' > "$_EB/blind/2026-W90.json"
printf '%s\n' $'1795000000000\t2026-W90\t801\t留\t留\t1' $'1795000000000\t2026-W90\t802\t撤\t撤\t1' > "$_EB/ba.tsv"
printf '%s\n' $'1794000000000\tcull\t802\t灌水-产品公告\t『乙上线』x\t' $'1794000001000\tcull\t805\t归因-借源造因\t『恢复的题』x\t' $'1794000002000\trestore\t805\t复审员挑战\t成立,恢复\t' $'1794000003000\tcreate\t10000000806\t有诱因-多源\tx\t-→我建的题' $'1794000004000\tnote\t10000000806\t复审员挑战\t成立:[闸1] 借源\t' $'1794000005000\tcull\t10000000806\t归因-借源造因\t『我建的题』x\t' > "$_EB/a.tsv"
_ebo=$(cd "$D" && EVAL_DIR="$_EB/ev" EVAL_BASE="$_EB/base" BLIND_DIR="$_EB/blind" BLIND_AUDIT="$_EB/ba.tsv" ACTIONS="$_EB/a.tsv" SNAPSHOTS=/dev/null python3 eval-build.py 2>&1)
_ebc=$(python3 -c "
import json,sys; c={x['prompt_id']:x for x in json.load(open('$_EB/ev/cases_all.json'))}; s=json.load(open('$_EB/ev/split.json'))
print(sorted(c)==['10000000806','801','802','805'], c['802']['title'].endswith('本条与之重复）'), c['802']['group']=='撤·灌水', c['805']['label']=='留' and c['805']['gold'] is False, c['10000000806']['label']=='撤', s['train_ids']==[] and len(s['test_ids'])==4)" 2>&1)
n=$((n+1)); { echo "$_ebo" | grep -q '盲审题库:4 题(复审撤 1,复审留 1,盲审撤 1,盲审留 1)' && echo "$_ebo" | grep -q 'approve-harness' && [ "$_ebc" = "True True True True True True" ] && [ -L "$_EB/ev/run.py" ]; } || { echo "❌ eval-build(学习回路1/3): 出题/标签/软链/批准提示不对: $_ebo | $_ebc"; fail=$((fail+1)); }
printf '%s\n' '切分=test（4 题）' 'baseline  n=4   /4 撤召回 50.0%  留一致 100.0%  均衡 75.0% [50.0%,100.0%]  撤因同类 0%' > "$_EB/g.txt"
_ebr=$(cd "$D" && EVAL_SCORES="$_EB/sc.tsv" python3 eval-build.py record 盲审 baseline "$_EB/g.txt" 2>&1)
n=$((n+1)); { echo "$_ebr" | grep -q '均衡 75.0%' && grep -q $'\t盲审\tbaseline\t4\t4\t50.0\t100.0\t75.0$' "$_EB/sc.tsv"; } || { echo "❌ eval-build record(学习回路1): 分数行解析不对: $_ebr"; fail=$((fail+1)); }
_cq=$(cd "$D" && CARD_USAGE="$_EB/cu.tsv" CARD_SEEN="$_EB/cs.json" CARDS="$G/references/cards.md" env -u CARD_QUIET -u CARD_PRINT python3 -c 'import card; card.emit(["时效"], trigger="t")' 2>&1)
n=$((n+1)); { [ -z "$_cq" ] && grep -q $'\t时效\tt\t静默\t' "$_EB/cu.tsv"; } || { echo "❌ card(学习回路3): 默认应不打印、记「静默」,得: $_cq"; fail=$((fail+1)); }
rm -rf "$_EB"
fi
# 12-01 起 digest.py 不进 Evose 包(影子试跑中):沙箱里没有这个脚本就整段跳过、不计数
if [ -f "$D/digest.py" ]; then
# 11-30 review 第 4 项 digest.py:新闻一条一行(开头 80 字+正文另提代码、去重、按时窗)、价格缺项标出、影子对照四分类
_DG="$(mktemp -d)"; _NOW=1796100000000
python3 - "$_DG" "$_NOW" <<'DGEOF'
import json, sys
d, now = sys.argv[1], int(sys.argv[2])
body = 'Bitcoin ETF outflows hit record as BTC slides below 60k amid weak demand from US funds today. Later ETH and SOL also fell; analysts cite MSTR selling.'
lst = 'Market wrap: tokenized stocks and majors moved in a narrow range across venues this afternoon. Movers: AAA BBB CCC DDD EEE FFF GGG; also 某某科技 unveiled a chip.'
dump = {'ts': now - 600000, 'range': '6h', 'errors': {}, 'pulls': {
  'media': [{'ts': now - 3600000, 'src': 'media:article', 'name': 'coindesk.com', 'text': body},
            {'ts': now - 3000000, 'src': 'media:article', 'name': 'wrap.io', 'text': lst}],
  'telegram': [{'ts': now - 7200000, 'src': 'telegram:social', 'name': 'chan', 'text': body + ' (repost)'}],
  'twitter': [{'ts': now - 36000000, 'src': 'twitter:social', 'name': 'old', 'text': 'stale tweet about OLDCOIN'}]}}
json.dump(dump, open(f'{d}/dump.json', 'w'))
coins = ['BTC', 'ETH', 'SOL', 'BNB', 'XRP', 'DOGE', 'ADA', 'AVAX', 'LINK', 'XAUT', 'PAXG']   # 故意缺 HYPE
json.dump([{'symbol': c + 'USDT', 'lastPrice': '100.50', 'priceChangePercent': '-1.5', 'quoteVolume': '250000000', 'closeTime': now} for c in coins], open(f'{d}/bn.json', 'w'))
json.dump({s: [84.0, 83.0, 'FUTURE'] for s in ['CL=F', 'BZ=F', 'GC=F', 'DX-Y.NYB', '^VIX', 'SPY', 'QQQ', 'DIA']}, open(f'{d}/q.json', 'w'))
json.dump([{'id': i, 'status': 0, 'created_at': '2026-12-01 10:00:00', 'keywords': k} for i, k in
           [(101, 'SOL'), (103, 'GGG'), (104, '某某科技'), (105, 'QQQQ')]], open(f'{d}/b0.json', 'w'))
open(f'{d}/a.tsv', 'w').write(''.join(f'{now - 600000 + i}\tcreate\t{i}\t纯行情-A定则\tx\t-\n' for i in (101, 103, 104, 105)))
open(f'{d}/cov.tsv', 'w').write(f'{now - 900000}\t股\tGGG\t12.0\t有题\n')
DGEOF
_dga=$(cd "$D" && DIGEST_DUMP="$_DG/dump.json" DIGEST_NO_QUERY=1 DIGEST_BN_JSON="$_DG/bn.json" COVERAGE_QUOTES="$_DG/q.json" B0JSON="$_DG/b0.json" DIGEST_DIR="$_DG/out" DIGEST_NOW_MS=$_NOW python3 digest.py all --mode 刷新 2>&1); _dgrc=$?
n=$((n+1)); { [ "$_dgrc" -eq 2 ] && echo "$_dga" | grep -q 'Bitcoin ETF outflows.*｜正文另提 ETH SOL MSTR$' && [ "$(echo "$_dga" | grep -c 'Bitcoin ETF outflows')" = 1 ] && ! echo "$_dga" | grep -q 'OLDCOIN' && echo "$_dga" | grep -q '｜正文另提 AAA BBB CCC DDD EEE FFF$' && echo "$_dga" | grep -q '^HYPE  取数失败' && echo "$_dga" | grep -q 'DIGEST: 新闻=2条 价格=18/19 缺=HYPE'; } || { echo "❌ digest[摘要]: 去重/时窗/正文另提代码/价格缺项/退出码不对(rc=$_dgrc): $(echo "$_dga" | grep -E '正文另提|取数失败|DIGEST' | head -4)"; fail=$((fail+1)); }
_dgc=$(cd "$D" && ACTIONS="$_DG/a.tsv" B0JSON="$_DG/b0.json" COVERAGE_LOG="$_DG/cov.tsv" EVENTS=/dev/null DIGEST_DIR="$_DG/out" DIGEST_TRIAL="$_DG/t.tsv" DIGEST_NOW_MS=$_NOW python3 digest.py check $((_NOW - 1800000)) 2>&1); _dgcrc=$?
n=$((n+1)); { [ "$_dgcrc" -eq 1 ] && echo "$_dgc" | grep -q 'DIGEST-CHECK: 新建/恢复=4 摘要可见=1 别的通道=1 新闻外=1 漏=1 价格=缺' && echo "$_dgc" | grep -q '103 只在正文·漏建对账' && echo "$_dgc" | grep -q '104 漏' && [ -s "$_DG/t.tsv" ]; } || { echo "❌ digest[影子对照]: 四分类/退出码/试跑记录不对(rc=$_dgcrc): $(echo "$_dgc" | tail -3)"; fail=$((fail+1)); }
# 12-01 摘要试跑第 2 轮漏 KOSPI 收盘快讯:存档 media 路是热门榜;latest_media 按时间补最新快讯,与存档去重、表头打实际覆盖时段
python3 - "$_DG" "$_NOW" <<'DGEOF'
import json, sys
d, now = sys.argv[1], int(sys.argv[2])
json.dump([{'ts': now - 540000, 'src': 'media:latest', 'name': 'theblockbeats.info', 'text': '韩国KOSPI指数收涨1.2%,盘中一度涨近3.3% SK海力士收涨'},
           {'ts': now - 3600000, 'src': 'media:latest', 'name': 'coindesk.com', 'text': 'Bitcoin ETF outflows hit record as BTC slides below 60k amid weak demand from US funds today. dup'}],
          open(f'{d}/lm.json', 'w'), ensure_ascii=False)
DGEOF
_dgm=$(cd "$D" && DIGEST_DUMP="$_DG/dump.json" DIGEST_MEDIA_JSON="$_DG/lm.json" DIGEST_NO_QUERY=1 DIGEST_BN_JSON="$_DG/bn.json" COVERAGE_QUOTES="$_DG/q.json" B0JSON="$_DG/b0.json" DIGEST_DIR="$_DG/out2" DIGEST_NOW_MS=$_NOW python3 digest.py news --hours 4 2>&1)
n=$((n+1)); { echo "$_dgm" | grep -q '\[媒·theblockbeats.info\] 韩国KOSPI指数收涨1.2%' && [ "$(echo "$_dgm" | grep -c 'Bitcoin ETF outflows')" = 1 ] && echo "$_dgm" | grep -q '最新快讯 2;最新快讯覆盖 .*→.*(接口一次上限 50 条'; } || { echo "❌ digest[最新快讯]: 按时间补的快讯没进摘要/没去重/没打覆盖时段: $(echo "$_dgm" | head -3)"; fail=$((fail+1)); }
rm -rf "$_DG"
fi
echo '[]' > "$_A/tb0.json"
_tpa(){ CONSOLE_FAKE="$_A/c.json" ACTIONS="$_A/ta.tsv" SNAPSHOTS="$_A/ts.tsv" REJ="$_A/tr.tsv" REJ_OK="$_A/tok.tsv" UNLOGGED="$_A/tu.tsv" B0JSON="$_A/tb0.json" CHECK_HITS="$_A/kh.tsv" DS_CLASH="$_A/clash.tsv" TS_NO_B0CHECK=1 TOPIC_NO_DOWNSTREAM=1 python3 "$D/topic.py" "$@" 2>&1; }
_tpa create --domain tradfi --title 'Neutron首飞推迟至2027年，RKLB收跌7.8%' --keywords 'RKLB,Rocket Lab' --rc 有诱因-多源 --note '回归:撞名表应在写看板前拦' --pct 'RKLB=59.18/64.22' >/dev/null
n=$((n+1)); { [ ! -s "$_A/ta.tsv" ] && [ ! -s "$_A/c.json" ] && grep -q $'\tds_clash\t拦' "$_A/kh.tsv"; } || { echo "❌ arch1110[撞名表]: 关键词含 Rocket Lab(曾挂到 LAB)建题应被拦,看板与台账不动"; fail=$((fail+1)); }
# ③ 误报更正:登记后该题此前的错标行不计入资格线与每晚复盘;更正之后又错标照算
_n1=$(python3 -c 'import time;print(int(time.time()*1000))')
printf '%s\t\t9001\t错标\tx\n%s\t\t9001\t误报更正\t回归\n%s\t\t9002\t错标\ty\n' "$((_n1-3000))" "$((_n1-2000))" "$((_n1-1000))" > "$_A/d.tsv"
_qf=$(BLIND_AUDIT=/dev/null DOWNSTREAM_LOG="$_A/d.tsv" UNLOGGED=/dev/null CHECKLOG=/dev/null CHECKLIST_CUR=/dev/null LARK_LOG=/dev/null ACTIONS=/dev/null python3 -c "import sys;sys.path.insert(0,'$D');import qualify;r=qualify.check(int(sys.argv[1])-3600000,int(sys.argv[1])+1);print([x[2] for x in r if x[0]=='下游错标'][0])" "$_n1" 2>/dev/null)
n=$((n+1)); echo "$_qf" | grep -q '^1 题(9002)' || { echo "❌ arch1110[误报更正]: 资格线应只剩 9002 一题,得 $_qf"; fail=$((fail+1)); }
_rf=$(cd "$D" && ACTIONS=/dev/null REJ=/dev/null UNLOGGED=/dev/null DOWNSTREAM_LOG="$_A/d.tsv" COVERAGE_LOG=/dev/null python3 -c 'import retro; print(",".join(e[3] for e in retro.gather() if e[2]=="下游错标"))' 2>/dev/null)
n=$((n+1)); [ "$_rf" = "9002" ] || { echo "❌ arch1110[误报更正]: 每晚复盘的下游错标应只剩 9002,得 $_rf"; fail=$((fail+1)); }
# ④ 批量预检:一条命令的多处拦截一次列全;不写看板、不落账、不进拒写留痕;检查计数带「预检:」
rm -f "$_A/kh.tsv" "$_A/tr.tsv"; : > "$_A/empty.tsv"
cat > "$_A/plan.txt" <<'PLANEOF'
# 注释行跳过
create --domain tradfi --title 'Neutron首飞推迟至2027年并且之后再度延期到更晚的时间，RKLB收跌7.9%' --keywords 'RKLB,火箭实验室' --rc 有诱因-多源 --note '回归:批量预检两处都该列出' --pct 'RKLB=59.18/64.22'
topic.py create --domain tradfi --title 'Neutron首飞推迟至2027年，RKLB收跌7.8%' --keywords 'RKLB,火箭实验室' --rc 有诱因-多源 --note '回归:批量预检这条应通过' --pct 'RKLB=59.18/64.22'
PLANEOF
_ck=$(DS_CLASH="$_A/empty.tsv" _tpa check "$_A/plan.txt"); _ckrc=$?
n=$((n+1)); { echo "$_ck" | grep -q '标题闸FAIL' && echo "$_ck" | grep -q '涨跌幅不符' && echo "$_ck" | grep -q '^✔ #2 ' && echo "$_ck" | grep -q 'CHECK: 条数=2 通过=1 被拦=1'; } \
  || { echo "❌ arch1110[批量预检]: 第 1 条应同时列出标题闸与涨跌幅两处、第 2 条通过: $_ck"; fail=$((fail+1)); }
n=$((n+1)); { [ ! -s "$_A/ta.tsv" ] && [ ! -s "$_A/c.json" ] && [ ! -s "$_A/tr.tsv" ] && grep -q $'\t预检:create\t' "$_A/kh.tsv"; } \
  || { echo "❌ arch1110[批量预检]: 预检不得写看板/台账/拒写留痕,检查计数应带「预检:」"; fail=$((fail+1)); }
# ⑤ 撤因码写错时给最接近的合法码
echo '[{"id":9811,"domain":"tradfi","title":"X收跌7.9%","keywords":"X","status":0,"closed_ts":9999999999999}]' > "$_A/b0.json"
_nr=$(ACTIONS="$_A/la.tsv" SNAPSHOTS="$_A/ls.tsv" REJ="$_A/lr.tsv" REJ_OK="$_A/lok.tsv" UNLOGGED="$_A/lu.tsv" B0JSON="$_A/b0.json" "$D/log-action.sh" cull 9811 双要素-缺价格 "回归:撤因码写错应给最接近的" 2>&1)
n=$((n+1)); echo "$_nr" | grep -q '最接近的合法码: .*缺价格腿' || { echo "❌ arch1110[最接近码]: 「双要素-缺价格」应提示 缺价格腿"; fail=$((fail+1)); }
rm -rf "$_A"
# ⑥ 守卫:整套回归跑完,生产 gate-usage.tsv 不得多出回归自己的查询(回归固定会搜一次「价格」)
n=$((n+1)); _GU1=$(grep -c $'\tgrep\t价格$' "$_GU_PROD" 2>/dev/null); [ "${_GU1:-0}" = "$_GUG0" ] || { echo "❌ arch1110[查闸计数]: 回归往生产 gate-usage.tsv 写了查询(退役判据会失真)——GATE_USAGE 必须指向临时文件"; fail=$((fail+1)); }

# ── mirror1110(11-10 用户「先做3、4」):脚本/用例/配置镜像进规则仓库 repo-sync.py ──────────────
#   沙箱里没有这个脚本(只在本机用),不存在就整段跳过、不计数。
if [ -f "$D/repo-sync.py" ]; then
_M=$(mktemp -d); mkdir -p "$_M/ts/tests/sub" "$_M/ts/__pycache__"
echo 'print(1)' > "$_M/ts/a.py"; echo 'echo hi' > "$_M/ts/b.sh"; ln -s a.py "$_M/ts/a_link.py"
echo '{}' > "$_M/ts/majors.json"; echo '{"chat":"x"}' > "$_M/ts/lark.json"; echo 'x' > "$_M/ts/run-auto.sh"
echo 'old' > "$_M/ts/a.py.bak-pre-x"; printf '1\t2\n' > "$_M/ts/actions.tsv"; echo '{}' > "$_M/ts/b0-latest.json"
echo 'case' > "$_M/ts/tests/sub/c.tsv"; echo 'old' > "$_M/ts/tests/c.tsv.bak-1"; echo x > "$_M/ts/__pycache__/a.pyc"
_rs(){ TS_DIR="$_M/ts" TS_MIRROR="$_M/mir" python3 "$D/repo-sync.py" "$@"; }
_s1=$(_rs snapshot 2>&1); _ls=$(cd "$_M/mir" 2>/dev/null && find . \( -type f -o -type l \) | sort | tr '\n' ' ')
n=$((n+1)); [ "$_ls" = "./a.py ./a_link.py ./b.sh ./majors.json ./tests/sub/c.tsv " ] || { echo "❌ mirror1110①: 只该镜像 代码+用例+登记的配置;台账/缓存/.bak/飞书配置/run-auto 不进: [$_ls] $_s1"; fail=$((fail+1)); }
n=$((n+1)); [ -L "$_M/mir/a_link.py" ] && [ "$(readlink "$_M/mir/a_link.py")" = "a.py" ] || { echo "❌ mirror1110②: 软链应原样保留为软链"; fail=$((fail+1)); }
n=$((n+1)); _rs status | grep -q '^MIRROR: 文件=5 一致=5 改动未入库=0 新文件未入库=0 仓库多出=0' || { echo "❌ mirror1110③: 刚 snapshot 完应全一致且退出 0: $(_rs status | head -1)"; fail=$((fail+1)); }
echo 'print(2)' > "$_M/ts/a.py"; echo 'n' > "$_M/ts/new.py"; rm "$_M/ts/b.sh"; echo '# 说明' > "$_M/mir/README.md"
_s2=$(_rs status); _r2=$?
n=$((n+1)); [ "$_r2" -eq 1 ] && echo "$_s2" | grep -q '改动未入库=1 新文件未入库=1 仓库多出=1' && echo "$_s2" | grep -q $'改动\ta.py' || { echo "❌ mirror1110④: 改一个/加一个/删一个应各报 1 且退出 1(README 不算多出): $_s2"; fail=$((fail+1)); }
_rs snapshot >/dev/null 2>&1
n=$((n+1)); [ ! -e "$_M/mir/b.sh" ] && [ -f "$_M/mir/README.md" ] && [ "$(cat "$_M/mir/a.py")" = 'print(2)' ] && _rs status >/dev/null || { echo "❌ mirror1110⑤: 再 snapshot 应带上改动、删掉本机已无的、保留 README"; fail=$((fail+1)); }
# 仓库是公开的:含飞书 id 的文件一个都不拷(id 运行时拼出来,免得本文件自己被拦)
_FID="oc""_$(printf '0123456789abcdef01234567')"; echo "chat=$_FID" > "$_M/ts/leak.py"
_s3=$(_rs snapshot 2>&1); _r3=$?
n=$((n+1)); [ "$_r3" -eq 2 ] && echo "$_s3" | grep -q $'leak.py\t飞书' && [ ! -e "$_M/mir/leak.py" ] && ! echo "$_s3" | grep -q "$_FID" || { echo "❌ mirror1110⑥: 含飞书 id 应退出 2、不拷、不打印内容"; fail=$((fail+1)); }
rm "$_M/ts/leak.py"; echo 'broken' > "$_M/ts/a.py"; rm "$_M/ts/majors.json"
_rs restore --missing >/dev/null 2>&1
n=$((n+1)); [ -f "$_M/ts/majors.json" ] && [ "$(cat "$_M/ts/a.py")" = 'broken' ] || { echo "❌ mirror1110⑦: restore --missing 只补缺的,已有的(哪怕不同)不覆盖"; fail=$((fail+1)); }
_rs restore a.py >/dev/null 2>&1
n=$((n+1)); [ "$(cat "$_M/ts/a.py")" = 'print(2)' ] && ! _rs restore nosuch.py >/dev/null 2>&1 || { echo "❌ mirror1110⑧: restore 点名文件应还原;镜像里没有的应退出非 0"; fail=$((fail+1)); }
rm -rf "$_M"
# 不计入用例:本机脚本与仓库镜像是否一致(改脚本过程中不一致是常态,只提示)
_MS=$(python3 "$D/repo-sync.py" status 2>/dev/null | head -1); [ -n "$_MS" ] && echo "📦 ${_MS/MIRROR: /脚本镜像 } $(echo "$_MS" | grep -q '改动未入库=0 新文件未入库=0 仓库多出=0' || echo '→ repo-sync.py snapshot')"
fi

# ── cards1110(11-10 用户「先拿5道闸试一周」):判据卡 card.py + references/cards.md ──────────────
if [ -f "$D/card.py" ]; then
_CD=$(mktemp -d); _cd(){ CARD_USAGE="$_CD/u.tsv" CARD_SEEN="$_CD/s.json" CARDS="${_CARDS:-$G/references/cards.md}" env -u CARD_QUIET CARD_PRINT=1 python3 "$D/card.py" "$@" 2>&1; }
# ① 体积与卡名:只试 5 张,每张 ≤2KB、全文件 ≤8KB,每张有自检句
_cl=$(_cd list); _cs=$(wc -c < "$G/references/cards.md" 2>/dev/null | tr -d ' ')
n=$((n+1)); [ "$(echo "$_cl" | awk '{print $1}' | tr '\n' ' ')" = "时效 时段 双要素 归因 过期题 " ] || { echo "❌ cards1110①: 试跑卡应正好 时效/时段/双要素/归因/过期题 五张: $_cl"; fail=$((fail+1)); }
n=$((n+1)); { [ "${_cs:-99999}" -le 8192 ] && echo "$_cl" | awk '$2+0>2048{bad=1} END{exit bad}'; } || { echo "❌ cards1110①b: 每张 ≤2KB、全文件 ≤8KB(现 ${_cs}B): $_cl"; fail=$((fail+1)); }
n=$((n+1)); [ "$(CARDS="$G/references/cards.md" python3 -c "import sys;sys.path.insert(0,'$D');import card;print(sum('自检' in b for b in card.load().values()))")" = 5 ] || { echo "❌ cards1110①c: 每张卡都要有一句自检"; fail=$((fail+1)); }
# ② 挑卡:建题四张(tradfi 带价才有时段)、只改关键词不出卡、过期题改/撤出过期题卡、时间词出时效
_pk=$(python3 -c "
import sys;sys.path.insert(0,'$D');import card
N=card._now()
print(card.pick('create','币安被盗后COIN盘中跌12%','tradfi'))
print(card.pick('create','BTC跌破7.4万美元','crypto'))
print(card.pick('update','x','crypto',closed_ms=N+3600000,new_title=False))
print(card.pick('update','x','crypto',closed_ms=N-1,new_title=False))
print(card.pick('cull','x','tradfi',closed_ms=N-1))
print(card.pick('update','美联储明日公布决议','tradfi',closed_ms=N+3600000,new_title=False))")
n=$((n+1)); [ "$_pk" = "['双要素', '归因', '时效', '时段']
['双要素', '归因', '时效']
[]
['过期题']
['过期题']
['时效']" ] || { echo "❌ cards1110②: 挑卡规则不对: $_pk"; fail=$((fail+1)); }
# ③ 60 分钟去重:第一次打印、59 分钟内跳过、61 分钟后再打;show 不去重;都记 usage
_o1=$(CARD_NOW_MS=1800000000000 _cd route 0 30); _o2=$(CARD_NOW_MS=1800003540000 _cd route 0 30); _o3=$(CARD_NOW_MS=1800003660000 _cd route 0 30)
n=$((n+1)); { echo "$_o1" | grep -q '📇 判据卡·过期题' && [ -z "$_o2" ] && echo "$_o3" | grep -q '📇 判据卡·过期题' && [ "$(cut -f4 "$_CD/u.tsv" | tr '\n' ' ')" = "打印 去重 打印 " ]; } || { echo "❌ cards1110③: 同卡 60 分钟去重/记账不对: [$_o2] $(cat "$_CD/u.tsv" 2>/dev/null)"; fail=$((fail+1)); }
n=$((n+1)); { _cd show 时段 | grep -q '📇 判据卡·时段' && CARD_NOW_MS=1800003660001 _cd show 过期题 | grep -q '判据卡·过期题'; } || { echo "❌ cards1110③b: show 应不受去重"; fail=$((fail+1)); }
# ④ 卡片文件不在(沙箱/旧规则包)→ 一律静默、退出 0,不得影响写题
_o4=$(_CARDS="$_CD/nosuch.md" _cd route 0 30; echo "rc=$?")
n=$((n+1)); [ "$_o4" = "rc=0" ] || { echo "❌ cards1110④: 没有 cards.md 应静默: $_o4"; fail=$((fail+1)); }
# ⑤ route.sh 路由后接着出卡(0>8h→过期题;0≤8h→时段)
_o5=$(CARD_USAGE="$_CD/u5.tsv" CARD_SEEN="$_CD/s5.json" CARDS="$G/references/cards.md" env -u CARD_QUIET CARD_PRINT=1 "$D/route.sh" 0 30; echo "rc=$?")
_o6=$(CARD_USAGE="$_CD/u5.tsv" CARD_SEEN="$_CD/s5.json" CARDS="$G/references/cards.md" env -u CARD_QUIET CARD_PRINT=1 "$D/route.sh" 0 3 12)
n=$((n+1)); { echo "$_o5" | grep -q '破闸例外' && echo "$_o5" | grep -q '📇 判据卡·过期题' && echo "$_o5" | grep -q 'rc=0' && echo "$_o6" | grep -q '升温update' && echo "$_o6" | grep -q '📇 判据卡·时段'; } || { echo "❌ cards1110⑤: route.sh 应先给路由再出对应判据卡: $_o5 / $_o6"; fail=$((fail+1)); }
# ⑥ 批量预检:各条命中的卡汇总后在逐条结果前只打一次
cat > "$_CD/plan.txt" <<'PLANEOF'
create --domain tradfi --title 'Neutron首飞推迟至2027年，RKLB收跌7.8%' --keywords 'RKLB,火箭实验室' --rc 有诱因-多源 --note '回归:卡片汇总' --pct 'RKLB=59.18/64.22'
create --domain crypto --title 'Upbit上线XYZ现货，XYZ涨60%' --keywords 'XYZ' --rc 有诱因-多源 --note '回归:卡片汇总'
PLANEOF
_ck6=$(CARD_USAGE="$_CD/u6.tsv" CARD_SEEN="$_CD/s6.json" CARDS="$G/references/cards.md" CONSOLE_FAKE="$_CD/c.json" ACTIONS="$_CD/a.tsv" SNAPSHOTS="$_CD/ts.tsv" REJ="$_CD/r.tsv" REJ_OK="$_CD/ok.tsv" UNLOGGED="$_CD/un.tsv" B0JSON="$_CD/b0.json" CHECK_HITS="$_CD/k.tsv" DS_CLASH="$_CD/e.tsv" TOPIC_NO_DOWNSTREAM=1 env -u CARD_QUIET CARD_PRINT=1 python3 "$D/topic.py" check "$_CD/plan.txt" 2>&1)
_c1=$(echo "$_ck6" | grep -n '📇 判据卡·' | head -1 | cut -d: -f1); _r1=$(echo "$_ck6" | grep -n -E '^(✔|🚨) #1 ' | cut -d: -f1)
n=$((n+1)); { [ "$(echo "$_ck6" | grep -c '📇 判据卡·')" = 4 ] && [ "$(echo "$_ck6" | grep -c '📇 判据卡·双要素')" = 1 ] && [ -n "$_c1" ] && [ -n "$_r1" ] && [ "$_c1" -lt "$_r1" ]; } \
  || { echo "❌ cards1110⑥: 预检应在逐条结果前把 4 张卡各打一次: $(echo "$_ck6" | grep -E '📇|^(✔|🚨) #|CHECK')"; fail=$((fail+1)); }
n=$((n+1)); { [ ! -s "$_CD/a.tsv" ] && [ ! -s "$_CD/r.tsv" ] && [ ! -s "$_CD/c.json" ]; } || { echo "❌ cards1110⑥b: 带卡片的预检仍不得写看板/台账/拒写留痕"; fail=$((fail+1)); }
# ⑦ 逐条判(11-10 用户「按逐条判的口径来」):打卡记触发题;建题成功后记「题号|标题」关联;结算能按题号找回建题前出现过的卡
_CW="$_CD/w"; mkdir -p "$_CW"
_cw(){ CARD_USAGE="$_CD/u7.tsv" CARD_SEEN="$_CD/s7.json" CARDS="$G/references/cards.md" CONSOLE_FAKE="$_CW/c.json" ACTIONS="$_CW/ta.tsv" SNAPSHOTS="$_CW/ts.tsv" REJ="$_CW/tr.tsv" REJ_OK="$_CW/tok.tsv" UNLOGGED="$_CW/tu.tsv" B0JSON="$_CW/tb0.json" WEIGHTS_TIER="$_CW/wt.tsv" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 env -u CARD_QUIET CARD_PRINT=1 python3 "$D/topic.py" "$@" 2>&1; }
_c7=$(_cw create --domain tradfi --title '美国10月CPI将于周二21:30公布，前值3.7%' --keywords '美国CPI,通胀' --rc 预告题 --note '回归:卡片逐条判')
_t7=$(echo "$_c7" | grep -o '✔ 建 [0-9]*' | grep -o '[0-9]*$')
n=$((n+1)); { [ -n "$_t7" ] && grep -q $'\t双要素\tcreate\t打印\t美国10月CPI将于周二21:30公布，前值3.7%$' "$_CD/u7.tsv" && grep -q $'\t-\tcreate\t关联\t'"$_t7"'|美国10月CPI' "$_CD/u7.tsv"; } || { echo "❌ cards1110⑦: 建题前打卡应记标题、建成后应记「题号|标题」关联: $(cut -f2-5 "$_CD/u7.tsv" 2>/dev/null) / $(echo "$_c7" | tail -2)"; fail=$((fail+1)); }
_ev=$(CARD_USAGE="$_CD/u7.tsv" python3 -c "import sys,time;sys.path.insert(0,'$D');import card;print(sorted({n for n,s,_ in card.evidence('$_t7', int(time.time()*1000)+1)}))")
n=$((n+1)); [ "$_ev" = "['双要素', '归因', '时效', '时段']" ] || { echo "❌ cards1110⑦b: 按题号 $_t7 应找回建题前的 4 张卡,得 $_ev"; fail=$((fail+1)); }
# ⑧ judge 只收三类、能管的两类必须写卡名、理由不能空、错误 id 必须在 errors.tsv 里
printf '1794000000000\te1\t纠错·归因\t10000000001\t无源归因\n' > "$_CD/err.tsv"
_jg(){ ERRORS="$_CD/err.tsv" CARD_JUDGED="$_CD/j.tsv" CARDS="$G/references/cards.md" python3 "$D/card.py" judge "$@" >/dev/null 2>&1; echo -n "$? "; }
_j8="$(_jg e1 看着像 归因 x)$(_jg e1 该打没打 - x)$(_jg e9 管不到 - x)$(_jg e1 该打没打 归因 '')$(_jg e1 该打没打 归因 '归因卡该在改标题时出')"
n=$((n+1)); { [ "$_j8" = "1 1 1 1 0 " ] && [ "$(wc -l < "$_CD/j.tsv" | tr -d ' ')" = 1 ]; } || { echo "❌ cards1110⑧: judge 校验不对(期望 1 1 1 1 0): $_j8"; fail=$((fail+1)); }
# ⑨ 结算:基线 3 条能管;上线后 1 条能管+1 条管不到 → 到期判「通过」;有待判不下结论;未到期只作参考;工具拦截类不算判断错误
_S=1794000000000; _W=$((7*86400000))
printf '%s\n' "$((_S-3000))	b1	纠错·归因	10000000011	x" "$((_S-2000))	b2	纠错·归因	10000000012	x" "$((_S-1000))	b3	复审挑战·时效口径	10000000013	x" \
  "$((_S+1000))	p1	纠错·归因	10000000021	x" "$((_S+2000))	p2	纠错·其他	10000000022	x" "$((_S+3000))	t1	工具拦截·标题长度	-	不算判断类" > "$_CD/err9.tsv"
printf '%s\n' "$((_S+500))	归因	update	打印	10000000021" > "$_CD/u9.tsv"
printf '%s\n' "1	b1	该打没打	归因	r" "1	b2	该打没打	归因	r" "1	b3	该打没打	时段	r" "1	p1	卡打了照犯	归因	r" > "$_CD/j9.tsv"
_tr(){ ERRORS="$_CD/err9.tsv" CARD_USAGE="$_CD/u9.tsv" CARD_JUDGED="$_CD/j9.tsv" CHECK_HITS=/dev/null ACTIONS=/dev/null CHECKLOG=/dev/null python3 -c "import sys;sys.path.insert(0,'$D');import card;l,v=card.trial(start=$_S,now=$1);print(v);print(chr(10).join(l))"; }
_v1=$(_tr $((_S+_W+1)))
printf '1\tp2\t管不到\t-\t措辞\n' >> "$_CD/j9.tsv"; _v2=$(_tr $((_S+_W+1))); _v3=$(_tr $((_S+_W-1)))
n=$((n+1)); { echo "$_v1" | head -1 | grep -q '^待判:还有 1 条' && echo "$_v2" | head -1 | grep -q '^通过:能管的错误 3→1' && echo "$_v3" | head -1 | grep -q '^未到期' \
  && echo "$_v2" | grep -q '\[卡打了照犯·归因\] p1 .*卡:归因(打印)' && ! echo "$_v2" | grep -q '\] t1 '; } \
  || { echo "❌ cards1110⑨: 逐条判结算不对: $(echo "$_v1" | head -1) / $(echo "$_v2" | head -1) / $(echo "$_v3" | head -1)"; fail=$((fail+1)); }
printf '%s\n' "$((_S+4000))	p3	自审发现·时效口径	10000000023	x" "$((_S+5000))	p4	纠错·归因	10000000024	x" "$((_S+6000))	p5	纠错·归因	10000000025	x" >> "$_CD/err9.tsv"
printf '%s\n' "1	p2	该打没打	时效	改判" "1	p3	该打没打	时效	r" "1	p4	该打没打	归因	r" "1	p5	管不到	-	r" >> "$_CD/j9.tsv"
_v4=$(_tr $((_S+_W+1)) | head -1)
n=$((n+1)); echo "$_v4" | grep -q '^失败:能管的错误 4 条 >3' || { echo "❌ cards1110⑨b: 能管的错误 >3 应判失败(同一 id 判多次以最后一次为准): $_v4"; fail=$((fail+1)); }
rm -rf "$_CD"
fi
n=$((n+1)); _WT1=$(wc -l < "$_WT_PROD" 2>/dev/null | tr -d ' '); [ "${_WT1:-0}" = "$_WT0" ] || { echo "❌ 权重档案守卫(11-10): 回归往生产 weights-tier.tsv 写了 $((_WT1-_WT0)) 行——WEIGHTS_TIER 必须指向临时文件"; fail=$((fail+1)); }
# ── retro1110(11-10 每晚复盘):批量预检并发偶发「退出码非 0 且无输出」→ 串行重跑一次,不当被拦 ──────────────
_FL=$(mktemp -d); touch "$_FL/flake"
cat > "$_FL/p.txt" <<'PLANEOF'
create --domain tradfi --title 'Neutron首飞推迟至2027年，RKLB收跌7.8%' --keywords 'RKLB,火箭实验室' --rc 有诱因-多源 --note '回归:并发无输出重跑' --pct 'RKLB=59.18/64.22'
PLANEOF
_fo=$(TOPIC_CHECK_FLAKE="$_FL/flake" CONSOLE_FAKE="$_FL/c.json" ACTIONS="$_FL/a.tsv" SNAPSHOTS="$_FL/s.tsv" REJ="$_FL/r.tsv" REJ_OK="$_FL/ok.tsv" UNLOGGED="$_FL/u.tsv" B0JSON="$_FL/b0.json" CHECK_HITS="$_FL/k.tsv" DS_CLASH="$_FL/e.tsv" TOPIC_NO_DOWNSTREAM=1 python3 "$D/topic.py" check "$_FL/p.txt" 2>&1)
n=$((n+1)); { echo "$_fo" | grep -q '^✔ #1 ' && echo "$_fo" | grep -q '串行重跑' && [ ! -e "$_FL/flake" ]; } || { echo "❌ retro1110[预检重跑]: 并发下无输出失败应串行重跑一次并注明,不得判被拦: $(echo "$_fo" | grep -E '#1|重跑|无输出')"; fail=$((fail+1)); }
rm -rf "$_FL"
# 守卫:整套回归跑完,生产 card-usage.tsv 不得多出行(试跑结算靠它)
n=$((n+1)); _CU1=$({ wc -l < "$_CU_PROD"; } 2>/dev/null | tr -d ' '); [ "${_CU1:-0}" = "$_CU0" ] || { echo "❌ cards1110[守卫]: 回归往生产 card-usage.tsv 写了记录——CARD_USAGE 必须指向临时文件"; fail=$((fail+1)); }

# ── retro1201(用户「改吧」):修后又犯口径——同细类+近30天+同题10分钟算一次;工具拦截/「·其他」/例行七查/收盘定稿不计 ──
n=$((n+1)); python3 - <<'EOF' || { echo "❌ retro1201[重犯口径]: relapses/routine_self/finalize_only 判据不对(见上)"; fail=$((fail+1)); }
import importlib.util as u,os,time
s=u.spec_from_file_location('retro',os.path.expanduser('~/.trend-scout/retro.py'));r=u.module_from_spec(s);s.loader.exec_module(r)
now=int(time.time()*1000);ms=lambda d:int(now-d*86400000)
assert r.routine_self('11-28 22:00轮自审七查:①横向') and r.routine_self('23:00轮自审七查') and not r.routine_self('复审员观察:七查漏了')
assert r.finalize_only('KOSPI收跌3.2%→KOSPI收跌3.3%') and not r.finalize_only('台股盘中跌0.7%→加权指数盘中跌0.3%') and not r.finalize_only('涨5%→涨7%')
E=lambda c,dd,i,tid='-':{'ts':ms(dd),'eid':f'{c}{i}','cls':c,'tid':tid,'text':'','src':'','day':''}
fx=[{'ts':ms(40),'layer':'脚本','desc':''}]
errs={'a':E('复审挑战·归因',1,0,'77'),'b':dict(E('复审挑战·归因',1,1,'77'),ts=ms(1)+60000),'c':E('复审挑战·归因',35,2),'d':E('复审挑战·归因',2,3,'88')}
got=r.relapses('复审挑战·归因',fx,errs,now)
assert sorted(e['eid'] for e in got)==['复审挑战·归因0','复审挑战·归因3'], got   # 同题 10 分钟一次、35 天前的不算
assert r.relapses('复审挑战·其他',fx,{'x':E('复审挑战·其他',1,0)},now)==[]
assert r.relapses('工具拦截·涨跌幅不符',fx,{'x':E('工具拦截·涨跌幅不符',1,0)},now)==[]
EOF
# ── retro1205:「07:00轻扫自审七查」「16:00轻扫自审七查」例行留痕被记成「自审发现·价格腿」🔴重犯(轻扫前缀不认) ──
n=$((n+1)); python3 - <<'EOF2' || { echo "❌ retro1205[轻扫七查]: 带轻扫/首扫/刷新前缀的例行七查应认作例行,正文提七查的真发现照算"; fail=$((fail+1)); }
import sys, os; sys.path.insert(0, os.path.expanduser('~/.trend-scout')); import retro as r
assert r.routine_self('07:00轻扫自审七查:①横向') and r.routine_self('16:00轻扫自审七查:①横向') and r.routine_self('09:40首扫自审七查') and r.routine_self('23:00轮自审七查')
assert not r.routine_self('复审员观察:七查漏了') and not r.routine_self('轻扫漏建:自审七查未覆盖')
assert r.routine_self('自审|自审七查:①横向无矛盾④本轮建改题均有价格腿') and r.routine_self('自审｜七查:①横向') and not r.routine_self('自审|复审员观察:七查漏了')   # retro1228
EOF2
# ── retro1208:20:00 轮例行留痕写成「七查:①横向…」(没带「自审」)被记成「自审发现·价格腿」🔴修后又犯 ──
n=$((n+1)); python3 - <<'EOF2' || { echo "❌ retro1208[七查无自审前缀]: 「七查:」开头的例行留痕应认作例行,正文提七查的真发现照算"; fail=$((fail+1)); }
import sys, os; sys.path.insert(0, os.path.expanduser('~/.trend-scout')); import retro as r
assert r.routine_self('七查:①横向无矛盾') and r.routine_self('20:00刷新七查：①横向') and r.routine_self('自审七查:①横向') and r.routine_self('23:00轮自审七查:①')
assert not r.routine_self('七查漏了价格腿') and not r.routine_self('复审员观察:七查漏了')
EOF2
# ── w49s1_1205(周报 W49 脚本层①):隔夜补射程窗口起点 08:00→05:00,07:00 轻扫也把前晚 23:00 轮建的题纳入射程 ──
_ov=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,datetime as d
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
m=d.datetime(2026,12,5,7,5).timestamp()*1000
a=t.out_of_scope({'id':1,'created_at':'2026-12-04 22:50:00'},'改归因','',m) is None
b=t.out_of_scope({'id':2,'created_at':'2026-12-04 21:00:00'},'改归因','',m) is not None
c=t.out_of_scope({'id':3,'created_at':'2026-12-04 22:35:00'},'改归因','',d.datetime(2026,12,5,12,30).timestamp()*1000) is not None
print(a,b,c)")
_OV=$(mktemp -d); printf '%s' '{"total":1,"topics":[{"id":7101,"domain":"crypto","title":"X 24小时涨60%","keywords":"X","status":0,"created_at":"2026-12-04 22:50:00"}]}' > "$_OV/b0.json"
_ovl=$(TS_NOW_UTC=2026-12-04T23:05 QUOTES_JSON=/dev/null "$D/b0-audit.sh" "$_OV/b0.json" --since 0 2>&1 | sed -n '/隔夜补射程/,/^$/p'); rm -rf "$_OV"
n=$((n+1)); { [ "$_ov" = "True True True" ] && echo "$_ovl" | grep -q 7101; } || { echo "❌ w49s1_1205[隔夜射程05:00]: 07:05 应把前晚 22:50 建的题纳入射程(topic/lint 同口径),12:30 窗外照拦;得 $_ov | $_ovl"; fail=$((fail+1)); }
# ── w49s2_1205(周报 W49 脚本层②):盘前涨跌分母＝前一常规交易日收盘;用了前前日收盘(长桥顶层 prev_close)拦 ──
_pm=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
ref=lambda k:{'QBTS':20.0,'NVDA':180.0}[k]
a=t.premarket_denom('tradfi',['QBTS盘前=23.6/20.0'],ref=ref) is None
b=(t.premarket_denom('tradfi',['QBTS盘前=23.6/18.0'],ref=ref) or ('',))[0]=='FAIL'
c=t.premarket_denom('tradfi',['QBTS盘前=23.6/18.0'],'豁免盘前分母:停牌复牌',ref=ref) is None
d=t.premarket_denom('tradfi',['QBTS=23.6/18.0'],ref=ref) is None and t.premarket_denom('crypto',['QBTS盘前=23.6/18.0'],ref=ref) is None
def bad(k): raise OSError('net')
e=(t.premarket_denom('tradfi',['NVDA盘前=170/180'],ref=bad) or ('',))[0]=='WARN'
print(a,b,c,d,e)")
n=$((n+1)); [ "$_pm" = "True True True True True" ] || { echo "❌ w49s2_1205[盘前分母]: 分母≠前一交易日收盘应拦、豁免放行、非盘前/非tradfi不查、取不到数只提示;得 $_pm"; fail=$((fail+1)); }
# ── w49s3_1205(周报 W49 脚本层③):原油关口以 OKX 永续为主、Yahoo 交叉——只 Yahoo 破(换月串价,10000004256 布油 90)不计 ──
_OK=$(mktemp); python3 - "$_OK" <<'PYEOF'
import json,sys
def k(n,base_lo,base_hi,ref_close,last_lo,last_hi):
    r=[[1790000000000+i*86400000,'0',str(base_hi),str(base_lo),str((base_lo+base_hi)/2)] for i in range(n)]
    r[-3][4]=str(ref_close); r[-1][3]=str(last_lo); r[-1][2]=str(last_hi); return r
json.dump({'BZ=F':k(63,90.2,99,91.6,89.8,92.0),        # Yahoo:破90且创新低
           'okx:BZ=F':k(63,90.2,99,91.5,90.09,92.0),   # OKX:最低 90.09 没破 → 不报,进 BLIND
           'CL=F':k(63,81.0,95,82.0,81.5,83.0),        # Yahoo:没破
           'okx:CL=F':k(63,80.5,95,82.0,79.6,83.0)},   # OKX:破80且创新低 → 报
          open(sys.argv[1],'w'))
PYEOF
_oc=$(cd "$D" && COVERAGE_MACRO_KLINES="$_OK" python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
m=[(a,b,int(lv)) for a,b,lv,_,_ in c.macro_milestones() if a in ('CL=F','BZ=F')]
print(m, any('BZ=F 只有 Yahoo' in x for x in c.MBLIND), c.BLIND==[])"); rm -f "$_OK"
n=$((n+1)); [ "$_oc" = "[('CL=F', '新低', 80)] True True" ] || { echo "❌ w49s3_1205[原油关口OKX为主]: 只 Yahoo 破的不计并进 MBLIND(不进币侧 BLIND)、OKX 破的报;得 $_oc"; fail=$((fail+1)); }
# ── retro1213: 大宗关口两源不一致只报「半盲=大宗」,不得打印「币侧未对账/半盲=币」(12-07~12-13 四轮被误导重跑、清单误记币侧半盲) ──
_rb=$(grep -c "' 半盲=大宗' if MBLIND" "$D/coverage.py"); _rb2=$(grep -n "MBLIND.append" "$D/coverage.py" | wc -l | tr -d ' '); _rb3=$(sed -n '/def macro_milestones/,/^def /p' "$D/coverage.py" | grep -c "[^M]BLIND.append")
n=$((n+1)); [ "$_rb" = "1" ] && [ "$_rb2" = "3" ] && [ "$_rb3" = "0" ] || { echo "❌ retro1213[大宗半盲分开报]: macro_milestones 里的半盲须进 MBLIND、COVERAGE 行标 半盲=大宗;得 label=$_rb mblind=$_rb2 blind_in_macro=$_rb3"; fail=$((fail+1)); }
# ── w49s45_1205(周报 W49 脚本层④⑤):超大盘股 ≥3% 以缺诱因撤须写两个已查源;撤前标题被系统改写 → 回显新旧标题并拦 ──
_MG=$(mktemp -d); printf '%s' '{"as_of":"2099-01-01","floor_pct":3,"names":{"SPCX":["SpaceX"],"NVDA":["英伟达"]}}' > "$_MG/m.json"
printf '%s' '{"fetched_at":"2099-01-01T00:00:00","topics":[{"id":501,"title":"旧标题 MSTR跌5%"},{"id":502,"title":"同一标题"}]}' > "$_MG/b0.json"
_mg=$(cd "$D" && MEGACAP_JSON="$_MG/m.json" python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
T={'id':1,'domain':'tradfi','title':'SpaceX获国防部大单，SPCX涨4.2%','keywords':'SPCX'}
a=t.megacap_cull('缺诱因-未达线',T,'') is not None
b=t.megacap_cull('缺诱因-未达线',T,'诱因已查:路透,彭博') is None
c=t.megacap_cull('缺诱因-未达线',dict(T,title='SPCX涨2.1%'),'') is None and t.megacap_cull('重复-同标的',T,'') is None
d=t.megacap_cull('缺诱因-未达线',dict(T,title='Rocket Lab涨4.2%',keywords='RKLB'),'') is None
e=t.cull_title_drift({'id':501,'title':'MSTR跌5%、CRCL跌3.9%'},'','$_MG/b0.json') is not None
f=t.cull_title_drift({'id':501,'title':'MSTR跌5%、CRCL跌3.9%'},'按现标题判:两条都缺诱因','$_MG/b0.json') is None
g=t.cull_title_drift({'id':502,'title':'同一标题'},'','$_MG/b0.json') is None and t.cull_title_drift({'id':503,'title':'x'},'','$_MG/b0.json') is None
h=t.megacap_cull('缺诱因-未达线',dict(T,title='芯片法案拖累美股芯片股盘前，美光跌4.1%、AMD跌3.1%',keywords='MU,AMD,NVDA'),'') is None and t.megacap_cull('缺诱因-未达线',dict(T,title='英伟达跌4.1%',keywords='MU'),'') is not None
print(a,b,c,d,e,f,g,h)"); rm -rf "$_MG"
n=$((n+1)); [ "$_mg" = "True True True True True True True True" ] || { echo "❌ w49s45_1205/retro1228[超大盘撤题护栏/撤前标题漂移/只在关键词里的超大盘不套线]: 得 $_mg"; fail=$((fail+1)); }
# ── oos1215(样本外复核,用户定):拿不准走默认撤时,标题命中硬事件(上主流大所等)须写「非硬事件:<理由>」才放行(14651 STRN 上 OKX 被默认撤) ──
_he=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
T={'id':14651,'domain':'crypto','title':'STRN登陆OKX、Bithumb现货，交易版图扩展'}
a=t.default_cull_hard_event('跳过-待人裁',T,'无人默认撤·可恢复') is not None
b=t.default_cull_hard_event('缺价格腿',T,'无人默认撤·可恢复。拿不准') is not None
c=t.default_cull_hard_event('跳过-待人裁',T,'无人默认撤·可恢复。非硬事件:OKX 只上了盘前市场') is None
d=t.default_cull_hard_event('缺价格腿',T,'明确撤:标题无价格腿') is None
e=t.default_cull_hard_event('跳过-待人裁',dict(T,title='PUNCH上线，买入计划仍待兑现'),'无人默认撤·可恢复') is None
print(a,b,c,d,e)")
n=$((n+1)); [ "$_he" = "True True True True True" ] || { echo "❌ oos1215[默认撤不得撤硬事件]: 得 $_he"; fail=$((fail+1)); }
# ── retro1210:宏观数据题标题写「超/低于预期」须备注「预期已核:<源> 实际X/预期Y」(10000004333 CPI 2.9%=预期却写超预期) ──
_me=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
a=t.macro_expect('11月核心CPI同比2.9%超预期，1月加息概率升至80%','源=突发库摘要') is not None
b=t.macro_expect('11月核心CPI同比2.9%超预期，1月加息概率升至80%','预期已核:金十 实际2.9%/预期2.8%') is None
c=t.macro_expect('11月核心CPI升至2.9%创5月来新高，1月加息概率80%','') is None and t.macro_expect('博通营收超预期，AVGO盘后涨4.4%','') is None
print(a,b,c)")
n=$((n+1)); [ "$_me" = "True True True" ] || { echo "❌ retro1210[宏观数据超预期须核一手预期值]: 得 $_me"; fail=$((fail+1)); }
# ── retro1223:宏观数据题后半句挂市场读数(收益率报X)须备注「反应已核:」(10000004477 PCE+美债收益率报5.03%,源写持稳);Q33 删 keywords_format 后坏格式由 keywords_count 拦 ──
_mr=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
a=t.macro_reaction('美国核心PCE同比3.4%创三年新高，美债收益率报5.03%','因果源:分析师称收益率高企') is not None
b=t.macro_reaction('美国核心PCE同比3.4%创三年新高，美债收益率持平','反应已核:金十21:35 公布后美债收益率持稳 5.02→5.03') is None
c=t.macro_reaction('特朗普称暂无立即打击伊朗计划，WTI原油日内跌4.1%','') is None and t.macro_reaction('美国11月核心PCE物价指数将于12月23日公布','') is None
d=t.norm_kw('[\"PCE\",') == [] and t.norm_kw('[\"PCE\",\"美债\"]') == ['PCE','美债'] and 'keywords_format' not in open('topic.py',encoding='utf-8').read().replace('删除 keywords_format','')
print(a,b,c,d)")
n=$((n+1)); [ "$_mr" = "True True True True" ] || { echo "❌ retro1223[宏观数据题市场读数须核反应/keywords_format已删]: 得 $_mr"; fail=$((fail+1)); }
# ── retro1224:被盗/遭攻击类利空事件配「涨X%」须备注「反向已核:」(14962 XCN 被盗+Upbit 涨129% 实为暂停充提溢价,复审挑战成立);Q35 删 system_edit ──
_hu=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
a=t.hack_up_pair('XCN疑被盗1700万美元，Upbit价格涨129%','') is not None
b=t.hack_up_pair('XCN疑被盗1700万美元，Upbit暂停充提后溢价涨129%','反向已核:Upbit 暂停 XCN 充提,market_event 标全球价差') is None
c=t.hack_up_pair('TAC跨链桥被盗约497万美元，TAC币24小时跌35%','') is None and t.hack_up_pair('BTC 24小时涨6.3%，币安合约成交114亿美元','') is None
src=open('topic.py',encoding='utf-8').read()
d=\"check='system_edit'\" not in src and \"hit('system_edit'\" not in src
print(a,b,c,d)")
n=$((n+1)); [ "$_hu" = "True True True True" ] || { echo "❌ retro1224[被盗配上涨须反向已核/system_edit已删]: 得 $_hu"; fail=$((fail+1)); }
# ── retro1225:被盗/遭攻击类标题配「跌X%」且 X<5 须备注「因果已核:」(14985 Coinbase遭盗+链上COIN跌3.1%,源无因果句,复审挑战成立) ──
_hd=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
a=t.hack_weak_down('Coinbase遭盗8000万美元，链上COIN跌3.1%','') is not None
b=t.hack_weak_down('Coinbase遭盗8000万美元，链上COIN跌3.1%','因果已核:CoinDesk 原句 shares fell after the theft') is None
c=t.hack_weak_down('TAC跨链桥被盗约497万美元，TAC币24小时跌35%','') is None and t.hack_weak_down('Coinbase遭盗8000万美元，客户资金未受影响','') is None
d=t.hack_weak_down('BTC 24小时跌3.1%','') is None
print(a,b,c,d)")
n=$((n+1)); [ "$_hd" = "True True True True" ] || { echo "❌ retro1225[被盗配小跌须因果已核]: 得 $_hd"; fail=$((fail+1)); }
# ── w49s6_1205(周报 W49 脚本层⑥):纯行情建题幅度贴线(crypto 线上下 3pp/10% 线上 1pp 内)须先复测;12-09 线 50→60,用例读数随之上移 ──
_nl=$(cd "$D" && env -u TS_CRYPTO_LINE python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
a=t.near_line_create('纯行情-A定则','crypto','FIGHT 24小时涨71%','') is not None
b=t.near_line_create('纯行情-A定则','crypto','FIGHT 24小时涨71%','复测:+71.2%/+70.8%') is None
c=t.near_line_create('纯行情-A定则','crypto','FIGHT 24小时涨78%','') is None and t.near_line_create('有诱因-多源','crypto','FIGHT 24小时涨61%','') is None
d=t.near_line_create('纯行情-A定则','tradfi','XYZ涨10.4%','') is not None and t.near_line_create('纯行情-A定则','tradfi','XYZ涨11.2%','') is None
print(a,b,c,d)")
n=$((n+1)); [ "$_nl" = "True True True True" ] || { echo "❌ w49s6_1205[贴线建题复测]: 得 $_nl"; fail=$((fail+1)); }
# ── w49s7_1205(周报 W49 脚本层⑦):群卡片零挑战提示不再写已废的「连续 3 轮进周报置顶」,改指 Q24 埋雷回放 ──
n=$((n+1)); { ! grep -q '进周报置顶' "$D/lark-push.py" && grep -q '埋雷回放题（Q24）' "$D/lark-push.py"; } || { echo "❌ w49s7_1205[卡片文案]: lark-push 零挑战提示应指 Q24 埋雷回放"; fail=$((fail+1)); }
# ── w49s8_1205(周报 W49 脚本层⑧):金十单独判断更——平日 >90 分钟进熔断 degraded,恢复写回 ok,状态没变不重复写 ──
_jc=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
calls=[]; run=lambda a: calls.append(a[1:3])
now=1796616000   # 2026-12-07 周一 04:00 UTC
a=c.jin10_circuit('2026-12-07T02:00:00+00:00',now,'ok',run)=='degraded'
b=c.jin10_circuit('2026-12-07T02:00:00+00:00',now,'degraded',run) is None
d=c.jin10_circuit('2026-12-07T03:50:00+00:00',now,'degraded',run)=='ok'
e=c.jin10_circuit('2026-12-06T02:00:00+00:00',1796529600,'ok',run) is None   # 周日 02:00→04:00 UTC 120 分钟<180 不报
print(a,b,d,e,calls)")
n=$((n+1)); [ "$_jc" = "True True True True [['金十快讯', 'degraded'], ['金十快讯', 'ok']]" ] || { echo "❌ w49s8_1205[金十熔断]: 得 $_jc"; fail=$((fail+1)); }
# ── q158_1206(v3.7.53 W49 Q1/Q5/Q8):事件题「报X」可写「几无反应」;群卡资格线不再问「是否开定时」;美股主体只写 ticker ──
_q8=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
def L(n,f):
    s=u.spec_from_file_location(n,f);m=u.module_from_spec(s);s.loader.exec_module(m);return m
t=L('t','topic.py');l=L('l','lint.py')
w=lambda x:any(g=='价格腿只有报价' for _,g,_,_ in l.lint_title(x,'tradfi'))
a=w('日美财长同意密切协调汇率，日元报160.7') and not w('日美财长同意密切协调汇率，日元报160.7几无反应')
b=t.us_ticker_missing('tradfi','Bloom Energy获大单涨12%','BE,Bloom Energy') is not None
c=t.us_ticker_missing('tradfi','获大单，BE涨12%','BE') is None and t.us_ticker_missing('tradfi','台积电涨5%','TSM') is None
d=t.us_ticker_missing('tradfi','标普500指数收跌1.2%','SPX') is None and t.us_ticker_missing('tradfi','Bloom Energy获大单涨12%','BE','非美股主体:x') is None
e=t.us_ticker_missing('crypto','Bloom涨12%','BLOOM') is None
print(a,b,c,d,e)")
n=$((n+1)); { [ "$_q8" = "True True True True True" ] && ! grep -q '是否开定时任务' "$D/lark-push.py"; } || { echo "❌ q158_1206[Q1/Q5/Q8]: 得 $_q8"; fail=$((fail+1)); }
# ── q29_1205:撤因码拆「撤对码偏」(🟢 只统计)与「撤错」(照常计重犯);先恢复再按正确码重撤算码偏 ──
n=$((n+1)); python3 - <<'EOF2' || { echo "❌ q29_1205[撤因码拆类]: 撤结论不变→·撤对码偏(不计重犯),撤结论被推翻→·撤错,其余留原类"; fail=$((fail+1)); }
import sys, os; sys.path.insert(0, os.path.expanduser('~/.trend-scout')); import retro as r
def mk(i, cls, text): return dict(ts=1796000000000 + i, eid='e%d' % i, cls=cls, tid=str(14000 + i), text=text, src='复审员', day='2026-12-05')
E = {x['eid']: x for x in [
    mk(1, '复审挑战·撤因码', '成立:撤题本身对(方向反转),rc应记「反转错向」不是「已证伪」'),
    mk(2, '复审挑战·撤因码', '成立(仅rc):应记 缺诱因-未达线,我记成了 缺价格腿'),
    mk(3, '复审挑战·撤因码', '成立:撤因码不对;先恢复再按真实撤因重撤'),
    mk(4, '复审挑战·撤因码', '复审员挑战成立,撤错已恢复:核不了不在三类内'),
    mk(5, '复审挑战·撤因码', '成立:四查成交额✓,应留;当场恢复并改24h口径'),
    mk(6, '复审挑战·撤因码', '成立:已update标题为X(rc 改归因)'),
    mk(7, '复审挑战·撤因码', '成立:撤结论不变'),
]}
r.rc_split(E, {'e7': '复审挑战·撤因码'})
c = {k: v['cls'] for k, v in E.items()}
assert c['e1'] == c['e2'] == c['e3'] == '复审挑战·撤因码·撤对码偏', c
assert c['e4'] == c['e5'] == '复审挑战·撤因码·撤错', c
assert c['e6'] == '复审挑战·撤因码' and c['e7'] == '复审挑战·撤因码', c   # 改题 rc 留原类;人工 tag 过的不动
fx = [dict(ts=1795000000000, layer='脚本', desc='x')]
assert r.relapses('复审挑战·撤因码·撤对码偏', fx, E, now=1796000100000) == []
assert len(r.relapses('复审挑战·撤因码·撤错', fx, E, now=1796000100000)) == 2
EOF2
# ── retro1201:收尾顺序锁——checklist verify 要求本轮复审 PASS 且晚于最后写操作、看板待审=0 ──
_CO=$(mktemp -d); _ct=9999999990000
_mk(){ { echo "# mode=刷新 ts=$_ct src=channels.json"; printf 'B0console\t✅(1)\n'; } > "$_CO/c.tsv"; }
_cv(){ CHECKLIST="$_CO/c.tsv" CHECKLOG="$_CO/log.tsv" RVLOG="$_CO/rv.tsv" ACTIONS="$_CO/a.tsv" CHECKLIST_SKIP_TESTS=1 B0_AUDIT_CMD="$1" "$D/checklist.sh" verify 2>&1; }
: > "$_CO/rv.tsv"; : > "$_CO/a.tsv"; _mk
n=$((n+1)); _cv 'echo AUDIT: 待审=0' | grep -q '复审未过' || { echo "❌ retro1201[收尾顺序①]: 没有本轮 review-verify PASS 应拒 verify"; fail=$((fail+1)); }
printf '%s\t%s\tPASS\tx\n' 9999999991000 "$_ct" > "$_CO/rv.tsv"; printf '%s\tcull\t5\t重复-同标的\tx\t\n' 9999999992000 > "$_CO/a.tsv"; _mk
n=$((n+1)); _cv 'echo AUDIT: 待审=0' | grep -q '复审过期' || { echo "❌ retro1201[收尾顺序②]: 写操作晚于复审 PASS 应拒 verify"; fail=$((fail+1)); }
printf '%s\t%s\tPASS\tx\n' 9999999993000 "$_ct" >> "$_CO/rv.tsv"; _mk
n=$((n+1)); _cv 'echo AUDIT: 待审=2' | grep -q '看板还有待审 2 条' || { echo "❌ retro1201[收尾顺序③]: 看板待审>0 应拒 verify"; fail=$((fail+1)); }
_mk
n=$((n+1)); { _cv 'echo AUDIT: 待审=0' | grep -q '清单齐备' && [ ! -e "$_CO/c.tsv" ] && grep -q "ts=$_ct" "$_CO/log.tsv"; } || { echo "❌ retro1201[收尾顺序④]: 复审 PASS 在后、待审 0 应放行并归档到注入的 CHECKLOG"; fail=$((fail+1)); }
rm -rf "$_CO"
# ── retro1201:并列暗示因果由提示升拦截(ADI 11-24 重犯、RBRK+ANT 12-01),备注带「同句:<原文>」放行 ──
_PC=$(mktemp -d); echo '[]' > "$_PC/b0.json"
_pc(){ CONSOLE_FAKE="$_PC/c.json" ACTIONS="$_PC/a.tsv" SNAPSHOTS="$_PC/s.tsv" REJ="$_PC/r.tsv" REJ_OK="$_PC/ok.tsv" UNLOGGED="$_PC/u.tsv" B0JSON="$_PC/b0.json" CHECK_HITS="$_PC/h.tsv" DS_CLASH="$_PC/e.tsv" WEIGHTS_TIER="$_PC/w.tsv" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 python3 "$D/topic.py" create --domain tradfi --title 'NBIS财报后续跌，收跌9.9%、CRWV跌6.1%' --keywords 'NBIS,CRWV' --rc 有诱因-多源 --pct 'NBIS=90.1/100,CRWV=93.9/100' --note "$1" >/dev/null 2>&1; echo $?; }
n=$((n+1)); { [ "$(_pc '回归:只并列')" != "0" ] && grep -qF $'\tpair_causal\t拦\tcreate\t' "$_PC/h.tsv"; } || { echo "❌ retro1201[并列因果]: 无「同句:」应拦并记 pair_causal: $(cat "$_PC/h.tsv" 2>/dev/null | tail -2)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_pc '同句:Nebius results weighed on AI cloud peers, CoreWeave fell 6%')" = "0" ] || { echo "❌ retro1201[并列因果]: 备注带「同句:<原文>」应放行"; fail=$((fail+1)); }
rm -rf "$_PC"
# ── retro1216b:downstream.tickers 不把「24小时」的数字粘进 ticker(14767 LINK24 误报错标并被学进撞名表) ──
n=$((n+1)); python3 -c "
import importlib.util as u;s=u.spec_from_file_location('d','$D/downstream.py');d=u.module_from_spec(s);s.loader.exec_module(d)
r=d.tickers({'keywords':'NYSE, Chainlink','original_title':'纽交所实时行情经Chainlink上链，LINK24小时涨2.9%'})
assert 'LINK' in r and 'LINK24' not in r, r
r2=d.tickers({'keywords':'','original_title':'BTC 24小时跌5%'}); assert 'BTC' in r2, r2
" 2>/dev/null || { echo "❌ retro1216b[下游ticker粘数字]: 「LINK24小时」应抽出 LINK 而非 LINK24"; fail=$((fail+1)); }
# ── retro1216:ETF/指数题写「领涨/领跌」=主张成分,备注须「成分已核:<源>」(12-16 23:00 自纠 10000004388 CBRS 是否在 SOXX 核不了) ──
_EM=$(mktemp -d); echo '[]' > "$_EM/b0.json"
_em(){ CONSOLE_FAKE="$_EM/c.json" ACTIONS="$_EM/a.tsv" SNAPSHOTS="$_EM/s.tsv" REJ="$_EM/r.tsv" REJ_OK="$_EM/ok.tsv" UNLOGGED="$_EM/u.tsv" B0JSON="$_EM/b0.json" CHECK_HITS="$_EM/h.tsv" DS_CLASH="$_EM/e.tsv" WEIGHTS_TIER="$_EM/w.tsv" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 python3 "$D/topic.py" create --domain tradfi --title "$1" --keywords 'SOXX,半导体' --rc 纯行情-A定则 --pct 'SOXX=105.1/100' --note "$2" >/dev/null 2>&1; echo $?; }
n=$((n+1)); { [ "$(_em '半导体ETF SOXX盘中涨5.1%，CBRS领涨' '回归:成分未核')" != "0" ] && grep -qF $'\tetf_member\t拦\tcreate\t' "$_EM/h.tsv"; } || { echo "❌ retro1216[ETF成分]: ETF题写领涨且无「成分已核:」应拦并记 etf_member: $(tail -2 "$_EM/h.tsv" 2>/dev/null)"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_em '半导体ETF SOXX盘中涨5.1%，CBRS领涨' '成分已核:iShares SOXX 持仓表 12-16')" = "0" ] || { echo "❌ retro1216[ETF成分]: 备注带「成分已核:<源>」应放行"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_em '半导体ETF SOXX盘中涨5.1%' '回归:只陈述不主张成分')" = "0" ] || { echo "❌ retro1216[ETF成分]: 不写领涨的 ETF 题不应被 etf_member 拦"; fail=$((fail+1)); }
rm -rf "$_EM"

# ── retro1217:近 120 分钟同标题(数字抹平)已有 create → 拦(12-17 23:00 批量脚本重跑,欧洲央行题重复建 10000004413/4415) ──
_DR=$(mktemp -d); echo '[]' > "$_DR/b0.json"
_dr(){ CONSOLE_FAKE="$_DR/c.json" ACTIONS="$_DR/a.tsv" SNAPSHOTS="$_DR/s.tsv" REJ="$_DR/r.tsv" REJ_OK="$_DR/ok.tsv" UNLOGGED="$_DR/u.tsv" B0JSON="$_DR/b0.json" CHECK_HITS="$_DR/h.tsv" DS_CLASH="$_DR/e.tsv" WEIGHTS_TIER="$_DR/w.tsv" TOPIC_NO_DOWNSTREAM=1 TOPIC_NO_REVIEW=1 python3 "$D/topic.py" create --domain tradfi --title "$1" --keywords 'SOXX,半导体' --rc 纯行情-A定则 --pct 'SOXX=106.1/100' --note "$2" >/dev/null 2>&1; echo $?; }
_now=$(python3 -c 'import time;print(int(time.time()*1000)-300000)'); _old=$(python3 -c 'import time;print(int(time.time()*1000)-3*3600*1000)')
printf '%s\tcreate\t10000090413\t纯行情-A定则\t回归\t-→半导体ETF SOXX盘中涨6%%\n' "$_now" > "$_DR/a.tsv"
n=$((n+1)); { [ "$(_dr '半导体ETF SOXX盘中涨6.1%' '回归:重跑')" != "0" ] && grep -qF $'\tdup_recent_create\t拦\tcreate\t' "$_DR/h.tsv"; } || { echo "❌ retro1217[重复建题]: 5 分钟前已建同标题(数字不同)应拦并记 dup_recent_create"; fail=$((fail+1)); }
n=$((n+1)); [ "$(_dr '半导体ETF SOXX盘中涨6.1%' '重复已核:回归另一道题')" = "0" ] || { echo "❌ retro1217[重复建题]: 备注带「重复已核:」应放行"; fail=$((fail+1)); }
printf '%s\tcreate\t10000090414\t纯行情-A定则\t回归\t-→半导体ETF SOXX盘中涨6%%\n' "$_old" > "$_DR/a.tsv"; : > "$_DR/h.tsv"
n=$((n+1)); [ "$(_dr '半导体ETF SOXX盘中涨6.1%' '回归:3 小时前的同名题不算重跑')" = "0" ] || { echo "❌ retro1217[重复建题]: 超过 120 分钟的同标题不应拦"; fail=$((fail+1)); }
rm -rf "$_DR"

# ── retro1216c(12-16 有人在场,用户「做吧」):白天四处自查问题里的三处脚本修复 ──
_RC=$(mktemp -d)
# ①大盘股对账:NVDA 收跌3.6%/ANT 收涨4.9% 07:00、09:40 都没建——市值前10 3%、bigcap 5% 进漏建对账
printf '%s' '{"floor_pct":3,"names":{"NVDA":["英伟达","NVIDIA"],"ANT":["Anthropic PBC","Anthropic涨"]}}' > "$_RC/mega.json"
printf '%s' '{"floor_pct":5,"other_pct":8,"names":{"MU":["美光","Micron"],"WMT":["沃尔玛"]}}' > "$_RC/big.json"
printf '%s' '{"NVDA":[119.22,123.62,"EQUITY"],"ANT":[129.22,123.21,"EQUITY"],"MU":[104,100,"EQUITY"],"WMT":[94,100,"EQUITY"]}' > "$_RC/q.json"
_ct=$(python3 -c 'import time;print(time.strftime("%Y-%m-%d %H:%M:%S"))')
printf '%s' "[{\"id\":11,\"domain\":\"tradfi\",\"status\":0,\"created_at\":\"$_ct\",\"title\":\"首批约3亿股解禁当日，ANT收涨4.9%创收盘新高\",\"keywords\":\"ANT\"},{\"id\":12,\"domain\":\"tradfi\",\"status\":0,\"created_at\":\"$_ct\",\"title\":\"台湾加权指数盘中一度跌3.3%，连续两日下跌\",\"keywords\":\"台湾加权指数,英伟达,NVDA,WMT\"}]" > "$_RC/b0.json"
printf '[]' > "$_RC/bn.json"; : > "$_RC/ca.tsv"; printf '{"channels":[{"key":"板块矩阵6批","call":"B1[AAPL]"}]}' > "$_RC/ch.json"
_cvc=$(COVERAGE_MEGACAP="$_RC/mega.json" COVERAGE_BIGCAP="$_RC/big.json" B0JSON="$_RC/b0.json" COVERAGE_QUOTES="$_RC/q.json" COVERAGE_BN="$_RC/bn.json" ACTIONS="$_RC/ca.tsv" CHANNELS="$_RC/ch.json" COVERAGE_LOG="$_RC/cv.log" python3 "$D/coverage.py" 2>&1)
n=$((n+1)); { echo "$_cvc" | grep -q '🚨 大盘股 NVDA' && echo "$_cvc" | grep -q '✔ 大盘股 ANT' && echo "$_cvc" | grep -q '🚨 大盘股 WMT' && ! echo "$_cvc" | grep -q '大盘股 MU'; } \
  || { echo "❌ retro1216c[大盘股对账]: NVDA -3.6% 无题应报漏(关键词顺带写了 NVDA 的台股题不算,12-17)、ANT 有题、WMT -6%(bigcap 5%)报漏、MU +4%(<5%)不进,得: $(echo "$_cvc" | grep '大盘股' | tr '\n' ';')"; fail=$((fail+1)); }
# ④当日早前报漏复查带中文名:^TWII 早前报漏,现由中文名题 12 覆盖 → 有题
printf '%s\t指数\t^TWII\t-3.3\t漏\t\n' "$(python3 -c 'import time;print(int(time.time()*1000)-60000)')" > "$_RC/cv2.log"
_cvs=$(COVERAGE_MEGACAP="$_RC/none" COVERAGE_BIGCAP="$_RC/none" B0JSON="$_RC/b0.json" COVERAGE_QUOTES="$_RC/q.json" COVERAGE_BN="$_RC/bn.json" ACTIONS="$_RC/ca.tsv" CHANNELS="$_RC/ch.json" COVERAGE_LOG="$_RC/cv2.log" python3 "$D/coverage.py" 2>&1)
n=$((n+1)); echo "$_cvs" | grep -q '✔ 指数 ^TWII .*有题 12' || { echo "❌ retro1216c[早前报漏带中文名]: ^TWII 应由中文名题 12 覆盖,得: $(echo "$_cvs" | grep TWII)"; fail=$((fail+1)); }
# ③复查时点:标题只写中文公司名时按备注/价格腿里的代码判市场;标题有大写代码不借用;已写收盘数字的不再挂
_rs=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,datetime as dt,io,contextlib
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
now=dt.datetime(2026,12,16,15,20)
a=t.review_slot('朱共山遭证监会立案，协鑫集成跌停、协鑫科技盘中跌25%','协鑫科技,协鑫集成',now,'价格:3800.HK 0.37/前收0.495;002506.SZ 跌停').strftime('%d %H:%M')
b=t.review_slot('据报暂停发运，NVDA盘中跌3.6%','NVDA',now,'对照 2330.TW').strftime('%d %H:%M')
c=t.review_slot('协鑫科技盘中跌25%','协鑫科技',now,'').strftime('%d %H:%M')
f=io.StringIO()
with contextlib.redirect_stdout(f):
    t.auto_review(99,'台湾加权指数盘中跌破35000点后V转，收涨2.1%','台湾加权指数','tradfi')
print(a,'|',b,'|',c,'|','已定稿' in f.getvalue())")
n=$((n+1)); [ "$_rs" = "16 17:00 | 17 07:00 | 17 07:00 | True" ] || { echo "❌ retro1216c[复查时点]: 应 16 17:00 | 17 07:00 | 17 07:00 | True,得 $_rs"; fail=$((fail+1)); }
rm -rf "$_RC"

# ── pure1218(12-18 用户定「脚本拦下、逼合并」):同一交易日同向、没写原因的 tradfi 纯行情单名题不单独成题 ──
_PS=$(mktemp -d)
printf '%s' '{"topics":[{"id":1,"domain":"tradfi","status":0,"title":"AMD收涨12%","keywords":"AMD","created_at":"2026-12-18 15:20:47"},{"id":2,"domain":"tradfi","status":0,"title":"ORCL收跌5%","keywords":"ORCL","created_at":"2026-12-18 07:10:00"},{"id":3,"domain":"tradfi","status":0,"title":"据报获大单，MU收涨7%","keywords":"MU","created_at":"2026-12-18 07:10:00"},{"id":4,"domain":"tradfi","status":0,"title":"NBIS收涨11%","keywords":"NBIS","created_at":"2026-12-17 07:10:00"},{"id":5,"domain":"tradfi","status":0,"title":"芯片股续涨，SOXX收涨8.7%","keywords":"SOXX","created_at":"2026-12-18 07:10:00"}]}' > "$_PS/b0.json"
printf '%s\n' $'1\tcreate\t1\t纯行情-A定则\tx\t-→AMD收涨12%' $'2\tcreate\t2\t纯行情-A定则\tx\t-→ORCL收跌5%' $'3\tcreate\t3\t有诱因-多源\tx\t-→据报获大单，MU收涨7%' $'4\tcreate\t4\t纯行情-A定则\tx\t-→NBIS收涨11%' $'5\tcreate\t5\t纯行情-A定则\tx\t-→芯片股续涨，SOXX收涨8.7%' > "$_PS/a.tsv"
_ps=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,time
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
now=time.mktime(time.strptime('2026-12-18 15:30:00','%Y-%m-%d %H:%M:%S'))
f=lambda ti,kw,rc='纯行情-A定则',n='',ex=None:t.pure_single_merge('tradfi',rc,ti,kw,n,now,'$_PS/b0.json','$_PS/a.tsv') is not None
print(f('CBRS收涨11%','CBRS'), f('CBRS收涨11%','CBRS',n='单独成题:非芯片'), f('CBRS收涨11%','CBRS',rc='有诱因-多源'),
      f('INTC收跌6%','INTC'), f('光模块股齐涨，CRDO收涨16%、AAOI收涨12%','CRDO'), f('软银集团收涨11%','软银集团,9984.T'),
      f('XYZ收涨10%','XYZ'))
# 改:ORCL 收跌同日同向 → 拦;NBIS 隔天 → 不算;MU 有诱因 → 不算(只留 1 号 AMD 命中)
print(t.pure_single_merge('tradfi','纯行情-A定则','INTC收跌6%','INTC','',now,'$_PS/b0.json','$_PS/a.tsv') is not None)")
n=$((n+1)); [ "$_ps" = $'True False False True False False True\nTrue' ] || { echo "❌ pure1218[纯行情单名并题]: 得 $(echo $_ps)"; fail=$((fail+1)); }
_p2=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,time,json
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
now=time.mktime(time.strptime('2026-12-18 15:30:00','%Y-%m-%d %H:%M:%S'))
b=json.load(open('$_PS/b0.json'));b['topics']=[x for x in b['topics'] if x['id'] in (3,4,5)];json.dump(b,open('$_PS/b1.json','w'))
print(t.pure_single_merge('tradfi','纯行情-A定则','CBRS收涨11%','CBRS','',now,'$_PS/b1.json','$_PS/a.tsv'))")
n=$((n+1)); [ "$_p2" = "None" ] || { echo "❌ pure1218[有诱因/隔天不算]: MU 有诱因、NBIS 隔天、SOXX 指数题,都不该拦,得 $_p2"; fail=$((fail+1)); }
rm -rf "$_PS"

# ── retro1218(12-18 有人在场,用户「改」):美股个股行只认本次行情所在交易日及之后建的题(AMD 12-17 +11.6% 被 12-16 SOXX 题盖住) ──
_sd=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,datetime as dt
s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
from zoneinfo import ZoneInfo
sess=c._et_date(int(dt.datetime(2026,12,17,16,0,tzinfo=ZoneInfo('America/New_York')).timestamp()))
old={'id':388,'domain':'tradfi','title':'半导体ETF SOXX盘中涨5.1%，CBRS涨13%领涨','keywords':'SOXX,AMD,CBRS','created_at':'2026-12-16 23:14:49'}
new={'id':433,'domain':'tradfi','title':'AMD收涨12%','keywords':'AMD','created_at':'2026-12-18 07:10:00'}
pre={'id':500,'domain':'tradfi','title':'芯片股盘前走高，AMD盘前涨4%','keywords':'AMD','created_at':'2026-12-17 20:05:00'}
a=c.covered('AMD',set(),[old],[],11.6,10,session_day=sess)[0]
b=c.covered('AMD',set(),[old,new],[],11.6,10,session_day=sess)
d=c.covered('AMD',set(),[old],[],11.6,10)[0]
e=c.covered('AMD',set(),[pre],[],11.6,10,session_day=sess)[0]
print(sess, c.topic_us_day(old), a, b[0], b[1], d, e)")
n=$((n+1)); [ "$_sd" = "2026-12-17 2026-12-16 None 有题 433 有题 有题" ] || { echo "❌ retro1218[个股行跨交易日]: 应 2026-12-17 2026-12-16 None 有题 433 有题 有题(前日题不算/当日题算/无交易日信息照旧/当日盘前题算),得 $_sd"; fail=$((fail+1)); }

# ── retro1219n(12-19 16:00 自审):美股个股行的弃建备注也只认本次行情所在交易日及之后写的(BTDR 12-18 +12% 被 12-17 弃建盖住) ──
_nd=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,datetime as dt
s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
from zoneinfo import ZoneInfo
ts=lambda *a:int(dt.datetime(*a,tzinfo=ZoneInfo('America/New_York')).timestamp()*1000)
sess=c._et_date(ts(2026,12,18,16,0)/1000)
old='弃建|BTDR|回落线内+10.3→<10%,板块已由加密矿企股题承接|2026-12-17'
new='弃建|BTDR|收涨12.1%无诱因,小盘|2026-12-18'
c.NOTE_TS.update({old:ts(2026,12,17,13,47),new:ts(2026,12,19,3,0)})
a=c.covered('BTDR',set(),[],[old],12.1,10,session_day=sess)[0]
b=c.covered('BTDR',set(),[],[old,new],12.1,10,session_day=sess)[0]
d=c.covered('BTDR',set(),[],[old],12.1,10)[0]
e=c.covered('BTDR',set(),[],['弃建|BTDR|+11%无诱因'],12.1,10,session_day=sess)[0]
print(a,b,d,e)")
n=$((n+1)); [ "$_nd" = "None 弃建 弃建 弃建" ] || { echo "❌ retro1219n[弃建跨交易日]: 应 None 弃建 弃建 弃建(前日弃建不算/当日弃建算/无交易日信息照旧/查不到写入时刻照旧),得 $_nd"; fail=$((fail+1)); }

# numcode1221(12-21 用户点名 10000004450):标题里的亚股数字代码 → FAIL 数字代码;公司名写法放行
for _t in '台积电选址德州建设新芯片园区，2454.TW涨6.1%、2330.TW涨3.1%' '海力士000660.KS收跌11%' '尼得科6594.T跌停'; do
  n=$((n+1)); python3 "$D/lint.py" title "$_t" tradfi 2>/dev/null | grep -q '^FAIL	数字代码' || { echo "❌ numcode1221: 「$_t」应判 FAIL 数字代码"; fail=$((fail+1)); }
done
for _t in '联发科涨5.9%、台积电涨3.3%' '标普500收涨1.2%' 'BTC涨5%报12345.6'; do
  n=$((n+1)); python3 "$D/lint.py" title "$_t" tradfi 2>/dev/null | grep -q '数字代码' && { echo "❌ numcode1221: 「$_t」不应判数字代码"; fail=$((fail+1)); }
done
# cutchan1222(12-22 用户定「低产出通道可以砍掉」):鲸鱼/OI/国债三条退役,不得再进清单;经济日历与推特双栈有产出,不许顺手砍掉
n=$((n+1)); python3 -c "
import json;k={c['key'] for c in json.load(open('$D/channels.json'))['channels']}
assert not k & {'Wave5鲸鱼','okx-OI','国债DGS'}, k
assert {'econ日历','A1主栈','A1科技栈','okx涨榜','okx跌榜'} <= k, k" 2>/dev/null || { echo "❌ cutchan1222: 退役通道又进清单,或有产出的通道被砍"; fail=$((fail+1)); }
# idxmember1229(12-29 用户定):「纳入/剔出某指数」的个股题按个股判档,不当指数题;真指数题照旧 A
_im=$(cd "$D" && python3 - <<'PYIM'
import weight
bad=[]
for t,w in (('IonQ将纳入标普中型股400指数，夜盘涨5.9%','C'),('将纳入标普500指数，Rocket收涨3.4%','C'),('Bloom Energy将纳入标普500,BE收涨7.4%','C'),
            ('SNDK纳入标普100生效，再平衡日收涨11%','B'),('CoreWeave被移出纳指100，盘后跌5.2%','C'),('标普500将纳入Rocket，盘前涨6%','C'),
            ('英伟达纳入道指，收涨3.5%','A'),('标普500收涨1.2%，再创新高','A'),('纳指收跌2.6%，CoreWeave被移出纳指100','A'),
            ('纳指期货盘前跌1.5%','A'),('资金进入标普500 ETF，SPY收涨2.1%','A')):
    g=weight.classify('tradfi',t)[0]
    if g!=w: bad.append(f'{t}:{g}≠{w}')
print('|'.join(bad))
PYIM
)
n=$((n+1)); [ -z "$_im" ] || { echo "❌ idxmember1229: $_im"; fail=$((fail+1)); }
# safewarn1229(12-29 用户定,第三周抽查 14807):催用户撤资的安全警告算硬事件,不进机械撤命令;普通观点题、机构减持不受影响
_sw=$(cd "$D" && python3 -W ignore - <<'PYSW'
import lint
bad=[t for t in ('JUSTIN DRAKE：Tornado Cash数日内需撤资','TORNADO CASH撤资提醒，BN254曲线被指不安全','以太坊研究员警告 BN254 曲线安全性失效，建议 Tornado Cash 用户有序撤出资产','BULLPENFI安全存疑，Ansem建议撤资') if not lint.hard_event(t)]
bad+=[t for t in ('分析师：ETH后市仍看多','阿联酋资方退出World Liberty，WLFI涨7.6%','某基金从比特币ETF撤资12亿美元') if lint.hard_event(t)]
print('|'.join(bad))
PYSW
)
n=$((n+1)); [ -z "$_sw" ] || { echo "❌ safewarn1229: $_sw"; fail=$((fail+1)); }
# readtime1223(12-23 用户定「改耗时核对」):读价时间晚于现在 2~120 分钟 → 拦;当地时间/计划时间/早于现在 → 放行;耗时按 run_ts 算
_rt=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,sys,io,contextlib,time
sys.path.insert(0,'.')
with contextlib.redirect_stdout(io.StringIO()):
  s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
  s=u.spec_from_file_location('l','lark-push.py');l=u.module_from_spec(s);s.loader.exec_module(l)
T=lambda h,m:time.mktime((2026,12,23,h,m,30,0,0,-1))
F=lambda n,h,m:bool(t.future_read_time(n,T(h,m)))
bad=[('币安ONDOUSDT 07:27读数 0.16',7,11),('币安SKYAIUSDT 07:30 0.12703/24h前0.05264',7,11),('23:30复测长桥 RIVN 13.655',23,23),('长桥 23:20 COHR -13.3%',23,17),('现价0.24取自15:20',15,10)]
ok=[('币安ONDOUSDT 07:10读数 0.16',7,11),('雅虎quote时间戳 16:18(KST,=15:18 CST)',15,20),('长桥 16:00 ET 收盘价',15,20),('MSN/长桥 12-17 15:42Z 首次覆盖',15,21),('21:30 公布 PCE,挂 20:00 轮复测',19,0),('复测:-2.29%/-2.21%',23,0),('长桥 23:58 读',0,5),('',9,0)]
print(sum(F(*x) for x in bad),sum(F(*x) for x in ok))
r=int(T(7,5)*1000)
print('耗时 12 分钟（07:05 开跑 → 07:17 推送）' in l.elapsed_line(r,r+12*60000))" 2>/dev/null | tr '\n' ' ')
n=$((n+1)); [ "$_rt" = "5 0 True " ] || { echo "❌ readtime1223: 应为「5 0 True」,得「$_rt」"; fail=$((fail+1)); }
n=$((n+1)); grep -q "check='future_read_time'" "$D/topic.py" && grep -q "print(elapsed_line(pl\['run_ts'\]))" "$D/lark-push.py" || { echo "❌ readtime1223: 未接到写入口/推送出口"; fail=$((fail+1)); }
# ── weekly1219(12-19 周报 W51 有人在场,用户批):权威事件匹配/TSLA 核心池/门槛漏词/撤题比对抹数字/bn:/并题分市场 ──
_w51=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,sys,io,contextlib
sys.path.insert(0,'.')
with contextlib.redirect_stdout(io.StringIO()):
  s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
import weight
R=t.AUTH_RE
a=bool(R.search('补诱因:权威事件:监管正式裁决(FDA完整回复函CRL)+一手源FDA CRL公开库')) and not R.search('权威事件:据报收购+彭博')
b=weight.classify('tradfi','财报超预期，TSLA收涨6.2%')[0]=='B'
c=t.tradfi_floor('tradfi','A股机器人概念十余股涨停，双环传动涨停、拓普集团收涨7.8%','有诱因') is None and t.tradfi_floor('tradfi','英国央行意外维持利率4%不变，英镑短线跌0.5%','有诱因') is None and t.tradfi_floor('tradfi','财报超预期，JBL涨4%','有诱因') is not None
import json,tempfile,os
f=tempfile.NamedTemporaryFile('w',suffix='.json',delete=False);json.dump({'topics':[{'id':9,'title':'X收涨7.8%'},{'id':8,'title':'MU收涨7%'}]},f);f.close()
d=t.cull_title_drift({'id':9,'title':'X收涨7.9%'},'',b0_path=f.name) is None and t.cull_title_drift({'id':8,'title':'MRVL收涨7%'},'',b0_path=f.name) is not None
os.unlink(f.name)
m=re=t.re.match
e=t._mkt({'title':'三星电子收涨8%','keywords':'005930.KS','domain':'tradfi'})=='KR' and t._mkt({'title':'港股泡泡玛特收涨9%','keywords':'9992.HK','domain':'tradfi'})=='HK' and t._mkt({'title':'AMD收涨12%','keywords':'AMD','domain':'tradfi'})=='US'
t.pct=None
import pct; pct._curl=lambda url:{'lastPrice':'2','openPrice':'1','closeTime':int(__import__('time').time()*1000)}
pct.stale_min=lambda d:None
with contextlib.redirect_stdout(io.StringIO()):
  g=t.expand_bn(['ETH=bn:ETHUSDT','以太坊=bn:eth'])==['ETH=2/1','以太坊=2/1']
print(a,b,c,d,e,g)")
n=$((n+1)); [ "$_w51" = "True True True True True True" ] || { echo "❌ weekly1219[权威事件/TSLA核心池/门槛漏词/撤题抹数字/并题分市场/bn:]: 应全 True,得 $_w51"; fail=$((fail+1)); }
# weekly1219b:note 的 rc 简称「自审/自审七查/自纠」自动记「自审发现」;prune 零拦截不列亲定名单
_LW=$(mktemp -d)
ACTIONS="$_LW/a.tsv" REJ="$_LW/r.tsv" "$D/log-action.sh" note - 自纠 "回归:别名" >/dev/null 2>&1
printf '%s\tprice_only\t拦\tcreate\t-\tx\n' "$(( $(date +%s) - 40*86400 ))000" > "$_LW/kh.tsv"
_pp=$(cd "$D" && CHECK_HITS="$_LW/kh.tsv" GATE_USAGE="$_LW/gu.tsv" USER_PINNED="$_LW/pin.tsv" python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('r','retro.py');r=u.module_from_spec(s);s.loader.exec_module(r)
open('$_LW/pin.tsv','w').write('x\tlowvol\n')
r.zero_hit_checks=lambda days=30,now=None:['lowvol','foo_check']
r.user_pinned=lambda:{'lowvol'}
L='\n'.join(r.prune(30))
print('foo_check' in L, '、lowvol' not in L and ':lowvol' not in L)")
n=$((n+1)); [ "$(cut -f4,5 "$_LW/a.tsv" 2>/dev/null)" = $'自审发现\t自纠|回归:别名' ] && [ "$_pp" = "True True" ] \
  || { echo "❌ weekly1219b[rc简称别名/prune不列亲定]: 台账「$(cut -f4,5 "$_LW/a.tsv" 2>/dev/null)」prune「$_pp」"; fail=$((fail+1)); }
rm -rf "$_LW"

# ── oldfactor1219(12-19 用户定,盲审 W51 第 9 题 NVDA 归因点名):旧因子+随板块不得写成单名诱因 ──
_of=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,sys,io,contextlib,datetime
sys.path.insert(0,'.')
with contextlib.redirect_stdout(io.StringIO()):
  s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
now=datetime.datetime(2026,12,17,17,5).timestamp(); f=t.old_factor_sector
n='归因三问②因子12-16已出(彭博),当日同向收涨3.4%'; T='Anthropic洽谈借款购芯片，NVDA收涨12%'
r=[bool(f('tradfi','有诱因-多源',T,n,now)), bool(f('tradfi','有诱因-多源',T,n+';板块对照:费半 +7.33%',now)),
   f('tradfi','有诱因-多源',T,n+';板块对照:费半 +4%',now) is None,
   f('tradfi','有诱因-多源',T,n+';板块对照:费半 +7.33%;新进展:12-17高盛阿波罗确认170亿美元债务协议',now) is None,
   f('tradfi','有诱因-多源','X，NVDA收涨12%','因子12-17已出',now) is None,
   f('crypto','有诱因-多源','X，ETH涨12%',n,now) is None,
   f('tradfi','有诱因-多源','X，NVDA收跌6%',n+';板块对照:费半 +2%',now) is None]
print(all(r), r)")
n=$((n+1)); case "$_of" in True*) ;; *) echo "❌ oldfactor1219[旧因子+随板块]: 应全 True,得 $_of"; fail=$((fail+1));; esac
# ── extreme1219(12-19 用户定,看板 #1「ANT收涨13%」):没法并题的单名纯行情题,创近期新高/新低须写进标题 ──
_px=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,sys,io,contextlib
sys.path.insert(0,'.')
with contextlib.redirect_stdout(io.StringIO()):
  s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
f=t.pure_single_extreme; R='纯行情-A定则'
ipo=lambda s:[(90+i,80+i,85+i) for i in range(20)]+[(156,140,155)]          # 上市 21 天,今天越过全部
yr=lambda s:[(10,9,9.5)]*259+[(13.62,12,13.5)]                                 # 一年 260 根,今天越过全部
q3=lambda s:[(20,9,9.5)]*200+[(10,9,9.5)]*60+[(11,9,10.8)]                     # 只越过近 60 根
no=lambda s:[(20,9,9.5)]*60+[(15,9,10.8)]                                      # 没越过
lo=lambda s:[(10,5,9.5)]*200+[(10,9,9.5)]*60+[(9,7,7.2)]                       # 跌且只创三个月新低
def bad(s): raise OSError('x')
g=lambda T,k,b,n='',d='tradfi',r=R: f(d,r,T,k,n,bars_of=b)
r=['上市以来新高' in (g('ANT收涨13%',['ANT','Anthropic'],ipo) or ('',''))[1],
   '一年新高' in (g('BB收涨9%',['BB'],yr) or ('',''))[1],
   '三个月新高' in (g('X收涨12%',['XYZ'],q3) or ('',''))[1],
   g('X收涨12%',['XYZ'],no) is None,
   '三个月新低' in (g('X收跌24%',['XYZ'],lo) or ('',''))[1],
   g('ANT收涨13%，创上市以来新高',['ANT'],ipo) is None,
   g('ANT收涨13%',['ANT'],ipo,'新高已核:当日先创新高后回落') is None,
   g('ANT盘前涨13%',['ANT'],ipo) is None,
   g('ANT收涨13%',['ANT'],ipo,r='有诱因-多源') is None,
   g('存储股齐涨，SNDK涨9%、MU涨6%',['SNDK','MU'],ipo) is None,
   g('ANT收涨13%',['ANT'],bad)[0]=='WARN',
   '上市以来新高' in (g('ANT收涨13%',['Anthropic'],ipo) or ('',''))[1]]   # 关键词只写公司名,代码从标题取
print(all(r), r)")
n=$((n+1)); case "$_px" in True*) ;; *) echo "❌ extreme1219[单名纯行情写近期新高]: 应全 True,得 $_px"; fail=$((fail+1));; esac
# ── ban1225(12-25 用户定,看板 #3「Bitdeer收涨12%」):只有价格的单只股票不建、不放行、不许改成这样 ──
_bn=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,sys,io,contextlib
sys.path.insert(0,'.')
with contextlib.redirect_stdout(io.StringIO()):
  s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
f=t.pure_single_ban; R='纯行情-A定则'; E='有诱因-多源'
bad=[f('tradfi',R,x) for x in ('Bitdeer收涨12%','BTDR收涨12%','Bloom Energy收涨18%','Lasertec盘中涨10.8%','现代汽车盘中涨13%','港股智谱盘中跌11%','AMD收涨12%，盘后再涨3%','ANT盘前涨13%')]+[f('tradfi',E,'Bitdeer收涨12%'),f('tradfi','','CoreWeave Inc.涨7.3%'),f('tradfi',R,'BTDR收涨12%','单独成题:非芯片'),f('tradfi',R,'BTDR收涨12%','新高已核:x')]
ok=[f('tradfi',R,x) for x in ('ANT收涨13%，创上市以来新高','芯片设计软件股CDNS收跌14%、SNPS收跌11%','CDNS收跌14%、SNPS收跌11%','台股加权指数收跌3.6%','现货黄金跌3.3%','光模块股齐涨，CRDO收涨16%、AAOI收涨12%')]
ok+=[f('tradfi',E,x) for x in ('Commerce.com获Haveli现金收购，收涨28%','ANT收涨11%，市值重回2万亿美元','日产获丰田供货收涨13%','特朗普将签芯片出口法案，A股稀土走强，盛和资源涨停')]
ok+=[f('crypto',R,'BTC 24小时涨6.3%'),f('tradfi',R,'BTDR收涨12%','用户点名建:把这条补上')]
print(all(bad) and not any(ok), [bool(x) for x in bad],[bool(x) for x in ok])")
n=$((n+1)); case "$_bn" in True*) ;; *) echo "❌ ban1225[只有价格的个股不进榜]: 前组应全拦、后组应全放,得 $_bn"; fail=$((fail+1));; esac
# ── major1225(12-25 用户定,看板 #4 BTC、#5 ZEC 并排):主流币同向纯行情 8 小时内并成一道 ──
_MM=$(mktemp -d); echo '{"topics":[{"id":7,"status":3}]}' > "$_MM/b0.json"
_mm=$(cd "$D" && env -u TS_CRYPTO_LINE python3 -W ignore -c "
import importlib.util as u,sys,io,contextlib
sys.path.insert(0,'.')
with contextlib.redirect_stdout(io.StringIO()):
  s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
R='纯行情-A定则'; NOW=1800000000; H=3600
def g(rows,T,k='',n='',rc=R,d='crypto'):
  open('$_MM/a.tsv','w').write(''.join('\t'.join([str(int((NOW-h*H)*1000)),a,i,r,'x',x])+'\n' for h,a,i,r,x in rows))
  return t.pure_major_merge(d,rc,T,k,n,NOW,'$_MM/b0.json','$_MM/a.tsv')
B=(1,'create','5',R,'-→BTC 24小时涨6.3%，币安合约成交114亿美元'); Z='ZEC 24小时涨11%，币安合约成交16亿美元'
bad=[g([B],Z,'ZEC'), g([B],'ETH 24小时涨7.5%，币安合约成交90亿美元','ETH'),
     g([(1,'create','5',R,'-→'+Z)],'BTC 24小时涨6.3%','BTC'),
     g([B,(0.5,'update','5','承接更新','BTC→圣诞行情：BTC 24小时涨4.1%、ZEC涨13%')],'ETH 24小时涨7.5%','ETH')]
ok=[g([B],'ZEC 24小时跌11%','ZEC'), g([B],'SKYAI 24小时涨141%，币安合约成交5.8亿美元','SKYAI'),
    g([(9,)+B[1:]],Z,'ZEC'), g([B,(0.5,'cull','5','x','-')],Z,'ZEC'), g([(1,'create','7',R,B[4])],Z,'ZEC'),
    g([B],Z,'ZEC','单独成题:ZEC 另有协议事件'), g([B],Z,'ZEC',rc='有诱因-多源'), g([(1,'create','6','有诱因-多源',B[4])],Z,'ZEC'),
    g([(1,'create','8',R,'-→SKYAI 24小时涨141%，币安合约成交5.8亿美元')],Z,'ZEC'), g([],Z,'ZEC')]
v=t.crypto_vol_desc
ok+=[v(R,'crypto','圣诞行情：BTC 24小时涨4.1%、ZEC涨13%','发布时数据:x')]; bad+=[v(R,'crypto','BTC 24小时涨6.3%','x'), v(R,'crypto','BTC 24小时涨4.1%、ZEC涨13%','')]
print(all(bad) and not any(ok), [bool(x) for x in bad],[bool(x) for x in ok])")
n=$((n+1)); case "$_mm" in True*) ;; *) echo "❌ major1225[主流币同向并题]: 前组应全拦、后组应全放,得 $_mm"; fail=$((fail+1));; esac
rm -rf "$_MM"
# ── retro1201b(用户「拆吧」):下游错标按原因拆细类;撞名表前缀学习放到 2 字母(HPE→HP) ──
_DS2=$(mktemp -d)
printf '%s\n' $'1795000000000\tCHAINFLIP\tFLP\t手工\t1\t' $'1795000000001\t比特币矿企\tBTC\t手工\t2\t' > "$_DS2/clash.tsv"
printf '%s\n' $'1795000000002\t\t9\t误报更正\t生态相关' > "$_DS2/dl.tsv"
n=$((n+1)); DS_CLASH="$_DS2/clash.tsv" DOWNSTREAM_LOG="$_DS2/dl.tsv" python3 - <<'EOF' || { echo "❌ retro1201b[下游错标拆类]: 原因细类判错(见上)"; fail=$((fail+1)); }
import importlib.util as u,os
s=u.spec_from_file_location('retro',os.path.expanduser('~/.trend-scout/retro.py'));r=u.module_from_spec(s);s.loader.exec_module(r)
cl=r._clash_map()
want={'下游挂到 FER,本题标的 FERG':'代码前缀撞','下游挂到 DOODLE,本题标的 DOOD':'代码前缀撞','下游挂到 FLP,本题标的 FLIP':'名称撞',
      '下游挂到 BTC,本题标的 BTDR,CIFR':'中文词带偏','下游挂到 OPTIMUS,本题标的 TSLA,特斯拉':'名称撞','下游挂到 $HUT,本题标的 BTC':'检测器误报',
      '下游挂到 ENS,本题标的 ULBI':'未定位'}
got={t:r.ds_cause(t,cl) for t in want}
assert got==want, got
E=lambda i,tid,ts,t:{'ts':ts,'eid':i,'cls':'下游错标','tid':tid,'text':t,'src':'下游回读','day':''}
errs={'a':E('a','5',1,'下游挂到 FER,本题标的 FERG'),'b':E('b','5',2,'下游挂到 FER,本题标的 FERG'),'c':E('c','9',3,'下游挂到 SUI,本题标的 BLUE')}
r.ds_split(errs)
assert [errs[k]['cls'] for k in 'abc']==['下游错标·代码前缀撞','下游错标·同题未修好','下游错标·检测器误报'], [errs[k]['cls'] for k in 'abc']
assert '下游错标·检测器误报' in r.GREEN_CLASSES
EOF
_dsl=$(cd "$D" && DS_CLASH="$_DS2/c2.tsv" python3 -c "
import downstream as d
print(d.learn_clash({'id':'7','keywords':'HPE,慧与','original_title':'慧与指引上调，HPE盘后涨9%','title':'HPE up 9%'},['HP']))" 2>&1)
n=$((n+1)); echo "$_dsl" | grep -q '「HPE」→ HP' || { echo "❌ retro1201b[撞名表2字母]: HPE→HP 应自动学进撞名表,得 $_dsl"; fail=$((fail+1)); }
rm -rf "$_DS2"

# ── retro1201c(每晚复盘):减法②按触发条件数豁免——11-21 前旧行(预告题/状态修正/改数字-定稿)不算靠豁免过 ──
_RW=$(mktemp -d)
printf '%s\n' "$(( $(date +%s)*1000 - 86400000 ))	succession_price_leg	豁免	create	1	预告题" "$(( $(date +%s)*1000 - 86400000 ))	succession_price_leg	豁免	update	2	状态修正" "$(( $(date +%s)*1000 - 86400000 ))	succession_price_leg	豁免	update	3	预告题" "$(( $(date +%s)*1000 - 86400000 ))	succession_price_leg	拦	update	4	承接更新" "$(( $(date +%s)*1000 - 86400000 ))	tradfi_floor	豁免	create	5	有诱因-多源" "$(( $(date +%s)*1000 - 86400000 ))	tradfi_floor	豁免	create	6	有诱因-多源" "$(( $(date +%s)*1000 - 86400000 ))	tradfi_floor	拦	create	7	有诱因-多源" > "$_RW/h.tsv"
_rwo=$(cd "$D" && CHECK_HITS="$_RW/h.tsv" GATE_USAGE="$_RW/g.tsv" GATES="$_RW/nogates" python3 -c 'import retro; print("\n".join(retro.prune(errs={},fixes={})))' 2>&1)
n=$((n+1)); { ! echo "$_rwo" | grep -q '② succession_price_leg' && echo "$_rwo" | grep -q '② tradfi_floor:拦 1 次、靠豁免过 2 次'; } || { echo "❌ retro1201c[减法②口径]: 非承接更新的豁免不应计入 succession_price_leg,其它检查照算,得: $(echo "$_rwo" | grep '②')"; fail=$((fail+1)); }
rm -rf "$_RW"

# light1203(12-03 用户定新排班 v3.7.46):轻扫只取 light=true 通道、不含推特列表;checklist.sh mode 只认当天 mode=首扫 归档,轻扫不算;digest 轻扫窗口=距上轮 4–12h
_LT=$(mktemp -d)
n=$((n+1)); CHECKLIST="$_LT/c.tsv" CHECKLOG="$_LT/l.tsv" "$D/checklist.sh" start 轻扫 >/dev/null 2>&1 \
  && grep -q '^漏建对账' "$_LT/c.tsv" && grep -q '^B0机审' "$_LT/c.tsv" && ! grep -q '^A1' "$_LT/c.tsv" && ! grep -q '^板块矩阵' "$_LT/c.tsv" && head -1 "$_LT/c.tsv" | grep -q 'mode=轻扫' \
  || { echo "❌ light1203a: start 轻扫 应只含 light 通道(有 B0机审/漏建对账,无 A1/板块矩阵)"; fail=$((fail+1)); }
_t0=$(python3 -c "import time;print(int(time.mktime(time.strptime('2026-12-03 07:00','%Y-%m-%d %H:%M')))*1000)")
printf '# mode=刷新 ts=%s src=x\nB0\t✅(1)\n---\n# mode=轻扫 ts=%s src=x\nB0\t✅(1)\n---\n' "$((_t0-28800000))" "$_t0" > "$_LT/l.tsv"
_m1=$(CHECKLOG="$_LT/l.tsv" CHECKLIST_TODAY=2026-12-03 "$D/checklist.sh" mode)
printf '# mode=首扫 ts=%s src=x\nB0\t✅(1)\n---\n' "$((_t0+9600000))" >> "$_LT/l.tsv"
_m2=$(CHECKLOG="$_LT/l.tsv" CHECKLIST_TODAY=2026-12-03 "$D/checklist.sh" mode)
n=$((n+1)); [ "$_m1 $_m2" = "首扫 刷新" ] || { echo "❌ light1203b: 当天只有轻扫/昨晚刷新应判首扫、有首扫后判刷新,得 $_m1 $_m2"; fail=$((fail+1)); }
printf '1000000000000\n' > "$_LT/r.txt"
# 12-06:digest.py 不进 Evose 包(影子试跑中)——沙箱里没有就跳过这条,否则 Evose close 跑回归必挂(发布 2026-12-06a 前实测)
if [ -f "$D/digest.py" ]; then
_wh=$(cd "$D" && REFRESH_FILE="$_LT/r.txt" python3 -c "
import digest as g;L=1000000000000;H=3600000
print(g.window_hours('首扫',L),g.window_hours('刷新',L),g.window_hours('轻扫',L+8*H-60000),g.window_hours('轻扫',L+H),g.window_hours('轻扫',L+30*H),g.window_hours('刷新',L+7*H),g.window_hours('刷新',L+4*H+45*60000))" 2>&1)
n=$((n+1)); [ "$_wh" = "24 4 8 4 12 7 5" ] || { echo "❌ light1203c/q2_1206: digest 窗口应为 24 4 8 4 12 7 5(刷新也按距上一轮收尾夹 4–12h),得 $_wh"; fail=$((fail+1)); }
fi
printf '# mode=首扫 ts=%s src=x\nB0\tTODO\n' "$(( $(date +%s)000 - 1800000 ))" > "$_LT/busy.tsv"
CHECKLIST="$_LT/busy.tsv" CHECKLOG="$_LT/l.tsv" "$D/checklist.sh" start 轻扫 >/dev/null 2>&1; _b1=$?
printf '# mode=首扫 ts=%s src=x\nB0\tTODO\n' "$(( $(date +%s)000 - 9000000 ))" > "$_LT/old.tsv"
CHECKLIST="$_LT/old.tsv" CHECKLOG="$_LT/l.tsv" "$D/checklist.sh" start 轻扫 >/dev/null 2>&1; _b2=$?
n=$((n+1)); [ "$_b1 $_b2" = "3 0" ] && head -1 "$_LT/busy.tsv" | grep -q 'mode=首扫' && head -1 "$_LT/old.tsv" | grep -q 'mode=轻扫' \
  || { echo "❌ light1203d: 30 分钟前的未归档清单应拒开跑(3)且不覆盖,150 分钟前的应覆盖(0),得 $_b1 $_b2"; fail=$((fail+1)); }
rm -rf "$_LT"
# light1205e(12-05 周报通读):轻扫收尾只写 last-refresh,不写 last-full-refresh;完整轮两份都写(A1 --since 读后者,免得漏「完整轮→轻扫」之间的推)
_LT=$(mktemp -d); printf '# mode=刷新 ts=1\n# mode=轻扫 ts=2\n' > "$_LT/l.tsv"
CHECKLIST_FILE="$_LT/none" CHECKLOG="$_LT/l.tsv" REFRESH_FILE="$_LT/r.txt" FULL_REFRESH_FILE="$_LT/f.txt" "$D/log-snapshot.sh" refresh >/dev/null 2>&1
printf '# mode=首扫 ts=3\n' >> "$_LT/l.tsv"
CHECKLIST_FILE="$_LT/none" CHECKLOG="$_LT/l.tsv" REFRESH_FILE="$_LT/r.txt" FULL_REFRESH_FILE="$_LT/f.txt" "$D/log-snapshot.sh" refresh >/dev/null 2>&1
n=$((n+1)); [ "$(wc -l < "$_LT/r.txt" | tr -d ' ') $(wc -l < "$_LT/f.txt" 2>/dev/null | tr -d ' ')" = "2 1" ] && grep -q 'last-full-refresh.txt 末行' "$D/channels.json" \
  || { echo "❌ light1205e: 轻扫只应写 last-refresh(2 行)、完整轮才写 last-full-refresh(1 行),且 A1 --since 应读 last-full-refresh"; fail=$((fail+1)); }
rm -rf "$_LT"
# packet1205(12-05 周报通读):送审包早于复审结果落盘,不得被当成本轮复审产物(群里三轮误报复审不合格)
_LT=$(mktemp -d); cp -Rp "$D/tests/lark-fixtures" "$_LT/fx"; _M="$_LT/fx/reports/review-20260903-0940-merged.txt"
_r0=$(python3 "$D/lark-push.py" render 1788399480000 --fixture "$_LT/fx" 2>/dev/null | grep -m1 '· .*复审')
printf '送审包\n' > "$_LT/fx/reports/review-packet-20260903-0940.md"; printf '送审包\n' > "$_LT/fx/reports/review-20260903-0940.md.packet"
python3 -c 'import os,sys; t=os.path.getmtime(sys.argv[1])-60; [os.utime(f,(t,t)) for f in sys.argv[2:]]' "$_M" "$_LT/fx/reports/review-packet-20260903-0940.md" "$_LT/fx/reports/review-20260903-0940.md.packet"
_r1=$(python3 "$D/lark-push.py" render 1788399480000 --fixture "$_LT/fx" 2>/dev/null | grep -m1 '· .*复审')
n=$((n+1)); [ -n "$_r0" ] && [ "$_r0" = "$_r1" ] || { echo "❌ packet1205: 送审包不应改变复审判定,前「$_r0」后「$_r1」"; fail=$((fail+1)); }
rm -rf "$_LT"
# head1226(12-26 用户定,盲审 W52 第 16、9 题):头部发言人观点题按缺价格腿/灌水撤要拦(topic.py 与 b0-cull 同判);撤题备注一律以『当时标题』开头(含 -T)
_LT=$(mktemp -d)
printf '{"topics":[{"id":99061,"domain":"crypto","title":"「大空头」Michael Burry拟择机做空Anthropic","keywords":"ANT","status":1,"created_at":"%s","closed_ts":%s},{"id":99062,"domain":"tradfi","title":"Oracle算力集群获高价承租，ORCL涨4.4%%","keywords":"ORCL","status":1,"created_at":"%s","closed_ts":%s}]}' "$(date '+%F %T')" "$(( $(date +%s)000 + 80000000 ))" "$(date '+%F %T')" "$(( $(date +%s)000 + 80000000 ))" > "$_LT/c.json"
_hc(){ CONSOLE_FAKE="$_LT/c.json" ACTIONS="$_LT/a.tsv" SNAPSHOTS="$_LT/s.tsv" REJ="$_LT/r.tsv" UNLOGGED="$_LT/u.tsv" CHECK_HITS="$_LT/h.tsv" python3 -W ignore "$D/topic.py" cull "$@" 2>&1; }
_h1=$(_hc --id 99061 --rc 缺价格腿 --note '标题无价格腿' --dry)
n=$((n+1)); printf '%s' "$_h1" | grep -q '头部发言人「Burry」' || { echo "❌ head1226①: Burry 观点题按缺价格腿撤应拦,得 $(printf '%s' "$_h1" | tail -2)"; fail=$((fail+1)); }
_h2=$(cd "$D" && python3 -W ignore -c "
import lint; f=lint.head_speaker_cull
print(f('缺价格腿','Burry做空','非头部观点:只是提到名字') is None, f('重复-同标的','Hayes：加密黄金各半') is None, f('缺价格腿','CZECH央行加息') is None, f('灌水-KOL观点','CZ：牛市未完') is not None)")
n=$((n+1)); [ "$_h2" = "True True True True" ] || { echo "❌ head1226②[豁免/重复放行/不误伤/CZ拦]: 得 $_h2"; fail=$((fail+1)); }
_h3=$(B0JSON="$_LT/c.json" python3 -W ignore "$D/b0-cull.py" --rc 缺价格腿 --note '测试' --dry 99061 2>&1)
n=$((n+1)); printf '%s' "$_h3" | grep -q '头部发言人观点题' || { echo "❌ head1226③: b0-cull 机械撤也应拦头部发言人,得 $(printf '%s' "$_h3" | tail -2)"; fail=$((fail+1)); }
_h4=$(_hc --id 99062 --rc 归因-借源造因 -T '闸:归因三问|实测单一社媒源|落此因=因果无源')
n=$((n+1)); awk -F'\t' '$2=="cull"&&$3=="99062"{print $5}' "$_LT/a.tsv" 2>/dev/null | grep -q '『Oracle算力集群获高价承租，ORCL涨4.4%』' && [ "$(cd "$D" && ACTIONS="$_LT/a.tsv" python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('b','blind-audit.py');m=u.module_from_spec(s);s.loader.exec_module(m);m.ACT='$_LT/a.tsv'
print(m.my_culls(True)['99062'][1])")" = 'Oracle算力集群获高价承租，ORCL涨4.4%' ] || { echo "❌ head1226④: -T 撤题备注应带当时标题且盲审读得到,得 $(printf '%s' "$_h4" | tail -2)"; fail=$((fail+1)); }
rm -rf "$_LT"
# relabel1226(12-26 周报 W52):周报改判只改题库答案,不动盲审原始作答
if [ -f "$D/eval-build.py" ]; then
_LT=$(mktemp -d); mkdir "$_LT/b"; printf '{"week":"2026-W51","items":[{"n":1,"id":"77","domain":"tradfi","title":"X跌5%%","prod":"撤"}]}' > "$_LT/b/2026-W51.json"
printf '1\t2026-W51\t77\t留\t撤\t0\n' > "$_LT/a.tsv"; printf '2\t2026-W51\t77\t撤\t改判\n' > "$_LT/r.tsv"
_rl=$(cd "$D" && for _r in /dev/null "$_LT/r.tsv"; do BLIND_DIR="$_LT/b" BLIND_AUDIT="$_LT/a.tsv" BLIND_RELABEL="$_r" python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('e','eval-build.py');m=u.module_from_spec(s);s.loader.exec_module(m)
print(m.blind_cases()['77']['label'],end=' ')"; done 2>/dev/null)
n=$((n+1)); [ "$_rl" = "留 撤 " ] || { echo "❌ relabel1226: 改判前后题库答案应为 留→撤,得 $_rl"; fail=$((fail+1)); }
rm -rf "$_LT"
fi
# relabel1227:复盘也认改判表——与生产一致的归「已改判」、题面错归抽样口径、仍不一致的照旧;都不进今天注意;「题面错」不改题库答案
_LT=$(mktemp -d); mkdir "$_LT/b"
python3 - "$_LT" <<'PY'
import hashlib,sys
d=sys.argv[1]; e=lambda t: hashlib.sha1(f'blind|2026-W99|{t}'.encode()).hexdigest()[:10]
with open(d+'/e.tsv','w') as f:
    for t in ('71','72','73','74'):
        f.write(f"1798260393050\t{e(t)}\t盲审·多撤·归因-伪诱因\t{t}\t2026-W99 你=留/生产=撤 题{t}\t盲审\t2026-12-26\n")
open(d+'/r.tsv','w').write('# 注释\n1\t2026-W99\t71\t撤\tx\n1\t2026-W99\t72\t题面错\tx\n1\t2026-W99\t73\t留\tx\n')
open(d+'/b/2026-W99.json','w').write('{"week":"2026-W99","items":[{"n":1,"id":"72","domain":"tradfi","title":"X","prod":"撤"}]}')
open(d+'/a.tsv','w').write('1\t2026-W99\t72\t留\t撤\t0\n')
PY
_rl=$(cd "$D" && ERRORS="$_LT/e.tsv" BLIND_RELABEL="$_LT/r.tsv" COVERAGE_LOG=/dev/null ACTIONS=/dev/null python3 -W ignore -c "import retro;print(';'.join(f\"{e['tid']}={e['cls']}\" for e in retro.load_errors().values()))" 2>&1)
n=$((n+1)); [ "$_rl" = "71=盲审·已改判;72=盲审·抽样口径;73=盲审·多撤·归因-伪诱因;74=盲审·多撤·归因-伪诱因" ] || { echo "❌ relabel1227①: 改判后的归类不对,得 $_rl"; fail=$((fail+1)); }
_rl=$(cd "$D" && ACTIONS=/dev/null REJ=/dev/null UNLOGGED=/dev/null DOWNSTREAM_LOG=/dev/null COVERAGE_LOG=/dev/null BLIND_DISAGREE=/dev/null ERRORS="$_LT/e.tsv" FIXES=/dev/null RETRO_DIR="$_LT/rd" BLIND_RELABEL="$_LT/r.tsv" python3 -W ignore retro.py day 2026-12-26 2>&1)
n=$((n+1)); { printf '%s' "$_rl" | grep -q '盲审·已改判 ×1  🟢' && printf '%s' "$_rl" | grep -q '归因-伪诱因 ×2' && ! printf '%s' "$_rl" | sed -n '/今天注意/,/减法候选/p' | grep -q '已改判\|抽样口径'; } || { echo "❌ relabel1227②: 已改判应记 🟢、不进今天注意,得 $(printf '%s' "$_rl" | head -12)"; fail=$((fail+1)); }
if [ -f "$D/eval-build.py" ]; then
_rl=$(cd "$D" && BLIND_DIR="$_LT/b" BLIND_AUDIT="$_LT/a.tsv" BLIND_RELABEL="$_LT/r.tsv" ACTIONS=/dev/null python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('e','eval-build.py');m=u.module_from_spec(s);s.loader.exec_module(m)
print(m.blind_cases()['72']['label'])" 2>&1)
n=$((n+1)); [ "$_rl" = "留" ] || { echo "❌ relabel1227③: 「题面错」不该动题库答案,得 $_rl"; fail=$((fail+1)); }
fi
rm -rf "$_LT"
# weekly1226(12-26 周报 W52):restore 过「只有价格」闸/near_line 跳过它;遭盗=硬事件;RIPPLE 不当小币;空闸旧名可查;b0-fetch 拒未知参数;版本门禁查仓库提交
_LT=$(mktemp -d)
printf '{"topics":[{"id":10000009991,"domain":"tradfi","title":"Bitdeer收涨12%%","keywords":"BTDR","status":3,"created_at":"%s","closed_ts":%s}]}' "$(date '+%F %T')" "$(( $(date +%s)000 + 80000000 ))" > "$_LT/c.json"
_wr=$(CONSOLE_FAKE="$_LT/c.json" ACTIONS="$_LT/a.tsv" SNAPSHOTS="$_LT/s.tsv" REJ="$_LT/r.tsv" UNLOGGED="$_LT/u.tsv" CHECK_HITS="$_LT/h.tsv" python3 -W ignore "$D/topic.py" restore --id 10000009991 --rc 状态修正 --note "测试恢复" --dry 2>&1)
n=$((n+1)); printf '%s' "$_wr" | grep -q '单只股票、标题只有价格' || { echo "❌ weekly1226①: restore 只有价格的单只股票应拦,得 $(printf '%s' "$_wr" | head -3)"; fail=$((fail+1)); }
_wk=$(cd "$D" && python3 -W ignore -c "
import topic as t, lint, json
N='四查:实测 +12%'
print(t.near_line('缺诱因-未达线','tradfi',N,'Bitdeer收涨12%') is None, t.near_line('缺诱因-未达线','tradfi',N) is not None,
      bool(lint.HARD_EVENT.search('Coinbase遭盗8000万美元')), 'RIPPLE' in json.load(open('majors.json'))['majors'])" 2>/dev/null)
n=$((n+1)); [ "$_wk" = "True True True True" ] || { echo "❌ weekly1226②[near_line跳过/仍拦/遭盗/RIPPLE]: 得 $_wk"; fail=$((fail+1)); }
_wg=0; for _a in 执行序 退场复查 终审 写操作定位 三件套 假新闻; do GATE_USAGE="$_LT/g.tsv" "$D/gate.sh" "$_a" 2>/dev/null | grep -q '^## 闸:' && _wg=$((_wg+1)); done
n=$((n+1)); [ "$_wg" = 6 ] || { echo "❌ weekly1226③: 6 个并掉的闸名应仍能查到,只通 $_wg"; fail=$((fail+1)); }
python3 "$D/b0-fetch.py" --help --out "$_LT/b0.json" >/dev/null 2>&1; _wb=$?
n=$((n+1)); [ "$_wb" != 0 ] && [ ! -e "$_LT/b0.json" ] || { echo "❌ weekly1226④: b0-fetch 收到不认识的参数应报错且不写文件"; fail=$((fail+1)); }
git init -q "$_LT/repo" && git -C "$_LT/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m 'v9.9.8: x'
_wv=$(ACTIONS=/dev/null RULES_GIT="$_LT/repo" "$D/weekly-verify.sh" "$_LT/a.none" 2>&1; : > "$_LT/w.md"; ACTIONS=/dev/null RULES_GIT="$_LT/repo" "$D/weekly-verify.sh" "$_LT/w.md" 2>&1)
n=$((n+1)); printf '%s' "$_wv" | grep -q 'v9.9.8 未在周报里回看' || { echo "❌ weekly1226⑤: 仓库提交里的版本号周报没提应拦"; fail=$((fail+1)); }
rm -rf "$_LT"
# ── fix1228(12-28 用户定):事件表备注的查询时间晚于现在要拦,计划时间放行;pool_younger 放行登记 ──
_f28=$(cd "$D" && python3 -W ignore -c "
import topic as t,time
T=lambda mo,d,h,m:time.mktime((2026,mo,d,h,m,20,0,0,-1))
F=lambda n,*a:bool(t.event_note_time(n,T(*a)))
bad=[('12-27 16:15 金十搜「芯片法案」无签署确认',12,27,16,12),('23:20 实测:路透仍为将签署',12,25,23,17),('12-24 23:20 Upbit market/all 实查 warning=True',12,24,23,17)]
ok=[('12-27 16:11 金十搜「芯片法案」',12,27,16,12),('21:30公布,本轮20:00开跑时未出',12,23,21,20),('17:30轮:21:30公布,查名单',11,10,17,13),('23:00 公布,晚间轮处置',12,1,22,50),('22:30 美股开盘看DJT',11,30,22,20),('12-28 16:15 复查收盘',12,27,16,12),('时点 23:00 未到',12,27,22,50)]
print(sum(F(*x) for x in bad),sum(F(*x) for x in ok),('池子晚于建题已核','pool_younger') in t.WAIVERS)" 2>/dev/null)
n=$((n+1)); [ "$_f28" = "3 0 True" ] || { echo "❌ fix1228①: 应为「3 0 True」,得「$_f28」"; fail=$((fail+1)); }
_E28=$(mktemp -d); _c28=$(python3 -c "import time;print(int(time.mktime((2026,12,27,16,12,20,0,0,-1))))")
_e28(){ EV_DIR="$_E28" CHECK_HITS="$_E28/h.tsv" TOPIC_CLOCK="$_c28" "$D/event.sh" "$@" >/dev/null 2>&1; echo -n "$? "; }
_r28="$(_e28 add 2026-12-27 review 事件丙 23:00 — 20:00轮看)$(_e28 add 2026-12-27 review 事件丁 23:00 — '16:15 金十搜无')$(_e28 defer 事件丙 '16:15 金十搜无')$(_e28 close 事件丙 done '16:15 金十搜无')$(_e28 defer 事件丙 '16:12 金十搜无')"
n=$((n+1)); [ "$_r28$(grep -c . "$_E28/event-watch.tsv") $(grep -c event_note_time "$_E28/h.tsv")" = "0 1 1 1 0 2 3" ] || { echo "❌ fix1228②: add/defer/close 三处应拦且不写表、记 3 次命中,得「$_r28」"; fail=$((fail+1)); }
rm -rf "$_E28"
# fix1228b(12-28 用户定):宏观缩写不当美股代码;同时有真代码的照拦
_fb=$(cd "$D" && python3 -W ignore -c "
import topic as t
f=lambda ti,k:t.us_ticker_missing('tradfi',ti,k) is not None
print(f('美联储会议纪要将于12月31日凌晨公布','FOMC,美联储'),f('美联储加息，Bloom Energy涨12%','FOMC,BE'),f('自动数据处理公司涨12%','ADP'))" 2>/dev/null)
n=$((n+1)); [ "$_fb" = "False True True" ] || { echo "❌ fix1228b: 应为「False True True」,得「$_fb」"; fail=$((fail+1)); }

# hstech1228(12-28 用户定):恒生科技单列 ±3%;只写恒指的题不算覆盖它;Yahoo 只给一根日线时前收走官方前收;昨天的弃建不算今天的
_hs=$(cd "$D" && COVERAGE_NOW_MS=1798444800000 python3 -W ignore -c "
import importlib.util as u;s=u.spec_from_file_location('c','coverage.py');c=u.module_from_spec(s);s.loader.exec_module(c)
thr,nm=c.IDX['HSTECH.HK']; T=lambda ti:[{'id':1,'domain':'tradfi','title':ti,'keywords':''}]
g=lambda live,notes=[]:c.covered('HSTECH.HK',nm,live,notes,-3.8,thr,idx=True)[0]
c._curl=lambda u:{'chart':{'result':[{'meta':{'chartPreviousClose':3621.78,'gmtoffset':28800,'regularMarketTime':1798442466,'regularMarketPrice':3487.89},'timestamp':[1798442466],'indicators':{'quote':[{'close':[3487.89]}]}}]}}
q=c.quote('HSTECH.HK')
print(thr, g(T('恒生科技指数收跌3.8%')), g(T('恒指收跌1.5%')), g([],['弃建|恒生科技|跌3.8%无归因|2026-12-27']), g([],['弃建|恒生科技|跌3.8%无归因|2026-12-28']), round((q[0]/q[1]-1)*100,1))" 2>&1)
n=$((n+1)); [ "$_hs" = "3.0 有题 None None 弃建 -3.7" ] || { echo "❌ hstech1228: 应为「3.0 有题 None None 弃建 -3.7」,得「$_hs」"; fail=$((fail+1)); }

# mon1228(12-28 用户「周一上午专门优化」):板块快讯解析/合并/断流;夜盘字段名写死。asia-open.py 不进 Evose 包(读本机快讯库),沙箱里没有就跳过①②
if [ -f "$D/asia-open.py" ]; then
_M8=$(mktemp -d); python3 - "$_M8/n.db" <<'PYM8'
import sqlite3,sys
c=sqlite3.connect(sys.argv[1]);c.execute("CREATE TABLE items(src TEXT,ts TEXT,text TEXT)")
R=[('01:28','A股量子科技板块高开，天融信涨停，浙江东方跟涨。'),('01:33','A股稀土永磁板块短线拉升，华宏科技涨停，盛和资源跟涨。'),('01:40','A股稀土永磁板块回落走低，中稀有色跌超5%，盛和资源跟跌。'),
('01:41','港股人工智能股走强，智谱(02513.HK)涨8.82%，迅策(03317.HK)涨7.92%。'),('01:42','A股猪肉板块走高，天邦食品涨停。'),('01:43','沪深300指数跌超1%，A股三大股指走低。'),('01:44','特朗普称不会签署芯片出口法案。'),('00:50','A股芯片板块走高，某某涨停。')]
c.executemany("INSERT INTO items VALUES('jin10',?,?)",[(f'2026-12-28T{a}:00+00:00',b) for a,b in R]);c.commit()
PYM8
_m8(){ NEWS_ALERT_DB="$1" ASIA_NOW=$(python3 -c "import calendar;print(calendar.timegm((2026,12,$2,$3,$4,0)))") python3 "$D/asia-open.py" 2>/dev/null; echo "rc=$?"; }
_a8="$(_m8 "$_M8/n.db" 28 1 50)"; _b8="$(_m8 "$_M8/n.db" 28 3 30 | tail -2 | tr '\n' ' ')"; _c8="$(_m8 "$_M8/none.db" 28 1 50 | tail -1)"; _d8="$(_m8 "$_M8/n.db" 27 1 50 | tr '\n' ' ')"
n=$((n+1)); { echo "$_a8" | grep -q 'ASIA: 候选=4 优先=3 .*(6 分钟前)' && echo "$_a8" | grep -q '稀土永磁 跌⚠️反向' && echo "$_a8" | grep -q '港股·人工智能 涨 .*最大8.82%' && echo "$_a8" | grep -q '其他(不优先):A股猪肉涨$' && [ "$(echo "$_a8" | tail -1)" = "rc=0" ]; } || { echo "❌ mon1228①: 应 4 候选/3 优先、稀土标反向、猪肉归其他,得「$_a8」"; fail=$((fail+1)); }
n=$((n+1)); { echo "$_b8" | grep -q '断流) rc=2' && [ "$_c8" = "rc=2" ] && echo "$_d8" | grep -q '周末休市) rc=0'; } || { echo "❌ mon1228②: 断流/缺库应 rc=2、周末 rc=0,得「$_b8|$_c8|$_d8」"; fail=$((fail+1)); }
rm -rf "$_M8"
fi
n=$((n+1)); python3 -c "
import json;k={c['key']:c for c in json.load(open('$D/channels.json'))['channels']}
o=k['美股期货+夜盘'];a=k['亚洲开盘板块(周一)']
assert 'o:.overnight}' in o['call'] and '稀土[MP USAR' in o['call'] and a['mode']=='首扫' and not a.get('light') and 'asia-open.py' in a['call'] and '非周一' in a['guard']" 2>/dev/null || { echo "❌ mon1228③: channels.json 缺夜盘字段写法或周一亚洲板块通道"; fail=$((fail+1)); }

# retro1229(12-29 每晚复盘):①「盘中跌…，前一日…收涨」不算已定稿,要挂收盘复查;真定稿的照旧不挂 ②迁往以太坊的小币题判 D,以太坊自己的题仍 C
_r29=$(mktemp -d); : > "$_r29/ev.tsv"
_a29=$(cd "$D" && EVENT_WATCH="$_r29/ev.tsv" python3 -W ignore -c "
import importlib.util as u,types,io,contextlib
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
calls=[];t.subprocess=types.SimpleNamespace(run=lambda a,**k:(calls.append(a),types.SimpleNamespace(stdout='',stderr=''))[1])
def g(x):
    calls.clear()
    with contextlib.redirect_stdout(io.StringIO()): t.auto_review(99,x,'XRX','tradfi')
    return len(calls)
print(g('XRX盘中跌6.5%，前一日因纸质备份炒作收涨35%'),g('XRX盘中一度跌9%，收跌6%'),g('XRX盘中跌6.5%'))
import weight as W
f=lambda ti,k:W.classify('crypto',ti,k)[0]
print(f('Initia将关停L1并迁往以太坊，INIT短线几无反应','INIT,Initia'),f('以太坊将暂停自动罚没，ETH报1546美元','ETH'),f('以太坊主网升级，验证者须更新','以太坊'),f('SOL跌5%，某项目迁往以太坊','某项目'))" 2>&1)
n=$((n+1)); [ "$_a29" = $'1 0 1\nD C C C' ] || { echo "❌ retro1229[前一日收涨仍挂复查/迁移目的地不算主流币]: 应「1 0 1 / D C C C」,得 $(echo $_a29)"; fail=$((fail+1)); }
rm -rf "$_r29"

# entitle1230(12-30 用户「都做」:英文标题译错 18/238):①事件＋币价没写「币」拦,纯行情/主流币/股票/已写币/豁免/加字超 30 不拦 ②易译错写法提示 ③英文丢代码/拼错要报、中文本来写股票的不再误报 ④Moderna 主体可不写代码
_e30=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u,io,contextlib
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
def c(x,rc='有诱因-多源',n='',d='crypto'):
    with contextlib.redirect_stdout(io.StringIO()): return int(bool(t.en_coin_word(d,rc,x,n)))
print(c('MAGMA上线Upbit，24小时涨366%'),c('获Tether战略投资，ENA 24小时涨24%'),c('Upbit上线IOTX韩元交易对，IOTX 24h涨9%'),'|',
      c('Bittensor因异常转账停摆，TAO币24小时跌7.8%'),c('HOME 24小时涨94%，币安合约成交1.5亿美元','承接更新'),c('ZEC 24小时涨10%','纯行情-A定则'),c('美法官叫停合约，HYPE跌5.9%'),
      c('韩国否决Naver收购Upbit母公司，NAVER跌1.6%'),c('Initia遭黑客盗350万美元主网停摆，INIT跌4.5%'),c('获Upbit上线现货，NOT 24小时涨56%',n='币字已核:回归'),c('Hylo紧急暂停，稳定币hyUSD跌19%'),c('标普纳入，IONQ涨5%',d='tradfi'))
h=lambda x:len(t.en_traps(x))
print(h('中远海能收涨9.4%录十连涨'),h('彭博下调新云资本开支'),h('韩国多所宣布下架WAVES'),h('韩国三大所将下架INIT，Bithumb上24小时跌13%'),h('会议纪要将于12月31日凌晨公布'),h('拟通过ATM增发6亿股'),'|',
      h('会议纪要将于北京时间12月31日凌晨公布'),h('油轮运价急升，中远海能收涨9.4%，已连涨十个交易日'),h('美法官叫停Coinbase股票永续合约，HYPE跌5.9%'),h('芯片股收涨，AMD涨5.8%'))
w=lambda *a:len(t.en_title_warns(*a))
print(w('币安上线PREDICT现货','Binance will list PREDIT spot trading'),w('疫苗案胜诉，MRNA收涨6.9%','mRNA shares rose 6.9%.'),w('MAGMA上线Upbit，24小时涨366%','MAGMA listed on Upbit, and its stock price surged 366%','crypto'),'|',
      w('RIVER涨9%，多条Rollup停摆','River rose 9%; multiple rollups halted'),w('BLSH股票代币化获函','BLSH stock tokenization received a letter','crypto'),w('Bitmax拟清仓BTC，收涨30%','Bitmax plans to liquidate BTC; shares closed up 30%','crypto'))
print(t.us_ticker_missing('tradfi','Moderna疫苗案胜诉，收涨6.9%','MRNA,Moderna') is None,t.us_ticker_missing('tradfi','德康医疗收跌16%','DXCM') is None)" 2>&1)
n=$((n+1)); [ "$_e30" = $'1 1 1 | 0 0 0 0 0 0 0 0 0\n1 1 1 2 1 1 | 0 0 0 0\n1 1 1 | 0 0 0\nTrue False' ] || { echo "❌ entitle1230[英文标题易译错]: 得 $_e30"; fail=$((fail+1)); }

# retro1230(12-30 每晚复盘):备注引用他题的建题时间写错、或没到 8h 却写「已超8h」要拦;写对、否定写法、查不到、已核放行
_n30=$(cd "$D" && python3 -W ignore -c "
import lint,time,importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
C={'10000004510':'2026-12-30 07:11:40','15071':'2026-12-30 15:23:11'}
now=time.mktime(time.strptime('2026-12-30 23:19:54','%Y-%m-%d %H:%M:%S'))*1000
f=lambda n,at=now:int(bool(lint.note_age(n,C.get,at)))
print(f('同因的10000004510(北京09:38建,写12-29收盘)已超8h'),f('去重:ZEC单币题15071已超8h,本题主体是板块'),f('10000004510(12-29 07:11建)'),'|',
      f('同因的10000004510(北京07:11建)'),f('10000004510已超8h'),f('15071未超8h,走update'),f('99999(09:38建)已超8h'),f('15071已超8h 建题时间已核:按最后活动时间'),f('15071已超8h',now+3.6e6),'|',
      ('建题时间已核','note_age') in t.WAIVERS)" 2>&1)
n=$((n+1)); [ "$_n30" = '1 1 1 | 0 0 0 0 0 0 | True' ] || { echo "❌ retro1230[备注引用建题时间]: 得 $_n30"; fail=$((fail+1)); }

# retro0101(01-01 每晚复盘):备注里更正时刻笔误(「应为12-31 21:47,误写成19:47」)归「数字」,不因「撤题备注」「应为」归成撤因码重犯;真撤因码贴错照旧
n=$((n+1)); python3 - <<'EOF2' || { echo "❌ retro0101[时刻笔误归类]: 更正时刻应归数字,撤因码贴错照旧归撤因码"; fail=$((fail+1)); }
import sys, os; sys.path.insert(0, os.path.expanduser('~/.trend-scout')); import retro as r
assert r._sub('更正:撤题备注里PANews首报时间应为12-31 21:47(北京),误写成19:47;判断不变')=='数字'
assert r._sub('成交额误写成1.2亿')=='数字'
assert r._sub('rc 应为缺价格腿')=='撤因码' and r._sub('撤因贴错,应记 重复-同标的')=='撤因码' and r._sub('rc 应为归因-伪诱因;23:00 轮已改')=='撤因码'
EOF2

# w53(01-02 周报 W53,用户「1、2、3、4按你的建议改」)
# ① 关系已失效:在期题超 8h 只许改掉不成立的关口/关系;没写依据/换成别的事/已过期/关系词没去掉/依据无数字都仍拦
_w53=$(cd "$D" && python3 -W ignore -c "
import importlib.util as u
s=u.spec_from_file_location('t','topic.py');t=u.module_from_spec(s);s.loader.exec_module(t)
o={'id':15096,'created_at':'2026-12-31 09:50:00','closed_ts':1798768207000,'title':'美机构促换掉比特币等在用的旧密码算法，BTC仍站上5万美元'}
g='美机构促换掉比特币等在用的旧密码算法，BTC回落至4.9万美元'; k='关系已失效:币安现价4.93万'; now=1798758600000
f=lambda nt,n,w=now,x=o:int(t.out_of_scope(x,'承接更新',n,w,nt) is None)
print(f(g,k),f(g,'现价4.93万'),f('特朗普宣布停火，BTC涨5%',k),f(g,k,1798768207001),f('美机构促换掉比特币等在用的旧密码算法，BTC仍站上5.1万美元',k),f(g,'关系已失效:已经跌下来了'),f('特朗普证实空袭伊朗，BTC跌3%',k,now,dict(o,title='特朗普证实空袭伊朗，BTC一度失守4.7万美元')))" 2>&1)
n=$((n+1)); [ "$_w53" = '1 0 0 0 0 0 0' ] || { echo "❌ w53①[关系已失效放行]: 得 $_w53"; fail=$((fail+1)); }
# ② 周一通道只在北京时间周一进清单;板块矩阵按需、Wave5上币已并入新闻面
_wd=$(mktemp -d)
_w5(){ rm -f "$_wd/c.tsv"; CHECKLIST="$_wd/c.tsv" CHECKLOG="$_wd/cl.tsv" CHECKLIST_NOW_MS=$1 "$D/checklist.sh" start 首扫 >/dev/null 2>&1; grep -cE '周一' "$_wd/c.tsv" 2>/dev/null; grep -cE '板块矩阵|Wave5上币' "$_wd/c.tsv" 2>/dev/null; }
n=$((n+1)); _w5r="$(_w5 1798854000000 | tr '\n' ' ')$(_w5 1799026800000 | tr '\n' ' ')"
[ "$_w5r" = '0 0 2 0 ' ] || { echo "❌ w53②[周一通道]: 应 非周一 0 0、周一 2 0,得 $_w5r"; fail=$((fail+1)); }
# ③ 复审员只是提示的转记留档;真挑战照记
n=$((n+1)); : > "$_wd/a.tsv"; : > "$_wd/sn.tsv"
_wl(){ ACTIONS="$_wd/a.tsv" SNAPSHOTS="$_wd/sn.tsv" REJ="$_wd/r.tsv" "$D/log-action.sh" note "$1" 复审员挑战 "$2" >/dev/null 2>&1; }
_wl 15043 '不成立(提示项):复审员判处置OK,另提 FRAX 现读 24h -15%'; _wl 10000004493 '不成立:复审员6条全判处置OK;附带提示收盘后再看'; _wl 15023 '成立:撤因码偏,撤结论不变;应记 灌水-产品公告'
[ "$(cut -f4 "$_wd/a.tsv" | tr '\n' ' ')" = '留档 留档 复审员挑战 ' ] || { echo "❌ w53③[复审提示转留档]: 得 $(cut -f4 "$_wd/a.tsv" | tr '\n' ' ')"; fail=$((fail+1)); }
# ④ 周报口径:点名按备注数、另列系统建被隐藏、提示不算挑战、②c 换价不算返工
_wn=$(python3 -c 'import time;print(int(time.time()*1000))')
python3 - "$_wd" "$_wn" <<'EOF2'
import sys
d,n=sys.argv[1],int(sys.argv[2])
R=[(n-9000000,'create','91','有诱因-多源','x','-→甲'),(n-8000000,'update','91','改口径-时段','闸:建题核实②c 开盘后第一轮','甲→乙'),
 (n-7900000,'update','91','改样式-命名','用户 01-02 会话内要求改题:措辞','乙→丙'),(n-7800000,'cull','93','缺诱因-未达线','自行破例,没有用户点名','-'),
 (n-7000000,'update','92','状态修正','推上线','-'),(n-6000000,'note','91','复审员挑战','不成立(提示项):复审员判处置OK','-'),
 (n-5000000,'note','93','复审员挑战','成立:撤因码偏,撤结论不变','-')]
open(d+'/m.tsv','w').write(''.join('\t'.join(map(str,r))+'\n' for r in R))
open(d+'/s.tsv','w').write(f'{n-1000}\t91\ttradfi\t0\tk\n{n-1000}\t92\tcrypto\t3\tk\n')
EOF2
_wm=$(METRICS_NO_TESTS=1 ACTIONS="$_wd/m.tsv" SNAPSHOTS="$_wd/s.tsv" python3 "$D/metrics.py" 7 2>/dev/null)
for _k in '① 用户点名：1 次' '推上线：1 道，后来被别人隐藏 1 道（92）' '复审员挑战 1 次，成立 1 次' '另有提示 1 条不计' '成立里 1 次只是归因码记错' '返工率：0/1'; do
  printf '%s' "$_wm" | grep -qF "$_k" || { echo "❌ w53④[周报口径]: 缺「$_k」"; fail=$((fail+1)); }; done
n=$((n+1)); rm -rf "$_wd"
# ⑤ 用户亲定的两项检查须在亲定名单里(否则 30 天零拦截会被自动降成只提示)
n=$((n+1)); { grep -q '^lint:相对日期词' "$D/user-pinned-checks.tsv" && grep -q '^head_speaker_cull' "$D/user-pinned-checks.tsv"; } || { echo "❌ w53⑤[亲定名单]: 缺 相对日期词/head_speaker_cull"; fail=$((fail+1)); }

[ "$fail" -eq 0 ] && {

if [ "$skip" -gt 0 ]; then
  echo "✅ 回归 $((n-skip))/$n 用例通过，跳过 $skip 条（${skipmsg}）｜散点 ${sc:-?}｜gates $((gs/1024))/128KB｜SKILL $sl 行"
  echo "   ⚠️ 跳过的不算通过:上面那几条本轮**没测成**,换到能连通的环境要补跑"
else
  echo "✅ 回归 $n 用例全过｜散点 ${sc:-?}｜gates $((gs/1024))/128KB｜SKILL $sl 行"
fi
exit 0; }
echo "🚨 回归失败 $fail 项——规则退化,先修再出报告"; exit 1
