#!/usr/bin/env python3
"""eval-build.py — 盲审题库(12-01 学习回路 review 第 1、3 条,用户「按你的建议都做」)。

为什么:判断层一直没有回归。09-30 定标的 558 题回放工具(~/bin/skill_eval/tt-triage)最后一次跑在 10-15,
  此后约 40 个版本的规则文字改动没回放过;盲审攒下用户亲手标的 100 道题,没进任何题库。
  这里把盲审标注和复审员推翻过的处置组成第二套题库,放在 ~/bin/skill_eval/tt-triage-blind:
  run.py/grade.py/prompt.md 软链到原工具,跑法和打分口径与原题库完全一致。
  题库一改,回放工具的保护闸就要求用户本人运行一次批准命令(防我自己改考卷),这里只负责出题和打印批准命令。

题从哪来:
  盲审  blind/<周>.json 的题面(有背景提示的照用户当时看到的样子附在标题后) × blind-audit.tsv 用户判的留/撤;
        标签＝用户判定(金标准)。抽样口径分歧的题照样收:题面配用户的判定本身是成立的一道题。
  复审  复审员挑战后被推翻的处置(第 3 条:判断类错误进题库、不再只靠「今天注意」提醒):
        撤后恢复(restore,rc 复审员挑战/用户点名)→ 留;我建的题被挑战成立后撤 → 撤。标签来自复审员,非金标准,打分时单列。
  全部进 test(没有用来调规则的训练集)。

用法:
  eval-build.py [--dry]                       重建 cases_all.json + split.json;打印题数、新增、批准命令(--dry 只打印不写)
  eval-build.py record <题库> <变体> <grade 输出文件>   把 grade.py 打出的该变体分数追加到 eval-scores.tsv(eval.sh 调)
  eval-build.py scores [N]                    最近 N 次分数(周报看曲线)
注入(回归):EVAL_DIR BLIND_DIR BLIND_AUDIT BLIND_RELABEL ACTIONS SNAPSHOTS EVAL_SCORES EVAL_BASE。
"""
import collections, json, os, re, sys, time

D = os.path.expanduser('~/.trend-scout')
EV = os.environ.get('EVAL_DIR') or os.path.expanduser('~/bin/skill_eval/tt-triage-blind')
BASE = os.environ.get('EVAL_BASE') or os.path.expanduser('~/bin/skill_eval/tt-triage')
SCORES = os.environ.get('EVAL_SCORES') or os.path.join(D, 'eval-scores.tsv')
LINKED = ('run.py', 'grade.py', 'prompt.md')


def _p(env, name):
    return os.environ.get(env) or os.path.join(D, name)


def _tsv(path):
    if not os.path.exists(path):
        return []
    return [l.rstrip('\n').split('\t') for l in open(path, encoding='utf-8') if l[:1].isdigit()]


def grp(label, rc):
    """与 run.py grp() 同口径。"""
    if label == '留':
        return '留'
    if rc.startswith('灌水') or rc == 'A闸不过-灌水':
        return '撤·灌水'
    return '撤·' + rc.split('-')[0]


def _ymd(ms):
    return time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(int(ms) / 1000))


def blind_cases():
    bd = os.environ.get('BLIND_DIR') or os.path.join(D, 'blind')
    ans = {}
    for r in _tsv(_p('BLIND_AUDIT', 'blind-audit.tsv')):
        if len(r) >= 5:
            ans[(r[1], r[2])] = r[3]          # (周, 题号) → 用户判的留/撤;同一份答案重复录入以最后一次为准
    for r in _tsv(_p('BLIND_RELABEL', 'blind-relabel.tsv')):   # 12-26 周报 W52:用户在周报里改判的,只改题库答案;blind-audit.tsv 原始作答不动(一致率照当时算)
        if len(r) >= 4 and r[3] in ('留', '撤') and (r[1], r[2]) in ans:   # 「题面错」只给 retro.py 看,题库答案不动
            ans[(r[1], r[2])] = r[3]
    cull_rc = {}
    import ledger
    for r in ledger.rows():
        if r[1] == 'cull' and r[2] not in ('-', ''):
            cull_rc[str(r[2])] = r[3]
    out = {}
    for f in sorted(os.listdir(bd)) if os.path.isdir(bd) else []:
        m = re.fullmatch(r'(\d{4}-W\d{2})\.json', f)
        if not m:
            continue
        wk = m.group(1)
        try:
            items = json.load(open(os.path.join(bd, f), encoding='utf-8')).get('items') or []
        except (OSError, ValueError):
            continue
        for x in items:
            you = ans.get((wk, str(x.get('id'))))
            if you not in ('留', '撤'):
                continue                       # 那周没回复的题没有标签
            title = (x.get('title') or '') + (f"（{x['context']}）" if x.get('context') else '')
            rc = '' if you == '留' else (cull_rc.get(str(x['id'])) if x.get('prod') == '撤' else '') or '盲审撤'
            out[str(x['id'])] = dict(prompt_id=str(x['id']), domain=x.get('domain') or 'crypto', title=title,
                                     keywords=x.get('keywords') or '', created_at=x.get('created_at') or '2026-01-01 00:00:00',
                                     label=you, rc=rc, group=grp(you, rc), gold=True, edited_before_keep=False,
                                     note=f'盲审 {wk},生产={x.get("prod")}', source='盲审')
    return out


