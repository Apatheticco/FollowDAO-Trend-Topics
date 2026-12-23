#!/usr/bin/env python3
"""pend-filter.py — 币圈待审题「只看可能有用的」影子版(2026-12-22 用户定「能接受，先上影子版」)。

为什么:近 4 周系统建的币圈题 585 道只留下 29 道(5%),每轮却要逐条判、写撤因、送复审。
  留下的 29 道里 21 道是交易所上下架或被盗被黑——脚本按词先筛,没命中的以后就不逐条看了。
影子期只记不动:每轮 b0-audit.sh --fetch 之后把待审(status 1/2)的币圈系统题记一行「看/放弃」,
  正式轮照旧逐条处置;期满看「放弃」的题里有几道被正式轮留下。本脚本任何子命令都不写看板、不写 actions.tsv。
只记第一眼:同一 id 只记一次(真切换后第一眼没命中就下架了,之后改标题救不回来)。
词表在影子期内冻结——中途改词等于看着答案改题(唯一例外:12-23 用户定加涨跌幅规则,见 trial-pend-filter.md)。三行(通过标准/最多几轮/样本外)见 trial-pend-filter.md。

用法: pend-filter.py shadow <b0.json>     记录(到 UNTIL 自动停记)
      pend-filter.py report [--fetch]     结算;--fetch 先拉一次最新看板状态(只读,落临时文件)
      pend-filter.py judge "<标题>"       看一条标题会怎么判
注入(回归): PEND_SHADOW ACTIONS B0JSON PEND_NOW(毫秒)
"""
import collections, datetime, json, os, re, subprocess, sys, tempfile, time
D = os.path.expanduser('~/.trend-scout')
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lint
LOG = os.environ.get('PEND_SHADOW') or os.path.join(D, 'pend-shadow.tsv')
ACTIONS = os.environ.get('ACTIONS') or os.path.join(D, 'actions.tsv')
UNTIL = 1798473600000      # 2026-12-29 00:00 北京时间:第四周试跑结束,之后没有正式轮可对照
MAX_MISS_PER_WEEK = 2      # 12-22 用户接受「每周漏掉一两道」
WIDE = re.compile(r'上线|登陆|登录|上架|下架|被盗|攻击|被黑|漏洞|新增|停止|停运')

# 12-23 用户定「币圈筛选也加上」:标题写了 ≥5% 涨跌幅的也要看。起因:14916 原题「Anthropic量子研究发布，ZCASH随即升逾15%」是当天最大的热点,原词表会判放弃
MOVE = re.compile(r'(?:涨|跌|升|飙|拉升|反弹|下挫|回落)[^，。,;；、\d%]{0,8}(\d+(?:\.\d+)?)\s*%')
MOVE_MIN = 5


def now_ms():
    return int(os.environ.get('PEND_NOW') or time.time() * 1000)


def judge(title):
    """返回 ('看', 命中的词) 或 ('放弃', '')"""
    w = lint.hard_event(title)
    if not w:
        m = WIDE.search(title or '')
        w = m.group(0) if m else ''
    if not w:
        w = next((m.group(0) for m in MOVE.finditer(title or '') if float(m.group(1)) >= MOVE_MIN), '')
    return ('看', w) if w else ('放弃', '')


def rows(p, n):
    if not os.path.exists(p):
        return []
    out = []
    for l in open(p, encoding='utf-8', errors='replace'):
        r = l.rstrip('\n').split('\t')
        if len(r) >= n and r[0].isdigit():
            out.append(r)
    return out


def shadow(path):
    ts = now_ms()
    if ts >= UNTIL:
        return print('PENDSHADOW: 影子期已满,不再记录')
    ours = {r[2] for r in rows(ACTIONS, 4) if r[1] == 'create'}
    seen = {r[1] for r in rows(LOG, 5)}
    new = []
    for t in json.load(open(path, encoding='utf-8')).get('topics', []):
        i = str(t.get('id'))
        if t.get('domain') != 'crypto' or t.get('status') not in (1, 2) or i in ours or i in seen:
            continue
        v, w = judge(t.get('title'))
        new.append('\t'.join([str(ts), i, str(t['status']), v, w or '-', re.sub(r'\s+', ' ', t.get('title') or '')]))
    if new:
        with open(LOG, 'a', encoding='utf-8') as f:
            f.write('\n'.join(new) + '\n')
    print(f'PENDSHADOW: 新记={len(new)} 放弃={sum(x.split(chr(9))[3] == "放弃" for x in new)}')


