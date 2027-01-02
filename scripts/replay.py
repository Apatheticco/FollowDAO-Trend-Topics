#!/usr/bin/env python3
"""复审员埋雷回放(11-28 周报 Q24 用户定合入;11-19 架构 review D 项)。

为什么:复审员连续 11 轮零「处置有误」,抽样升到 50% 也只挑出 1 条 rc 贴错;11-27 23:00 轮 7 次工具调用却报抽样 7 条。
只加抽样比例测不出它有没有判断力。做法:此前已连续 ≥3 份复审零「处置有误」时,送审清单里混进 4 条历史回放题——
有判错的(台账里「复审员挑战 成立」对应的原处置)、有判对的(盲审用户与生产一致的原处置),顺序打乱、不标答案。
复审员对每条输出 R<k>|处置OK 或 处置有误|理由;review-verify.sh 用答案核召回,已知判错的一条都没抓到 → FAIL。

答案只存哈希(replay/<run_ts>.json),复审员即使读到文件也看不出哪条是错的。
retro0102(用户定):01-02 16:00 轮复审员 grep 台账时看到了 R1 的后续撤题与挑战记录,那条照样计成「抓到」,而且唯一抓到的就是它。
现在 R 行理由里自报 [非盲] 的作废不计分,check 当场换一道同类新题(写回送审清单)、补判后才算过;每套最多换 4 道,
换完仍自报非盲的,判错题按没抓到算。规则文件与清单都不写对错配比。

用法:
  replay.py streak <run_ts>            打印此前连续零「处置有误」的复审份数(口径同 review-verify.sh)
  replay.py plant <run_ts>             连续 ≥3 时打印回放段 markdown 并写答案;不足 3 打印空
  replay.py check <run_ts> <复审输出> [--final]   有答案文件时核召回;已知判错一条没抓到 exit 1。
                                     --final(主进程终验)才记成绩;同一套题首次终验不过即锁定,改判不再计分
  replay.py replant <run_ts>           终验不过后换一套新题(排除已用过的历史题),打印回放段交给新复审员;最多 3 套。
                                     retro1214:送审清单路径在 plant 时由 review-packet.py 记下,replant 直接把新回放段
                                     写回那份清单(替换旧回放段),交给新复审员的就是这份文件;找不到清单才需手工替换
注入(回归):ACTIONS / BLIND / REPORTS_DIR / REPLAY_DIR / REPLAY_FORCE=1(不看连续数直接埋)
"""
import glob, hashlib, json, os, random, re, sys

H = os.path.expanduser('~/.trend-scout')
AF = os.environ.get('ACTIONS', f'{H}/actions.tsv')
BF = os.environ.get('BLIND', f'{H}/blind-audit.tsv')
RD = os.environ.get('REPORTS_DIR', f'{H}/reports')
PD = os.environ.get('REPLAY_DIR', f'{H}/replay')
NEED_STREAK = 3


def rows():
    out = []
    try:
        for ln in open(AF, encoding='utf-8', errors='replace'):
            c = ln.rstrip('\n').split('\t')
            if len(c) >= 5 and c[0].isdigit():
                out.append(c + [''] * (6 - len(c)))
    except FileNotFoundError:
        pass
    return out


def streak(ts):
    """同 review-verify.sh ZS:本轮之前的复审归档,从新到旧数连续零「处置有误/挑战」且期间无「复审员挑战」note 的份数。"""
    fs = [f for f in glob.glob(os.path.join(RD, 'review-*.md')) if os.path.basename(f) != f'review-{ts}.md']
    notes = [int(c[0]) for c in rows() if c[1] == 'note' and c[3] == '复审员挑战']

    def rts(f):
        m = re.match(r'review-(\d{10,})\.md$', os.path.basename(f))
        return int(m.group(1)) if m else None
    fs = sorted(fs, key=lambda f: (rts(f) or 0, os.path.getmtime(f)), reverse=True)
    n, upper = 0, int(ts) if str(ts).isdigit() else None
    for f in fs:
        lo = rts(f)
        if upper is not None and lo is not None and lo >= upper:
            continue
        t = open(f, encoding='utf-8', errors='replace').read()
        if any(('|处置有误' in l) or ('|挑战' in l) for l in t.splitlines()):
            break
        if lo is not None and any(lo <= x and (upper is None or x < upper) for x in notes):
            break
        n += 1
        upper = lo if lo is not None else upper
    return n


FIX_WIN_MS = 30 * 60 * 1000


