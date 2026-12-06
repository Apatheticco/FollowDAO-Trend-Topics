#!/usr/bin/env python3
"""digest.py — 扫描通道摘要(11-30 架构 review 第 4 项,用户 12-01「4做」;先影子试跑,过了再切换)。

为什么:news 事件面 / 10 币价格 / 金 / 油 / 美元与指数这几个通道原样回灌进对话。11-30 23:00 轮同参数重放:
  新闻两路约 7.4 万字符、价格四批约 3.1 万字符(每个币回灌 10 根小时线,用的只是现价),合计约 10.6 万;一条一行约 1 万。
  会不会漏热点(回放 11-18~11-30 我建的 123 道题):标的在「标题+开头 80 字」里可见 26 道、只在正文里 13 道、
  新闻里根本没有 84 道(靠漏建对账/系统建题/涨跌榜/事件日历发现)。只在正文里的 13 道,加「正文另提代码」补回 6 道,
  剩 7 道里 6 道另有通道兜底,真可能漏的 1 道(11-18 CRM/NOW 软件股)。摘要只去正文不去条目;
  正文级的新名字检测仍由 hot-scan(hot-names.py)扫全文,不受影响。
试跑(三行写在 trial-digest.md):第一次(12-01 两轮)没过——存档 media 路是热门榜不是最新快讯;已补 latest_media,第二次试跑见 trial-digest.md。

用法:
  digest.py all [--mode 首扫|刷新]   新闻+事件检索+价格+看板一次出,落 ~/.trend-scout/digest/<ts>.txt(+同名 .json 原文)并打印;
                                     mode 默认读 current-checklist.tsv(首扫=近 24h 现拉;刷新/轻扫=距上一轮收尾 4–12h,≤6h 复用本轮 hot-scan 的新闻存档)
  digest.py news [--hours N] [--fresh]   只出新闻摘要
  digest.py prices                      只出价格:10 币+XAUT/PAXG(币安合约 24h)、原油/黄金/美元/VIX/三大指数 ETF(雅虎,同 coverage.quote 口径)
  digest.py check <run_ts>              影子对照:本轮新建/恢复的题,标的在摘要里看得到吗;只在正文里的有没有别的通道兜底;
                                        漏>0 或价格缺 → 退出 1,结果追加 trial-digest.tsv
注入(回归):DIGEST_DUMP(新闻存档 json) DIGEST_MEDIA_JSON(最新快讯条目) DIGEST_QUERIES_JSON({类别:[条目]}) DIGEST_NO_QUERY=1 DIGEST_BN_JSON(币安 24hr 全表)
  COVERAGE_QUOTES(雅虎,与 coverage.quote 同名注入) DIGEST_DIR DIGEST_NOW_MS DIGEST_TRIAL ACTIONS B0JSON COVERAGE_LOG EVENTS。
"""
import collections, glob, json, os, re, subprocess, sys, time

D = os.path.expanduser('~/.trend-scout')
sys.path.insert(0, D)
OUT = os.environ.get('DIGEST_DIR') or os.path.join(D, 'digest')
TRIAL = os.environ.get('DIGEST_TRIAL') or os.path.join(D, 'trial-digest.tsv')
HEAD = 80            # 摘要每条只留「标题+正文开头」前 80 字(回放口径)
TAIL_MAX = 6         # 正文另提代码最多列 6 个
COINS = ['BTC', 'ETH', 'SOL', 'BNB', 'XRP', 'DOGE', 'ADA', 'AVAX', 'LINK', 'HYPE', 'XAUT', 'PAXG']
# 不含布伦特:BZ=F 连续合约换月时「较前收」是假跌(12-01 00:15 实测 -6.49%,11-30 用户提醒「布伦特换月别当真跌」),
#   原通道也只有 CL=F;布伦特关口由 coverage.py MACRO 单独判
TRADFI = [('CL=F', 'WTI原油'), ('GC=F', '黄金期货'), ('DX-Y.NYB', '美元指数'),
          ('^VIX', 'VIX'), ('SPY', '标普ETF'), ('QQQ', '纳指100ETF'), ('DIA', '道指ETF')]
