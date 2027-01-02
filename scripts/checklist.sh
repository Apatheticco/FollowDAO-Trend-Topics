#!/bin/bash
# v2.9.70 通道齐备清单——先列全清单再打勾;verify 不过不得出报告(对偶 log-snapshot.sh)
DIR="$HOME/.trend-scout"; F="${CHECKLIST:-$DIR/current-checklist.tsv}"; LOG="${CHECKLOG:-$DIR/checklists.log.tsv}"
case "$1" in
start)
  # v2.9.76:模板从 channels.json 生成——通道清单单一事实源,改通道只改 json
  MODE="$2"; CH="$DIR/channels.json"
  { [ "$MODE" = "首扫" ] || [ "$MODE" = "刷新" ] || [ "$MODE" = "轻扫" ]; } || { echo "用法: checklist.sh start 首扫|刷新|轻扫"; exit 1; }
  [ -f "$CH" ] || { echo "🚨 无 channels.json——单一事实源缺失,不得开跑"; exit 1; }
  # v3.7.46(12-03 用户定定时任务试跑):定时轮之间最近只隔 1h45m,上一轮没 verify 就开新轮会覆盖进行中的清单。
  #   2 小时内开的未归档清单=另一轮在跑 → 拒绝(退出码 3);更早的视作被放弃的残留,提示后覆盖。确需覆盖用 CHECKLIST_FORCE=1。
  if [ -f "$F" ] && [ -z "${CHECKLIST_FORCE:-}" ]; then
    _ots=$(head -1 "$F" | grep -oE 'ts=[0-9]+' | cut -d= -f2)
    _age=$(( ( $(date +%s)000 - ${_ots:-0} ) / 60000 ))
    if [ -n "$_ots" ] && [ "$_age" -lt 120 ]; then
      echo "⛔ 另一轮进行中:$(head -1 "$F" | grep -oE 'mode=[^ ]+') 开于 ${_age} 分钟前、尚未 verify——本轮不开跑(确需覆盖 CHECKLIST_FORCE=1)"; exit 3
    fi
    [ -n "$_ots" ] && echo "⚠️ 覆盖 ${_age} 分钟前未归档的残留清单($(head -1 "$F" | grep -oE 'mode=[^ ]+'))"
  fi
  { echo "# mode=$MODE ts=$(date +%s)000 src=channels.json"
    python3 - "$CH" "$MODE" <<'PYEOF'
import json,sys,os,time
d=json.load(open(sys.argv[1])); mode=sys.argv[2]
# 01-02 周报 W53:键名带「(周一)」的通道只在北京时间周一进清单(此前非周一每天填 0);CHECKLIST_NOW_MS 供回归注入
_now=int(os.environ.get('CHECKLIST_NOW_MS') or time.time()*1000)/1000
mon=time.gmtime(_now+8*3600).tm_wday==0
for c in d['channels']:
    if '(周一)' in c['key'] and not mon: continue
    # v3.7.46(12-03 用户定新排班):轻扫只取 light=true 的通道,与 mode 字段无关
    if (c.get('light') if mode=='轻扫' else (c['mode']=='both' or c['mode']==mode)):
        print(c['key']+'\tTODO')
PYEOF
  } > "$F"
  N=$(grep -vc '^#' "$F")
  [ "$N" -ge 10 ] || { echo "🚨 生成仅 $N 项,channels.json 疑似损坏"; rm -f "$F"; exit 1; }
  echo "清单已落 $F ($MODE $N 项,全部 TODO,源=channels.json)";;
channels)
  python3 - "$DIR/channels.json" <<'PYEOF'
import json,sys
d=json.load(open(sys.argv[1]))
print("channels.json %s | 共%d通道" % (d['_meta']['version'], len(d['channels'])))
for c in d['channels']:
    tag='[%s]' % c['mode']
    if c.get('light'): tag+='[轻扫]'
    print("  %s %s: %s" % (tag, c['key'], c['call']))
    if c.get('guard'): print("         ⚠️ "+c['guard'])
    if c.get('fallback'): print("         🛟 "+c['fallback'])
PYEOF
  ;;
mark)
  KEY="$2"; VAL="$3"
  [ -f "$F" ] || { echo "❌ 无 current-checklist.tsv,先 start"; exit 1; }
  case "$VAL" in ✅*|❌*|⚠️*) ;; *) echo "❌ 状态必须以 ✅/❌/⚠️ 开头(✅须带计数,❌须带兜底)"; exit 1;; esac
  # 11-07 复盘(Q14=A 落脚本):TG 通道从全源 news 抽 TG 条目,0 条只能记 ⚠️——本周 6 轮未单拉却记 ✅
  case "$KEY" in TG*) case "$VAL" in "✅(0"*|"✅(0:"*|"✅(0,"*|"✅(0)"*) echo "❌ TG 条目 0 条只能记 ⚠️ 半盲(11-07 Q14),不得 ✅"; exit 1;; esac;; esac
  awk -F'\t' -v k="$KEY" -v v="$VAL" 'BEGIN{OFS="\t"; n=0} !/^#/ && index($1,k)>0 {$2=v; n++} {print} END{exit (n==0)}' "$F" > "$F.tmp"
  if [ $? -eq 0 ]; then mv "$F.tmp" "$F"; echo "✔ $KEY ← $VAL"
  else rm -f "$F.tmp"; echo "❌ 未匹配到通道: $KEY (checklist.sh show 查行名)"; exit 1; fi;;