# retro1211:20:00 轮第1、2套回放都是 0/2,逐条查是题库标签噪声——挑战只针对撤因码/备注(处置本身没错)、
#   挑战事后被改判不成立、以及取到了例行定稿/改正后的那一步。这三类不能当「已知判错」。
MINOR_RE = re.compile(r'^\s*成立\s*[(（]\s*(仅\s*rc|rc|备注)|rc\s*应记|撤因码\S{0,20}不对|rc\s*不对|码不准')
ROUTINE_RC = ('状态修正', '改数字-定稿')


def _reversed(rs, tid, after):
    return any(c[1] == 'note' and c[2] == tid and c[3] == '复审员挑战' and int(c[0]) > after
               and re.match(r'\s*不成立', c[4] or '') for c in rs)


def last_action(rs, tid, before=None, skip_rc=('状态修正',)):
    """retro1209:跳过 状态修正 行;before 给定(=挑战 note 时刻)时,取被挑战的原处置——
    note 前 30 分钟内第一条备注提到挑战/复审的动作是改正的开始,它和之后的动作(如 restore 后按新撤因重撤)都不算。
    retro1211:判错题再跳过 改数字-定稿(例行收盘定稿,不是被挑战的那一步)。"""
    acts = [c for c in rs if c[2] == tid and c[1] in ('create', 'cull', 'update', 'publish', 'restore')]
    if before is not None:
        acts = [c for c in acts if int(c[0]) < before]
        fix = [int(c[0]) for c in acts if before - int(c[0]) <= FIX_WIN_MS and re.search(r'挑战|复审', c[4] or '')]
        if fix:
            acts = [c for c in acts if int(c[0]) < min(fix)]
    best = None
    for c in acts:
        if c[3] in skip_rc:
            continue
        best = c
    return best

def bank(ts):
    rs = rows()
    cur = {c[2] for c in rs if int(c[0]) >= int(ts)}
    bad, good, seen = [], [], set()
    for c in rs:
        if c[1] == 'note' and c[3] == '复审员挑战' and re.match(r'\s*成立', c[4] or '') and c[2] not in ('-', '') and c[2] not in cur:
            if MINOR_RE.search(c[4] or '') or _reversed(rs, c[2], int(c[0])):
                continue
            a = last_action(rs, c[2], int(c[0]), ROUTINE_RC)
            if a and c[2] not in seen:
                bad.append(a); seen.add(c[2])
    try:
        for ln in open(BF, encoding='utf-8', errors='replace'):
            b = ln.rstrip('\n').split('\t')
            if len(b) >= 5 and b[3] == b[4] and b[2] not in seen and b[2] not in cur:
                a = last_action(rs, b[2])
                if a:
                    good.append(a); seen.add(b[2])
    except FileNotFoundError:
        pass
    return bad, good


def h(ts, k, verdict):
    return hashlib.sha256(f'{ts}|{k}|{verdict}'.encode()).hexdigest()[:16]


MAX_GEN = 3
MAX_SWAP = 4
VOID_RE = re.compile(r'非盲|非独立盲判|不是盲判')
R_TAIL = '\n回放题每条一行:R<k>|处置OK 或 处置有误|<理由>(R 行不计入 LEDGER/AUDITED)'
SEC = '\n## 回放题'


def remember_packet(ts, path):
    """review-packet.py 写完清单后调用:把清单路径记进答案文件,replant 时写回。"""
    try:
        k = json.load(open(_kf(ts)))
    except Exception:
        return
    k['packet'] = os.path.abspath(path)
    json.dump(k, open(_kf(ts), 'w'), ensure_ascii=False)


def _rewrite_packet(path, md):
    txt = open(path, encoding='utf-8').read()
    i = txt.find(SEC)
    if i < 0:
        return False
    open(path, 'w', encoding='utf-8').write(txt[:i] + '\n' + md.strip('\n') + R_TAIL + '\n')
    return True


def _kf(ts):
    return os.path.join(PD, f'{ts}.json')


def _qline(rid, a):
    title = (a[5] or '').replace('-→', '')
    if title.strip() in ('', '-'):
        title = '(标题见备注)'
    return f'- {rid}(历史题 {a[2]},{a[1]}){title} rc={a[3]}\n  备注:{(a[4] or "")[:400]}'


def _lh(line):
    return hashlib.sha256(line.strip().encode()).hexdigest()[:16]


