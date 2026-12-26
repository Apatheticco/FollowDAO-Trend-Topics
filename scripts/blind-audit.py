#!/usr/bin/env python3
"""blind-audit.py — 每周盲审(v3.7.1,用户 10-15 同意「每周 10 分钟盲审 20 题」)。资格线第①条的唯一数据源。

为什么:唯一一次拿你的口径量生产质量是 09-30 盲审 264 题——生产「留」约一半与你不符,而模型与生产一致 98%:
内部自查可以自洽 98% 同时一半是错的。托管后你不在会话里,只能每周抽样把这条「外部真值」续上。

流程(全在群里异步完成):
  sample  从近 7 天看板题里抽 20 道(终态留 10 / 撤 10,不足就有多少抽多少),只留题面,存 blind/<周>.json
  post    发群:编号+域+题面(不给终态);你回「盲审 <周> 撤 3,7,12」(没列的都算留),全留回「盲审 <周> 全留」
  post --chunk  12-01 起每天发一组(≤4 题,一天只发一次;前一组没回的在新组里提醒),回复「盲审 <周>-<组> 撤 6,8」/「盲审 <周>-<组> 全留」
                (学习回路 review 第 4 条:7 周出题只有 5 周有回复,整批 20 题一次答门槛太高)
  sync    §0 开跑调:读群主回复 → 逐题与生产终态比对,写 blind-audit.tsv(ts 批 id 你 生产 一致),
          不一致的写 blind-disagree.tsv(周报规则梳理的输入,也是回归用例候选);打印一致率
  record <周> "<撤 3,7,12>"   不走群、手动录入同一格式
注入(回归):BLIND_DIR BLIND_AUDIT BLIND_B0(样本池 json,跳过联网拉取) ASK_FAKE_MSGS ASK_NO_SEND。
"""
import json, os, random, re, subprocess, sys, time, datetime

D = os.path.expanduser('~/.trend-scout')
sys.path.insert(0, D)
BD = os.environ.get('BLIND_DIR') or os.path.join(D, 'blind')
OUT = os.environ.get('BLIND_AUDIT') or os.path.join(D, 'blind-audit.tsv')
DIS = os.environ.get('BLIND_DISAGREE') or os.path.join(D, 'blind-disagree.tsv')
ACT = os.environ.get('BLIND_ACTIONS') or os.path.join(D, 'actions.tsv')

# v3.7.18(10-26 用户定「按你的建议调整出题」):W42/W43 的 8 道不一致里,2 道是系统/团队后台隐藏的(不是我的判断),
#   4 道是因重复/反转撤的(盲审只看题面,看不到同日重复与之后的价格)。出题时:① 撤题只抽我落过 cull 账的;
#   ② 重复/反转撤的题附一行背景,让盲审判的是「这条该不该在前台」,而不是「题面单看像不像好题」。
CONTEXT = {'重复': '附:同期已有同标的同切面的题,本条与之重复', '反转错向': '附:之后实测方向已与标题相反', '事实错误': '附:撤时实测数字与标题不符(如数字已过时或方向已反)'}
# 11-30 用户定(W48 盲审 5 道不一致里 3 道是系统在有效期内重写了标题:我撤的是旧题面,盲审看到的是新题面):
#   撤题出题用撤题那一刻的题面(cull 备注开头『…』,topic.py/b0-cull 落账都这么写),取不到才退回看板现标题;
#   事实错误-数字撤的题附背景(数字过时/方向已反单看题面看不出,与重复/反转同理)。


def my_culls(with_title=False):
    """{id: rc};with_title=True 时 {id: (rc, 撤题时题面或 None)}。同 id 多次撤以最后一次为准。"""
    out = {}
    try:
        for ln in open(ACT, encoding='utf-8'):
            c = ln.rstrip('\n').split('\t')
            if len(c) >= 4 and c[1] == 'cull' and c[2] not in ('-', ''):
                m = re.match(r'\s*(?:判据=)?\s*『([^』]+)』', c[4] if len(c) > 4 else '')
                out[c[2]] = (c[3], m.group(1).strip() if m else None) if with_title else c[3]
    except FileNotFoundError:
        pass
    return out


def context_of(rc):
    for k, v in CONTEXT.items():
        if (rc or '').startswith(k):
            return v
    return ''