verify)
  [ -f "$F" ] || { echo "🚨 无清单文件——本轮没跑 start,不得出报告"; exit 1; }
  BAD=$(awk -F'\t' '
    /^#/ {next}
    $2=="TODO" {print "未填: "$1; next}
    $2 ~ /^✅/ && $2 !~ /[0-9]/ {print "✅无计数证据(v2.9.19 虚报视同❌): "$1; next}
    $2 ~ /^❌/ && length($2)<6 {print "❌无兜底/半盲说明: "$1; next}
  ' "$F")
  # v2.9.82: log-action 拒写留痕(actions-rejected.tsv)晚于本轮开跑 → 台账可能缺行,不得出报告
  # v3.7.0: 不再要求删行(删了周报就数不出工具拦了几次)。同动作同 id 其后已落账=自动算已处理;
  #   改判不写/换了 id 的用 `log-action.sh reject-ok <ts> <说明>` 显式标。topic.py 写成功但落账失败的进 actions-unlogged.tsv,同一判据。
  RUNTS=$(head -1 "$F" | grep -oE 'ts=[0-9]+' | cut -d= -f2)
  if [ -n "$RUNTS" ]; then
    RJ=$(python3 "$DIR/ledger.py" unresolved "$RUNTS" 2>&1)
    [ -n "$RJ" ] && BAD="$BAD"$'\n'"拒写/未落账未处理(其后同动作同 id 落账即自动处理;否则 log-action.sh reject-ok <ts> <说明>): "$'\n'"$RJ"
  fi
  # 12-01(用户「改吧」):收尾顺序锁。复审员→review-verify→checklist verify 的顺序原来只写在 SKILL 里,
  #   10-24、12-01 09:40 两次先跑了 verify(清单归档后才复审);12-01 17:00 轮 verify 归档后系统又冒出待审题,只好从存档恢复清单。
  #   ① 本轮 review-verify 最近一次须 PASS,且 PASS 晚于本轮最后一次写操作(写完再审,不许拿旧的 PASS)
  #   ② 现拉看板待审(status 1/2)须为 0——原来只在 lark-push 推送前查,查到时清单已归档
  if [ -n "$RUNTS" ] && [ -z "$CHECKLIST_NO_ORDER" ]; then
    RVL="${RVLOG:-$DIR/review-verify.log.tsv}"; ACT="${ACTIONS:-$DIR/actions.tsv}"
    RV=$(awk -F'\t' -v t="$RUNTS" '$2==t {s=$3; w=$1} END{print s" "w}' "$RVL" 2>/dev/null)
    RV_S=${RV%% *}; RV_T=${RV##* }
    LASTW=$(awk -F'\t' -v t="$RUNTS" '$1+0>=t+0 && $2 ~ /^(create|cull|update|restore|merge|publish)$/ {m=$1} END{print m+0}' "$ACT" 2>/dev/null)
    if [ "$RV_S" != "PASS" ]; then BAD="$BAD"$'\n'"复审未过:review-verify.sh $RUNTS 最近一次不是 PASS——顺序是 复审员→review-verify→checklist verify"
    elif [ "${LASTW:-0}" -gt "${RV_T:-0}" ]; then BAD="$BAD"$'\n'"复审过期:本轮最后一次写操作晚于 review-verify PASS——补审新写的题再 verify"; fi
    B0C="${B0_AUDIT_CMD:-$DIR/b0-audit.sh --fetch}"
    PEND=$(eval "$B0C" 2>/dev/null | grep -oE '待审=[0-9]+' | tail -1 | cut -d= -f2)
    [ -n "$PEND" ] && [ "$PEND" -gt 0 ] && BAD="$BAD"$'\n'"看板还有待审 $PEND 条(系统新建 status 1/2)——先处置清零、补审,再 verify"
  fi
  if [ -n "$BAD" ]; then echo "🚨 verify 不通过,不得出报告:"; echo "$BAD"; exit 1; fi
  # v3.6.2(09-29 Evose 第 46 轮):沙箱里整套回归要 11 分钟(本机 19 秒),而 Evose 脚本每轮都是同一个发布包。
  #   evose-round.py close 核过「沙箱脚本与打包时本机跑过回归的那一份逐个一致」才设 CHECKLIST_SKIP_TESTS;本机从不设。
  if [ -n "$CHECKLIST_SKIP_TESTS" ]; then echo "⏭ 回归跳过:$CHECKLIST_SKIP_TESTS"
  else "$DIR/run-tests.sh" || { echo "🚨 规则回归失败——先修 lint/枚举再出报告(v2.9.83)"; exit 1; }; fi
  cat "$F" >> "$LOG"; echo "---" >> "$LOG"; rm -f "$F"
  echo "✅ 清单齐备,已归档 $LOG";;
show) cat "$F" 2>/dev/null || echo "(无进行中清单)";;
mode)
  # v3.7.46(12-03 用户定):07:00 轻扫跨了天,不能再拿 last-refresh 末行判首扫。
  #   规则=今天(本机 CST)归档里还没有 mode=首扫 的清单 → 首扫,否则刷新;轻扫不算数。定时任务/用户点名「轻扫」时不调本命令。
  python3 - "$LOG" "${CHECKLIST_TODAY:-$(date +%Y-%m-%d)}" <<'PYEOF'
import re,sys,time
log,today=sys.argv[1],sys.argv[2]
done=False
try:
    for l in open(log,encoding='utf-8'):
        m=re.match(r'# mode=(\S+) ts=(\d+)',l)
        if m and m.group(1)=='首扫' and time.strftime('%Y-%m-%d',time.localtime(int(m.group(2))/1000))==today: done=True
except OSError: pass
print('刷新' if done else '首扫')
PYEOF
  ;;
*) echo "用法: checklist.sh start 首扫|刷新|轻扫 | mode | channels | mark <通道关键字> '✅(计数)/❌兜底/⚠️半盲' | verify | show";;
esac