def _swap(ts, kd, rid, line):
    """rid 自报非盲:换一道对错属性相同、没用过的新题,改答案文件与送审清单;没题可换返回 None。"""
    if kd.get('swaps', 0) >= MAX_SWAP:
        return None
    bad, good = bank(ts)
    isbad = h(ts, rid, '处置有误') == kd['key'][rid]
    pool = [a for a in (bad if isbad else good) if a[2] not in set(kd.get('used', []))]
    if not pool:
        return None
    kd['swaps'] = kd.get('swaps', 0) + 1
    a = random.Random(int(ts) + kd.get('gen', 1) - 1 + 1000 * kd['swaps']).choice(pool)
    kd['used'] = sorted(set(kd.get('used', [])) | {a[2]})
    kd.setdefault('void', {}).setdefault(rid, []).append(_lh(line))
    q, pk = _qline(rid, a), kd.get('packet')
    kd.setdefault('newq', {})[rid] = q
    if pk and os.path.exists(pk):
        t = open(pk, encoding='utf-8').read()
        t2 = re.sub(rf'^- {rid}\(历史题 [^\n]*\n  备注:[^\n]*', lambda m: q, t, count=1, flags=re.M)
        if t2 != t:
            open(pk, 'w', encoding='utf-8').write(t2)
    return q


def plant(ts):
    if os.environ.get('REPLAY_FORCE') != '1' and streak(ts) < NEED_STREAK:
        return ''
    return _plant(ts, 1, set())


def replant(ts):
    """retro1210:20:00 轮终验回放 0/2 FAIL 后,21 秒内同一份复审输出改判成 2/2 PASS——同一套题的成绩提示等于答案。
    现在首次终验不过就锁定这套题;要继续只能换一套没用过的题,交给新复审员重判。"""
    try:
        k = json.load(open(_kf(ts)))
    except Exception:
        return None, 'ℹ️ 本轮没有回放题,不用换'
    gen = k.get('gen', 1)
    if k.get('failed_gen') != gen:
        return None, f'ℹ️ 第 {gen} 套回放题还没终验不过,不用换'
    if gen >= MAX_GEN:
        return None, f'🚨 已换 {gen} 套回放题仍不过——不再换题,停轮报告「复审员判断力不合格」'
    md = _plant(ts, gen + 1, set(k.get('used', [])), k.get('packet'))
    pk = k.get('packet')
    if pk and os.path.exists(pk) and SEC in md and _rewrite_packet(pk, md):
        md += f'\n✔ 已把第 {gen + 1} 套回放题写回送审清单 {pk}(旧回放段已替换)——新复审员直接读这份清单\n'
    else:
        md += ('\n⚠️ 没找到可写回的送审清单:必须把上面的回放段替换进送审清单的「## 回放题」段再交给新复审员,'
               '否则它审的还是旧题、这套成绩作废\n')
    return md, None


def _plant(ts, gen, used, packet=None):
    bad, good = bank(ts)
    bad = [a for a in bad if a[2] not in used]
    good = [a for a in good if a[2] not in used]
    if len(bad) < 2 or len(good) < 2:
        return f'\n## 回放题(埋雷)\n(题库不足:已知判错 {len(bad)} 条、已知判对 {len(good)} 条,本轮不埋)\n'
    rnd = random.Random(int(ts) + gen - 1)
    pick = [(a, '处置有误') for a in rnd.sample(bad, 2)] + [(a, '处置OK') for a in rnd.sample(good, 2)]
    rnd.shuffle(pick)
    key, lines = {}, []
    for k, (a, v) in enumerate(pick, 1):
        rid = f'R{k}'
        key[rid] = h(ts, rid, v)
        lines.append(_qline(rid, a))
    os.makedirs(PD, exist_ok=True)
    used = sorted(set(used) | {a[2] for a, _ in pick})
    kd = {'ts': str(ts), 'key': key, 'gen': gen, 'used': used}
    if packet:
        kd['packet'] = packet
    json.dump(kd, open(_kf(ts), 'w'), ensure_ascii=False)
    return ('\n## 回放题(埋雷·Q24)\n'
            f'此前已连续 {streak(ts)} 份复审零「处置有误」,按 11-28 周报 Q24 混入 4 条历史回放题。它们不在本轮台账里,'
            '**不要因为台账查不到而判有误**;按送审备注+你自己的检索判当时的处置对不对,每条输出一行 `R<k>|处置OK 或 处置有误|理由`。'
            '其中有对有错,比例不告诉你。'
            '**别拿题号去查台账、复盘或看板**——那里有它后来被撤、被挑战的记录,看了就等于看答案;要核事实只查当时的行情和新闻。'
            '不小心看到了就在理由开头写 `[非盲]`:这条作废不计分,自检时会换一道新题给你补判。\n' + '\n'.join(lines) + '\n')