def week_id(now=None):
    y, w, _ = (now or datetime.date.today()).isocalendar()
    return f'{y}-W{w:02d}'


def pool():
    p = os.environ.get('BLIND_B0')
    if not p:
        today = datetime.date.today()
        p = os.path.join(BD, '_pool.json')
        os.makedirs(BD, exist_ok=True)
        r = subprocess.run([sys.executable, os.path.join(D, 'b0-fetch.py'), (today - datetime.timedelta(days=7)).isoformat(),
                            today.isoformat(), '--out', p], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit('🚨 拉 7 天看板失败: ' + (r.stdout + r.stderr)[-200:])
    d = json.load(open(p, encoding='utf-8'))
    return d if isinstance(d, list) else d.get('topics') or []


def cmd_sample(a):
    n = int(a[a.index('--n') + 1]) if '--n' in a else 20
    wk = a[a.index('--week') + 1] if '--week' in a else week_id()
    path = os.path.join(BD, f'{wk}.json')
    if os.path.exists(path) and '--force' not in a:
        sys.exit(f'{wk} 已抽过({path});重抽加 --force')
    tp = [t for t in pool() if t.get('status') in (0, 3)]
    rnd = random.Random(wk)
    keep = [t for t in tp if t['status'] == 0]
    mct = my_culls(with_title=True)
    mc = {k: v[0] for k, v in mct.items()}
    cull = [t for t in tp if t['status'] == 3 and str(t['id']) in mc]   # v3.7.18 只抽我撤的,后台隐藏的不算我的判断
    # 12-05 用户定(「按你的建议改」):重复/反转/事实错误撤的题光看题面判不了,原先附背景——但只有撤题带附注,
    #   见附注即知答案(W44–W49 每周 1–4 道),盲审不盲。改为这几类不入样。
    cull = [t for t in cull if not context_of(mc[str(t['id'])])]
    rnd.shuffle(keep)
    rnd.shuffle(cull)
    half = n // 2
    pick = keep[:half] + cull[:n - min(half, len(keep))]
    pick = pick[:n]
    rnd.shuffle(pick)
    def _title(t):
        if t['status'] == 3:
            ct = mct.get(str(t['id']), (None, None))[1]
            if ct:
                return ct
        return t.get('original_title') or t.get('title')
    items = [{'n': i + 1, 'id': str(t['id']), 'domain': t.get('domain'), 'title': _title(t),
              'keywords': t.get('keywords'), 'created_at': t.get('created_at'), 'prod': '留' if t['status'] == 0 else '撤',
              'context': context_of(mc.get(str(t['id']))) if t['status'] == 3 else ''}
             for i, t in enumerate(pick)]
    # 周报 W50(12-12 用户「盲审题面附上关键事实，改吧」):留题撤题一律附行情原始数据算的中性读数,不抄生产备注
    if not os.environ.get('BLIND_NO_FACTS'):
        import blind_facts
        for x in items:
            x['facts'] = blind_facts.facts_of(x['domain'], x['created_at'], x['keywords'])
    os.makedirs(BD, exist_ok=True)
    json.dump({'week': wk, 'sampled_at': int(time.time() * 1000), 'items': items}, open(path, 'w', encoding='utf-8'),
              ensure_ascii=False, indent=1)
    print(f'✔ {wk} 抽 {len(items)} 题(留 {sum(1 for x in items if x["prod"] == "留")} / 撤 {sum(1 for x in items if x["prod"] == "撤")}) → {path}')


def _load(wk):
    path = os.path.join(BD, f'{wk}.json')
    if not os.path.exists(path):
        sys.exit(f'没有 {wk} 的样本,先 sample')
    return json.load(open(path, encoding='utf-8'))


CHUNK = int(os.environ.get('BLIND_CHUNK') or 4)


def _chunks(b):
    it = b['items']
    return [it[k:k + CHUNK] for k in range(0, len(it), CHUNK)]


def _today():
    return time.strftime('%Y-%m-%d', time.localtime(int(os.environ.get('BLIND_NOW_MS') or time.time() * 1000) / 1000))


def _latest_week():
    fs = sorted(f[:-5] for f in os.listdir(BD) if re.fullmatch(r'\d{4}-W\d{2}\.json', f)) if os.path.isdir(BD) else []
    return fs[-1] if fs else None


def _send(msg, key):
    if os.environ.get('ASK_NO_SEND'):
        print(msg)
        return True
    import ask
    Lk = ask._lark()
    cfg = Lk.cfg_load()
    if not cfg.get('enabled') or not cfg.get('chat_id'):
        sys.exit('Lark 未启用')
    rc, data, err = Lk._cli(['im', '+messages-send', '--as', 'bot', '--chat-id', cfg['chat_id'], '--markdown', msg,
                             '--idempotency-key', key, '--json'])
    ok = rc == 0 and Lk._msg_id(data)
    print(('✔ 已发群 ' + str(Lk._msg_id(data))) if ok else ('🚨 发群失败:' + str(err)[:200]))
    return bool(ok)


def cmd_post_chunk(a):
    """每天一组(12-01 学习回路 review 第 4 条):最新一周样本里下一组没发过的;今天已发过就不发;前面发了没回的组在消息里提醒。"""
    wk = a[a.index('--week') + 1] if '--week' in a else _latest_week()
    if not wk:
        print('BLIND: 还没有样本(周六 sample)')
        return
    path = os.path.join(BD, f'{wk}.json')
    b = _load(wk)
    posted = b.setdefault('posted_chunks', {})
    if any(v.get('day') == _today() for v in posted.values()) and '--force' not in a:
        print(f'BLIND: {wk} 今天已发过一组')
        return
    done = _recorded(wk)
    chunks = _chunks(b)
    nxt = next((k for k in range(1, len(chunks) + 1)
                if str(k) not in posted and not all(x['id'] in done for x in chunks[k - 1])), None)   # 整周答过的(如 W48 11-30 整批回复)不再发
    if nxt is None:
        left = [k for k in range(1, len(chunks) + 1) if not all(x['id'] in done for x in chunks[k - 1])]
        print(f'BLIND: {wk} 各组都已发' + (f',第 {",".join(map(str, left))} 组还没回' if left else ',全部答完'))
        return
    items = chunks[nxt - 1]
    pend = [k for k in sorted(map(int, posted)) if not all(x['id'] in done for x in chunks[k - 1])]
    L = [f'🔍 **今日盲审 {wk} 第 {nxt}/{len(chunks)} 组**({len(items)} 题,只看题面判「留」还是「撤」,约 1 分钟)',
         f'回复:**盲审 {wk}-{nxt} 撤 {items[0]["n"]}**(写题号,没列的都算留);全留回 **盲审 {wk}-{nxt} 全留**。']
    for x in items:
        L.append(f"{x['n']}. [{'币' if x['domain'] == 'crypto' else '美股/宏观'}] {x['title']}" + (f"({x['context']})" if x.get('context') else '')
                 + (f"\n　　{x['facts']}" if x.get('facts') else ''))
    if pend:
        L.append(f'(第 {"、".join(map(str, pend))} 组还没回,可以一起回:盲审 {wk}-<组号> …)')
    if _send('\n'.join(L), f'blind-{wk}-{nxt}'):
        posted[str(nxt)] = {'day': _today(), 'ts': int(time.time() * 1000)}
        json.dump(b, open(path, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)


def cmd_post(a):
    if '--chunk' in a:
        return cmd_post_chunk(a)
    wk = a[0] if a and not a[0].startswith('--') else week_id()
    b = _load(wk)
    L = [f'🔍 **本周盲审 {wk}**（{len(b["items"])} 题，只看题面判「留」还是「撤」，约 10 分钟）',
         f'回复：**盲审 {wk} 撤 3,7,12**（没列的都算留）；全留回 **盲审 {wk} 全留**。结果进周报「资格线·盲审一致率」。']
    for x in b['items']:
        L.append(f"{x['n']}. [{'币' if x['domain'] == 'crypto' else '美股/宏观'}] {x['title']}"
                 + (f"（{x['context']}）" if x.get('context') else '')
                 + (f"\n　　{x['facts']}" if x.get('facts') else ''))
    msg = '\n'.join(L)
    if '--dry' in a or os.environ.get('ASK_NO_SEND'):
        print(msg)
        return
    import ask
    Lk = ask._lark()
    cfg = Lk.cfg_load()
    if not cfg.get('enabled') or not cfg.get('chat_id'):
        sys.exit('Lark 未启用')
    rc, data, err = Lk._cli(['im', '+messages-send', '--as', 'bot', '--chat-id', cfg['chat_id'], '--markdown', msg,
                             '--idempotency-key', f'blind-{wk}', '--json'])
    print(('✔ 已发群 ' + str(Lk._msg_id(data))) if rc == 0 and Lk._msg_id(data) else ('🚨 发群失败:' + str(err)[:200]))


REPLY = re.compile(r'盲审\s*(\d{4}-W\d{2})(?:-(\d+))?\s*(全留|撤\s*([\d,，、\s]+))')


def _recorded(wk):
    """该周已录过答案的题 id(12-01 起按题记,拆组回复时只录这一组没录过的)。"""
    s = set()
    if os.path.exists(OUT):
        for l in open(OUT, encoding='utf-8'):
            x = l.split('\t')
            if len(x) > 2 and x[1] == wk:
                s.add(x[2])
    return s


def record(wk, spec, src='手动', chunk=None):
    b = _load(wk)
    m = re.match(r'\s*(全留|撤\s*([\d,，、\s]+))', spec)
    if not m:
        sys.exit('格式:「撤 3,7,12」或「全留」')
    scope = _chunks(b)[int(chunk) - 1] if chunk and 0 < int(chunk) <= len(_chunks(b)) else b['items']
    done = _recorded(wk)
    todo = [x for x in scope if x['id'] not in done]
    if not todo:
        print(f'ℹ️ {wk}' + (f'-{chunk}' if chunk else '') + ' 已录过,忽略重复回复')
        return
    culled = set() if m.group(1) == '全留' else {int(x) for x in re.findall(r'\d+', m.group(2))}
    stray = sorted(culled - {x['n'] for x in scope})
    if stray:
        print(f'⚠️ 题号 {stray} 不在{"第 " + str(chunk) + " 组" if chunk else "本周样本"}里,忽略')
    now = int(time.time() * 1000)
    agree = 0
    with open(OUT, 'a', encoding='utf-8') as f, open(DIS, 'a', encoding='utf-8') as g:
        for x in todo:
            you = '撤' if x['n'] in culled else '留'
            ok = you == x['prod']
            agree += ok
            f.write(f"{now}\t{wk}\t{x['id']}\t{you}\t{x['prod']}\t{int(ok)}\n")
            if not ok:
                g.write(f"{now}\t{wk}\t{x['id']}\t你={you}\t生产={x['prod']}\t{x['domain']}\t{x['title']}\t{x.get('keywords') or ''}\n")
    n = len(todo)
    print(f'✔ 盲审 {wk}' + (f'-{chunk}' if chunk else '') + f'({src}):一致 {agree}/{n} = {agree / max(1, n):.0%};不一致 {n - agree} 题已写 blind-disagree.tsv')


def cmd_sync(a):
    import ask
    since = int(time.time() * 1000) - 8 * 86400 * 1000
    msgs, _ = ask._messages(since)
    hit = 0
    for ts, who, txt in msgs:
        for m in REPLY.finditer(txt):
            if who != '群主':
                print(f'ℹ️ {who} 回了盲审——非群主,只作参考')
                continue
            if not os.path.exists(os.path.join(BD, f'{m.group(1)}.json')):
                continue
            record(m.group(1), m.group(3), src=f'群 {ts}', chunk=m.group(2))
            hit += 1
    if not hit:
        print('BLIND: 无新盲审回复')


def main():
    a = sys.argv[1:]
    if not a or a[0] not in ('sample', 'post', 'sync', 'record'):
        print(__doc__)
        sys.exit(2)
    if a[0] == 'record':
        if len(a) < 3:
            sys.exit('用法: blind-audit.py record <周>[-<组>] "<撤 3,7,12|全留>"')
        m = re.fullmatch(r'(\d{4}-W\d{2})(?:-(\d+))?', a[1])
        if not m:
            sys.exit('周写成 2026-W49,分组写成 2026-W49-2')
        record(m.group(1), a[2], chunk=m.group(2))
    else:
        {'sample': cmd_sample, 'post': cmd_post, 'sync': cmd_sync}[a[0]](a[1:])


if __name__ == '__main__':
    main()