def review_cases():
    """复审员挑战后被推翻的处置 → 题(非金标准)。"""
    import ledger
    rows = ledger.rows()
    mine = {str(r[2]) for r in rows if r[1] == 'create'}
    created = {str(r[2]): (r[0], (r[5] or '').split('→', 1)[-1]) for r in rows if r[1] == 'create' and r[2] not in ('-', '')}
    challenged = {str(r[2]) for r in rows if r[3] == '复审员挑战' and '成立' in (r[4] or '') and '不成立' not in (r[4] or '')}
    last_cull = {}
    kw = {}
    for p in _tsv(_p('SNAPSHOTS', 'snapshots.tsv')):
        if len(p) >= 5 and not p[4].startswith('auto-snap'):
            kw[p[1]] = (p[4], p[2])
    out = {}
    for r in rows:
        tid = str(r[2])
        if r[1] == 'cull':
            m = re.match(r'\s*(?:判据=)?\s*『([^』]+)』', r[4] or '')
            last_cull[tid] = (r[0], r[3], m.group(1).strip() if m else None)
        elif r[1] == 'restore' and r[3] in ('复审员挑战', '用户点名') and tid in last_cull and last_cull[tid][2]:
            k, dom = kw.get(tid, ('', 'tradfi' if len(tid) >= 11 else 'crypto'))
            out[tid] = dict(prompt_id=tid, domain=dom, title=last_cull[tid][2], keywords=k, created_at=_ymd(last_cull[tid][0]),
                            label='留', rc='', group='留', gold=False, edited_before_keep=False,
                            note=f'复审推翻撤题({last_cull[tid][1]}→恢复)', source='复审')
    for tid, (ts, title) in created.items():
        if tid in challenged and tid in last_cull and title and tid not in out:
            rc = last_cull[tid][1]
            k, dom = kw.get(tid, ('', 'tradfi' if len(tid) >= 11 else 'crypto'))
            out[tid] = dict(prompt_id=tid, domain=dom, title=title, keywords=k, created_at=_ymd(ts),
                            label='撤', rc=rc, group=grp('撤', rc), gold=False, edited_before_keep=False,
                            note='我建的题被复审挑战成立后撤', source='复审')
    return out


def cmd_build(a):
    cases = review_cases()
    cases.update(blind_cases())                # 同一题既有盲审又有复审:盲审(用户)优先
    ids = sorted(cases)
    path = os.path.join(EV, 'cases_all.json')
    old = set()
    try:
        old = {c['prompt_id'] for c in json.load(open(path, encoding='utf-8'))}
    except (OSError, ValueError):
        pass
    c = collections.Counter((x['source'], x['label']) for x in cases.values())
    print(f"盲审题库:{len(ids)} 题(" + ','.join(f'{s}{l} {n}' for (s, l), n in sorted(c.items())) + f");比上次多 {len(set(ids) - old)} 题、少 {len(old - set(ids))} 题")
    if '--dry' in a:
        return 0
    os.makedirs(EV, exist_ok=True)
    for f in LINKED:
        dst = os.path.join(EV, f)
        if not os.path.lexists(dst):
            os.symlink(os.path.join(BASE, f), dst)
    json.dump([cases[i] for i in ids], open(path, 'w', encoding='utf-8'), ensure_ascii=False, indent=0)
    json.dump({'seed': 'blind', 'train_ids': [], 'test_ids': ids}, open(os.path.join(EV, 'split.json'), 'w', encoding='utf-8'), ensure_ascii=False)
    if set(ids) != old:
        print(f'⚠️ 题库变了,回放工具会要求批准。请你本人审阅后运行:\n   cd {EV} && python3 run.py --variant baseline --approve-harness')
    return 0


LINE = re.compile(r'^(\S+)\s+n=(\d+)\s*/(\d+)\s+撤召回\s+([\d.]+)%\s+留一致\s+([\d.]+)%\s+均衡\s+([\d.]+)%')


def cmd_record(a):
    if len(a) < 3:
        sys.exit('用法: eval-build.py record <题库> <变体> <grade 输出文件>')
    name, var, f = a[0], a[1], a[2]
    for l in open(f, encoding='utf-8'):
        m = LINE.match(l.strip())
        if m and m.group(1) == var:
            row = [str(int(time.time() * 1000)), name, var, m.group(2), m.group(3), m.group(4), m.group(5), m.group(6)]
            with open(SCORES, 'a', encoding='utf-8') as g:
                g.write('\t'.join(row) + '\n')
            print(f'✔ 记分 {name} {var}:均衡 {m.group(6)}%(撤召回 {m.group(4)}%,留一致 {m.group(5)}%,{m.group(2)}/{m.group(3)} 题)')
            return 0
    print(f'🚨 grade 输出里没有变体 {var} 的分数行')
    return 1


def cmd_scores(a):
    n = int(a[0]) if a else 12
    rows = _tsv(SCORES)[-n:]
    if not rows:
        print('还没有回放记分')
        return 0
    for r in rows:
        print(f"{time.strftime('%m-%d', time.localtime(int(r[0]) / 1000))} {r[1]:<4} {r[2]:<10} 均衡 {r[7]}%  撤召回 {r[5]}%  留一致 {r[6]}%  ({r[3]}/{r[4]})")
    return 0


def main():
    a = sys.argv[1:]
    sys.path.insert(0, D)
    if a and a[0] == 'record':
        sys.exit(cmd_record(a[1:]))
    if a and a[0] == 'scores':
        sys.exit(cmd_scores(a[1:]))
    if a and a[0] not in ('--dry',):
        print(__doc__)
        sys.exit(2)
    sys.exit(cmd_build(a))


if __name__ == '__main__':
    main()