# 事件面原来还要查的四类(channels.json「news事件面」:listing/解锁/SEC/漏洞)
QUERIES = [('上所下架', 'listing delisting 上线 下架'), ('解锁', 'token unlock 解锁'),
           ('监管', 'SEC CFTC 监管 起诉 批准 ETF'), ('安全', 'exploit hack stolen 被盗 漏洞')]
TK = re.compile(r'(?<![A-Za-z0-9])\$?([A-Z][A-Z0-9]{1,5})(?![A-Za-z0-9])')
STOP = {'AI', 'CEO', 'CFO', 'CTO', 'IPO', 'ETF', 'ETFS', 'US', 'USA', 'USD', 'GDP', 'CPI', 'PPI', 'PCE', 'SEC', 'CFTC', 'FED',
        'FOMC', 'THE', 'AND', 'FOR', 'UTC', 'NFT', 'DEX', 'CEX', 'TVL', 'APY', 'APR', 'PM', 'AM', 'EST', 'ET', 'UK', 'EU',
        'OK', 'VS', 'Q1', 'Q2', 'Q3', 'Q4', 'YOY', 'QOQ', 'ATH', 'OTC', 'RWA', 'KOL', 'API', 'LLM', 'GPU', 'CPU', 'IT', 'RT',
        'JUST', 'IN', 'NEW', 'BREAKING', 'HTTP', 'HTTPS', 'WWW', 'COM', 'X', 'TG', 'DM', 'NY', 'LA', 'BBC', 'CNN', 'CNBC'}
GENERIC = {'板块', '半导体', '互联网', '软件', '电脑硬件', '美股', '加密', '光通信', '存储', '矿企', 'Hardware, Equipment & Parts'}


def now_ms():
    return int(os.environ.get('DIGEST_NOW_MS') or time.time() * 1000)


def _hm(ms):
    return time.strftime('%H:%M', time.localtime(ms / 1000)) if ms else '--:--'


def mode():
    try:
        m = re.search(r'mode=(\S+)', open(os.path.join(D, 'current-checklist.tsv'), encoding='utf-8').readline())
        return m.group(1) if m else '刷新'
    except OSError:
        return '刷新'