def report(fetch):
    log = rows(LOG, 6)
    if not log:
        return print('PENDREPORT: 还没有记录')
    b0 = os.environ.get('B0JSON') or os.path.join(D, 'b0-latest.json')
    if fetch:
        tmp = tempfile.NamedTemporaryFile(suffix='.json', delete=False).name
        s = (datetime.datetime.fromtimestamp(int(log[0][0]) / 1000) - datetime.timedelta(days=3)).date().isoformat()
        subprocess.run([sys.executable, os.path.join(D, 'b0-fetch.py'), s, datetime.date.today().isoformat(), '--out', tmp],
                       check=True, capture_output=True)
        b0 = tmp
    cur = {str(t['id']): t for t in json.load(open(b0, encoding='utf-8')).get('topics', [])}
    if fetch:
        os.unlink(b0)
    acts = collections.defaultdict(list)
    cites = collections.defaultdict(list)
    first = int(log[0][0])
    for r in rows(ACTIONS, 5):
        if r[1] != 'note':
            acts[r[2]].append(r[1])
        if r[1] == 'create' and int(r[0]) >= first:
            for i in set(re.findall(r'(?<!\d)\d{5}(?!\d)', r[4])):
                cites[i].append(r[2])
    drop = [r for r in log if r[3] == '放弃']
    kept, auto, cited, blind = [], [], [], []
    for r in drop:
        i, a = r[1], acts[r[1]]
        saved = [k for k, x in enumerate(a) if x in ('update', 'publish', 'restore')]
        culled = [k for k, x in enumerate(a) if x == 'cull']
        if saved and (not culled or saved[-1] > culled[-1]):
            kept.append(r)                       # 正式轮改好留下 = 影子会漏掉
        elif not culled:
            if i not in cur:
                blind.append(r)
            elif cur[i].get('status') == 0:
                auto.append(r)                   # 没人动、自己上线
        if cites.get(i):
            cited.append((r, cites[i]))
    days = max((min(now_ms(), UNTIL) - first) / 864e5, 1 / 24)
    week = len(kept) * 7 / max(days, 1)
    print(f'影子期 {days:.1f} 天｜待审币圈系统题 {len(log)} 道:看 {len(log) - len(drop)}、放弃 {len(drop)}')
    for name, xs in (('会漏掉(正式轮留下了)', kept), ('没人处置、自己上线了', auto), ('查不到现在的状态', blind)):
        print(f'\n{name}: {len(xs)}')
        for r in xs:
            print(f'  {r[1]} {(cur.get(r[1]) or {}).get("title") or r[5]}｜当时标题:{r[5]}')
    print(f'\n放弃的题被新建题的备注提到: {len(cited)}(逐条看:是拿它当素材,还是只写「撤某某」;当素材的也算漏)')
    for r, c in cited:
        print(f'  {r[1]} {r[5]} → 新题 {",".join(c)}')
    ok = '未满期' if now_ms() < UNTIL else ('过' if week <= MAX_MISS_PER_WEEK and not blind else '不过')
    print(f'\nPENDREPORT: 看={len(log) - len(drop)} 放弃={len(drop)} 漏={len(kept)} 折合每周={week:.1f} 自己上线={len(auto)} 待人看={len(cited)} 查不到={len(blind)} 结论={ok}')


if __name__ == '__main__':
    a = sys.argv[1:]
    if a[:1] == ['shadow'] and len(a) == 2:
        shadow(a[1])
    elif a[:1] == ['report']:
        report('--fetch' in a)
    elif a[:1] == ['judge'] and len(a) == 2:
        print('\t'.join(judge(a[1])))
    else:
        sys.exit(__doc__)