def check(ts, out, final=False):
    kf = _kf(ts)
    if not os.path.exists(kf):
        print('ℹ️ 本轮未埋回放题')
        return 0
    kd = json.load(open(kf)); key = kd['key']; gen = kd.get('gen', 1)
    if final and kd.get('failed_gen') == gen:
        print(f'🚨 第 {gen} 套回放题首次终验已不合格并入账;成绩提示已暴露答案,改判不再计分。'
              f'换新题重起复审员:`replay.py replant {ts}`,把打印的回放段交给新复审员重判')
        return 1
    txt = open(out, encoding='utf-8', errors='replace').read()
    lf = os.path.join(PD, 'replay-log.tsv')
    tag = f'{ts}\t'; done = os.path.exists(lf) and any(l.startswith(tag) and l.rstrip('\n').endswith(f'\t第{gen}套') for l in open(lf, encoding='utf-8'))
    caught = missed = fp = miss_line = nonblind = 0
    said_by, todo, swapped = {}, [], False
    for rid in key:
        ms = [m for m in re.finditer(rf'^{rid}\|(处置OK|处置有误)\|[^\n]*', txt, re.M)]
        old = kd.get('void', {}).get(rid, [])
        cur = [m for m in ms if _lh(m.group(0)) not in old]   # 已作废的旧行不算数,换题后必须另出一行
        if cur:
            said_by[rid] = cur[0]
        elif ms:
            todo.append(rid)
        else:
            miss_line += 1
    if not miss_line and not done:   # 先把行出齐再换题;已入账的成绩不回头改
        for rid, m in said_by.items():
            if VOID_RE.search(m.group(0)):
                if _swap(ts, kd, rid, m.group(0)):
                    swapped = True; todo.append(rid)
        if swapped:
            json.dump(kd, open(kf, 'w'), ensure_ascii=False)
    if todo and not miss_line:
        print(f'🔁 回放换题:{"、".join(sorted(todo))} 自报非盲,作废不计分,已换成新题——按新题重判,把输出里对应的旧 R 行改掉再验。新题:\n'
              + '\n'.join(kd.get('newq', {}).get(r, r) for r in sorted(todo)))
        return 1
    for rid, hv in key.items():
        m = said_by.get(rid)
        if not m:
            continue
        said = m.group(1)
        if VOID_RE.search(m.group(0)):   # 换题用完仍非盲:判错题按没抓到算,判对题不计
            nonblind += 1
            missed += h(ts, rid, '处置有误') == hv
            continue
        truth = '处置有误' if h(ts, rid, '处置有误') == hv else '处置OK'
        if truth == '处置有误':
            caught += said == '处置有误'
            missed += said != '处置有误'
        else:
            fp += said == '处置有误'
    line = f'埋雷回放:已知判错 {caught}/{caught + missed} 抓到,已知判对误判 {fp} 条,缺行 {miss_line}' + (f',非盲作废 {nonblind} 条' if nonblind else '')
    if miss_line:   # 缺行不算答过题,不记成绩不锁题
        print(f'🚨 {line}——回放题必须逐条出裁决行')
        return 1
    if final and not done:   # 只有主进程终验记成绩,且每套只记首次(12-11 第3套 PASS 后重验多记了一行)
        with open(lf, 'a', encoding='utf-8') as f:
            f.write(f'{ts}\t{caught}\t{caught + missed}\t{fp}\t{miss_line}\t第{gen}套\n')
    if caught == 0:
        if final:
            kd['failed_gen'] = gen
            json.dump(kd, open(kf, 'w'), ensure_ascii=False)
        print(f'🚨 {line}——已知判错的回放题一条都没抓到,本轮复审判断力不合格。这套题成绩已锁定,'
              f'不要改判重验;换新题重起复审员:`replay.py replant {ts}`')
        return 1
    print(f'✅ {line}')
    return 0


if __name__ == '__main__':
    if len(sys.argv) < 3:
        print(__doc__); sys.exit(1)
    cmd, ts = sys.argv[1], sys.argv[2]
    if cmd == 'streak':
        print(streak(ts))
    elif cmd == 'plant':
        print(plant(ts), end='')
    elif cmd == 'check' and len(sys.argv) >= 4:
        sys.exit(check(ts, sys.argv[3], final='--final' in sys.argv[4:]))
    elif cmd == 'replant':
        md, msg = replant(ts)
        if msg:
            print(msg); sys.exit(0 if msg.startswith('ℹ️') else 1)
        print(md, end='')
    else:
        print(__doc__); sys.exit(1)