def window_hours(m, now=None):
    """v3.7.46(12-03 用户定新排班):首扫 24h、刷新 4h;轻扫=距上一轮收尾(last-refresh 末行)的时长,向上取整,夹在 4–12h
    ——07:00 轻扫离 23:00 轮 8h,固定 4h 会漏掉 23:00–03:00 的美股后半场。"""
    if m == '首扫':
        return 24
    # v3.7.53(12-06 用户批 W49 同步包 Q2):刷新也按距上一轮收尾夹 4–12h——15:15→20:00 隔 4h45m、周末 16:00→23:00 隔 7h,固定 4h 漏中间的新闻
    if m not in ('轻扫', '刷新'):
        return 4
    now = now if now is not None else now_ms()
    try:
        last = int(open(os.environ.get('REFRESH_FILE') or os.path.join(D, 'last-refresh.txt'), encoding='utf-8').read().split()[-1])
    except (OSError, ValueError, IndexError):
        return 12 if m == '轻扫' else 4
    h = -(-(now - last) // 3600000)
    return max(4, min(12, int(h)))


# ── 新闻 ─────────────────────────────────────────────────────────────
def clean(text):
    return re.sub(r'\s+', ' ', text or '').strip()


def head_tail(text):
    """(开头 80 字, 正文里另提而开头没有的代码)。check 与摘要同一口径,改这里两边一起变。"""
    t = clean(text)
    head = t[:HEAD]
    hs = {m.group(1) for m in TK.finditer(head)}
    tail = []
    for m in TK.finditer(t[HEAD:]):
        k = m.group(1)
        if k not in hs and k not in STOP and k not in tail:
            tail.append(k)
    return head, tail[:TAIL_MAX]


def fmt_item(it, prefix=''):
    head, tail = head_tail(it.get('text'))
    src = (it.get('src') or '').split(':')[0]
    tag = {'media': '媒', 'telegram': 'TG', 'twitter': 'X'}.get(src, src[:4] or '检')
    return f"{_hm(it.get('ts'))} [{prefix}{tag}·{(it.get('name') or '')[:18]}] {head}" + (f" ｜正文另提 {' '.join(tail)}" if tail else '')


def _dedupe_key(it):
    return clean(it.get('text'))[:40].lower()


def load_dump(hours, fresh=False):
    """本轮 hot-scan 已用 news-fetch 落了近 6h 存档(媒体/TG/推特各 50 条),刷新轮直接复用;首扫要 24h 或存档超 90 分钟 → 现拉。"""
    inj = os.environ.get('DIGEST_DUMP')
    if inj:
        d = json.load(open(inj, encoding='utf-8'))
        return d, inj
    import news_fetch as nf
    path = None
    if not fresh and hours <= 6:
        fs = sorted(glob.glob(os.path.join(nf.DUMP, '*.json')))
        if fs and now_ms() - int(os.path.basename(fs[-1])[:-5]) <= 90 * 60000:
            path = fs[-1]
    if path is None:
        path, _, _ = nf.fetch(rng='1d' if hours > 6 else '6h', limit=100 if hours > 6 else 50)
    return json.load(open(path, encoding='utf-8')), path


def latest_media(hours):
    """按时间取最新媒体快讯(sources=[media],一次上限 50 条)。→ (条目, 报错或 None)
    12-01 试跑第 2 轮漏了 BlockBeats 15:06「韩国KOSPI指数收涨1.2%」:hot-scan 存档里「media」那一路没传 sources,
      接口退回热门榜(6h 只 24 条、按热度挑),而原 news事件面传 sources=[media] 按时间取。这里补上同一口径。
    实测(12-01 15:25):sources=[media] 严格按时间倒序、没有翻页参数,50 条只覆盖最近约 25 分钟(原通道 30 条约 15 分钟),
      1d 与 4h 返回相同——拉不满 4 小时,所以摘要表头打出实际覆盖时段,不冒充全窗口。"""
    inj = os.environ.get('DIGEST_MEDIA_JSON')
    if inj:
        return json.load(open(inj, encoding='utf-8')), None
    if os.environ.get('DIGEST_NO_QUERY'):
        return [], None
    try:
        import news_fetch as nf
        r = nf.SSE().call('news', {'asset_type': 'crypto', 'sources': ['media'], 'time_range': '1d' if hours > 6 else '4h',
                                   'limit': 50, 'verbosity': 'standard'})
        if '_error' in r:
            return [], r['_error'][:120]
        res = r.get('results') or {}
        return nf._norm(res.get('articles') or [], 'media:latest') + nf._norm(res.get('social') or [], 'media:latest'), None
    except (Exception, SystemExit) as e:
        return [], str(e)[:160]


def event_items(hours):
    if os.environ.get('DIGEST_NO_QUERY'):
        return {}, {}
    inj = os.environ.get('DIGEST_QUERIES_JSON')
    if inj:
        return json.load(open(inj, encoding='utf-8')), {}
    out, errs = {}, {}
    try:
        import news_fetch as nf
        s = nf.SSE()
        for label, q in QUERIES:
            r = s.call('news', {'query': q, 'asset_type': 'crypto', 'time_range': '1d' if hours > 6 else '4h',
                                'limit': 10, 'verbosity': 'standard'})
            if '_error' in r:
                errs[label], out[label] = r['_error'][:120], []
                continue
            res = r.get('results') or {}
            out[label] = nf._norm(res.get('articles') or [], 'media:article') + nf._norm(res.get('social') or [], 'query:social')
    except (Exception, SystemExit) as e:
        errs['连接'] = str(e)[:160]
    return out, errs


def news(hours, fresh=False):
    """→ (行, 原文列表, 报错)"""
    L, raws, errs = [], [], {}
    try:
        d, path = load_dump(hours, fresh)
    except (Exception, SystemExit) as e:
        return [f'== 新闻 == 🚨 取数失败:{str(e)[:160]}——本轮退回原 news 事件面通道'], [], {'存档': str(e)[:160]}
    errs.update({f'存档·{k}': v for k, v in (d.get('errors') or {}).items()})
    cut = now_ms() - hours * 3600000
    seen, items = set(), []
    cnt = collections.Counter()
    for src, arr in (d.get('pulls') or {}).items():
        for it in arr:
            if (it.get('ts') or 0) < cut:
                continue
            cnt[src] += 1
            raws.append(clean(it.get('text')))
            k = _dedupe_key(it)
            if k and k not in seen:
                seen.add(k)
                items.append(it)
    lm, lm_err = latest_media(hours)
    if lm_err:
        errs['最新快讯'] = lm_err
    lts = [it.get('ts') or 0 for it in lm if it.get('ts')]
    for it in lm:
        if (it.get('ts') or 0) < cut:
            continue
        cnt['最新快讯'] += 1
        raws.append(clean(it.get('text')))
        k = _dedupe_key(it)
        if k and k not in seen:
            seen.add(k)
            items.append(it)
    items.sort(key=lambda x: -(x.get('ts') or 0))
    span = f";最新快讯覆盖 {_hm(min(lts))}→{_hm(max(lts))}(接口一次上限 50 条,更早的快讯看不到)" if lts else ''
    L.append(f"== 新闻(近 {hours}h;存档 {_hm(d.get('ts'))} 拉取;" + ' / '.join(f'{k} {v}' for k, v in sorted(cnt.items()))
             + f"{span};去重后 {len(items)} 条;每条=标题+正文开头 {HEAD} 字,｜后是正文里另提的代码) ==")
    L += [fmt_item(it) for it in items]
    ev, ev_err = event_items(hours)
    errs.update({f'检索·{k}': v for k, v in ev_err.items()})
    if ev or ev_err:
        L.append('== 事件检索(上所下架/解锁/监管/安全,各 ≤10 条;与上面重复的不再列) ==')
        for label, arr in ev.items():
            for it in arr:
                raws.append(clean(it.get('text')))
                k = _dedupe_key(it)
                if k and k not in seen:
                    seen.add(k)
                    L.append(fmt_item(it, prefix=label + '·'))
    if errs:
        L.append('⚠️ 新闻取数报错:' + ';'.join(f'{k}={v}' for k, v in errs.items()) + '——这部分退回原通道补查')
    return L, raws, errs


# ── 价格 ─────────────────────────────────────────────────────────────
def _num(v):
    s = ('%.8f' % float(v)).rstrip('0').rstrip('.')
    return s


def bn_all():
    inj = os.environ.get('DIGEST_BN_JSON')
    if inj:
        return json.load(open(inj, encoding='utf-8'))
    r = subprocess.run(['curl', '-sS', '--max-time', '15', '-A', 'Mozilla/5.0', 'https://fapi.binance.com/fapi/v1/ticker/24hr'],
                       capture_output=True, text=True)
    try:
        return json.loads(r.stdout)
    except ValueError:
        return []


def prices():
    """→ (行, 缺的标的)。只给全景;标题里的涨跌幅仍须 pct.py 现算(一次舍入、拦漂移)。"""
    L, bad = ['== 价格(币=币安合约滚动 24h;其余=雅虎较前收,口径同 coverage.quote) =='], []
    by = {x.get('symbol'): x for x in (bn_all() or []) if isinstance(x, dict)}
    for c in COINS:
        x = by.get(c + 'USDT')
        if not x or 'lastPrice' not in x:
            bad.append(c)
            L.append(f'{c:<5} 取数失败')
            continue
        age = (now_ms() - int(x.get('closeTime') or now_ms())) // 60000
        frozen = f'  ⚠️ {age} 分钟没更新(冻结值)' if age > 30 else ''
        L.append(f"{c:<5} {_num(x['lastPrice'])}  24h {float(x['priceChangePercent']):+.2f}%  合约成交 {float(x['quoteVolume']) / 1e8:.1f}亿美元{frozen}")
    import coverage
    for sym, name in TRADFI:
        q = coverage.quote(sym)
        if not q or not q[1]:
            bad.append(sym)
            L.append(f'{sym:<8} {name} 取数失败')
            continue
        L.append(f'{sym:<8} {name} {float(q[0]):.2f}  较前收 {(float(q[0]) / float(q[1]) - 1) * 100:+.2f}%')
    try:
        import lint
        sess = '美股常规时段进行中' if lint.us_session_open() else '美股不在常规时段(ETF 为最近收盘价)'
    except Exception:
        sess = '美股时段未知'
    L.append(f'({sess};金/银/油关口与 60 天新高低、指数过线由 coverage.py 判,这里只看全景)')
    return L, bad


# ── 看板 ─────────────────────────────────────────────────────────────
def _cts(t):
    try:
        return int(time.mktime(time.strptime(str(t.get('created_at'))[:19], '%Y-%m-%d %H:%M:%S')) * 1000)
    except ValueError:
        return 0


def board():
    p = os.environ.get('B0JSON') or os.path.join(D, 'b0-latest.json')
    try:
        d = json.load(open(p, encoding='utf-8'))
    except (OSError, ValueError):
        return ['== 看板 == 取数失败(先跑 b0-audit.sh --fetch)']
    T = d if isinstance(d, list) else (d.get('topics') or [])
    nm = now_ms()
    today = time.strftime('%Y-%m-%d', time.localtime(nm / 1000))
    day = [t for t in T if str(t.get('created_at', '')).startswith(today)]
    win = [t for t in T if _cts(t) >= nm - 86400000]
    fmt = lambda xs: (lambda c: f'{len(xs)} 条(上线 {c[0]} / 待审 {c[1] + c[2]} / 隐藏 {c[3]})')(collections.Counter(t.get('status') for t in xs))
    return [f'== 看板(b0-latest.json,{_hm(int(os.path.getmtime(p) * 1000))} 拉取;与 B0console 通道同一端点) ==',
            f'今日建 {fmt(day)};近 24h 建 {fmt(win)}']


# ── 汇总 ─────────────────────────────────────────────────────────────
def cmd_all(a):
    m = a[a.index('--mode') + 1] if '--mode' in a else mode()
    hours = window_hours(m)
    nl, raws, nerr = news(hours, fresh=(m == '首扫' or hours > 6))
    pl, bad = prices()
    bl = board()
    ts = now_ms()
    L = [f'# 扫描摘要 {_hm(ts)} 模式={m}'] + nl + pl + bl
    n_news = sum(1 for x in nl if re.match(r'^\d\d:\d\d \[|^--:-- \[', x))
    tot = len(COINS) + len(TRADFI)
    L.append(f"DIGEST: 新闻={n_news}条 价格={tot - len(bad)}/{tot}" + (f" 缺={','.join(bad)}" if bad else '')
             + (f" 新闻报错={len(nerr)}" if nerr else ''))
    os.makedirs(OUT, exist_ok=True)
    txt = '\n'.join(L) + '\n'
    open(os.path.join(OUT, f'{ts}.txt'), 'w', encoding='utf-8').write(txt)
    json.dump({'ts': ts, 'mode': m, 'raw': raws}, open(os.path.join(OUT, f'{ts}.json'), 'w', encoding='utf-8'), ensure_ascii=False)
    for f in sorted(glob.glob(os.path.join(OUT, '*.txt')))[:-48]:   # 只留最近 48 份(≈两周的轮次)
        for g in (f, f[:-4] + '.json'):
            if os.path.exists(g):
                os.remove(g)
    print(txt + f'→ {os.path.join(OUT, f"{ts}.txt")}')
    return 2 if (bad or nerr) else 0


def cmd_news(a):
    hours = float(a[a.index('--hours') + 1]) if '--hours' in a else window_hours(mode())
    L, _, errs = news(hours, fresh='--fresh' in a)
    print('\n'.join(L))
    return 2 if errs else 0


def cmd_prices(a):
    L, bad = prices()
    print('\n'.join(L))
    return 2 if bad else 0


# ── 影子对照 ─────────────────────────────────────────────────────────
def _hit(k, text):
    if k.isascii():
        return re.search(r'(?<![A-Za-z0-9])' + re.escape(k) + r'(?![A-Za-z0-9])', text, re.I) is not None
    return k in text


def cmd_check(a):
    """本轮新建/恢复的题(撤题的标的都来自看板,不算发现)逐条:标的在摘要可见 / 只在正文但别的通道也抓到 / 新闻外 / 漏。"""
    if not a or not a[0].isdigit():
        sys.exit('用法: digest.py check <run_ts>')
    run_ts = int(a[0])
    fs = [f for f in sorted(glob.glob(os.path.join(OUT, '*.txt'))) if int(os.path.basename(f)[:-4]) >= run_ts - 10 * 60000]
    if not fs:
        print(f'🚨 本轮(run_ts={run_ts})没跑 digest.py all——影子对照无从比')
        return 1
    vis = open(fs[-1], encoding='utf-8').read()
    try:
        raw = '\n'.join(json.load(open(fs[-1][:-4] + '.json', encoding='utf-8')).get('raw') or [])
    except (OSError, ValueError):
        raw = ''
    import ledger
    acts = [r for r in ledger.rows() if r[0] >= run_ts and r[1] in ('create', 'restore') and r[2] not in ('-', '')]
    ids = list(dict.fromkeys(str(r[2]) for r in acts))
    p = os.environ.get('B0JSON') or os.path.join(D, 'b0-latest.json')
    try:
        d = json.load(open(p, encoding='utf-8'))
        T = d if isinstance(d, list) else (d.get('topics') or [])
    except (OSError, ValueError):
        T = []
    kw = {str(t['id']): str(t.get('keywords') or '') for t in T}
    mine = {str(r[2]) for r in ledger.rows() if r[1] == 'create'}
    cov = [l.rstrip('\n').split('\t') for l in open(os.environ.get('COVERAGE_LOG') or os.path.join(D, 'coverage.log.tsv'), encoding='utf-8')
           if l[:1].isdigit()] if os.path.exists(os.environ.get('COVERAGE_LOG') or os.path.join(D, 'coverage.log.tsv')) else []
    ev_path = os.environ.get('EVENTS') or os.path.join(D, 'event-watch.tsv')
    ev = open(ev_path, encoding='utf-8').read() if os.path.exists(ev_path) else ''
    res, rows = collections.Counter(), []
    for i in ids:
        ks = [k.strip() for k in kw.get(i, '').split(',') if k.strip() and k.strip() not in GENERIC]
        if not ks:
            res['无关键词'] += 1
            rows.append((i, '无关键词', '-'))
            continue
        if any(_hit(k, vis) for k in ks):
            res['摘要可见'] += 1
            continue
        if not any(_hit(k, raw) for k in ks):
            res['新闻外'] += 1
            continue
        why = []
        tick = [k for k in ks if k.isascii()]
        if any(len(c) >= 5 and int(c[0]) >= run_ts - 3600000 and any(c[2].upper() == k.upper() for k in tick) for c in cov):
            why.append('漏建对账')
        if any(str(t['id']) not in mine and str(t['id']) != i and abs(_cts(t) - now_ms()) <= 8 * 3600000
               and any(_hit(k, str(t.get('keywords') or '')) for k in tick) for t in T):
            why.append('系统建题')
        if any(_hit(k, ev) for k in ks):
            why.append('事件日历')
        if why:
            res['别的通道'] += 1
            rows.append((i, '只在正文·' + '/'.join(why), ','.join(ks)))
        else:
            res['漏'] += 1
            rows.append((i, '漏(只在正文、别的通道也没有)', ','.join(ks)))
    price_ok = '取数失败' not in vis
    for i, v, k in rows:
        print(f'  {i} {v} [{k}]')
    line = (f"DIGEST-CHECK: 新建/恢复={len(ids)} 摘要可见={res['摘要可见']} 别的通道={res['别的通道']} 新闻外={res['新闻外']}"
            f" 漏={res['漏']} 价格={'齐' if price_ok else '缺'}" + (f" 无关键词={res['无关键词']}" if res['无关键词'] else ''))
    print(line)
    with open(TRIAL, 'a', encoding='utf-8') as f:
        f.write(f"{now_ms()}\t{run_ts}\t{os.path.basename(fs[-1])}\t{line}\n")
    return 1 if (res['漏'] or not price_ok) else 0


def main():
    a = sys.argv[1:]
    cmds = {'all': cmd_all, 'news': cmd_news, 'prices': cmd_prices, 'check': cmd_check}
    if not a or a[0] not in cmds:
        print(__doc__)
        sys.exit(2)
    sys.exit(cmds[a[0]](a[1:]))


if __name__ == '__main__':
    main()
