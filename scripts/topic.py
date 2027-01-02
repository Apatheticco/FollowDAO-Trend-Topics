#!/usr/bin/env python3
"""topic.py — 看板写操作的唯一入口(v3.7.0):预检 → 写看板 → 用真实 id 记账 → 回读核对,一条命令做完。

为什么:
  ① 记账和写看板分两步、由模型排顺序 → 10-14 同批并发,记账被拒、看板已改,出现无账写入;
     「先记账」又让建题行只能记 id「-」,周报两项指标与 b0-audit ⑤ 静默失效三周(见 ledger.py)。
  ② 机械活交给模型做 → 10-15 RKLB 跌幅两次舍入写错、送审清单计数写错。
  撤题早有正例:b0-cull.py 把「写+记账」合成一步,10-15 首扫 14 次写入零顺序错误。本工具把这条路推广到建/改/上线/撤/恢复。

顺序(每条写操作):
  1. 预检:标题机械闸(lint.py,FAIL 拦)·--pct 涨跌幅核对(pct.py)·keywords 格式(字符串、≤4 个)·
     (系统建 tradfi 题窗口内改标题会被系统刷回,工具 12-24 起不拦、靠自觉)·log-action.sh 全部闸(LA_CHECK=1,只校验不落账)
     任一不过 → 不碰看板,拦截照样进 actions-rejected.tsv(周报 ⑥ 数得到)
  2. 写看板(console-mcp,失败 → 不落账,退出)
  3. 立刻落账(建题用真实 id;落账失败 → 写进 actions-unlogged.tsv,checklist verify 不放行)
  4. 回读核对:标题/status/关键词与写入一致;建题与改关键词时顺带查下游成品(downstream.py),挂错标的当场报

用法:
  topic.py create  --domain tradfi|crypto --title T --keywords "A,B" --rc RC (--note N | -T "判据|实测|因")
                   [--topic-type 0|1|2] [--pct 标签=现价/前收 ...] [--no-publish] [--pub-note N] [--dry]
  topic.py update  --id ID --rc RC (--note N | -T ...) [--title 新] [--keywords K] [--tags JSON] [--pct ...] [--dry]
  topic.py publish --id ID [--note N] [--dry]          status=0,rc=状态修正
  topic.py cull    --id ID --rc RC (--note N | -T ...) [--dry]
  topic.py restore --id ID --rc RC (--note N | -T ...) [--dry]
  topic.py get     --id ID [--lang en]
  topic.py check   <文件|->       批量预检(11-10):每行一条上面的命令,逐条 --dry 跑完全部检查,一次列全每条被拦的原因;不写看板不落账
  共用:tradfi 标题含「盘中」自动 event.sh add 收盘复查(v3.7.1,TOPIC_NO_REVIEW=1 关);--no-downstream 跳过下游回读;--force-system-edit 无效参数(system_edit 12-24 已删),留着免旧命令报错
注入(回归):CONSOLE_FAKE(见 console.py)+ ACTIONS/SNAPSHOTS/REJ/UNLOGGED/CHECK_HITS(v3.7.22 检查计数);DOWNSTREAM_* 见 downstream.py。
"""
import argparse, json, os, re, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
D = os.path.expanduser('~/.trend-scout')
LA = os.path.join(HERE, 'log-action.sh')
CULL_RC_PREFIX_NOTE = '『{}』'


def _now():
    return int(time.time() * 1000)


def _append(path_env, name, cols):
    p = os.environ.get(path_env) or os.path.join(D, name)
    with open(p, 'a', encoding='utf-8') as f:
        f.write('\t'.join(str(c).replace('\t', ' ').replace('\n', ' ⏎ ') for c in cols) + '\n')


def hit(check, outcome, act, tid, rc):
    """v3.7.22 检查计数(11-03 用户定):退役要有依据。此前只有 gate.sh 记「谁查了闸」,代码里的检查拦了几次、
    靠豁免过了几次都不记——topic.py 两周 471→836 行,没有一条能证明该删。
    outcome:拦=检查拦下;豁免=备注/参数用了这条检查的豁免口子且写入成功。retro.py day/prune 的「减法候选」读它。"""
    _append('CHECK_HITS', 'check-hits.tsv', [_now(), check, outcome, act, tid, rc])


_SHADOW = None


def shadowed():
    """12-01 学习回路 review 第 2 条(用户「按你的建议都做」):影子退役中的检查名集合。shadow-retire.tsv 由 retro.py day 维护:
    零拦截满 30 天的检查自动进影子期——命中时只提示不拦、记 check-hits「影子」,两周后据此定删不删(此前减法只列不减,
    11-10→11-28 topic.py 1364→1677 行、退役≈0)。每个检查以最后一行为准:影子=提示不拦,恢复/删除=不在影子期。"""
    global _SHADOW
    if _SHADOW is None:
        last = {}
        p = os.environ.get('SHADOW_RETIRE') or os.path.join(D, 'shadow-retire.tsv')
        try:
            for l in open(p, encoding='utf-8'):
                c = l.rstrip('\n').split('\t')
                if len(c) >= 3 and c[0].isdigit():
                    last[c[2]] = c[1]
        except OSError:
            pass
        _SHADOW = {k for k, v in last.items() if v == '影子'}
    return _SHADOW


# 备注里的豁免词 → 它放行的检查(写入成功才记「豁免」;豁免词出现但检查本不会拦的也会计入,只作信号)
WAIVERS = (('射程外仍改', 'out_of_scope'), ('关系已失效', 'out_of_scope'), ('豁免价格腿', 'succession_price_leg'), 
           ('非当日收盘', 'close_quote_stale'), ('低于5%仍建', 'tradfi_floor'), ('豁免成交额', 'lowvol'),
           ('仅措辞', 'style_rc'), ('盘中数字当时错', 'settle_rc'), ('他币关键词仍用', 'token_word_clash'), ('同名代币已核', 'spot_clash'), ('未拉B0仍建', 'b0_stale'), ('撞名已核', 'ds_clash'), ('关键词已核', 'pure_kw_ticker_only'), ('同句:', 'pair_causal'), ('豁免盘前分母', 'premarket_denom'), ('按现标题判', 'cull_title_drift'), ('诱因已查', 'megacap_cull'), ('非美股主体', 'us_ticker_missing'), ('预期已核', 'macro_expect'), ('反应已核', 'macro_reaction'), ('成分已核', 'etf_member'), ('新进展:', 'old_factor_sector'), ('新高已核', 'pure_single_extreme'), ('新低已核', 'pure_single_extreme'), ('反向已核', 'hack_up_pair'), ('因果已核', 'hack_weak_down'), ('非头部观点', 'head_speaker_cull'), ('池子晚于建题已核', 'pool_younger'), ('建题时间已核', 'note_age'), ('用户点名建', 'pure_single_ban'), ('币字已核', 'en_coin_word'))


WAIVER_APPLIES = {   # retro1121:豁免只在该检查真会触发时计数——succession_price_leg 7 次「豁免」全是预告题建题/状态修正,检查本身从未触发
    'succession_price_leg': lambda a: getattr(a, 'rc', '') == '承接更新',
}


def log_waivers(a, act, tid):
    n = note_of(a)
    for w, chk in WAIVERS:
        if w in n and WAIVER_APPLIES.get(chk, lambda _a: True)(a):
            hit(chk, '豁免', act, tid, a.rc)


# 批量预检(11-10 架构 review):`topic.py check <文件>` 逐条以 TOPIC_COLLECT=1 + --dry 跑——拦截不退出、攒起来一次列全,
#   不进 actions-rejected(那是「真写时被拦」的留痕,要逐条处理),检查计数照记(动作列带「预检:」)。
#   由来:近 14 天工具拦截 75 次,每次只报第一处、改完再撞下一处;标题长度/涨跌幅/撤因码这类一条命令常连撞两三次。
COLLECT = [] if os.environ.get('TOPIC_COLLECT') else None


def _collect_exit():
    for m in COLLECT:
        print(f'🚨 拦截:{m}')
    sys.exit(1)


def block(msg, act, tid, rc, check='未命名', fatal=False):
    """topic.py 自己的预检拦截也进拒写留痕——都是「工具拦下的错」。check=检查名(或名单),进 check-hits.tsv。
    fatal=True:这一处不过后面的检查没法跑(关键词格式、找不到题),预检模式下也当场结束。
    影子退役中的检查(且这次要拦的检查全都在影子期、不是 fatal)→ 记「影子」命中、只提示不拦,照常往下走。"""
    names = list(check) if isinstance(check, (list, tuple)) else [check]
    if not fatal and names and all(n in shadowed() for n in names):
        for c in names:
            hit(c, '影子', ('预检:' if COLLECT is not None else '') + act, tid, rc)
        print(f'  ⚠️ 影子退役中的检查命中(原会拦,现只提示;已记账,影子期满据此定删不删):{msg}')
        return
    if COLLECT is not None:
        for c in (check if isinstance(check, (list, tuple)) else [check]):
            hit(c, '拦', '预检:' + act, tid, rc)
        COLLECT.append(msg)
        if fatal:
            _collect_exit()
        return
    for c in (check if isinstance(check, (list, tuple)) else [check]):
        hit(c, '拦', act, tid, rc)
    _append('REJ', 'actions-rejected.tsv', [_now(), msg, act, tid, rc])
    print(f'🚨 拦截:{msg}')
    sys.exit(1)


def la(args, check=False, b0=None):
    env = dict(os.environ)
    if check:
        env['LA_CHECK'] = '1'
    if b0:
        env['B0JSON'] = b0
    if COLLECT is not None:
        env['REJ'] = '/dev/null'
    r = subprocess.run([LA] + [str(x) for x in args], capture_output=True, text=True, env=env)
    return r.returncode, (r.stdout + r.stderr).strip()


def _la_fail(out):
    if COLLECT is not None:
        COLLECT.append('记账闸:' + ' '.join(l.strip() for l in out.splitlines() if l.strip())[:400])
        return
    print(out)
    sys.exit(1)


def note_of(a):
    """10-26 复盘(10000003265):各道检查只读 --note,用 -T 三段写备注时读到空串——撤重复题被误拦,
    v3.7.18 成交额单项闸反倒会被绕过。落账走 -T 就以 -T 为准(与 la_args 同一取法)。"""
    return a.T if getattr(a, 'T', None) else (getattr(a, 'note', '') or '')


def la_args(act, tid, rc, a, delta=None, note_prefix=''):
    out = [act, tid, rc]
    if a.T:
        out += ['-T', a.T]
    else:
        out += [note_prefix + a.note]
    if delta is not None:
        out.append(delta)
    return out


def norm_kw(k):
    if k is None:
        return None
    if '[' in k or '"' in k:
        # 11-06 复盘:传了 JSON 数组被拦(第 1 次)——合法 JSON 字符串数组直接转成逗号串,别的带括号/引号照拦
        try:
            arr = json.loads(k)
        except Exception:
            return []
        if isinstance(arr, list) and arr and all(isinstance(x, str) and x.strip() and '"' not in x for x in arr):
            return [x.strip() for x in arr]
        # 12-23 Q33 到期按默认删除 keywords_format(零拦截 30 天+影子 14 天 0 命中):坏格式返回空表,由亲定的 keywords_count(须 1~4 个)拦
        return []
    parts = [x.strip() for x in re.split(r'[,，]', k) if x.strip()]
    return parts


def tmp_b0(topic):
    """把这道题的当前态写进临时 B0JSON,喂 log-action 的过期闸/meme 闸(题若是本轮 b0 拉取后才建的,b0-latest 里没有)。"""
    if not topic:
        return None
    f = tempfile.NamedTemporaryFile('w', delete=False, suffix='.json', encoding='utf-8')
    json.dump([topic], f, ensure_ascii=False)
    f.close()
    return f.name


def pending_hint(status, tid):
    """10-28 复盘(13624/13617,修过 7 次仍重犯):update 不改 status,待审题(1/2)改完仍停在审核中。update 后当场提示。"""
    if status in (1, 2, '1', '2'):
        return (f'⚠️ {tid} 仍是 status={status}(待审):update 不会上线——发布三问过了就 '
                f'$ ~/.trend-scout/topic.py publish --id {tid},否则 cull;收尾待审必须 0')
    return None


def spot_clash(kws, spot=None):
    """10-28 复盘(下游错标 ×3:ULBI→ENS、INOD→INO、HOOD→ROBINHOOD):tradfi 题关键词与加密现货代币同名,下游会挂到代币。
    只比 okx/币安「现货」币种(永续里混有 NVDA/HOOD 等股票合约,比永续会误报一片)。返回同名的关键词列表。"""
    if spot is None:
        try:
            import token_exist
            sets = token_exist._exchange_sets(token_exist._load_cache())
            spot = set().union(*[sets.get(k) or set() for k in ('okx_spot', 'bn_spot')])
        except Exception:
            return []
    return [k for k in kws or [] if re.fullmatch(r'[A-Za-z0-9]{2,10}', k) and k.upper() in spot]


def token_word_clash(kws, spot=None):
    """11-04 复盘(13826 CLANKER 挂到 MASK):crypto 题关键词里多词名称的首词恰是另一个现货代币(Mask Network→MASK),
    且该代币本身不在关键词里 → 下游会把题挂到那个币。历史回放 2850 道 crypto 题命中 7 道(XRP Ledger、BNB Chain 等)。"""
    if spot is None:
        try:
            import token_exist
            sets = token_exist._exchange_sets(token_exist._load_cache())
            spot = set().union(*[sets.get(k) or set() for k in ('okx_spot', 'bn_spot')])
        except Exception:
            return []
    ks = list(kws or [])
    ups = {k.upper() for k in ks}
    return [k for k in ks[1:] if ' ' in k and k.split()[0].upper() in spot and k.split()[0].upper() not in ups]


def _hour():
    h = os.environ.get('TOPIC_NOW_HOUR')
    import datetime
    return int(h) if h else datetime.datetime.now().hour


def expand_bn(specs):
    """retro1118c(「--pct 标签=bn」被拦第 6 次,提示文字改了 5 次仍重犯 → 换层):标签=bn 直接取币安合约滚动 24h 现价/开盘价代入。
    合约号取标签里第一个大写代码(「MMT 24小时」→MMTUSDT);取不到或行情冻结(下架结算)原样留着,照旧由 pct.check 拦。"""
    import pct
    out = []
    for sp in specs:
        # 12-19 周报 W51:照 yahoo: 写法类推成「标签=bn:ETHUSDT」本周被拒 3 次——bn 后可带「:合约号」
        m = re.match(r'\s*([^=]+?)\s*=\s*bn(?:\s*[:：]\s*([A-Za-z0-9]{2,20}))?\s*$', sp)
        t = (re.match(r'[A-Z0-9]+', m.group(2).upper()) if m.group(2) else re.search(r'[A-Z][A-Z0-9]{1,14}', m.group(1))) if m else None
        if not t:
            out.append(sp)
            continue
        sym = t.group(0) if t.group(0).endswith('USDT') else t.group(0) + 'USDT'
        try:
            d = pct._curl(f'https://fapi.binance.com/fapi/v1/ticker/24hr?symbol={sym}')
        except Exception:
            d = None
        if not isinstance(d, dict) or 'lastPrice' not in d or pct.stale_min(d) is not None:
            out.append(sp)
            continue
        new = f'{m.group(1)}={d["lastPrice"]}/{d["openPrice"]}'
        print(f'  ↳ --pct 自动取数(retro1118c): {sp} → {new}(币安合约滚动24h)')
        out.append(new)
    return out


def expand_yahoo(specs):
    """retro1207(12-07 Metaplanet 手填前收 160 实为 12-03 收盘,定稿写成收跌21%、实 -9.3%;同型「纠错·时效口径」修 4 次仍重犯 → 换层):
    「--pct 标签=yahoo:<代码>」直接按 pct.yahoo_last_prev 取现价/前一交易日收盘代入,不再手填前收。取不到数原样留着,由 pct.check 拦。"""
    import pct
    out = []
    for sp in specs:
        m = re.match(r'\s*([^=]+?)\s*=\s*yahoo:\s*(\S+)\s*$', sp)
        if not m:
            out.append(sp)
            continue
        try:
            last, prev, d0, warn = pct.yahoo_last_prev(m.group(2))
        except BaseException as e:
            if isinstance(e, SystemExit):
                print(f'  ↳ --pct 自动取数没取到: {e}')
            out.append(sp)
            continue
        new = f'{m.group(1)}={last:g}/{prev:g}'
        print(f'  ↳ --pct 自动取数(retro1207): {sp} → {new}(前收={d0} 收盘)' + (f' ⚠️ {warn}' if warn else ''))
        out.append(new)
    return out


def pure_kw_ticker_only(domain, rc, keywords, note=''):
    """retro1118d(下游错标第 7 次:14129 关键词「MMT,Momentum」被挂到 MASS;BREV/Brevis 同型):
    crypto 纯行情题的关键词只留代币代码(全大写/数字)或中文名;英文项目名/普通英文词容易被下游打标串到别的币 → 拦。
    确认无碍在 --note 写「关键词已核:<理由>」。"""
    if domain != 'crypto' or rc != '纯行情-A定则' or '关键词已核' in (note or ''):
        return None
    bad = [k for k in (keywords or []) if re.fullmatch(r'[A-Za-z][A-Za-z0-9 .-]*', k) and not re.fullmatch(r'[A-Z0-9]{2,15}', k)]
    if bad:
        return (f'纯行情币题关键词只留代币代码:「{"、".join(bad)}」是英文项目名,下游打标容易串到别的币(11-18 14129 MMT 被挂 MASS)'
                '——删掉它;确属必要在 --note 写「关键词已核:<理由>」')
    return None


def split_hint(domain, pcts):
    """retro1121:SNDK 11-19 收盘后 1 拆 8,系统两次写成「盘前跌88%」(3925/3928)——tradfi 单日 |涨跌|≥50% 先当公司行动查。
    只提示不拦(真有腰斩/翻倍的个股)。"""
    if (domain or '') != 'tradfi':
        return None
    for q in pcts or []:
        m = re.search(r'=\s*([\d.]+)\s*/\s*([\d.]+)', q)
        if m and float(m.group(2)) > 0 and abs(float(m.group(1)) / float(m.group(2)) - 1) >= 0.5:
            return (f'{q.split("=")[0]} 单日涨跌≥50%——先查长桥 corp_action(拆股/合股/除权),按复权前收重算;'
                    '确是真实腰斩/翻倍就在备注写「已核非公司行动」')
    return None


def _premkt_ref(sym):
    """前一常规交易日收盘(盘前涨跌的分母)。Yahoo 盘前时段 regularMarketPrice=上一交易日收盘;今天已开过常规盘则取 chartPreviousClose。"""
    import pct, datetime as _dt
    from zoneinfo import ZoneInfo
    m = pct._curl(f'https://query1.finance.yahoo.com/v8/finance/chart/{sym}?interval=1d&range=1d')['chart']['result'][0]['meta']
    et = ZoneInfo('America/New_York')
    rt = _dt.datetime.fromtimestamp(m.get('regularMarketTime') or 0, et)
    if rt.date() == _dt.datetime.now(et).date():
        return float(m['chartPreviousClose'])
    return float(m['regularMarketPrice'])


def premarket_denom(domain, pcts, note='', ref=None):
    """周报 W49(12-03 20:00 轮 QBTS 标 +18% 实约 +11%、NVDA 标 -6.1% 实 -3.7%):盘前涨跌用了长桥顶层 prev_close
    (盘前时段它是前前日收盘)。盘前分母＝前一常规交易日收盘(长桥 pre_market.prev_close)。tradfi 标签带「盘前」且有 ticker 时
    拿 Yahoo 核分母,差 >0.5% 拦;取不到数只提示。确属例外在备注写「豁免盘前分母:<理由>」。返回 (级别, 文字) 或 None。"""
    if (domain or '') != 'tradfi' or '豁免盘前分母' in (note or ''):
        return None
    ref = ref or _premkt_ref
    for q in pcts or []:
        lab, _, v = q.partition('=')
        m = re.search(r'=\s*([\d.]+)\s*/\s*([\d.]+)', q)
        tk = re.search(r'(?<![A-Za-z])([A-Z]{1,5})(?![A-Za-z])', lab)
        if '盘前' not in lab or not m or not tk:
            continue
        given = float(m.group(2))
        try:
            r0 = float(ref(tk.group(1)))
        except Exception as e:
            return ('WARN', f'{lab} 盘前分母没核成({type(e).__name__}):确认前收是前一常规交易日收盘(长桥 pre_market.prev_close,不是顶层 prev_close)')
        if r0 > 0 and abs(given / r0 - 1) > 0.005:
            return ('FAIL', f'{lab} 盘前分母 {given} ≠ 前一常规交易日收盘 {r0:g}——盘前涨跌用长桥 pre_market.prev_close,'
                            f'顶层 prev_close 在盘前是前前日收盘(12-03 QBTS/NVDA);确属例外在 --note 写「豁免盘前分母:<理由>」')
    return None


PAIR_QUOTE = re.compile(r'同句[:：]\s*\S{6,}')
HACK_WORD = re.compile(r'被盗|遭盗|盗走|被黑|遭攻击|黑客|失窃|盗币|盗取')
HACK_UP_OK = re.compile(r'反向已核[:：]\s*\S.{5,}')


def hack_up_pair(title, note):
    """retro1224(12-24 23:00 复审挑战成立 14962):「XCN疑被盗1700万美元，Upbit价格涨129%」——利空事件与上涨并列,
    读者读成「被盗导致上涨」;实为 Upbit 暂停充提后的韩国溢价(全球价只 +7%)。被盗/遭攻击类标题配「涨X%」时,
    备注须写「反向已核:<上涨的真实原因+源>」,并把原因写进标题(如「暂停充提后溢价」)或改用全球价;否则拦。"""
    t = title or ''
    if HACK_WORD.search(t) and re.search(r'涨\d', t) and not HACK_UP_OK.search(note or ''):
        return (f'利空事件配上涨:{title}——被盗/遭攻击与「涨X%」并列会被读成「被盗导致上涨」;'
                f'先查上涨真因(暂停充提后溢价/空头回补等),写进标题或改用全球价,备注写「反向已核:<原因+源>」')
    return None


HACK_DOWN_OK = re.compile(r'因果已核[:：]\s*\S.{5,}')


def hack_weak_down(title, note):
    """retro1225(12-25 23:00 复审挑战成立 14985):「Coinbase遭盗8000万美元，链上COIN跌3.1%」——被盗与小幅下跌并列,
    读者读成「被盗导致下跌」,但源(CoinDesk/WuBlockchain)只报被盗与资金安全、无一句写 COIN 因此跌,且休市下的链上
    代理价口径不稳(HL -3.1%/OKX -1.8%/较收盘 -2.0%)。hack_up_pair 只拦「涨」,同类「小跌」漏过。
    被盗/遭攻击类标题配「跌X%」且 X<5 时,备注须写「因果已核:<源里写明价格因此而动的原句>」;贴不出就去掉价格腿
    (crypto 硬事件不要求价格腿)。跌幅 ≥5% 的(如被盗代币跌35%)不拦。"""
    t = title or ''
    if not HACK_WORD.search(t) or HACK_DOWN_OK.search(note or ''):
        return None
    downs = [float(x) for x in re.findall(r'跌(\d+(?:\.\d+)?)%', t)]
    if downs and max(downs) < 5:
        return (f'利空事件配小幅下跌:{title}——被盗/遭攻击与「跌{max(downs):g}%」并列会被读成「被盗导致下跌」;'
                f'备注贴出源里写明价格因此而动的原句「因果已核:<原句+源>」,贴不出就去掉价格腿(crypto 硬事件不要求价格腿)')
    return None
ETF_LEAD = re.compile(r'(ETF|(?<![A-Z])(SOXX|SMH|QQQ|SPY|DIA|XLK|XLF|XLE|ARKK|IWM|KWEB|IBIT)(?![A-Z])).*(领涨|领跌)')
MEMBER_QUOTE = re.compile(r'成分已核[:：]\s*\S{4,}')


OLD_FACTOR = re.compile(r'因子\s*(\d{1,2})[-/](\d{1,2})\s*(?:日)?\s*(?:已出|已发|已公布|就出)')
SECTOR_REF = re.compile(r'板块对照[:：]\s*([^\s,，;；|]+?)\s*([+-]?\d+(?:\.\d+)?)%')
NEW_DEV = re.compile(r'新进展[:：]\s*\S{6,}')


def old_factor_sector(domain, rc, title, note, now=None):
    """12-19 用户定(盲审 W51 第 9 题「Anthropic洽谈借款购芯片，NVDA收涨12%」点名归因不对):诱因前一交易日就已出、
    当天又跟着板块一起动——把旧消息+板块普涨写成单名诱因。12-16 消息出、NVDA 当日已收涨 3.4%;12-17 费半 +7.33%,
    NVDA +12% 不到板块的 2 倍。归因三问②原来只看「昨天方向相反才删」,同向一律放过。
    触发:tradfi、rc 有诱因-*、备注归因三问②写了「因子MM-DD已出」且早于建题所在交易日。
    须在备注写「板块对照:<指数/ETF> ±x%」;同向且个股涨跌幅不到板块的 2 倍 → 拦,改写板块题;
    当天确有新进展(签约/确认/新数据)→ 备注写「新进展:<当天新事实+源>」放行。"""
    if (domain or '') != 'tradfi' or not (rc or '').startswith('有诱因') or NEW_DEV.search(note or ''):
        return None
    m = OLD_FACTOR.search(note or '')
    if not m:
        return None
    import datetime as _dt
    now = now if now is not None else time.time()
    us = _is_us_equity({'title': title, 'keywords': '', 'domain': 'tradfi'})
    today = _dt.date.fromisoformat((_us_day if us else _utc_day)(now))
    try:
        fd = _dt.date(today.year, int(m.group(1)), int(m.group(2)))
    except ValueError:
        return None
    if fd > today:
        fd = fd.replace(year=fd.year - 1)
    if fd >= today:
        return None
    sx = re.search(r'(涨|跌)(\d+(?:\.\d+)?)%', title or '')
    if not sx:
        return None
    x = float(sx.group(2)) * (1 if sx.group(1) == '涨' else -1)
    ref = SECTOR_REF.search(note or '')
    if not ref:
        return (f'旧因子:{title}——诱因 {m.group(1)}-{m.group(2)} 就已出(早于本交易日),备注须写「板块对照:<所在板块指数/ETF> ±x%」'
                f'核个股是不是只在跟板块走(12-19 盲审 NVDA:旧消息+费半普涨被写成单名诱因);当天另有新进展写「新进展:<新事实+源>」')
    y = float(ref.group(2))
    if x * y > 0 and abs(x) < 2 * abs(y):
        return (f'旧因子+随板块:{title}——诱因 {m.group(1)}-{m.group(2)} 就已出,今天 {x:+g}% 不到板块 {ref.group(1)} {y:+g}% 的 2 倍,'
                f'是跟着板块走,不能把旧消息写成单名原因→改写板块题(「X板块走高，A涨…」)或删因果只留价格;'
                f'当天确有新进展写「新进展:<新事实+源>」')
    return None


def lint_and_pct(title, domain, pcts, act, tid, rc, note=''):
    import lint, pct
    res = lint.lint_title(title, domain)
    for lv, gate, msg, ver in res:
        if lv in ('FAIL', 'WARN'):
            print(f'  {lv} {gate}: {msg} ({ver})')
    fails = [g for lv, g, _, _ in res if lv == 'FAIL']
    if fails:
        _ln = f'(现 {len(title)} 字,上限 30,至少删 {len(title) - 30} 字)' if '标题长度' in fails and len(title) > 30 else ''
        block(f'标题闸FAIL({"/".join(fails)}):{title}{_ln}', act, tid, rc, check=['lint:' + g for g in fails])
    # 12-01(用户「改吧」):「并列暗示因果」由提示升为拦截。11-14 起只 WARN,11-24 ADI 照样只写并列被复审挑战成立
    #   (复审挑战·归因 修过 2 次仍重犯);12-01 系统题 RBRK 指引+「ANT跌3.3%」同型。放行条件:备注贴出源里写明第二标的
    #   也因此而动的那句原文,格式「同句:<原文>」;贴不出就拆成两题或删掉并列的那半句。
    _of = old_factor_sector(domain, rc, title, note)
    if _of:
        block(_of, act, tid, rc, check='old_factor_sector')
    _hu = hack_up_pair(title, note)
    if _hu:
        block(_hu, act, tid, rc, check='hack_up_pair')
    _hd = hack_weak_down(title, note)
    if _hd:
        block(_hd, act, tid, rc, check='hack_weak_down')
    if any(g == '并列暗示因果' for _, g, _, _ in res) and not PAIR_QUOTE.search(note or ''):
        block(f'并列暗示因果:{title}——诱因后并列的第二个标的,备注须写「同句:<源里说它也因此而动的原文>」,否则拆开或删掉并列半句',
              act, tid, rc, check='pair_causal')
    # retro1216(12-16 23:00 自纠 10000004388):ETF/指数题写「X领涨/领跌」等于主张 X 是该 ETF 成分;CBRS 是否在 SOXX
    #   里复审员和我都核不了(iShares 持仓取不到、新上市股常未纳入)。放行:备注写「成分已核:<源>」;核不了就去掉「领涨」只陈述。
    if ETF_LEAD.search(title or '') and not MEMBER_QUOTE.search(note or ''):
        block(f'ETF成分未核:{title}——ETF/指数题写「领涨/领跌」即主张该股是成分,备注须写「成分已核:<持仓源>」,核不了就删「领涨」改只陈述',
              act, tid, rc, check='etf_member')
    import lint as _l
    # 12-19 周报 W51 用户定:cross_midnight_word / ratio_like_time 零拦截 30 天+影子 14 天 0 命中,删检查(写作要求留在 fields-style)
    if pcts:
        # 11-06 复盘:一个 --pct 里塞了两组「费半ETF=a/b,纳指100=c/d」被当成一个标签——按「,标签=」拆开
        pcts = [q.strip() for p0 in pcts for q in re.split(r'[,，](?=[^,，=]+=)', p0) if q.strip()]
        pcts = expand_yahoo(expand_bn(pcts))
        r = pct.check(title, pcts)
        for lv, msg in r:
            print(f'  {lv} 涨跌幅: {msg}')
        _sp = split_hint(domain, pcts)
        if _sp:
            print(f'  WARN 拆股: {_sp}')
        bad = [m for lv, m in r if lv == 'FAIL']
        if bad:
            block('涨跌幅不符:' + ';'.join(bad), act, tid, rc, check='pct_check')
        _pm = premarket_denom(domain, pcts, note)
        if _pm and _pm[0] == 'WARN':
            print(f'  WARN 盘前分母: {_pm[1]}')
        elif _pm:
            block('盘前分母不对:' + _pm[1], act, tid, rc, check='premarket_denom')


def uncovered_move(title, pcts, note='', old_title=None):
    """retro1116b:给了 --pct 却漏掉标题里另一处「涨/跌X%」= 那个数没人核(11-16 3814 为凑 30 字把海力士 -7.89% 写成「跌8%」,
    只给 KOSPI 传 --pct,预检就放过了)。只在传了 --pct 时查;「一度/曾/最高/最多」后的盘中极值算不出不查;
    改题时旧标题里原样出现过的「涨/跌X%」不查;确属无法核的在 --note 写「豁免涨跌幅核对:<理由>」。"""
    if not pcts or '豁免涨跌幅核对' in (note or ''):
        return None
    specs = [q.strip() for p0 in pcts for q in re.split(r'[,，](?=[^,，=]+=)', p0) if q.strip()]
    moves = [m for m in re.finditer(r'(涨|跌)\s*(\d+(?:\.\d+)?)%', title)
             if not re.search(r'(一度|曾|最高|最多|高点|低点)[^，,、]{0,4}$', title[:m.start()])]
    covered = set()
    for sp in specs:
        lab = sp.split('=', 1)[0].strip()
        i = title.find(lab)
        if i < 0:
            bare = re.sub(r'^(盘中|盘前|盘后|夜盘|尾盘|午盘|收盘|收)', '', lab)
            i = title.find(bare) if bare else -1
        if i < 0:
            continue
        nxt = [m for m in moves if m.start() >= i]
        if nxt:
            covered.add(nxt[0].start())
    miss = [m.group(0) for m in moves if m.start() not in covered and not (old_title and m.group(0) in old_title)]
    if miss:
        return (f'标题里的{"、".join("「"+x+"」" for x in miss)}没有对应的 --pct,这个数没被核过(11-16 3814「海力士跌8%」)'
                f'——给它补一组 --pct 标签=现价/前收;盘中极值等确实算不出的在 --note 写「豁免涨跌幅核对:<理由>」')
    return None

def ds_clash(title, kws, note=''):
    """撞名表(11-10 架构 review;downstream.py 错标时自动登记):关键词里有上次把下游带偏的词 → 拦;只在标题里出现 → 只提示。
    由来:建题前的 spot_clash 只比「关键词与现货代币完全同名」,而实际撞的是单词/前缀——Rocket Lab→LAB(11-05、11-10)、
    LITE→LIT(11-02、11-09)、FERG→FER(11-10),每次都是上线后回读才发现。确认无碍在 --note 写「撞名已核:<理由>」。"""
    if '撞名已核' in (note or ''):
        return None
    try:
        import downstream as _ds
        hits = _ds.clash_hits(title, kws)
    except Exception:
        return None
    for trig, wrong, where, src, day in hits:
        if where == '标题':
            print(f'  ⚠️ 撞名提示:标题里的「{trig}」曾把下游带到 {wrong}(见题 {src})——建完看下游回读,挂错就改标题用代码消歧')
    kh = [(trig, wrong, src, day) for trig, wrong, where, src, day in hits if where == '关键词']
    if kh:
        return ('关键词' + '、'.join(f'「{trig}」曾被下游挂到 {wrong}(见题 {src})' for trig, wrong, src, day in kh)
                + '——换掉这个关键词(用中文公司名或不会撞的全称);确认这次不会挂错在 --note 写「撞名已核:<理由>」')
    return None


def check_tags(tags):
    out = []
    for t in tags or []:
        i = str((t or {}).get('id', ''))
        if len(i) >= 7:
            out.append(f'tag {i} 是 ≥7 位占位 ID(系统垃圾),改:topic.py update --id <id> --rc tag修正 --tags \'[]\'')
    return out


def readback(c, tid, want):
    t = c.get(tid)
    if not t:
        return [f'回读不到 {tid}']
    bad = []
    for k, v in want.items():
        got = t.get(k)
        if k == 'keywords':
            got = ','.join(norm_kw(got or '') or [])
            v = ','.join(v)
        if str(got).strip() != str(v).strip():
            bad.append(f'{k}: 写入「{v}」回读「{got}」')
    return bad


def en_title_warns(zh, en, domain=None):
    """retro1119:前台英文标题是系统自动翻译的,11-19 两次译错事实——3891『ANT指示开盘价100美元，美光盘中涨5.6%』→
    『ANT opened at $100, and the price rose 5.6%』(指示价译成已开盘、美光涨幅安到 ANT 头上),改后又把「美光」译成『US stocks』;
    14167 两件并列被译成因果且称 stock。机械能抓的四类:时态(预示/指示→opened)、「美X」公司被译成美股、crypto 题出现 stock、标题百分数在英文里丢了。"""
    w = []
    if not en or en.strip() == (zh or '').strip():
        return w
    e = en.lower()
    if (re.search(r'指示|预示|预计|拟', zh or '') and not re.search(r'收[涨跌平于]', zh or '')   # 12-30:14904「拟清仓…，收涨30%」本来就是收盘
            and re.search(r'\b(opened|opens|closed) (at|up|down)\b', e)):
        w.append('中文是指示/预计口径,英文成了已发生(opened/closed)')
    if re.search(r'\bu\.?s\.? stocks?\b', e) and '美股' not in (zh or ''):
        w.append('中文没写美股,英文出现「US stocks」——「美光/美团」类公司名被拆译,标题里加 ticker 锚定主体')
    if (domain or '') == 'crypto' and not re.search(r'股|收[涨跌]', zh or '') and re.search(r'\bstocks?\b|\bshares?\b', e):   # 12-30:中文本来写股票的(股票代币化/股票合约/AI股)不算
        w.append('crypto 题英文出现 stock/shares')
    for num in re.findall(r'\d+(?:\.\d+)?%', zh or ''):
        if num not in en:
            w.append(f'标题里的 {num} 在英文标题里没有')
    for tok in latin_lost(zh, en):
        w.append(f'标题里的「{tok}」在英文标题里找不到或拼法变了')
    return w


LATIN_TOK = re.compile(r'(?<![A-Za-z0-9.])[A-Za-z][A-Za-z0-9.&]*[A-Za-z0-9](?![A-Za-z0-9])')


def latin_lost(zh, en):
    """12-30(用户「都做」):中文标题里的英文代码/名字原样照抄就行,系统翻译却会改——PREDICT→PREDIT、MRNA→mRNA、Turbos→TurboOps、
    ATM(增发)→ATMs。整词在英文里找:原样、首字母大写(RIVER→River)、全大写,或小写复数(Rollup→rollups)都算在。"""
    out = []
    for tok in dict.fromkeys(LATIN_TOK.findall(zh or '')):
        if tok.lower() in ('24h', 'vs'):
            continue
        forms = {tok, tok.upper(), tok[0].upper() + tok[1:], tok[0].upper() + tok[1:].lower()}
        if not tok.isupper():
            forms |= {tok.lower(), tok.lower() + 's', tok + 's'}
        if not any(re.search(r'(?<![A-Za-z])' + re.escape(f) + r'(?![A-Za-z])', en or '') for f in forms):
            out.append(tok)
    return out


# 12-30 用户「都做」:近 30 天 238 道在线题的英文标题 18 道译错(约 8%),13 道换个中文写法能避开。已改对过的写法在前(✓=改后英文读过是对的)。
EN_TRAPS = (
    (re.compile(r'(?:录|收获|创下?|迎)?[\d.]+%[，、]?(?:录|收获|迎)?[一二三四五六七八九十\d]+连[涨跌]'), '连涨和涨幅粘在一起会译成「每天都涨这么多」✓', '拆成另一句「，已连涨N个交易日」'),
    (re.compile(r'永续(?!合约)'), '会译成永续债 ✓', '写全「永续合约」'),
    (re.compile(r'盗转'), '会译成「被盗并转卖」✓', '「未经授权转出」'),
    (re.compile(r'大模型股'), '会译成 large-scale model kits ✓', '「AI模型股」'),
    (re.compile(r'新云'), '会译成一家叫 New Cloud 的公司', '「AI云服务商」'),
    (re.compile(r'(?<![A-Za-z])ATM(?![A-Za-z])'), '会译成取款机', '「按市价增发」'),
    (re.compile(r'[多两三四五]大?所(?!有|以|得|谓|属|在)|韩所'), '会译成零售商或监管机构', '写全「N家交易所」「韩国交易所」'),
    (re.compile(r'全级回收'), '会译成 its entire class', '「两级火箭都成功回收」'),
    (re.compile(r'[A-Za-z]{3,}上(?:的)?(?:24小时)?[涨跌]'), '涨跌幅会安到交易所头上', '标的紧跟涨跌幅:「INIT在Bithumb跌13%」'),
    (re.compile(r'A股收?[涨跌][\d.]+%[，、]?港股收?[涨跌][\d.]+%'), '后半句会译成整个港股大盘涨跌', '「A股涨X%、H股涨Y%」'),
    (re.compile(r'(?<![A-Za-z])MRNA(?![A-Za-z])'), '会译成 mRNA(信使核糖核酸)', '标题写 Moderna,代码只放关键词'),
    (re.compile(r'摩丁'), '会译成 Modin', '写代码 MOD'),
    (re.compile(r'凌晨|(?:今|明|日|周[一二三四五六日])晚(?!间?收)|(?<!\d)\d{1,2}:\d\d(?!\d)'), '没写时区,英文读者会按当地时间理解', '加「北京时间」'),
)


def en_traps(title):
    out = []
    for rx, why, fix in EN_TRAPS:
        m = rx.search(title or '')
        if m and not (fix == '加「北京时间」' and re.search(r'北京时间|美东|UTC|ET(?![A-Za-z])', title)):
            out.append(f'「{m.group(0)}」{why.replace(" ✓", "")} → {fix}')
    return out


# 不是代币的「币」:去掉这些再看标题里有没有给代币标上「币」
_NOT_COIN = re.compile(r'币安|币圈|币股|币种|比特币|狗狗币|莱特币|币安币|提币|上币|卖币|售币|充币|盗币|货币')
_STOCK_IN_CRYPTO = {'COIN', 'NAVER', 'HOOD', 'MSTR', 'CRCL', 'BMNR', 'GLXY', 'BLSH', 'GEMI'}   # crypto 域标题里常当价格主体的股票
_LEG = re.compile(r'(?:24小时|24h|短线|盘中|日内|一度|\s)*(?:涨|跌)(?:超|近|约|逾)?\d+(?:\.\d+)?%')


def en_coin_word(domain, rc, title, note=''):
    """12-30 用户「都做」:「事件＋币价」的 crypto 标题,价格主体没写「币」,英文常译成 stock price(MAGMA/ENA/APE/WAVES)。
    30 天在线题:没写的 16 道译错 3 道,写了的 11 道 0 道;JOE/GALA/ONDO/TAO 补「币」后都译对。
    纯行情题(只有涨跌+成交额)与市值前 20 主流币一直译得对,不管;价格主体是股票的在备注写「币字已核:<理由>」。"""
    t = title or ''
    if (domain or '') != 'crypto' or rc == '纯行情-A定则' or '币字已核' in (note or ''):
        return None
    m = _LEG.search(t)
    if not m or '成交' in t or re.search(r'股|收[涨跌]', t) or '币' in _NOT_COIN.sub('', t):
        return None
    toks = [x for x in re.finditer(r'(?<![A-Za-z0-9])[A-Za-z0-9]*[A-Za-z][A-Za-z0-9]*(?![A-Za-z0-9])', t[:m.start()])]
    if not toks:
        return None
    near = toks[-1] if toks[-1].end() == len(t[:m.start()].rstrip()) else toks[0]
    if near is toks[-1] and len(toks) == 1 and near.start() == 0 and '，' not in t:   # 「HOME 24小时涨94%」没有事件
        return None
    import weight as _w
    tk = near.group(0)
    if tk.upper() in {x.upper() for x in _w.cfg().get('major_coins', [])} | _STOCK_IN_CRYPTO:
        return None
    new = t[:near.end()] + '币' + t[near.end():].lstrip(' ')
    if len(new) > 30:   # 加一个字就超 30 字上限:不拦,只提示(否则两道检查互相顶)
        print(f'  WARN 英文易译错: {tk} 没标明是代币,英文可能译成 stock price——能腾出一个字就写「{tk}币」')
        return None
    return (f'「事件＋币价」标题里 {tk} 没标明是代币,英文常译成 stock price——改成「{new}」(现 {len(new)} 字);'
            f'主体其实是股票就在 --note 写「币字已核:<理由>」')


def en_readback(c, tid, zh, domain=None, wait=int(os.environ.get('TOPIC_EN_WAIT', '16'))):
    """写标题后等系统翻译,打印英文标题;命中 en_title_warns 的给 ⚠️(不拦,翻译是系统侧,人判要不要改中文措辞)。
    retro1120:原等 40 秒,11-20 三轮 6 次里 5 次超时(系统翻译常要 1 分钟以上),每轮白等 2~4 分钟;改等 16 秒,
    没等到的由收尾 downstream.py 统一打印英文标题并跑同一套哨兵。"""
    if os.environ.get('TOPIC_NO_DOWNSTREAM') or os.environ.get('TOPIC_NO_EN'):
        return
    en = None
    for _ in range(max(1, wait // 8)):
        try:
            t = c.get(tid, lang='en') or {}
            en = t.get('title')
        except Exception:
            en = None
        if en and en.strip() != (zh or '').strip():
            break
        time.sleep(8)
    if not en or en.strip() == (zh or '').strip():
        print(f'  ↳ 英文标题:{wait}秒内未生成,收尾 downstream.py 时看英文标题')
        return
    print(f'  ↳ 英文标题:{en}')
    for x in en_title_warns(zh, en, domain):
        print(f'  ⚠️ 英文译错嫌疑:{x}——读一遍英文,事实错就改中文措辞(rc 纠错-自纠)')


def downstream(ids):
    if os.environ.get('TOPIC_NO_DOWNSTREAM'):
        return
    try:
        import downstream as ds
        print('  ↳ 下游回读:')
        ds.run([str(i) for i in ids])
    except SystemExit as e:
        print(f'  ⚠️ 下游回读失败(不影响本次写入,收尾再跑 downstream.py): {e}')
    except Exception as e:
        print(f'  ⚠️ 下游回读失败(不影响本次写入,收尾再跑 downstream.py): {type(e).__name__}: {e}')


# ── v3.7.1 盘中题自动挂收盘复查(源 gates 建题核实 ②a:v2.9.46 `2634` 漏挂复查,盘中 +0.8% 收盘抹平没被当晚抓到)
ASIA_KR_JP_TW = re.compile(r'KOSPI|KOSDAQ|\.KS\b|\.KQ\b|日经|\.T\b|东证|台股|台积电|\.TW\b|韩股|日股|三星|海力士|\.AX\b|澳股|澳交所')   # 10-23 复盘:Zip(ZIP.AX)被挂到次日;澳股 13:00 收盘随 14:40 轮
ASIA_HK_CN = re.compile(r'恒生|恒指|港股|\.HK\b|A股|沪指|深成|\.SS\b|\.SZ\b|\.SH\b')   # 10-23 复盘:宇树(688836.SH)漏认,长桥写法是 .SH
HK_ONLY = re.compile(r'恒生|恒指|港股|\.HK\b')   # v3.7.46:港股 16:10 才收,复查挂 17:00 轻扫;A股 15:00 收,随 15:15 轮
EU = re.compile(r'欧股|\.AS\b|\.PA\b|\.DE\b|\.L\b|\.ST\b|\.SW\b|\.MI\b|\.MC\b|\.CO\b|\.HE\b|\.OL\b|斯托克|DAX|阿姆斯特丹|伦敦')   # 10-23 补北欧/瑞士/意西


def us_close_cst(now=None):
    """11-07 周报通读:美股 16:00 ET 收盘折成北京时间——冬令时 05:00、夏令时 04:00(原先写死 04:00)。"""
    import datetime as _dt
    try:
        from zoneinfo import ZoneInfo
        d = (now or _dt.datetime.now()).date()
        et = _dt.datetime(d.year, d.month, d.day, 16, 0, tzinfo=ZoneInfo('America/New_York'))
        return (et.astimezone(ZoneInfo('Asia/Shanghai')).strftime('%H:%M'))
    except Exception:
        return '04:00'


def review_slot(title, keywords, now=None, extra=''):
    """盘中题的收盘复查时点(按排班轮次,v3.7.46 12-03 用户定新排班):韩日台澳/A股→当日 15:15;港股→当日 17:00 轻扫;
    欧股/美股→收盘后的下一个 07:00 轻扫(原 14:40/17:30/09:40)。"""
    import datetime as _dt
    now = now or _dt.datetime.now()
    hay = f'{title} {keywords}'
    # 12-16 复盘(10000004375「协鑫科技盘中跌25%」挂到次日 07:00):标题/关键词只有中文公司名、没有市场标记时,
    # 用价格腿里的代码(--pct 标签与备注里的 3800.HK/002506.SZ 等)判市场;标题有美股式大写代码的不借用(备注里常顺带提亚股)
    if not (ASIA_KR_JP_TW.search(hay) or ASIA_HK_CN.search(hay) or EU.search(hay)) \
            and not re.search(r'(?<![A-Za-z])[A-Z]{1,5}(?![A-Za-z])', title or ''):
        codes = ' '.join(re.findall(r'\d{3,6}\.(?:HK|SZ|SH|SS|T|KS|KQ|TW|AX)(?![A-Za-z])', extra or ''))
        if codes:
            hay = f'{hay} {codes}'
    def at(day, hm):
        h, m = map(int, hm.split(':'))
        return day.replace(hour=h, minute=m, second=0, microsecond=0)
    if ASIA_KR_JP_TW.search(hay):
        t = at(now, '15:15')
    elif ASIA_HK_CN.search(hay):
        t = at(now, '17:00' if HK_ONLY.search(hay) else '15:15')
    else:
        t = at(now, '07:00')                                  # 美股收盘(冬令时 05:00/夏令时 04:00 CST)、欧股 00:30 收盘 → 下一个 07:00 轻扫
        if now >= at(now, us_close_cst(now)) or EU.search(hay):
            t = t + _dt.timedelta(days=1)
    if t <= now:
        t = t + _dt.timedelta(days=1)
    return t


def _fmt_ms(ms):
    import datetime as _dt
    return _dt.datetime.fromtimestamp(int(ms) / 1000).strftime('%m-%d %H:%M')


SETTLED = re.compile(r'收涨|收跌|收平|收于|收盘')
# 12-29 复盘(10000004503「XRX盘中跌6.5%，前一日…收涨35%」被当成已定稿、没挂收盘复查):说的是前一天收盘的那半句不算定稿
PRIOR_SETTLED = re.compile(r'(?:前一日|前一天|前一交易日|上一交易日|昨日|昨天|前日|此前)[^，、；。]*?(?:收涨|收跌|收平|收于|收盘)')


def auto_review(tid, title, keywords, domain, closed_ms=None, extra=''):
    if domain != 'tradfi' or '盘中' not in (title or '') or os.environ.get('TOPIC_NO_REVIEW'):
        return
    # 12-16 复盘(10000004373「盘中跌破35000点后V转，收涨2.1%」定稿后又被挂次日复查):标题已写收盘数字=已定稿,不再挂
    if SETTLED.search(PRIOR_SETTLED.sub('', title or '')):
        print('  ↳ 标题已写收盘数字(已定稿),不挂收盘复查')
        return
    ev = os.environ.get('EVENT_WATCH') or os.path.join(D, 'event-watch.tsv')
    try:
        for l in open(ev, encoding='utf-8'):
            x = l.rstrip('\n').split('\t')
            if len(x) >= 7 and x[6] in ('pending', 'review', 'tbd') and str(tid) in x[5].split(','):
                # 10-15 retro:时点已到的待关事件(往往正是本次写操作要关的那条)不算「已有复查」,否则改成盘中价后没人复查收盘
                try:
                    import datetime as _dt
                    if _dt.datetime.strptime(f'{x[0]} {x[3]}', '%Y-%m-%d %H:%M') <= _dt.datetime.now():
                        continue
                except ValueError:
                    pass
                print(f'  ↳ 已有未关的复查事件「{x[2]}」,不重复挂')
                return
    except FileNotFoundError:
        pass
    t = review_slot(title, keywords, extra=extra)
    r = subprocess.run([os.path.join(HERE, 'event.sh'), 'add', t.strftime('%Y-%m-%d'), 'review',
                        f'{tid}盘中题收盘定稿', t.strftime('%H:%M'), str(tid),
                        f'topic.py 自动挂(v3.7.1):盘中价建/改题,按收盘改「收涨/收跌」或撤;系统 tradfi 窗口内只撤不改'
                        + (f';⚠️有效期截止 {_fmt_ms(closed_ms)},过期就不能改数字——这一项先办' if closed_ms else '')],
                       capture_output=True, text=True)
    print('  ↳ ' + (r.stdout + r.stderr).strip().replace('\n', ' '))


def write_and_log(c, tool, args, log_args, b0, act, tid, rc):
    # 10-30 retro:3377/3378 收盘定稿看板已生效、台账无行、终端无回显——c.call 抛异常(超时/回包坏)时服务端可能已写,
    # 旧版不接异常,traceback 被调用方 grep 过滤吞掉,也不进 actions-unlogged。改为:接住→记 unlogged→响亮报出
    try:
        r = c.call(tool, args)
    except Exception as e:
        _append('UNLOGGED', 'actions-unlogged.tsv',
                [_now(), f'写看板调用异常,看板可能已生效:{type(e).__name__}:{str(e)[:100]}', log_args[0], log_args[1], log_args[2]] + log_args[3:])
        print(f'🚨 拦截:写看板调用异常({type(e).__name__}),看板可能已生效但未落账——已记 actions-unlogged.tsv,checklist verify 不放行;'
              f'先 topic.py get --id {tid if tid != "-" else "<新id>"} 回读,已生效就 log-action.sh {" ".join(log_args[:3])} … 补记')
        sys.exit(5)
    if not r.get('success'):
        print(f'🚨 看板写入失败,未落账: {json.dumps(r, ensure_ascii=False)[:200]}')
        sys.exit(3)
    if log_args[1] == '-':
        log_args = [log_args[0], str(r.get('id'))] + log_args[2:]
    rc_, out = la(log_args, b0=b0)
    print('  ' + out.replace('\n', '\n  '))
    if rc_ != 0:
        _append('UNLOGGED', 'actions-unlogged.tsv',
                [_now(), f'看板已写、落账失败:{out[:120]}', log_args[0], log_args[1], log_args[2]] + log_args[3:])
        print(f'🚨 看板已写入但落账失败——已记 actions-unlogged.tsv,checklist verify 不放行;按提示改备注后补记:'
              f'log-action.sh {" ".join(log_args[:3])} …')
        sys.exit(4)
    return r


def b0_stale(note='', now=None, d=None):
    """11-07 用户定(Q15=A):「本轮没扫过看板不得建题」(gates 去重树)做进工具——建题前必须有本轮的 b0-audit --fetch。
    轮内(current-checklist.tsv 在)看 b0-latest.json 的 fetched_at 是否晚于本轮开跑;轮外看是否在 2 小时内。
    返回拦截提示或 None。确属例外在 --note 写「未拉B0仍建:<理由>」。"""
    import datetime as _dt
    if '未拉B0仍建' in (note or '') or os.environ.get('TS_NO_B0CHECK'):
        return None
    d = d or os.path.dirname(os.path.abspath(__file__))
    fp = os.path.join(d, 'b0-latest.json')
    if not os.path.exists(fp):
        return None          # 无快照文件=判不了(本机恒有;Evose 用例夹具没有),不拦
    try:
        fa = _dt.datetime.strptime(json.load(open(fp))['fetched_at'][:19], '%Y-%m-%dT%H:%M:%S')
    except Exception:
        # Evose 的 b0-merge 写 b0-latest.json 不带 fetched_at——退回文件修改时间
        fa = _dt.datetime.fromtimestamp(os.path.getmtime(fp))
    now = now or _dt.datetime.now()
    ck = os.path.join(d, 'current-checklist.tsv')
    if os.path.exists(ck):
        m = re.search(r'ts=(\d+)', open(ck).readline())
        if m and fa < _dt.datetime.fromtimestamp(int(m.group(1)) / 1000):
            return f'本轮({_dt.datetime.fromtimestamp(int(m.group(1))/1000):%H:%M} 开跑)还没跑 b0-audit --fetch(最近一次 {fa:%m-%d %H:%M})——先盘池子再补题(11-07 Q15;去重基准是处置后的池子)'
        return None
    if now - fa > _dt.timedelta(hours=2):
        return f'b0-latest.json 是 {fa:%m-%d %H:%M} 拉的,已超 2 小时——先跑 b0-audit.sh --fetch 再建题(11-07 Q15)'
    return None


def cards(act, title=None, domain=None, closed_ms=None, new_title=False, ref=''):
    """v3.7.33 判据卡试跑:在写之前把相关闸的判据打印出来(同卡 60 分钟去重)。预检子进程里只报卡名,由 check 汇总后打一次。
    ref=触发它的题号(改/撤)或标题(建题时题号还没有),记进 card-usage.tsv 供逐条判结算对证据(11-10)。
    card.py 或 cards.md 不在(沙箱/旧规则包)时静默,不影响写题。"""
    try:
        import card
        names = card.pick(act, title, domain, closed_ms=closed_ms, new_title=new_title)
        if COLLECT is not None:
            if names:
                print('CARDS-PICK:' + ','.join(names) + '|' + str(ref).replace('|', ' ').replace(';', ' '))
            return
        card.emit(names, trigger=act, ref=ref)
    except Exception:
        pass


def card_link(tid, title):
    try:
        import card
        card.link(tid, title)
    except Exception:
        pass


def dup_recent_create(title, note=''):
    """retro1217(12-17 23:00 轮):批量建题脚本被重跑一次,同一标题(欧洲央行加息题)2 分钟内建了两条(10000004413/4415),
    事后撤重复时又认错了 id,把合规的指数题 10000004414 撤掉再恢复。拦在写前:近 120 分钟台账里已有同标题 create
    (数字抹平后相同也算——重跑时行情漂移会把 6.1% 改成 6%)→ 拦。确是另一道题在 --note 写「重复已核:<理由>」。"""
    if '重复已核' in (note or ''):
        return None
    import time as _t
    act = os.environ.get('ACTIONS') or os.path.expanduser('~/.trend-scout/actions.tsv')
    norm = lambda x: re.sub(r'[0-9.]+', '#', (x or '').strip())
    me = norm(title); now = _t.time() * 1000
    try:
        for ln in open(act, encoding='utf-8'):
            f = ln.rstrip('\n').split('\t')
            if len(f) < 6 or f[1] != 'create':
                continue
            try:
                ts = float(f[0])
            except ValueError:
                continue
            if now - ts > 120 * 60 * 1000:
                continue
            old = f[5].split('→', 1)[-1]
            if norm(old) == me:
                return (f'近 120 分钟内已建过同标题题 {f[2]}「{old}」(12-17 批量脚本重跑致欧洲央行题重复建 10000004413/4415)——'
                        f'别重复建;确是另一道题在 --note 写「重复已核:<理由>」')
    except OSError:
        return None
    return None

PURE_GROUP = re.compile(r'齐涨|齐跌|集体|普涨|普跌|板块|概念股|类股|股续涨|股续跌|股走高|股走低|股大涨|股大跌|股领涨|股领跌')


EXTREME_WORD = re.compile(r'新高|新低|纪录|历史高|历史低')


def _yahoo_hlc(sym):
    """Yahoo 日线一年 [(high, low, close), ...] 旧→新。注入(回归):PURE_EXTREME_BARS=<json {sym:[[h,l,c],...]}>"""
    inj = os.environ.get('PURE_EXTREME_BARS')
    if inj:
        return [tuple(b) for b in json.loads(inj).get(sym, [])]
    import pct
    q = pct._curl(f'https://query1.finance.yahoo.com/v8/finance/chart/{sym}?range=1y&interval=1d')['chart']['result'][0]['indicators']['quote'][0]
    return [(h, l, c) for h, l, c in zip(q['high'], q['low'], q['close']) if None not in (h, l, c)]


def pure_single_extreme(domain, rc, title, kws, note='', bars_of=None):
    """12-19 用户定(看板 #1「ANT收涨13%」:单名、没写原因、当天没有同向题可并):实在没法合并的单名纯行情题,
    看价格是不是近期新高——是就写进标题(ANT 11-19 上市,12-18 收 155.07 是上市以来新高)。
    口径:今天这根日线的最高(涨)/最低(跌)越过此前 60 个交易日的极值即算;再越过一年 → 一年新高;上市不满一年且越过全部 → 上市以来新高。
    标题已写新高/新低、或 --note 写「新高已核:<理由>」放行;盘前/盘后/夜盘不查;取数失败只提示不拦。返回 (级别, 文字) 或 None。"""
    if (domain or '') != 'tradfi' or rc != '纯行情-A定则' or re.search(r'新[高低]已核', note or ''):
        return None
    t = title or ''
    if EXTREME_WORD.search(t) or re.search(r'盘前|盘后|夜盘', t):
        return None
    if PURE_GROUP.search(t) or TF_INDEX.search(t) or TF_MACRO.search(t) or US_NON_EQ.search(t):
        return None
    if len(re.findall(r'(?:涨|跌)\d+(?:\.\d+)?%', t)) != 1:
        return None
    me = _dir(t)
    if not me:
        return None
    ks = kws if isinstance(kws, list) else [k.strip() for k in (kws or '').split(',')]
    sym = next((k for k in ks if re.fullmatch(r'[A-Z]{1,5}(?:\.[A-Z]{1,2})?', k or '')), None) \
        or next(iter(re.findall(r'(?<![A-Za-z])([A-Z]{1,5})(?![A-Za-z])', t)), None)   # 关键词只写公司名(10000004445 ANT 只挂 Anthropic)
    if not sym:
        return None
    try:
        bars = (bars_of or _yahoo_hlc)(sym)
    except Exception as e:
        return ('WARN', f'{sym} 日线没取到({type(e).__name__}),近期新高/新低没核——手动看一眼长桥日线')
    if len(bars) < 21:
        return None
    last, prior = bars[-1], bars[:-1]
    k, word = (0, '新高') if me > 0 else (1, '新低')
    beats = (lambda xs: last[0] > max(b[0] for b in xs)) if me > 0 else (lambda xs: last[1] < min(b[1] for b in xs))
    if not beats(prior[-60:]):
        return None
    if len(prior) >= 240 and beats(prior):
        lab = '一年' + word
    elif len(prior) < 240 and beats(prior):
        lab = '上市以来' + word
    else:
        lab = '三个月' + word
    return ('FAIL', f'{sym} 今天{"最高" if me > 0 else "最低"} {last[k]:g} 创{lab}——没法并题的单名纯行情题,标题补上「创{lab}」'
                    f'(12-19 用户定:只有涨跌幅、实在没法合并的,看是不是近期新高);确属不该写,--note 写「新高已核:<理由>」')


# 单只股票的「只剩价格」子句:可选名字 + 时段词 + 涨跌X% / 报X美元
_BARE_CL = re.compile(r'^(?P<n>[^，,、；;：:]{0,24}?)(?:(?:美股)?(?:盘前|盘后|夜盘|盘中|早盘|午后|开盘|日内|收盘|今日|一度|再度|转|再|续|收|大|暴|急|飙))*'
                      r'(?:(?:上|下)?(?:涨|跌)(?:超|逾|约|近|幅|至|达|了)*\d+(?:\.\d+)?%|报\d[\d.,]*(?:美元|港元|元|日元|韩元)?)$')
_EVENT_W = re.compile(r'获|因|受|据|拟|将|后|遭|被|称|推出|发布|签|收购|财报|业绩|宣布|纳入|剔除|上调|下调')


def pure_single_ban(domain, rc, title, note=''):
    """12-25 用户定(看板 #3「Bitdeer收涨12%」):「这种只有价格的个股,就不要放进榜单」。
    tradfi 单只股票、标题除了涨跌幅/报价什么都没有 → 不建、不放行、也不许改成这样,不分涨幅大小和市值档。
    出路:①查到直接原因写进标题 ②同场同向同板块两只以上并成一道 ③创近期新高/新低且标题写明(12-19 用户定,保留)。都没有 → 弃建。
    指数、板块、金银油等宏观资产、加密币不管。看标题形态,不只看 rc(系统建的题、改题没有纯行情 rc)。
    用户当场点名要建的,--note 写「用户点名建:<原话>」。"""
    if (domain or '') != 'tradfi' or re.search(r'用户点名建[:：]\s*\S', note or ''):
        return None
    t = (title or '').strip()
    if PURE_GROUP.search(t) or TF_INDEX.search(t) or TF_MACRO.search(t) or US_NON_EQ.search(t):
        return None
    ms = [_BARE_CL.match(p.strip()) for p in re.split(r'[，,、；;]', t) if p.strip()]
    if not ms or not all(ms):
        return None
    names = [m.group('n').strip() for m in ms if m.group('n').strip()]
    if len(names) > 1 or (rc != '纯行情-A定则' and names and _EVENT_W.search(names[0])):
        return None
    return (f'「{t}」是单只股票、标题只有价格——12-25 用户定:这种不进榜单,涨跌多大、公司多大都一样。'
            f'先查原因,查到直接原因就写进标题;同场同向同板块有两只以上可并成一道;创近期新高/新低的把它写进标题;都没有 → '
            f'log-action.sh note - 留档 "弃建|<标的>|<现读涨跌幅>,单只股票只有价格、没有原因|<日期>"(已在榜或待审的 → 撤,rc 缺诱因-未达线)')


def pure_single_merge(domain, rc, title, kws, note='', now=None, b0_path=None, act_path=None):
    """12-18 用户定(看板同时挂着「AMD收涨12%」「CBRS收涨11%」「Astera Labs收涨15%」三道同场同向、没有原因的芯片单名题,
    「这种只有涨幅、没有归因的,能不能合并」,选「脚本拦下、逼合并」):tradfi 纯行情单名题建题时,同一交易日(美股按美东交易日,
    其余按 UTC 日期)、同一市场(美股/非美股)、同方向的纯行情题(单名或板块聚合)已在线 → 拦,并进那道题
    (update 成「X股齐涨，A涨…、B涨…」,关键词补本标的)。确属不同板块、不该放一起的,--note 写「单独成题:<理由>」放行。"""
    if (domain or '') != 'tradfi' or rc != '纯行情-A定则' or '单独成题' in (note or ''):
        return None
    t = title or ''
    if PURE_GROUP.search(t) or TF_INDEX.search(t) or TF_MACRO.search(t) or US_NON_EQ.search(t):
        return None
    if len(re.findall(r'(?:涨|跌)\d+(?:\.\d+)?%', t)) != 1:
        return None
    me = _dir(t)
    if not me:
        return None
    _me_t = {'title': t, 'keywords': kws if isinstance(kws, str) else ','.join(kws or []), 'domain': 'tradfi'}
    us = _is_us_equity(_me_t)
    mk = _mkt(_me_t)
    day = _us_day if us else _utc_day
    now = now if now is not None else time.time()
    today = day(now)
    act = act_path or os.environ.get('ACTIONS') or os.path.join(D, 'actions.tsv')
    rcs, culled = {}, set()
    try:
        for ln in open(act, encoding='utf-8'):
            f = ln.rstrip('\n').split('\t')
            if len(f) < 4:
                continue
            if f[1] == 'create':
                rcs[f[2]] = f[3]
            elif f[1] in ('cull', 'cull-batch'):
                culled.add(f[2])
            elif f[1] == 'restore':
                culled.discard(f[2])
    except OSError:
        return None
    try:
        tops = json.load(open(b0_path or os.environ.get('B0JSON') or os.path.join(D, 'b0-latest.json'), encoding='utf-8'))
        tops = tops.get('topics', []) if isinstance(tops, dict) else tops
    except Exception:
        return None
    hits = []
    for o in tops:
        oid = str(o.get('id'))
        if o.get('status') != 0 or oid in culled or (o.get('domain') or '') != 'tradfi':
            continue
        if rcs.get(oid) not in ('纯行情-A定则', '板块聚合'):
            continue
        ot = o.get('title') or ''
        if TF_INDEX.search(ot) or TF_MACRO.search(ot) or US_NON_EQ.search(ot):   # 指数/宏观题不是并题对象
            continue
        if _dir(ot) != me or _mkt(o) != mk:   # 12-19 周报 W51:原来只分美/非美,港股与韩股同日同向会被误拦
            continue
        t1 = _ts(o.get('created_at'))
        if t1 is None or day(t1) != today:
            continue
        hits.append(f'{oid}「{ot}」')
    if not hits:
        return None
    return (f'同一交易日已有同向、没写原因的纯行情题在线:{"、".join(hits[:3])}——12-18 用户定:只有涨跌幅、没有归因的单名题不单独成题,'
            f'并进那道题(update 成「X股齐涨，A涨…、B涨…」,标题至多两个数字,关键词补本标的);确属不同板块、不该放一起 → 不建(12-25 用户定:只有价格的单只股票不进榜单);创近期新高/新低要单独成题的,--note 写「单独成题:<理由>」')


def cmd_create(a, c):
    cards('create', a.title, a.domain, ref=a.title)
    _b0 = b0_stale(note_of(a))
    if _b0:
        block(_b0, 'create', '-', a.rc, check='b0_stale')
    if a.domain not in ('crypto', 'tradfi'):
        block(f'domain 必须是 crypto/tradfi,收到 {a.domain}', 'create', '-', a.rc, check='domain', fatal=True)
    kw = norm_kw(a.keywords)
    if not kw or len(kw) > 4:
        block(f'keywords 须 1~4 个(主标的 ticker+名+核心概念),收到 {len(kw or [])} 个', 'create', '-', a.rc, check='keywords_count', fatal=True)
    _pk = pure_kw_ticker_only(a.domain, a.rc, kw, note_of(a))
    if _pk:
        block(_pk, 'create', '-', a.rc, check='pure_kw_ticker_only')
    note_age_check(a, 'create', '-')
    _dr = dup_recent_create(a.title, note_of(a))
    if _dr:
        block(_dr, 'create', '-', a.rc, check='dup_recent_create')
    lint_and_pct(a.title, a.domain, a.pct, 'create', '-', a.rc, note_of(a))
    for _x in en_traps(a.title):
        print(f'  WARN 英文易译错: {_x}')
    _ec = en_coin_word(a.domain, a.rc, a.title, note_of(a))
    if _ec:
        block(_ec, 'create', '-', a.rc, check='en_coin_word')
    if a.domain == 'tradfi':
        _um = uncovered_move(a.title, a.pct, note_of(a))
        if _um:
            block(_um, 'create', '-', a.rc, check='uncovered_move')
    if a.domain == 'crypto':
        import pct as _pc
        _bt = _pc.bn_title_mismatch(a.title, kw)
        if _bt:
            block(_bt, 'create', '-', a.rc, check='bn_title_mismatch')
    if a.domain == 'crypto' and '他币关键词仍用' not in note_of(a):
        _tw = token_word_clash(kw)
        if _tw:
            block(f'关键词{_tw}的首词是另一个代币,下游会把题挂过去(11-04 CLANKER→MASK)——去掉该关键词;确需保留在 --note 写「他币关键词仍用:<理由>」', 'create', '-', a.rc, check='token_word_clash')
    if a.domain == 'tradfi':
        _sc = spot_clash(kw)
        if _sc and '同名代币已核' not in note_of(a):
            # 11-05:原来只打 ⚠️ 提示,被主进程 grep 过滤掉,STX/FIS/TREE 三道照样挂到代币——改成拦
            block(f'关键词{_sc}与加密现货代币同名,下游会把题挂到代币(10-28 ULBI→ENS、11-05 STX/FIS/TREE)——'
                  f'把 ticker 换成公司名(如 Seagate),或确认下游不会挂错后在 --note 写「同名代币已核:<理由>」', 'create', '-', a.rc, check='spot_clash')
    _dc = ds_clash(a.title, kw, note_of(a))
    if _dc:
        block(_dc, 'create', '-', a.rc, check='ds_clash')
    _lv = lowvol(a.rc, a.domain, a.title, note_of(a))
    if _lv:
        block(_lv, 'create', '-', a.rc, check='lowvol')
    _ca = crypto_amp(a.rc, a.domain, a.title, note_of(a), a.keywords)
    if _ca:
        block(_ca, 'create', '-', a.rc, check='crypto_amp')
    _nc = near_line_create(a.rc, a.domain, a.title, note_of(a), a.keywords)
    if _nc:
        block(_nc, 'create', '-', a.rc, check='near_line_create')
    _ut = us_ticker_missing(a.domain, a.title, a.keywords, note_of(a))
    if _ut:
        block(_ut, 'create', '-', a.rc, check='us_ticker_missing')
    _ps = pure_single_merge(a.domain, a.rc, a.title, a.keywords, note_of(a))
    if _ps:
        block(_ps, 'create', '-', a.rc, check='pure_single_merge')
    _px = pure_single_extreme(a.domain, a.rc, a.title, a.keywords, note_of(a))
    if _px and _px[0] == 'WARN':
        print(f'  WARN 近期新高: {_px[1]}')
    elif _px:
        block(_px[1], 'create', '-', a.rc, check='pure_single_extreme')
    _pb = None if _px and _px[0] == 'FAIL' else pure_single_ban(a.domain, a.rc, a.title, note_of(a))
    if _pb:
        block(_pb, 'create', '-', a.rc, check='pure_single_ban')
    _tf = tradfi_floor(a.domain, a.title, note_of(a), a.keywords)
    if _tf:
        block(_tf, 'create', '-', a.rc, check='tradfi_floor')
    _me = macro_expect(a.title, note_of(a))
    if _me:
        block(_me, 'create', '-', a.rc, check='macro_expect')
    _mr = macro_reaction(a.title, note_of(a))
    if _mr:
        block(_mr, 'create', '-', a.rc, check='macro_reaction')
    _dg = degraded_nocause(a.rc, a.domain, note_of(a))
    if _dg:
        block(_dg, 'create', '-', a.rc, check='degraded_nocause')
    _ie = intraday_extreme(a.title, note_of(a))
    if _ie:
        block(_ie, 'create', '-', a.rc, check='intraday_extreme')
    _dw = desc_wording(getattr(a, 'desc', None))
    if _dw:
        block(_dw, 'create', '-', a.rc, check='desc_wording')
    _mm = pure_major_merge(a.domain, a.rc, a.title, a.keywords, note_of(a))
    if _mm:
        block(_mm, 'create', '-', a.rc, check='pure_major_merge')
    _cv = crypto_vol_desc(a.rc, a.domain, a.title, getattr(a, 'desc', None))
    if _cv:
        block(_cv, 'create', '-', a.rc, check='crypto_vol_desc')
    _sl = sector_lead(a.rc, a.title)
    if _sl:
        block(_sl, 'create', '-', a.rc, check='sector_lead')
    _ae = asia_earn_time(a.domain, a.title, note_of(a), kw)
    if _ae:
        block(_ae, 'create', '-', a.rc, check='asia_earn_time')
    if a.domain == 'tradfi':
        _cq = close_quote_stale(a.title, note_of(a), kw)
        if _cq:
            block(_cq, 'create', '-', a.rc, check='close_quote_stale')
    # 11-09 用户定(v3.7.30):排序权重四档,判档单一定义=weight.py/weights.json;--tier 人工指定(12-19 起 --tier-why 可选)
    import weight as _wt
    if a.tier:
        # 12-19 周报 W51 用户定:tier_override(必须带 --tier-why)零拦截+影子 0 命中删检查;档位字母仍须合法(参数校验,不是规则)
        if a.tier not in ('A', 'B', 'C', 'D'):
            sys.exit(f'--tier 只能是 A/B/C/D(收到 {a.tier})')
        _tier, _w, _why = a.tier, _wt.tier_weight(a.tier), '人工:' + ((a.tier_why or '').strip() or '未写理由')
    else:
        _tier, _w, _why = _wt.classify(a.domain, a.title, ','.join(kw), note_of(a))
    _wtag = f'｜权重:{_tier}{_w:+g}({_why})'
    if a.T:
        a.T = a.T + _wtag
    else:
        a.note = (a.note or '') + _wtag
    print(f'  ⚖️ 权重档 {_tier} {_w:+g}({_why})' + ('' if a.tier else '——判错用 --tier X --tier-why 改'))
    delta = f'-→{a.title}'
    # 11-05 用户定:建题与自推上线合成一行——create 行备注尾带 ledger.PUB_SUFFIX,不再另写「状态修正·建题后推」行
    #   (近 7 天 163 行改题里 114 行是这个自推行,复审员要核的行数虚高约 20%)。上线调用失败则记 unlogged、退出不放行。
    if not a.no_publish:
        import ledger as _lg
        if a.T:
            a.T = a.T + _lg.PUB_SUFFIX
        else:
            a.note = (a.note or '') + _lg.PUB_SUFFIX
    rc_, out = la(la_args('create', '-', a.rc, a, delta), check=True)
    if rc_ != 0:
        _la_fail(out)
    if a.dry:
        print(f'[dry] 将建 {a.domain}「{a.title}」 keywords={",".join(kw)}' + ('' if a.no_publish else ' 并推上线'))
        return
    args = {'title': a.title, 'keywords': ','.join(kw), 'domain': a.domain, 'score_weight': _w}
    if a.domain == 'crypto':
        args['topic_type'] = a.topic_type
    if getattr(a, 'desc', None):
        args['desc'] = a.desc
    r = write_and_log(c, 'create_trending_topic', args, la_args('create', '-', a.rc, a, delta), None, 'create', '-', a.rc)
    tid = str(r['id'])
    log_waivers(a, 'create', tid)
    for w in check_tags(r.get('matched_tags')):
        print('  ⚠️ ' + w)
    status = 2
    if not a.no_publish:
        try:
            pr = c.call('update_trending_topic', {'id': int(tid), 'status': 0})
        except Exception as e:
            pr = {'success': False, 'error': f'{type(e).__name__}:{str(e)[:100]}'}
        if not pr.get('success'):
            _append('UNLOGGED', 'actions-unlogged.tsv',
                    [_now(), f'建题 {tid} 已落账(备注带自推上线标记)但上线调用失败,题可能仍 status=2:{json.dumps(pr, ensure_ascii=False)[:120]}',
                     'update', tid, '状态修正'])
            print(f'🚨 建题 {tid} 已落账但推上线失败——已记 actions-unlogged.tsv,checklist verify 不放行;'
                  f'先 topic.py get --id {tid} 回读,仍是 status=2 就 topic.py publish --id {tid}')
            sys.exit(5)
        status = 0
    # 建题时定的档记账(weight-sync 以此为准,不再按标题重判);人工档 source=manual
    _wt.record(_now(), tid, _tier, 'manual' if a.tier else 'auto', _why)
    bad = readback(c, tid, {'title': a.title, 'status': status, 'keywords': kw})
    _rt = c.get(tid) or {}
    try:
        if abs(float(_rt.get('score_weight')) - float(_w)) > 1e-9:
            bad.append(f'score_weight: 写入「{_w}」回读「{_rt.get("score_weight")}」')
    except (TypeError, ValueError):
        bad.append(f'score_weight: 回读不到(得 {_rt.get("score_weight")!r})')
    for b in bad:
        print('  🚨 回读不一致 ' + b)
    card_link(tid, a.title)
    print(f'✔ 建 {tid} [{a.rc}]「{a.title}」 tags={[t.get("id") for t in r.get("matched_tags") or []]} status={status}')
    auto_review(tid, a.title, ','.join(kw), a.domain, closed_ms=_now() + 24 * 3600 * 1000,
                extra=' '.join([a.note or ''] + list(a.pct or [])))
    if not a.no_downstream:
        downstream([tid])
        en_readback(c, tid, a.title, a.domain)
    if bad:
        sys.exit(6)


def _current(c, a):
    t = c.get(a.id)
    if not t:
        block(f'看板上找不到题 {a.id}(按台账建题日+近 7 天逐日查)', 'update', a.id, a.rc, check='topic_missing', fatal=True)
    return t


OVN_START = 5   # 隔夜补射程窗口起点(时,本地);lint.py 同名常量同口径
SCOPE_OK_RC = {'改数字-定稿', '纠错-自纠', 'tag修正', '改样式-命名', '状态修正'}


# 01-02 周报 W53(用户「按你的建议改」):15096「BTC仍站上5万美元」次日 BTC 约 4.93 万,标题已不成立却因超 8h 改不了,挂到到期。
#   在期题标题里的关口/关系(站上、连涨、新高…)已不成立的,备注写「关系已失效:<现价或依据,带数字>」放行——
#   只许改掉那个关系词:旧题须有关系词且新标题去掉它,整句相似度 ≥0.5(换成另一件事仍拦);过期题不放行。
REL_WORD = re.compile(r'站上|站稳|守住|守在|重返|重回|收复|突破|跌破|失守|连涨|连跌|连阳|连阴|新高|新低|最高|最低|最长|最大|首次|以来')


def rel_expired(t, new_title, note, now_ms=None):
    m = re.search(r'关系已失效[:：]\s*([^;；｜|]{4,})', note or '')
    if not m or not re.search(r'\d', m.group(1)) or not new_title:
        return False
    try:
        if int(t.get('closed_ts') or 0) <= (now_ms or _now()):
            return False
    except (TypeError, ValueError):
        return False
    old = t.get('title') or ''
    words = set(REL_WORD.findall(re.sub(r'一度[^，,、]*', '', old)))   # 「一度失守」说的是当时,不会失效
    if not words or not any(w not in new_title for w in words):
        return False
    import difflib
    return difflib.SequenceMatcher(None, old, new_title).ratio() >= 0.5


def out_of_scope(t, rc, note, now_ms=None, new_title=None):
    """10-31 复审(13691/13690):建题已 >8h 的题用「承接更新」整句改写成新事件——绕开了射程闸(>8h 不管)
    与过期题表(数字不改),新事实被塞进旧题。改标题只放行定稿/纠错/命名/tag;预告题的承接(结果晚于 8h 出)放行;
    确属例外在备注写「射程外仍改:<理由>」。"""
    if rc in SCOPE_OK_RC or '射程外仍改' in (note or ''):
        return None
    try:
        ts = time.mktime(time.strptime(str(t.get('created_at'))[:19], '%Y-%m-%d %H:%M:%S')) * 1000
    except Exception:
        return None
    age = ((now_ms or _now()) - ts) / 3.6e6
    if age <= 8:
        return None
    if rel_expired(t, new_title, note, now_ms):
        return None
    # 11-09 复盘(10000003668):gates 闸:时段 ②c 美股开盘后把盘前/夜盘口径换成盘中/收盘口径=同一事件同一交易日换时段,
    #   不是改写成新事件;此前被本闸拦、只能手写「射程外仍改」放行。限 24h 内、旧标题带盘前/夜盘/期货、新标题换成盘中/收盘
    if (rc == '改口径-时段' and new_title and age < 24 and re.search(r'盘前|夜盘|期货', t.get('title') or '')
            and re.search(r'盘中|收涨|收跌|收盘', new_title) and not re.search(r'盘前|夜盘', new_title)):
        return None
    # 11-07 用户定(Q11=B):早间轮(08:00–12:00)把前晚 22:30 以后建的题纳入射程,与 b0-audit ⓪ 隔夜补射程同口径
    #   12-05 周报 W49:新排班 07:00 轻扫在 08:00 前,23:00 轮的题到 07:05 已过 8h 却不在窗内 → 窗口起点改 05:00(OVN_START)
    import datetime as _dt
    _n = _dt.datetime.fromtimestamp((now_ms or _now()) / 1000)
    if OVN_START <= _n.hour < 12 and ts >= (_n - _dt.timedelta(days=1)).replace(hour=22, minute=30, second=0, microsecond=0).timestamp() * 1000:
        return None
    if rc == '承接更新':
        import ledger
        if any(str(rid) == str(t.get('id')) and r[3] == '预告题' for _, rid, r in ledger.created()):
            return None
    return (f'{t.get("id")} 建于 {age:.0f}h 前,已出 8h 射程:用「{rc}」改标题=把旧题改写成新事件(10-31 13691)——'
            f'新事实另建新题(承接兑现),旧题按过期题表处置;标题里的关口/关系已不成立、题还没到期的,备注写「关系已失效:<现价或依据>」;确属例外写「射程外仍改:<理由>」')


def cmd_update(a, c, status=None, act='update'):
    t = _current(c, a)
    new_title = a.title if getattr(a, 'title', None) and a.title != t.get('title') else None
    cards(act, new_title or t.get('title'), t.get('domain'), closed_ms=t.get('closed_ts'), new_title=bool(new_title), ref=a.id)
    delta = f"{t.get('title')}→{new_title}" if new_title else '-'
    kw = norm_kw(getattr(a, 'keywords', None))
    if kw is not None and (not kw or len(kw) > 4):
        block(f'keywords 须 1~4 个,收到 {len(kw)} 个', act, a.id, a.rc, check='keywords_count', fatal=True)
    if kw:
        _dc = ds_clash(new_title or t.get('title'), kw, note_of(a))
        if _dc:
            block(_dc, act, a.id, a.rc, check='ds_clash')
    if new_title or act in ('publish', 'restore'):   # 12-26 周报 W52:恢复上线原来不过这道闸
        _pb = pure_single_ban(t.get('domain'), a.rc, new_title or t.get('title'), note_of(a))
        if _pb:
            block(_pb, act, a.id, a.rc, check='pure_single_ban')
    if new_title:
        _os = out_of_scope(t, a.rc, note_of(a), new_title=a.title)
        if _os:
            block(_os, act, a.id, a.rc, check='out_of_scope')
        # 12-24 Q35:system_edit(系统建 tradfi 窗口内改标题拦)零拦截满 30 天＋影子期 14 天 0 命中,到期按默认删除;
        #   规则文字(gates 闸:系统建过闸「窗口内只撤不改」)不变,--force-system-edit 保留为无效参数免旧命令报错
        lint_and_pct(new_title, t.get('domain', 'crypto'), getattr(a, 'pct', None), act, a.id, a.rc, note_of(a))
        for _x in en_traps(new_title):
            print(f'  WARN 英文易译错: {_x}')
        _ec = en_coin_word(t.get('domain'), a.rc, new_title, note_of(a))
        if _ec:
            block(_ec, act, a.id, a.rc, check='en_coin_word')
        _ut = us_ticker_missing(t.get('domain'), new_title, getattr(a, 'keywords', None) or t.get('keywords'), note_of(a))
        if _ut:
            block(_ut, act, a.id, a.rc, check='us_ticker_missing')
        if t.get('domain') == 'tradfi':
            _um = uncovered_move(new_title, getattr(a, 'pct', None), note_of(a), old_title=t.get('title'))
            if _um:
                block(_um, act, a.id, a.rc, check='uncovered_move')
        if t.get('domain') == 'tradfi':
            _cq = close_quote_stale(new_title, note_of(a), kw if kw else [k.strip() for k in (t.get('keywords') or '').split(',')])
            if _cq:
                block(_cq, act, a.id, a.rc, check='close_quote_stale')
        if t.get('domain') == 'crypto':
            import pct as _pc
            _bt = _pc.bn_title_mismatch(new_title, kw if kw else [k.strip() for k in (t.get('keywords') or '').split(',')])
            if _bt:
                block(_bt, act, a.id, a.rc, check='bn_title_mismatch')
        _ie = intraday_extreme(new_title, note_of(a))
        if _ie:
            block(_ie, act, a.id, a.rc, check='intraday_extreme')
        _sr = style_rc(a.rc, t.get('title'), new_title, t.get('domain'), note_of(a))
        if _sr:
            block(_sr, act, a.id, a.rc, check='style_rc')
        note_age_check(a, act, a.id)
        _st = settle_rc(a.rc, t.get('title'), new_title, note_of(a))
        if _st:
            block(_st, act, a.id, a.rc, check='settle_rc')
        _me = macro_expect(new_title, note_of(a))
        if _me:
            block(_me, act, a.id, a.rc, check='macro_expect')
        _mr = macro_reaction(new_title, note_of(a))
        if _mr:
            block(_mr, act, a.id, a.rc, check='macro_reaction')
        # 10-15 retro:「复审挑战·价格腿」重犯 5 次,典型=承接后改成既成事实却没价格反应(3138)。承接更新缺价格腿直接拦;
        # 监管/上架/预告等合法豁免在备注写「豁免价格腿:<理由>」放行
        if a.rc == '承接更新' and '豁免价格腿' not in (note_of(a)):
            import lint
            if any(g == '双要素-缺价格' for _, g, _, _ in lint.lint_title(new_title, t.get('domain', 'crypto'))):
                block(f'承接更新的新标题没有价格腿:{new_title}——补实测价格(--pct),合法豁免在 --note 写「豁免价格腿:<理由>」', act, a.id, a.rc, check='succession_price_leg')
    elif getattr(a, 'pct', None):
        lint_and_pct(t.get('title'), t.get('domain', 'crypto'), a.pct, act, a.id, a.rc, note_of(a))
    b0 = tmp_b0(t)
    try:
        largs = la_args(act, a.id, a.rc, a, delta)
        rc_, out = la(largs, check=True, b0=b0)
        if rc_ != 0:
            _la_fail(out)
        args = {'id': int(a.id)}
        want = {}
        if new_title:
            args['new_title'] = new_title
            want['title'] = new_title
        if status is not None:
            args['status'] = status
            want['status'] = status
        if kw is not None:
            args['keywords'] = ','.join(kw)
            want['keywords'] = kw
        if getattr(a, 'tags', None) is not None:
            json.loads(a.tags)
            args['tags'] = a.tags
        if len(args) == 1:
            if COLLECT is not None:
                COLLECT.append('没有要改的字段(--title/--keywords/--tags)')
                _collect_exit()
            print('🚨 没有要改的字段(--title/--keywords/--tags)')
            sys.exit(1)
        if a.dry:
            print(f'[dry] 将{act} {a.id}: {json.dumps({k: v for k, v in args.items() if k != "id"}, ensure_ascii=False)}  台账 delta={delta}')
            return
        r = write_and_log(c, 'update_trending_topic', args, largs, b0, act, a.id, a.rc)
        log_waivers(a, act, a.id)
    finally:
        if b0:
            os.unlink(b0)
    ch = r.get('changes') or {}
    for w in check_tags(ch.get('auto_matched_tags')):
        print('  ⚠️ ' + w)
    bad = readback(c, a.id, want)
    for b in bad:
        print('  🚨 回读不一致 ' + b)
    print(f'✔ {act} {a.id} [{a.rc}]' + (f' {delta}' if delta != '-' else '') + (f' status={status}' if status is not None else ''))
    if status is None and act == 'update':
        _ph = pending_hint(t.get('status'), a.id)
        if _ph:
            print('  ' + _ph)
    if new_title:
        auto_review(a.id, new_title, t.get('keywords') or '', t.get('domain'), closed_ms=t.get('closed_ts'),
                    extra=' '.join([getattr(a, 'note', None) or ''] + list(getattr(a, 'pct', None) or [])))
    if not a.no_downstream and (kw is not None or getattr(a, 'tags', None) is not None or act == 'restore'):
        downstream([a.id])
    if new_title and not a.no_downstream:
        en_readback(c, a.id, new_title, t.get('domain'))
    if bad:
        sys.exit(6)


NEAR_LINE_RC = {'缺诱因-未达线', '已证伪'}


def near_line(rc, domain, note, title=None):
    """10-17 复盘(EPIC 13320):24h 读数 +28.6% 距 ±30% 线 1.4pp 未复测就撤,1 分钟后 +32.9% 又恢复。
    撤因是「幅度不够」类时,备注里任一涨跌幅落在准入线 ±3pp 内,备注须写明「复测」(两次读数),否则拦。"""
    if rc not in NEAR_LINE_RC:
        return None
    if title and pure_single_ban(domain, rc, title, note):   # 12-26 周报 W52:只有价格的单只股票一律撤,幅度过不过线都一样,不用复测
        return None
    line = 10.0 if (domain or '') == 'tradfi' else CRYPTO_LINE
    for m in re.finditer(r'(?<![±\d.])([+-]?\d+(?:\.\d+)?)%', note or ''):   # 10-19:不把「±10%」这类阈值写法当读数
        # 10-26 影子跑(10000003270):「远低于 tradfi 10%」是在说门槛,不是读数——门槛写法前缀跳过
        if re.search(r'(tradfi|crypto|准入线?|门槛|阈值|低于|高于|不到|未达|[≥≤<>])\s*$', (note or '')[max(0, m.start() - 8):m.start()]):
            continue
        # 11-18 复盘(09:40 轮误拦 11 条):「未过tradfi无诱因10%线」「过10%准入线」——百分数后紧跟 线/准入/门槛 的是在说门槛,不是读数
        if re.match(r'\s*(线|准入|门槛|阈值)', (note or '')[m.end():m.end() + 3]):
            continue
        v = abs(float(m.group(1)))
        if line - 3 <= v < line + 3 and '复测' not in (note or ''):
            return f'读数 {m.group(0)} 落在 ±{line:g}% 准入线 3pp 内:先隔几分钟复测一次,备注写「复测:<两次读数>」再撤(gates 闸:过期题 处置表;10-17 EPIC 撤了又恢复)'
    return None


def reversal_near_line(rc, note):
    """12-22 23:00 轮复盘(10000004460 RIVN):盘中反向 -2.29% 撤「收涨」题,4 分钟后回到 -1.55%,复审员挑战成立后恢复。
    rc=反转错向 且备注里的盘中读数落在 2% 门槛的 [1.5%, 2.5%) 内 → 备注须写「复测:<两次读数>」,否则拦。"""
    if rc != '反转错向' or '复测' in (note or ''):
        return None
    for m in re.finditer(r'(?<![±\d.])([+-]?\d+(?:\.\d+)?)%', note or ''):
        if re.search(r'(门槛|阈值|低于|高于|不到|未达|[≥≤<>])\s*$', (note or '')[max(0, m.start() - 8):m.start()]):
            continue
        if re.match(r'\s*(线|门槛|阈值)', (note or '')[m.end():m.end() + 3]):
            continue
        v = abs(float(m.group(1)))
        if 1.5 <= v < 2.5:
            return (f'读数 {m.group(0)} 贴着盘中反向 2% 门槛(±0.5pp 内):隔几分钟复测一次,备注写「复测:<两次读数>」再撤'
                    f'(10000004460 RIVN -2.29% 撤后回到 -1.48% 又恢复)')
    return None


_RT_HM = r'(?<![\d:.])(?<!\d-\d\d )(?<!\d-\d )([01]?\d|2[0-3]):([0-5]\d)(?::\d\d)?(?![\d:])'
_RT_SRC = r'(?:长桥|币安|[Yy]ahoo|雅虎|pct\.py)'
_RT_NOT = r'(?!\s*[((,]?\s*(?:Z\b|ET\b|EST|EDT|UTC|GMT|KST|JST|美东|纽约|伦敦|韩国|日本|当地|轮|前|起|公布|开盘|收盘))'
READ_TIME = (re.compile(_RT_HM + r'\s*(?:读数|现读|复测|实测|读到|读价)'),
             re.compile(r'(?:读数|现读|复测|实测|读到|读价|取自)\s*[:：]?\s*(?:' + _RT_SRC + r'\s*)?' + _RT_HM + _RT_NOT),
             re.compile(_RT_SRC + r'\s*[A-Za-z0-9.^=\-]{0,16}\s*' + _RT_HM + _RT_NOT))


def future_read_time(note, now=None):
    """12-23 用户定「改耗时核对」:备注里的读价时间比写入时刻还晚 = 时间是编的(12-23 07:11 写「07:27读数」「币安SKYAIUSDT 07:30」)。
    只认晚 2~120 分钟的(再大多半是跨日或别的时区);「时间戳 HH:MM」常写交易所当地时间,不查。"""
    lt = time.localtime(now if now is not None else time.time())
    cur = lt.tm_hour * 60 + lt.tm_min
    for rx in READ_TIME:
        for m in rx.finditer(note or ''):
            late = int(m.group(1)) * 60 + int(m.group(2)) - cur
            if 2 <= late <= 120:
                return (f'备注写「{m.group(0).strip()}」,可现在才 {lt.tm_hour:02d}:{lt.tm_min:02d},晚了 {late} 分钟:'
                        f'先跑 date 看钟,写真实的读价时间;没真读过就先去读')
    return None


_EV_LEAD = re.compile(r'^\s*(?:(\d{1,2})-(\d{1,2})\s+)?([01]?\d|2[0-3]):([0-5]\d)(?::\d\d)?(?!\d)' + _RT_NOT +
                      r'[^|]{0,24}?(?:实查|实测|复查|查|搜|检索|读数|现读|读到|复测)')


def event_note_time(note, now=None):
    """12-28 用户定「加事件表时间检查」:event.sh 的备注按惯例以「HH:MM 查了什么」开头,12-24~12-27 有 4 次写得比写入时刻晚 3 分钟
    (12-27 16:12 写「16:15 金十搜…」),future_read_time 只认「读数/实测」类字样,抓不全。事件备注里计划时间很多
    (「21:30公布」「23:00轮承接」),所以只认晚 2~20 分钟、且开头时间后面跟查询动作或本就是读价写法的。"""
    n = note or ''
    lt = time.localtime(now if now is not None else time.time())
    cur = lt.tm_hour * 60 + lt.tm_min
    m = _EV_LEAD.match(n)
    if m and m.group(1) and (int(m.group(1)), int(m.group(2))) != (lt.tm_mon, lt.tm_mday):
        m = None
    found = [(m.group(3), m.group(4))] if m else []
    found += [(x.group(1), x.group(2)) for rx in READ_TIME for x in rx.finditer(n)]
    for h, mi in found:
        late = int(h) * 60 + int(mi) - cur
        if 2 <= late <= 20:
            return (f'事件备注写 {h}:{mi} 查的,可现在才 {lt.tm_hour:02d}:{lt.tm_min:02d},晚了 {late} 分钟:先跑 date 看钟,写真实的查询时间;'
                    f'如果说的是计划时间,写成「{h}:{mi} 轮」')
    return None


def near_line_create(rc, domain, title, note, kws=''):
    """周报 W49(14435 FIGHT +51% 贴 50% 线建,十几分钟后回落撤):纯行情建题的幅度刚过线(线上 3pp 内;10% 线及以下 1pp 内)
    → 备注须写「复测:<两次读数>」,否则拦。只管 纯行情-A定则/meme豁免——有诱因的题不靠幅度过线。"""
    if rc not in ('纯行情-A定则', 'meme豁免') or '复测' in (note or ''):
        return None
    if (domain or '') == 'crypto':
        import lint as _lt
        mj = _lt.major_line(title, kws)
        line = mj[0] if mj else CRYPTO_LINE
        m = re.search(r'24小时(?:涨|跌)(\d+(?:\.\d+)?)%', title or '')
    else:
        line = 10.0
        m = re.search(r'(?:涨|跌)(\d+(?:\.\d+)?)%', title or '')
    if not m:
        return None
    v, band = float(m.group(1)), (3.0 if line >= 30 else 1.0)
    if line <= v < line + band:
        return (f'幅度 {v:g}% 只高出 ±{line:g}% 准入线 {v - line:.1f}pp(贴线 {band:g}pp 内):隔几分钟复测一次,'
                f'备注写「复测:<两次读数>」再建(14435 FIGHT +51% 建后十几分钟回落撤)')
    return None


def recent_block(tid, rows, now_ms, window_ms=600000):
    """10-19 复盘(13349 PAPER):update 被标题闸拦后,同一条命令里的 publish 照样执行,旧标题上线 1 分钟。
    同一题 10 分钟内有被拦的写操作 → publish 先停下,确认那次拦截已处理(再 update 成功)才放。返回拦截原文或 None。"""
    for r in reversed(rows):
        if len(r) >= 4 and r[3] == str(tid) and r[0].isdigit() and now_ms - int(r[0]) < window_ms:
            return r[1]
    return None


VOL_EXEMPT_AMP = float(os.environ.get('TS_VOL_AMP', '70'))   # 12-16 随纯行情线 60→70;12-09 随纯行情线 50→60;11-06 用户定:豁免②单独成立所需 24h 幅度 15%→50%(与纯行情线一致,成交额不再单独构成诱因)


# 12-19 周报 W51 用户定:vol_only_exempt(meme 豁免②只剩成交额须配 24h 幅度)与豁免①幅度格重合,零拦截+影子 0 命中,删检查

def meme_rc(rc, note):
    """10-19 复盘(13335 TRUMP):备注写了四查全空,却记成「缺价格腿」;gates A闸 meme 行四查全空的规范撤因是「缺诱因-未达线」。"""
    # retro1124:14252/14260/14258 都是非 meme(Visa 钱包、PUMP 空投指控、ADA 治理投票)写了四查行就被自动改成「缺诱因-未达线」,
    # 复审员三次挑出撤因码错——备注写明「非meme」时不改码
    if re.search(r'非\s*meme', note or '', re.I):
        return None
    if rc == '缺价格腿' and re.search(r'四查[:：]\s*幅度✗\s*成交额[✗✓]\s*市值关口✗\s*硬事件✗', note or ''):   # v3.7.38 成交额格只记录不放行
        return '备注是 meme 四查全空,规范撤因是「缺诱因-未达线」(gates 闸:A闸 meme 行),不是「缺价格腿」——改 --rc 再撤'
    return None


def meme_rc_fix(rc, note):
    """11-04 复盘(13833 LIT):meme_rc 近 30 天拦 17 次、一次没修——拦下后唯一正确的动作就是换成「缺诱因-未达线」,
    交给工具做:四查全空却记「缺价格腿」时自动改码并打印一行,不再打回重跑。返回(改后 rc, 提示 or None)。"""
    if meme_rc(rc, note):
        return '缺诱因-未达线', '↻ 自动改码:备注是 meme 四查全空,撤因「缺价格腿」→「缺诱因-未达线」(gates 闸:A闸 meme 行;11-04 复盘交给工具)'
    return rc, None


SICHA_LINE = re.compile(r'四查[:：]\s*幅度[✗✓]\s*成交额[✗✓]\s*市值关口[✗✓]\s*硬事件[✗✓]')
SICHA_GUARD = {'缺价格腿', '缺诱因-未达线', '灌水-vanity指标', '灌水-悬念疑问'}   # 与 log-action.sh GUARD 同步


def _meme_24h(sym):
    """撤 meme 题四查①用:返回 (24h 涨跌%, 合约24h成交额亿美元 或 None, 来源) 或 None。币安永续→币安现货→OKX 永续。
    TOPIC_SICHA_X / TOPIC_SICHA_QV 注入(回归用例、离线)。"""
    if os.environ.get('TOPIC_SICHA_X') is not None:
        qv = os.environ.get('TOPIC_SICHA_QV')
        return float(os.environ['TOPIC_SICHA_X']), (float(qv) if qv else None), '注入'
    import pct
    s = sym.upper() + 'USDT'
    try:
        d = pct._curl(f'https://fapi.binance.com/fapi/v1/ticker/24hr?symbol={s}')
        if 'priceChangePercent' in d and pct.stale_min(d) is None:
            return float(d['priceChangePercent']), float(d['quoteVolume']) / 1e8, '币安永续'
        d = pct._curl(f'https://api.binance.com/api/v3/ticker/24hr?symbol={s}')
        if 'priceChangePercent' in d:
            return float(d['priceChangePercent']), None, '币安现货'
        d = pct._curl(f'https://www.okx.com/api/v5/market/ticker?instId={sym.upper()}-USDT-SWAP')
        r = (d.get('data') or [{}])[0]
        if r.get('last') and r.get('open24h') and float(r['open24h']) > 0:
            return (float(r['last']) / float(r['open24h']) - 1) * 100, None, 'OKX永续'
    except Exception:
        pass
    return None


STABLES = {'USDT','USDC','PYUSD','RLUSD','DAI','USDE','USDS','FDUSD','TUSD','USD1','USDG','FRAX','GHO','USDD','USDP'}


def sicha_auto(t, rc, note, reader=_meme_24h):
    """11-05 用户定「交给工具」:撤 meme 题四查行近 30 天拦 18 次、12 道补完照撤——前三格工具算,只有硬事件人判。
    返回 (动作, 内容):('skip',None) 不适用;('block',提示) 拦;('fill',四查行) 工具写好的四查行(四格全 ✗)。
    ①幅度:实测 24h ≥±70%(CRYPTO_LINE,11-06 由30%上调到50%,12-09 再调到60%,12-16 再调到70%) 记 ✓;②成交额、③市值关口按题面判(gates A闸 meme 行):题面没主张记 ✗,主张了才核;
    ②单独成立还须 24h ≥±15%。④硬事件:备注写「硬事件✗」才算人判过,写「硬事件✓」=该留。"""
    n = note or ''
    if rc not in SICHA_GUARD or SICHA_LINE.search(n) or re.search(r'重复|证伪|事实错误', n):
        return 'skip', None
    try:
        import lint, token_exist
        if not lint.meme_scope(t, token_exist.exists):
            return 'skip', None
    except Exception:
        return 'skip', None
    title = t.get('title') or ''
    kws = [k.strip() for k in re.split(r'[,，]', t.get('keywords') or '') if k.strip()]
    sym = next((k for k in kws if re.fullmatch(r'[A-Za-z0-9]{2,12}', k)), None) or (re.findall(r'\b[A-Z][A-Z0-9]{1,11}\b', title) or [None])[0]
    # retro1114:稳定币不是 meme,四查不适用(14042 RLUSD/PYUSD 撤题被拦两次、第二次被改码成缺诱因-未达线)
    if (sym or '').upper() in STABLES or any(k.upper() in STABLES for k in kws):
        return 'skip', None
    got = reader(sym) if sym else None
    if got is None:
        return 'block', (f'meme 四查①幅度取不到数({sym or "认不出代号"}:币安永续/现货、OKX 永续都没有)——人工实测后自己写四查行,'
                         f'格式须逐字:「四查: 幅度✗ 成交额✗ 市值关口✗ 硬事件✗」(✓/✗ 按实测填)')
    x, qv, src = got
    amp = abs(x) >= CRYPTO_LINE
    m = re.search(r'成交额?\s*([\d.]+)\s*亿', title)
    vol = bool(m and float(m.group(1)) > 2 and qv is not None and qv > 2) if ('成交' in title or '来源主张成交额' in n) else False
    if vol and not amp and abs(x) < VOL_EXEMPT_AMP:
        vol = False
    if re.search(r'市值[^，,]{0,8}(突破|站上|升破|涨破|首破)', title):
        return 'block', '题面主张了市值关口,四查③须人核「本轮首次突破」——人工写四查行'
    if amp:   # v3.7.38(11-21 用户批同步包):成交额格只记录、不放行——三格(幅度/市值关口/硬事件)任一 ✓ 才留
        return 'block', f'四查{"①幅度✓" if amp else ""}{"(②成交额✓只记录)" if vol else ""}({src} 24h {x:+.1f}%{f"、合约成交{qv:.1f}亿" if qv is not None else ""})——豁免成立,这道题该留,不撤'
    if '硬事件✓' in n:
        return 'block', '备注写了硬事件✓——有硬事件该留,不撤'
    if '硬事件✗' not in n:
        return 'block', (f'工具已算前三格:幅度✗({src} 24h {x:+.1f}%) 成交额✗(题面未主张或未达线) 市值关口✗(题面未主张);'
                         '硬事件只能人判——确认没有被盗/上大所/大机构合作/官方重大事件,在 --note 加「硬事件✗」重跑,工具自动写四查行')
    return 'fill', f'四查:幅度✗ 成交额{"✓" if vol else "✗"} 市值关口✗ 硬事件✗(工具算前三格:{src} 24h {x:+.1f}%,题面未主张成交额与市值关口;硬事件人判) '


def dup_target(rc, note, self_id, getter):
    """10-21 复盘(10000003190):以「重复-同标的」撤,备注引用的留存题 3186 却在同一轮先被我撤了——没有留存题就不叫重复。
    备注须写留存题 id;引用的 id 都查得到且都不在线(status≠0)→拦,提示换真因码。查不到的 id(超 7 天)不拦。"""
    if rc != '重复-同标的':
        return None
    if re.search(r'发布时效|内容时效|枚举无时效', note or ''):   # retro1120 14195:时效问题凑留存题 id 记成重复
        return ('备注说的是时效(发布时效/内容时效),撤因码用「过期-窗口题」(时间窗已过);「重复-同标的」只用于同一事件已有在线题承接'
                '——别为过留存题校验去引一条不同事件的题(retro1120 14195 引了 BTC 新低题 14183)')
    ids = [i for i in re.findall(r'(?<!\d)(1000000\d{4}|1\d{4})(?!\d)', note or '') if i != str(self_id)]
    if not ids:
        return '「重复-同标的」须在备注写明留存的那条题 id(重复的对象是谁)'
    seen = []
    for i in dict.fromkeys(ids):
        try:
            t = getter(int(i))
        except Exception:
            t = None
        if not t:
            return None
        if t.get('status') == 0:
            return None
        seen.append(i)
    return (f'备注引用的留存题 {",".join(seen)} 都已不在线——没有留存题就不是重复;按真因换码'
            f'(诱因对不上=归因-借源造因,诱因只是复述价格=归因-伪诱因,数字被推翻=事实错误-数字,未过线=缺诱因-未达线)')


def _ts(x):
    try:
        return time.mktime(time.strptime(str(x)[:19].replace('T', ' '), '%Y-%m-%d %H:%M:%S'))
    except (TypeError, ValueError):
        return None


def _utc_day(ts):
    return time.strftime('%Y-%m-%d', time.gmtime(ts))


# 12-05 用户定(周报 W49):美股题的「同一天」按同一美东交易日判。冬令时盘后 21:00–01:00 UTC 横跨 UTC 零点,
#   同一场 SNOW/CRM 盘后碎片 10000004185/4186 与 4187/4188 被判成两天、撤不掉(12-03 09:47 轮)。
US_NON_EQ = re.compile(r'原油|布油|美油|WTI|布伦特|黄金|白银|金价|银价|美债|收益率|美元指数|日元|欧元|英镑|汇率|非农|CPI|PCE|比特币|以太坊')

# fix1228b(12-28 用户定):宏观/央行缩写不是美股代码——「美联储会议纪要将于12月31日凌晨公布」关键词 FOMC 被当成 ticker 误拦。
#   只收没有同名美股的(ADP/PM/ET/AI 是真代码,不收);关键词里另有真代码时照拦。
MACRO_ABBR = {'FOMC', 'FED', 'CPI', 'PPI', 'PCE', 'GDP', 'PMI', 'ISM', 'NFP', 'ECB', 'BOJ', 'BOE', 'OPEC', 'IMF'}


def us_ticker_missing(domain, title, kws, note=''):
    """v3.7.53(12-06 用户批 W49 Q8):美股主体只写 ticker——「下游错标·名称撞」修 6 次又犯 4 次(英文名 Bloom/OpenAI 被打成同名代币、
    冷门中文译名德康医疗/英特格译错)。tradfi 题关键词里有美股 ticker、标题里却一个大写代码都没有 → 拦。
    亚股/港A/欧股、指数/板块/ETF、大宗宏观不管;确非美股主体在备注写「非美股主体:<理由>」。"""
    if (domain or '') != 'tradfi' or '非美股主体' in (note or ''):
        return None
    t = title or ''
    ks = [k.strip() for k in re.split(r'[,，]', kws or '') if k.strip()] if isinstance(kws, str) else list(kws or [])
    hay = t + ' ' + ' '.join(ks)
    if ASIA_KR_JP_TW.search(hay) or ASIA_HK_CN.search(hay) or EU.search(hay) or TF_INDEX.search(t) or TF_MACRO.search(t) or US_NON_EQ.search(t):
        return None
    tk = [k for k in ks if re.fullmatch(r'[A-Z]{1,5}', k) and k not in MACRO_ABBR]
    if not tk or re.search(r'(?<![A-Za-z])[A-Z]{1,5}(?![A-Za-z])', t):
        return None
    if 'MRNA' in tk and 'Moderna' in t:   # 12-30:代码 MRNA 会被英文译成 mRNA,主体改写公司名
        return None
    return (f'美股主体只写 ticker(Q8):关键词有 {"/".join(tk)},标题里却没有代码——主体改写成 {tk[0]};'
            f'诱因里的第三方用通行中文名或描述。确非美股主体在 --note 写「非美股主体:<理由>」')


_MKT = (('KR', re.compile(r'KOSPI|KOSDAQ|\.KS\b|\.KQ\b|韩股|韩国|三星|海力士')), ('JP', re.compile(r'日经|\.T\b|东证|日股|日本')),
        ('TW', re.compile(r'台股|台积电|\.TW\b|台湾')), ('AU', re.compile(r'\.AX\b|澳股|澳交所')),
        ('HK', re.compile(r'恒生|恒指|港股|\.HK\b')), ('CN', re.compile(r'A股|沪指|深成|\.SS\b|\.SZ\b|\.SH\b')))


def _mkt(t):
    """12-19 周报 W51:纯行情并题按市场分——美股/韩/日/台/澳/港/A股/欧股各算各的;判不出的归 other。"""
    if _is_us_equity(t):
        return 'US'
    hay = f"{(t or {}).get('title') or ''} {(t or {}).get('keywords') or ''}"
    for k, rx in _MKT:
        if rx.search(hay):
            return k
    return 'EU' if EU.search(hay) else 'other'


def _is_us_equity(t):
    title = (t or {}).get('title') or ''
    hay = f"{title} {(t or {}).get('keywords') or ''}"
    if (t or {}).get('domain') != 'tradfi' or ASIA_KR_JP_TW.search(hay) or ASIA_HK_CN.search(hay) or EU.search(hay) or US_NON_EQ.search(title):
        return False
    return bool(re.search(r'(?<![A-Za-z])[A-Z]{1,5}(?![A-Za-z])|美股|标普|纳指|道指|罗素|费城半导体', title))


def _us_day(ts):
    """建题时刻归属的美东交易日:美东时间减 4 小时取日期——美东 20:00–次日 04:00(北京约 09:00–17:00)建的题
    讲的多是刚收的盘/盘后,算前一交易日;04:00 起盘前算当日。周六周日归周五(节假日不另判)。"""
    import datetime as _dt
    try:
        from zoneinfo import ZoneInfo
        d = (_dt.datetime.fromtimestamp(ts, ZoneInfo('America/New_York')) - _dt.timedelta(hours=4)).date()
    except Exception:
        d = (_dt.datetime.utcfromtimestamp(ts) - _dt.timedelta(hours=9)).date()
    while d.weekday() >= 5:
        d -= _dt.timedelta(days=1)
    return d.isoformat()


def cross_day_dup(rc, note, t, getter, gap_h=16):
    """10-21／10-22 复盘(13357 AGT、13358 ARIA 两天被 Evose 以「重复-同标的」撤了两次):备注引用的留存题 13427/13426 是隔天的新一段行情、
    方向相同。过期题处置表:与同一天的题重复才撤;跨交易日同标的、方向一致的两条并存,方向相反撤老题。dup_target 只查留存题在不在线,管不到这种。
    「同一天」按两题建题时刻的 UTC+0 日期是否相同判(11-28 周报 Q23 用户定;原「相隔<16小时」近似作废,gap_h 参数保留只为兼容调用)。
    美股盘前(北京 17:00 起=UTC 09:00)、盘中、收盘(UTC 21:00)、盘后在同一个 UTC 日内。备注引用的在线留存题里只要有一条与本题同一天、或方向不同／看不出方向就不拦;
    全部是隔天且同向才拦。查不到的 id 不拦(同 dup_target),不在线的交给 dup_target。"""
    if rc != '重复-同标的' or not t:
        return None
    # 12-02:11-12 承接规则(窗口短 A/B 档系统题→自建 24h 题承接、原题撤 重复-同标的)与本闸冲突——承接题必然建得更晚,
    #   跨过 UTC 零点就被当成「隔天另一段行情」拦下(12-02 09:40 轮 10 条承接撤题全拦)。承接是同一事件换新题接着讲,
    #   不是两段行情:备注写「承接」且被引用的留存题晚于本题建,就不按跨日拦。
    承接 = '承接' in (note or '')
    me, t0 = _dir(t.get('title')), _ts(t.get('created_at'))
    if not me or t0 is None:
        return None
    ids = [i for i in re.findall(r'(?<!\d)(1000000\d{4}|1\d{4})(?!\d)', note or '') if i != str(t.get('id'))]
    hits = []
    for i in dict.fromkeys(ids):
        try:
            o = getter(int(i))
        except Exception:
            o = None
        if not o:
            return None
        if o.get('status') != 0:
            continue
        t1 = _ts(o.get('created_at'))
        # 11-28 周报 Q23(用户定):「同一天」按建题时刻的 UTC+0 日期判,取代原「相隔<16小时」近似
        #   (17:30 建盘前题与次日 09:40 定稿相隔 16h10m 被判跨日;10000004075 撤不掉即此)。
        day, lab = (_us_day, '美东交易日') if _is_us_equity(t) else (_utc_day, 'UTC')
        if t1 is None or day(t1) == day(t0) or _dir(o.get('title')) != me:
            return None
        if 承接 and t1 > t0:
            return None
        hits.append(f'{i}({lab} {day(t1)} vs {day(t0)})')
    if not hits:
        return None
    return (f'备注引用的留存题 {"、".join(hits)} 与本题不是同一天(美股按美东交易日、其余按 UTC+0 日期,Q23/12-05)、方向相同——过期题处置表:跨日同标的、方向一致的两条并存,不算重复'
            f'(10-21／10-22 13357、13358 两次误撤)。本题确有错就按真因换码(事实错误-数字/反转错向/归因-借源造因),否则留着')


def _dir(title):
    up, dn = bool(re.search(r'涨|走高|飙', title or '')), bool(re.search(r'跌|走低|下挫', title or ''))
    return 1 if up and not dn else (-1 if dn and not up else 0)


# 10-26 复盘(时效口径第 4 次):建 3264「WTI盘中跌」后漏撤过期反向题 3262「布油收涨」——两题关键词不重合
#   (WTI vs Brent),按字母关键词比对认不出是同一品种。品种族:同族任一词出现在标题/关键词即算同标的。
FAMILY = [('wti', 'brent', 'cl=f', '布油', '原油', '油价', '美油'), ('xau', 'xaut', 'paxg', 'gold', '黄金', '金价')]


def _kw(x):
    return {k.strip().lower() for k in re.split(r'[,，]', x.get('keywords') or '') if re.search(r'[A-Za-z]', k) and not re.search(r'[\u4e00-\u9fff]', k)}


# 11-12 用户令修:建 10000003767「台股收跌2.6%」没提示撤 10000003739「台股加权指数收涨3.6%」——两题关键词全是中文
#   (台股/台湾加权指数),_kw 只认含字母的词,FAMILY 又没有指数族。指数族单一定义在 coverage.IDX(对账线同一张表),
#   这里只去掉常作个股前缀的泛词(「剑桥科技港股收涨」「XX日股跌」会被误当成恒指/日经)。
IDX_BROAD = {'港股', '日股', '韩股'}
_IDX_FAM = None


def _idx_family():
    global _IDX_FAM
    if _IDX_FAM is None:
        try:
            import importlib.util as _u
            _s = _u.spec_from_file_location('_cov', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'coverage.py'))
            _c = _u.module_from_spec(_s); _s.loader.exec_module(_c)
            _IDX_FAM = [tuple({k.lower().lstrip('^')} | {w.lower() for w in ws if w not in IDX_BROAD}) for k, (_, ws) in _c.IDX.items()]
        except Exception:
            _IDX_FAM = []
    return _IDX_FAM


def _fam(x):
    s = ((x.get('title') or '') + ',' + (x.get('keywords') or '')).lower()
    toks = set(re.findall(r'[a-z][a-z0-9=]*', s))
    return {i for i, g in enumerate(FAMILY + _idx_family())
            if any((w in toks) if re.fullmatch(r'[a-z][a-z0-9=]*', w) else (w in s) for w in g)}


def _same_asset(t, o):
    return bool(_kw(t) & _kw(o) or _fam(t) & _fam(o))


def _live(x, now_ms=None):
    """11-14 用户定(Q18):前台按日期分组,题只出现在有效期内的那几天(11-14 实测 trendingTopicList)。
    已过期的老题不会和新题同列,撤它只会删掉那天正确的历史——反向检查只看仍在有效期内的题。没有 closed_ts 的按在期算。"""
    c = x.get('closed_ts')
    if not c:
        return True
    try:
        return int(c) > (now_ms if now_ms is not None else time.time() * 1000)
    except (TypeError, ValueError):
        return True


def opposite_after_create(t, topics, now_ms=None):
    """建题后列出同标的/同品种族、方向相反、仍在有效期内的在线题(过期题处置表:新建反向题须撤方向相反的老题;
    11-14 Q18 收窄:已过期的反向老题不撤)。只提示不拦——撤哪条要人判。"""
    d = _dir(t.get('title'))
    if not d:
        return []
    return [o for o in topics or [] if str(o.get('id')) != str(t.get('id')) and o.get('status') == 0
            and _live(o, now_ms) and _same_asset(t, o) and _dir(o.get('title')) == -d]


# 12-28 Q37(用户会话内定「删掉」):恢复话题时的 opposite_live 检查已删(11 月中旬起恢复 14 次、0 拦截);建题后的反向老题提示 opposite_after_create 保留


# 12-21 Q32(零拦截满30天+影子期14天0命中,到期按默认「删除」):price_only 检查已删




# 12-22 Q34:close_too_early 零拦截满 30 天+影子 14 天仅 1 次误报(12-07 台股定稿重试),到期按默认删除(连同只供它用的 CLOSE_MKT 表);亚股延迟价仍由 close_quote_stale 管


# retro1202(用户 12-02 当面批):10000004165 沐曦 15:02 读长桥,报价时间戳其实是 14:47(A股行情延迟约15分钟),
#   被当成收盘价写进「收涨」,复审员挑战后才改。close_too_early 只看写题时刻,写题时刻已过收盘就放行,拦不住「收盘后读到的延迟盘中价」。
#   这里看报价自己的时间戳:亚洲四市收盘后 90 分钟内写「收涨/收跌/收于」,备注须写「时间戳 HH:MM」(交易所当地时间),
#   且每个时间戳都不早于收盘时刻;90 分钟后延迟价早已刷新,不再要求。例外同 close_too_early:备注写「非当日收盘」。
CLOSE_QUOTE_MKT = [  # (识别正则, 当地收盘时:分, 当地相对 UTC 小时)
    (re.compile(r'沪深|创业板|A股|上证|深证|\.SH|\.SZ|000300|399006'), (15, 0), 8),
    (re.compile(r'恒指|恒生|港股|\.HK|HSI'), (16, 0), 8),
    (re.compile(r'日经|东证|\.T\b|N225|铠侠|285A'), (15, 30), 9),
    (re.compile(r'KOSPI|\.KS|KS11|韩股'), (15, 30), 9),
]
QUOTE_TS = re.compile(r'(?:时间戳|报价时间|报价时刻)\s*[:：]?\s*(\d{1,2})[:：](\d{2})')


def close_quote_stale(title, note, kws, now=None):
    """亚洲四市「收涨/收跌/收于」:收盘后 90 分钟内,备注必须带报价时间戳且不早于收盘;否则拦。返回拦截说明或 None。"""
    import datetime as _dt
    note = note or ''
    if '非当日收盘' in note or not re.search(r'收涨|收跌|收于', title or ''):
        return None
    if now is None and os.environ.get('CONSOLE_FAKE'):
        return None
    now = now or time.time()
    u = _dt.datetime.utcfromtimestamp(now)
    if u.weekday() >= 5:
        return None
    hay = (title or '') + ' ' + ' '.join(kws or [])
    for rx, (h, m), off in CLOSE_QUOTE_MKT:
        if not rx.search(hay):
            continue
        local = u + _dt.timedelta(hours=off)
        mins = (local.hour * 60 + local.minute) - (h * 60 + m)
        if not (0 <= mins <= 90):
            return None
        ts = [(int(a), int(b)) for a, b in QUOTE_TS.findall(note)]
        if not ts:
            return (f'收盘后 {mins} 分钟内写「收涨/收跌」:备注须写报价「时间戳 HH:MM」(交易所当地时间)——长桥A股行情延迟约15分钟,'
                    f'收盘后读到的可能还是盘中价(retro1202 沐曦 15:02 读到 14:47 价);确是前一交易日收盘在备注写「非当日收盘」')
        stale = [f'{a:02d}:{b:02d}' for a, b in ts if (a, b) < (h, m)]
        if stale:
            return (f'报价时间戳 {"/".join(stale)} 早于收盘 {h:02d}:{m:02d}——是延迟的盘中价,不能写「收涨/收跌」:'
                    f'等时间戳到收盘后再写,或用「盘中」前缀')
        return None
    return None


# 11-07 周报通读:单字「指」把「业绩指引/指控/指出」也当成指数词放行,5% 门槛形同虚设——只认完整指数名
# 11-12 复盘:5% 门槛是给单名个股定的;大宗/宏观资产(金价、原油、美元、美债)两次被它拦、都靠「低于5%仍建」放行(10000003523、10000003781),改为不进此闸
TF_MACRO = re.compile(r'金价|黄金|白银|银价|原油|布油|美油|油价|WTI|天然气|铜价|美元指数|美债|收益率|汇率|GC=F|CL=F|BZ=F|SI=F|XAU|英镑|欧元|日元|韩元|人民币|瑞郎|澳元|加元|美元兑')   # 12-19 W51:外汇币种名(英镑题曾被误中)
TF_INDEX = re.compile(r'指数|成指|台指|国指|科指|ETF|KOSPI|日经|标普|纳指|道指|恒指|恒生|沪深|上证|深证|创业板|科创|费半|SPY|QQQ|SOXX|DIA|股集体|板块|概念|类股|股齐涨|股齐跌|余股')   # 12-19 W51:「机器人概念十余股涨停」曾被误中


ASIA_SFX = re.compile(r'\.(T|KS|KQ|HK|TW|SS|SZ)$', re.I)
EARN_WORD = re.compile(r'财报|业绩|利润|营收|指引|季度|季报')


def asia_earn_time(domain, title, note, kws):
    """11-05 复盘(10000003559 索尼):路透「二季度利润增45%」15:37 JST 发布、东证 15:30 已收盘,7.1% 是公告前的涨幅,
    配成「利润增45%…收涨7.1%」属伪因果。亚洲公司财报多在收盘后发布——亚洲代码 + 标题写业绩类诱因 + 收涨/收跌,
    备注须写「公告时间:」(当地时间,早于或晚于收盘);写了「晚于收盘」的不能配当日收盘涨跌。"""
    if (domain or '') != 'tradfi' or not any(ASIA_SFX.search(k or '') for k in kws or []):
        return None
    t, n = title or '', note or ''
    if not (EARN_WORD.search(t) and re.search(r'收涨|收跌', t)):
        return None
    if '公告时间' not in n:
        return '亚洲公司业绩题配当日收盘涨跌:备注须写「公告时间:HH:MM 当地,早于/晚于收盘」(11-05 索尼 15:37 公告、7.1% 发生在公告前)'
    if re.search(r'公告时间[:：][^;；]*晚于收盘', n):
        return '公告晚于收盘,当日收盘涨跌不是对它的反应——等次日开盘或 ADR 实测再建'
    return None


def _megacap():
    """11-09 用户定:市值前10超大盘股有诱因门槛 3%。名单在 megacap.json(MEGACAP_JSON 可注入);读不到返回空=全按 5%。"""
    import json as _j
    try:
        d = _j.load(open(os.environ.get('MEGACAP_JSON') or os.path.join(D, 'megacap.json'), encoding='utf-8'))
    except Exception:
        return {}, 5.0, None
    return d.get('names') or {}, float(d.get('floor_pct') or 3), d.get('as_of')


def megacap_hit(title, kws=None):
    """标题或关键词里出现名单内 ticker(整词)或别名 → 返回 ticker,否则 None。"""
    names, _, _ = _megacap()
    ks = [k.strip() for k in re.split(r'[,，]', kws or '') if k.strip()] if isinstance(kws, str) else list(kws or [])
    hay = (title or '') + ' ' + ' '.join(ks)
    for tk, al in names.items():
        if any(k.upper() == tk for k in ks) or re.search(r'(?<![A-Za-z])' + re.escape(tk) + r'(?![A-Za-z])', title or ''):
            return tk
        if any(x and x in hay for x in al):
            return tk
    return None


def _bigcap():
    """12-09 用户定 B:知名大公司(市值≥2000亿美元、不含前10)有诱因门槛 5%,其余单名 8%。名单在 bigcap.json(BIGCAP_JSON 可注入);
    读不到返回空名单、其余线回落 5%(=改前口径,宁松勿误杀)。"""
    import json as _j
    try:
        d = _j.load(open(os.environ.get('BIGCAP_JSON') or os.path.join(D, 'bigcap.json'), encoding='utf-8'))
    except Exception:
        return {}, 5.0, 5.0, None
    return d.get('names') or {}, float(d.get('floor_pct') or 5), float(os.environ.get('TS_TRADFI_OTHER') or d.get('other_pct') or 8), d.get('as_of')   # TS_TRADFI_OTHER:回归旧夹具按 5% 写


BIG_ALIAS_FP = ('新思科技', '腾讯音乐', '丰田通商', '丰田合成', 'Intelligen', 'Micronet')


def bigcap_hit(title, kws=None):
    """同 megacap_hit;但 1–2 个字母的 ticker(V/MA/KO/GE/PM/MS/GS/TM)只认关键词整词,不在标题里找(「V字反弹」会误中)。"""
    names, _, _, _ = _bigcap()
    ks = [k.strip() for k in re.split(r'[,，]', kws or '') if k.strip()] if isinstance(kws, str) else list(kws or [])
    hay = (title or '') + ' ' + ' '.join(ks)
    for fp in BIG_ALIAS_FP:   # 简称是别家公司名的一部分(新思科技⊃思科),先抹掉再匹配
        hay = hay.replace(fp, '□')
    for tk, al in names.items():
        if any(k.upper() == tk.upper() for k in ks):
            return tk
        if len(tk) >= 3 and re.search(r'(?<![A-Za-z0-9.])' + re.escape(tk) + r'(?![A-Za-z])', title or ''):
            return tk
        if any(x and x in hay for x in al):
            return tk
    return None


MACRO_DATA = re.compile(r'CPI|PCE|PPI|非农|GDP|零售销售|失业率|初请|ISM|PMI')
MACRO_EXP_WORD = re.compile(r'超预期|高于预期|低于预期|不及预期|好于预期|逊于预期|弱于预期|强于预期')
MACRO_EXP_SRC = re.compile(r'预期已核[:：]\s*\S+')


def macro_expect(title, note):
    """retro1210(10000004333:标题写「核心CPI同比2.9%超预期」,实际金十原文「符合市场预期」(预期2.90%);错源=news-alert 突发库摘要):
    宏观数据题标题写「超/低于/不及预期」→ 备注须写「预期已核:<一手源> 实际X/预期Y」(金十等发布即时快讯的实际值与预期值),二手摘要不算。"""
    title = title or ''
    if not (MACRO_DATA.search(title) and MACRO_EXP_WORD.search(title)):
        return None
    if MACRO_EXP_SRC.search(note or ''):
        return None
    return ('宏观数据题标题写了「超/低于预期」:先拿一手发布快讯(金十 search_flash「<指标>」)核实际值与预期值,'
            '备注写「预期已核:<源> 实际X/预期Y」;符合预期就别写超预期(retro1210 CPI 2.9%=预期2.90% 被写成超预期)')


MACRO_MKT = re.compile(r'收益率|美债|美元|金价|黄金|白银|银价|油价|原油|美股|纳指|标普|道指|加息概率|降息概率|BTC|比特币')
MACRO_REACT_SRC = re.compile(r'反应已核[:：]\s*\S+')


def macro_reaction(title, note):
    """retro1223(10000004477:标题「核心PCE同比3.4%创三年新高，美债收益率报5.03%」,源写「PCE公布后美债收益率持稳」;
    复审员判并列暗示因果成立)。宏观数据题后半句挂市场读数,读者会读成「数据公布→市场这样反应」;
    pair_causal 只看「涨/跌」,「报X/升至X」的水平值漏网。备注须写「反应已核:<源> 公布前A→公布后B」,
    没反应就写持平/几无变化。"""
    title = title or ''
    if not MACRO_DATA.search(title):
        return None
    parts = re.split(r'[，,]', title, maxsplit=1)
    if len(parts) < 2 or not MACRO_MKT.search(parts[1]):
        return None
    if MACRO_REACT_SRC.search(note or ''):
        return None
    return ('宏观数据题后半句挂了市场读数(会被读成数据公布后的反应):先查公布前后读数与媒体原句,'
            '备注写「反应已核:<源> 公布前A→公布后B」;源说持稳就写持平(retro1223 PCE+美债收益率报5.03%)')


AUTH_FLOOR = 3.0
# 12-19 周报 W51:原式要求类别词后紧跟 +/,,gates 正文写的「监管正式裁决(FDA…)+…」从没匹配上(10000004446)——
#   类别词允许带「正式」、后面可先接括号说明,再接 +/,/ 与一手源
AUTH_RE = re.compile(r'权威事件[:：]\s*(?:监管)?(?:正式)?(指数纳入|指数剔除|指数调整|并购|收购|监管裁决|裁决|FDA|法院判决|反垄断|CEO任免|CEO\s*任免)'
                     r'\s*(?:[(（][^)）]{0,40}[)）])?\s*[+＋,，/]\s*\S{2,}')


def tradfi_floor(domain, title, note, kws=None):
    """11-02 用户定(W43/W44 盲审分歧):tradfi 单名有实在直接诱因时幅度门槛 5%,<5% 视同无诱因。
    11-09 用户定(NVDA 黄仁勋调查夜盘 -3.2% 被 5% 线拦、用户点名「建」后改规则):市值前10超大盘股(megacap.json)门槛 3%。
    只看标题里「涨/跌X%」;没有百分数(宏观题报X)、含指数/ETF/板块词的不拦;例外在备注写「低于5%仍建:<理由>」。"""
    if (domain or '') != 'tradfi' or '低于5%仍建' in (note or '') or TF_INDEX.search(title or '') or TF_MACRO.search(title or ''):
        return None
    xs = [float(x) for x in re.findall(r'(?:涨|跌)(\d+(?:\.\d+)?)%', title or '')]
    mc = megacap_hit(title, kws)
    _, mfloor, as_of = _megacap()
    # 12-09 用户定 B(新思科技 Q4 财报盘前涨5.9% 上榜,「公司不知名、涨幅也不大」):市值前10 3% / 知名大公司(bigcap.json,≥2000亿美元)5% / 其余 8%
    bc = None if mc else bigcap_hit(title, kws)
    _, bfloor, ofloor, b_as_of = _bigcap()
    floor = mfloor if mc else (bfloor if bc else ofloor)
    # 周报 W50(12-12 用户「照草案改」):诱因是官方公告类权威事件(指数纳入/剔除、并购签约或公司确认、监管正式裁决、CEO 任免)
    #   不分市值档统一 3%;备注须写「权威事件:<类别>+<一手源>」。传闻/据报/知情人士不算,仍走三档。由来:W49 盲审 RKT 纳入标普 +3.4% 你留生产撤
    auth = AUTH_RE.search(note or '')
    if auth:
        floor = min(floor, AUTH_FLOOR)
    if bc and b_as_of:
        try:
            if (_dt.date.today() - _dt.date.fromisoformat(b_as_of)).days > 14:
                print(f'⚠️ bigcap.json 名单是 {b_as_of} 的,周报时按实测市值刷新')
        except Exception:
            pass
    if mc and as_of:
        try:
            age = (_dt.date.today() - _dt.date.fromisoformat(as_of)).days
            if age > 14:
                print(f'⚠️ megacap.json 名单是 {as_of} 的({age} 天前),周报时按实测市值刷新')
        except Exception:
            pass
    if not xs or max(xs) >= floor:
        return None
    who = (f'权威事件({auth.group(1)})门槛 {floor:g}%(12-12 用户定)' if auth else
           f'超大盘股 {mc} 门槛 {floor:g}%(11-09 用户定)' if mc else
           f'知名大公司 {bc}(bigcap.json,市值≥2000亿美元)门槛 {floor:g}%' if bc else
           f'非知名大公司门槛 {floor:g}%(12-09 用户定:市值前10 3%/≥2000亿美元 5%/其余 {ofloor:g}%;名单漏了的大公司先查市值再补 bigcap.json)')
    return (f'tradfi 单名涨跌 {max(xs)}% < {floor:g}%({who},不足视同无诱因)——'
            f'改落 log-action.sh note - 留档 "弃建|<标的>|<{floor:g}%…";诱因是官方公告类权威事件(指数纳入/剔除、并购、监管裁决、CEO 任免)--note 写「权威事件:<类别>+<一手源>」按 3% 判;确需其它例外写「低于5%仍建:<理由>」(标记词沿用旧名,对三档都生效)')


MEGA_SRC = re.compile(r'诱因已查[:：]\s*[^,，、/;；\s]+\s*[,，、/]\s*[^,，、/;；\s]+')


def default_cull_hard_event(rc, t, note):
    """12-15 样本外复核(用户定「加检查」):14651「STRN登陆OKX、Bithumb现货」——上主流大所是 gates A闸列明的硬事件,
    不要求价格腿可直接留,无人值守轮却因拿不准走了默认撤。拿不准(rc=跳过-待人裁 或备注「无人默认撤」)且标题命中
    lint.hard_event → 拦;确认不算硬事件(如无可交易标的、小平台)须在备注写「非硬事件:<理由>」再撤。"""
    if rc != '跳过-待人裁' and '无人默认撤' not in (note or ''):
        return None
    if re.search(r'非硬事件[:：]\s*\S', note or ''):
        return None
    import lint
    m = lint.hard_event(t.get('title') or '')
    if not m:
        return None
    return (f'标题命中硬事件「{m}」(gates A闸:上主流大所/被盗/官方重大事件/监管动作等,不要求价格腿可直接留;14651 STRN 上 OKX 被默认撤)——'
            f'拿不准不能走默认撤:该留就别撤;确认不算硬事件,在 --note 写「非硬事件:<理由>」重跑')


def megacap_cull(rc, t, note):
    """周报 W49(SPCX 10000004257 等两次按 10% 线撤、把 3% 读成「知情人士」的附带条件,撤前没查诱因):
    超大盘股有诱因门槛 3%——名单内、标题涨跌 ≥3% 的题以「缺诱因-未达线」撤,备注须写「诱因已查:<源1>,<源2>」(查过两个源都没有诱因)。"""
    if rc != '缺诱因-未达线' or (t.get('domain') or '') != 'tradfi' or MEGA_SRC.search(note or ''):
        return None
    title = t.get('title') or ''
    if TF_INDEX.search(title) or TF_MACRO.search(title):
        return None
    mc = megacap_hit(title)   # retro1228:只认标题里点名的超大盘股——只在关键词里的(4498 关键词有 NVDA,标题数字是美光的)不套 3% 线
    xs = [float(x) for x in re.findall(r'(?:涨|跌)(\d+(?:\.\d+)?)%', title)]
    _, mfloor, _ = _megacap()
    if not mc or not xs or max(xs) < mfloor:
        return None
    return (f'超大盘股 {mc} 涨跌 {max(xs):g}% ≥ {mfloor:g}%:有实在诱因就该留(门槛 3%,不是 10%;SPCX 10000004257 误撤)——'
            f'以「缺诱因-未达线」撤须先查两个源确认没有诱因,备注写「诱因已查:<源1>,<源2>」')


def cull_title_drift(t, note, b0_path=None):
    """周报 W49(10000004233、10000004262:系统在撤前刷新了标题,撤因码却按 B0 里的旧标题写):
    本轮 B0 快照里的标题与看板现标题不同 → 拦,回显新旧标题,按现标题重判后在备注写「按现标题判:<一句>」。"""
    if '按现标题判' in (note or ''):
        return None
    try:
        tops = json.load(open(b0_path or os.path.join(D, 'b0-latest.json'), encoding='utf-8')).get('topics', [])
    except Exception:
        return None
    seen = next((x.get('title') for x in tops if str(x.get('id')) == str(t.get('id'))), None)
    cur = t.get('title') or ''
    if not seen or not cur or seen == cur:
        return None
    # 12-19 周报 W51:本周 8 次拦截里 7 次只是数字刷新(7.8%→7.9%),标的/诱因没变——抹掉数字再比,只拦真改写
    _nd = lambda x: re.sub(r'[0-9.]+', '#', x)
    if _nd(seen) == _nd(cur):
        return None
    return (f'撤前标题已被系统改写:B0 里「{seen}」→ 现在「{cur}」——撤因码按现标题重判(10000004233/4262 按旧标题贴码),'
            f'确认后在 --note 写「按现标题判:<一句>」')


SECTOR_WORD = re.compile(r'股|板块|概念|指数|指|类股|集体|普涨|普跌|ETF|费半|纳指|标普|道指|恒指|日经|KOSPI|台股|期货')
PRICE_CLAUSE = re.compile(r'(?:涨|跌|破|站上|升至|报)[^，]{0,4}\d')


def sector_lead(rc, title):
    """11-03 复盘(3450「民主党胜选概率走高，太阳能股…」):板块聚合题不写因果,首句只能是板块播报或价格陈述。
    首句(第一个「，」前)既无板块/指数词、也不是带数字的价格句 → 等于把一件事件放在板块前当诱因,改走 有诱因-* 并在备注给出把两者连起来的源。"""
    if rc != '板块聚合':
        return None
    first = (title or '').split('，')[0]
    if SECTOR_WORD.search(first) or PRICE_CLAUSE.search(first):
        return None
    return (f'板块聚合题首句「{first}」不是板块播报也不是价格句——前置事件句等于写了诱因(11-03 3450 选举概率+太阳能股);'
            f'删掉首句只留板块播报,或改 rc 有诱因-多源 并在备注写出直接把两者连起来的源')


CRYPTO_LINE = float(os.environ.get('TS_CRYPTO_LINE', '70'))   # 12-16 用户定 60%→70%;11-06 用户定:crypto 纯行情(rc 纯行情-A定则)与 meme 豁免①幅度线 30%→50%;12-09 用户定 50%→60%;与 lint.CRYPTO_LINE 同值


INTRA_EXT = re.compile(r'(?:一度|曾)(?:大)?(?:涨|跌)(?:超|逾|近)?\d+(?:\.\d+)?%')
INTRA_EXT_NOTE = re.compile(r'盘中高|盘中低|日内高|日内低|最高|最低|高点|低点|high24h|low24h|\bhigh\b|\blow\b', re.I)


def intraday_extreme(title, note):
    """retro1120:3916 标题写「Anthropic首日收涨17%，盘中曾涨34%」,34% 其实是开盘价 111.5/83(ET『shares opening at 111.50』),
    盘中最高是 115.1(+38.7%),复审员挑出。「一度/曾涨跌X%」说的是盘中极值,备注须写明所用的盘中高/低价;
    用的是开盘价就写「高开/低开X%」。"""
    if not INTRA_EXT.search(title or ''):
        return None
    if INTRA_EXT_NOTE.search(note or ''):
        return None
    return ('标题写「一度/曾涨跌X%」=盘中极值,备注没写所用的盘中高/低价——在备注写「盘中高 <价>」或「盘中低 <价>」(长桥 quote 的 high/low、'
            '币安 high24h/low24h);若数字其实是开盘价,改写「高开/低开X%」(retro1120 3916 把开盘涨幅写成盘中曾涨)')


def pure_major_merge(domain, rc, title, kws='', note='', now=None, b0_path=None, act_path=None):
    """12-25 用户定(看板 #4「BTC 24小时涨6.3%」#5「ZEC 24小时涨11%」并排):「这种情况,能不能考虑合并,比如圣诞行情BTC和ZEC涨这种」。
    主流币(BTC/ETH,或走热点主流币线的——标题幅度没到山寨纯行情线)的纯行情题,近 8 小时内已有同方向的主流币纯行情题在线 → 拦,
    并进那道(超 8 小时的改不动,不拦)。用户同日补充:「没有具体归因,纯行情的,考虑合并;有具体归因,就归因优先」——rc 不是纯行情的不拦。山寨币过 70% 线的单独成题,不在此列。确需分开 --note 写「单独成题:<理由>」。"""
    if (domain or '') != 'crypto' or rc != '纯行情-A定则' or re.search(r'单独成题[:：]\s*\S', note or ''):
        return None
    import lint as _lt

    def main_coin(t, k):
        if _lt.major_line(t, k):
            return True
        xs = [float(x) for x in re.findall(r'(?:涨|跌)(\d+(?:\.\d+)?)%', t or '')]
        return bool(xs) and max(xs) < CRYPTO_LINE
    ks = kws if isinstance(kws, str) else ','.join(kws or [])
    me = _dir(title or '')
    if not me or not main_coin(title, ks):
        return None
    now = now if now is not None else time.time()
    rcs, culled = {}, set()
    try:
        for ln in open(act_path or os.environ.get('ACTIONS') or os.path.join(D, 'actions.tsv'), encoding='utf-8'):
            f = ln.rstrip('\n').split('\t')
            if len(f) < 4:
                continue
            if f[1] == 'create':
                rcs[f[2]] = (f[3], f[5].split('→', 1)[-1] if len(f) > 5 else '', f[0])
            elif f[1] in ('cull', 'cull-batch'):
                culled.add(f[2])
            elif f[1] == 'restore':
                culled.discard(f[2])
            elif f[1] == 'update' and f[2] in rcs and len(f) > 5 and '→' in f[5]:
                rcs[f[2]] = (rcs[f[2]][0], f[5].split('→', 1)[-1], rcs[f[2]][2])
    except OSError:
        return None
    # 同一轮里刚建的题还不在 b0-latest.json——直接按台账认,不读 B0;看板上被别人撤掉的由 B0 状态排除
    gone = set()
    try:
        tops = json.load(open(b0_path or os.environ.get('B0JSON') or os.path.join(D, 'b0-latest.json'), encoding='utf-8'))
        gone = {str(o.get('id')) for o in (tops.get('topics', []) if isinstance(tops, dict) else tops) if o.get('status') == 3}
    except Exception:
        pass
    hits = []
    for tid, (r, ot, ts) in rcs.items():
        if r != '纯行情-A定则' or tid in culled or tid in gone or not re.fullmatch(r'\d+', tid) or not ts.isdigit():
            continue
        if not 0 <= now * 1000 - int(ts) <= 8 * 3600 * 1000 or not re.search(r'24小时', ot):
            continue
        if _dir(ot) != me or not main_coin(ot, ''):
            continue
        hits.append(f'{tid}「{ot}」')
    if not hits:
        return None
    return (f'近 8 小时已有同向的主流币纯行情题:{"、".join(hits[-2:])}——12-25 用户定:主流币普涨普跌、没有具体原因的合成一道,不各挂一条;有具体原因的归因优先。先查本币有没有自己的原因:有 → 写进标题、换有诱因的 rc 单独建;没有 → '
            f'改那道题:「[行情名：]BTC 24小时涨X%、ZEC涨Y%」(至多两个数字,数字都用现读;行情名如「圣诞行情」须有媒体这么写、只作时段标签),关键词补本币;'
            f'确需分开 --note 写「单独成题:<理由>」')


def crypto_vol_desc(rc, domain, title, desc):
    """11-21 用户定 C:crypto 纯行情「24小时涨跌X%」题,标题带「币安合约成交X亿美元」,并用 --desc 补市值与背景
    (desc 实测前台详情页标题下显示、英文自动翻译;改题接口不收 desc,只写建题时的数字)。BTC/ETH 关口新低题不在此列。"""
    if rc != '纯行情-A定则' or (domain or '') != 'crypto' or not re.search(r'24小时(?:涨|跌)\d', title or ''):
        return None
    miss = []
    if '成交' not in (title or '') and len(re.findall(r'(?:涨|跌)\d+(?:\.\d+)?%', title or '')) < 2:   # 12-25 并题写不下成交额,放 desc
        miss.append('标题带「币安合约成交X亿美元」(pct.py bn 末尾给的数)')
    if not (desc or '').strip():
        miss.append('--desc 写一段:现价、24h 涨跌、币安合约成交额、CoinGecko 市值、同期大盘背景(只写此刻数字,开头写「发布时数据:」)')
    return ('crypto 纯行情题(11-21 用户定 C):' + ';'.join(miss)) if miss else None


DESC_INTERNAL = re.compile(r'建题|撤题|台账|判据|过线|权重档|纯行情-A定则|runTS|run_ts')


def desc_wording(desc):
    """retro1122:desc 是读者在详情页看到的正文。14233/14234 写了「建题时数据」,英文被译成
    『Data at the time of question creation』——内部用语不进 desc。"""
    hit = DESC_INTERNAL.findall(desc or '')
    return (f"--desc 是读者看得到的正文,不写内部用语「{'、'.join(sorted(set(hit)))}」——时间口径写「发布时数据:…」或「截至北京时间HH:MM」") if hit else None


def degraded_nocause(rc, domain, note):
    """retro1119:INSM +19% 我按「无诱因纯行情」建,备注写 followin news『degraded』0 条——降级返回空不等于没报道,
    12 分钟前 Bloomberg 已发『Sanofi Weighs Takeover of US Drugmaker Insmed』,复审员一搜就有。
    tradfi 纯行情题备注引了 degraded 作「无诱因」依据,须另换一个源复查(长桥 news_search / jin10 / WebSearch)并写「复查:<源> <结果>」。"""
    if rc != '纯行情-A定则':   # retro1121:扩到 crypto(原只管 tradfi)
        return None
    n = note or ''
    if re.search(r'degraded|检索降级', n, re.I) and '复查:' not in n:   # 不认单独的「降级」:板块题备注常写「降级板块播报」
        return ('备注把检索降级(degraded)当「无相关报道」——降级是没搜到不是没有;换源复查(长桥 news_search/jin10/WebSearch,按标的名+公司名)'
                '并在备注写「复查:<源> <结果>」再建(retro1119 INSM 漏了彭博并购报道)')
    return None


def crypto_amp(rc, domain, title, note, kws=''):
    """11-06 用户定:「山寨妖币纯行情波动的话题太多」——crypto 纯行情题 24h 涨跌须 ≥±50%(原 30%)。
    11-09 用户定:BTC/ETH 不走 50% 线——24h 须 ≥ coverage.MAJOR 线(BTC 5%/ETH 7%),或写「关口+阶段新高/新低」
    且备注带「阶段高低已核:<K线依据>」。读不到幅度又不是主流币的不拦(由人核)。有诱因/硬事件的题不走 纯行情-A定则,不受此限。"""
    if rc != '纯行情-A定则' or (domain or '') != 'crypto':
        return None
    import lint as _lt
    m = re.search(r'24小时(?:涨|跌)(\d+(?:\.\d+)?)%', title or '')
    mj = _lt.major_line(title, kws)
    if mj:
        line, sym = mj
        if m and float(m.group(1)) >= line:
            return None
        if _lt.KEYLEVEL.search(title or '') and _lt.STAGE_HL.search(title or '') and '阶段高低已核' in (note or ''):
            return None
        return (f'主流币 {sym} 纯行情题须 24h ≥±{line:g}% 或「关口+阶段新高/新低」(11-09 用户定)'
                f'{"(本题 " + m.group(1) + "%)" if m else ""}——关口写法要在 --note 写「阶段高低已核:<币安日线依据>」;都不满足改落弃建')
    if m and float(m.group(1)) < CRYPTO_LINE:
        # 11-11 用户定「热点主流币大跌可以留」:币安合约 24h 成交 ≥10 亿美元(coverage.HOT_VOL)的加密币,线降到 ±10%(coverage.HOT_LINE)。
        # 成交额从标题/备注「成交X亿美元」读(与 lowvol 同口径,复审员抽查真伪);没写=按纯行情线(12-16 起 70%)拦
        hv, hl, hm = _hot_line()
        blob = (title or '') + ' ' + (note or '')
        q = re.search(r'成交(?:额)?\s*(\d+(?:\.\d+)?)\s*亿\s*美元', blob)
        c = re.search(r'市值\s*(\d+(?:\.\d+)?)\s*亿\s*美元', blob)
        if q and c and float(q.group(1)) * 1e8 >= hv and float(c.group(1)) * 1e8 >= hm and float(m.group(1)) >= hl:
            return None
        return (f'纯行情币题 24h 幅度 {m.group(1)}% < {CRYPTO_LINE:g}%(11-06 用户定 30%→50%,12-09 再调到 60%,12-16 再调到 70%)——'
                f'热点主流币例外(11-11 用户定):币安合约 24h 成交 ≥{hv / 1e8:g} 亿美元、市值 ≥{hm / 1e8:g} 亿美元且幅度 ≥{hl:g}% 可建,'
                f'须在备注写「币安合约成交X亿美元」「市值X亿美元(CoinGecko)」;'
                f'否则改落 log-action.sh note - 留档 "弃建|<标的>|24h X%未达纯行情线…";有可指名诱因/硬事件就换对应 rc 建')
    return None


def _hot_line():
    """11-11:热点主流币线,单一定义在 coverage.HOT_VOL/HOT_LINE/HOT_MCAP;读不到按成交 10 亿/10%/市值 10 亿。"""
    try:
        import importlib.util as _u
        _s = _u.spec_from_file_location('_cov', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'coverage.py'))
        _c = _u.module_from_spec(_s); _s.loader.exec_module(_c)
        return _c.HOT_VOL, _c.HOT_LINE, _c.HOT_MCAP
    except Exception:
        return 1e9, 10.0, 1e9


def lowvol(rc, domain, title, note):
    """v3.7.9(10-21 用户定):crypto 纯行情(无诱因)题须币安合约 24h 成交额 ≥1 亿美元,不足默认弃建。
    成交额从标题/备注里的「成交X亿美元」「成交X万美元」读;读不到不拦。有诱因/硬事件的题不走 纯行情-A定则,不受此限。"""
    if (domain or '') != 'crypto' or '豁免成交额' in (note or ''):
        return None
    # 11-07 用户定(Q13):只靠幅度(豁免①)过关的 meme 题也要币安合约 24h 成交 ≥1 亿;走硬事件/市值关口的不受此限
    meme_amp = rc == 'meme豁免' and not re.search(r'硬事件\s*✓|市值关口\s*✓', note or '')
    if rc != '纯行情-A定则' and not meme_amp:
        return None
    found = False
    for txt in (title or '', note or ''):
        m = re.search(r'成交(?:额)?\s*(\d+(?:\.\d+)?)\s*(亿|万)\s*美元', txt)
        if m:
            v = float(m.group(1)) * (1e8 if m.group(2) == '亿' else 1e4)
            found = True
            if v < 1e8:
                return (f'纯行情币题成交额 {m.group(1)}{m.group(2)}美元 < 1 亿(v3.7.9 用户定:无诱因的币 24h 合约成交不足 1 亿默认弃建)——'
                        f'改落 log-action.sh note - 留档 "弃建|<标的>|成交额不足1亿…";有可指名诱因/硬事件就换对应 rc 建;特殊情况 --note 写「豁免成交额:<理由>」')
            return None
    if meme_amp and not found:
        return ('meme豁免走幅度路径(豁免①)须写币安合约 24h 成交额(11-07 用户定 Q13:≥1 亿才可建)——备注写「币安合约成交X亿美元」;'
                '走硬事件/市值关口的在备注四查写「硬事件✓」或「市值关口✓」')
    return None


def style_rc(rc, old, new, domain, note):
    """10-20 复盘(13384 SOPH、13403 AXIS,此前 13296):系统题改写补了价格腿/新数字,却记「改样式-命名」。
    回测 actions.tsv:142 次该码里 65 次新标题多出原题没有的数字或价格腿。改样式-命名只给不改事实的措辞/命名调整。"""
    if rc != '改样式-命名' or not new or '仅措辞' in (note or ''):
        return None
    # retro1231(10000004526 夜盘→盘中记成改样式-命名,复审员挑战成立):时段标签换了=换了价格口径,不是措辞。回测 200 次该码只命中这 1 次
    sess = lambda s: {'收盘' if x[0] == '收' else x for x in re.findall(r'盘前|盘中|午盘|夜盘|盘后|收涨|收跌|收于', s or '')}
    so, sn = sess(old), sess(new)
    if so and sn and not (so <= sn or sn <= so):
        return (f'时段从「{"/".join(sorted(so))}」换成「{"/".join(sorted(sn))}」是换价格口径,不是措辞调整——改用「改口径-时段」'
                f'(收盘定稿用「改数字-定稿」);确属纯措辞在 --note 写「仅措辞」放行(retro1231)')
    nums = lambda s: re.findall(r'\d+(?:\.\d+)?', s or '')
    extra = [x for x in nums(new) if x not in nums(old)]
    # 价格腿直接认形态(涨跌%/报X/持平):lint 会把带日期的原题判成预告题而不报缺价格(13384 原题即此),不能借它的告警
    price = lambda t: bool(re.search(r'\d+(?:\.\d+)?\s*%|报\s*\d|持平', t or ''))
    added = bool(old) and not price(old) and price(new)
    if extra or added:
        why = (f'新增数字 {",".join(extra)}' if extra else '') + ('、' if extra and added else '') + ('补了价格腿' if added else '')
        return (f'改样式-命名只用于不改事实的措辞/命名调整,新标题{why}——补价格腿/改数字用「改数字-定稿」「改数字-升温」或「改数字-回落」,'
                f'新增事实用「承接更新」,换时段口径用「改口径-时段」,改因果用「改归因」;确属纯措辞(如四舍五入)在 --note 写「仅措辞」放行')
    return None


def settle_rc(rc, old, new, note):
    """retro1215(10000004364 MAQ):盘中/盘前/夜盘题收盘后改成「收涨/收跌」是收盘定稿,不是纠错;
    记「纠错-自纠」会被复盘算成自己写错了数字(12-15 自审+复审员双双指出码偏)。盘中数字当时确实写错才用纠错,备注写「盘中数字当时错」放行。"""
    if rc != '纠错-自纠' or not old or not new or '盘中数字当时错' in (note or ''):
        return None
    close_pat = r'收涨|收跌|收于|收平|收盘'
    if re.search(r'盘中|盘前|夜盘|午盘|尾盘', old) and re.search(close_pat, new) and not re.search(close_pat, old):
        return ('原题是盘中/盘前口径、新标题改成收盘口径=收盘定稿,rc 用「改数字-定稿」不用「纠错-自纠」;'
                '盘中数字当时确实写错才记纠错,备注写「盘中数字当时错:<错在哪>」放行(retro1215)')
    return None


def note_age_check(a, act, tid):
    """retro1230:备注里引用他题的建题时间按本地 b0-latest.json 核(create/update/cull 共用,不另发请求)。"""
    import lint as _l
    def _created(i):
        try:
            d = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'b0-latest.json')))
            rows = d if isinstance(d, list) else next(v for v in d.values() if isinstance(v, list))
            return next((r.get('created_at') for r in rows if str(r.get('id')) == str(i)), None)
        except Exception:
            return None
    r = _l.note_age(note_of(a), _created)
    if r:
        block(r, act, tid, a.rc, check='note_age')


def cmd_cull(a, c):
    t = _current(c, a)
    cards('cull', t.get('title'), t.get('domain'), closed_ms=t.get('closed_ts'), ref=a.id)
    note_age_check(a, 'cull', a.id)
    import lint as _lpy
    _py = _lpy.pool_younger(note_of(a), t.get('created_at'))   # retro1227 15012
    if _py:
        block(_py, 'cull', a.id, a.rc, check='pool_younger')
    _sa, _sv = sicha_auto(t, a.rc, note_of(a))
    if _sa == 'block':
        block(_sv, 'cull', a.id, a.rc, check='sicha_auto')
    if _sa == 'fill':
        if getattr(a, 'T', None):
            a.T = _sv + a.T
        else:
            a.note = _sv + (a.note or '')
        hit('sicha_auto', '改', 'cull', a.id, a.rc)
        print('↻ 四查行由工具写入:' + _sv.strip())
    _cn = note_of(a)
    a.rc, _fx = meme_rc_fix(a.rc, _cn)
    if _fx:
        hit('meme_rc', '改', 'cull', a.id, a.rc)
        print(_fx)
    print(f'  现标题:「{t.get("title")}」')   # 周报 W49:撤前回显看板现标题,撤因码按它判
    for _nk, _nf in (('cull_title_drift', lambda: cull_title_drift(t, _cn)), ('megacap_cull', lambda: megacap_cull(a.rc, t, _cn)),
                     ('head_speaker_cull', lambda: __import__('lint').head_speaker_cull(a.rc, t.get('title'), _cn)),
                     ('default_hard_event', lambda: default_cull_hard_event(a.rc, t, _cn)),
                     ('near_line', lambda: near_line(a.rc, t.get('domain'), _cn, t.get('title'))), ('meme_rc', lambda: meme_rc(a.rc, _cn)),
                     ('reversal_near_line', lambda: reversal_near_line(a.rc, _cn)),
                     ('dup_target', lambda: dup_target(a.rc, _cn, a.id, c.get)),
                     ('cross_day_dup', lambda: cross_day_dup(a.rc, _cn, t, c.get))):
        _nl = _nf()
        if _nl:
            # 11-07 复盘:原先只计数不进 actions-rejected,复审员按台账核「被哪道闸拦」时查不到(10000003544 跨交易日闸)——改走 block 留痕
            block(_nl, 'cull', a.id, a.rc, check=_nk)
    # 12-26 盲审 W52 第 9 题(10000004453):备注没以『现标题』开头或走 -T 时原来不补,盲审抽样取不到撤时题面、拿系统改写后的标题出题
    if (t.get('title') or '') and not re.match(r'\s*『' + re.escape(t['title']) + '』', (a.T or a.note or '')):
        if a.T:
            a.T = CULL_RC_PREFIX_NOTE.format(t['title'].replace('|', '｜')) + a.T   # -T 按 | 分三段
        else:
            a.note = CULL_RC_PREFIX_NOTE.format(t['title']) + (a.note or '')    # 撤时的标题进备注:撤后系统还会改写已隐藏题的标题(10-14/10-15 三例)
    b0 = tmp_b0(t)
    try:
        largs = la_args('cull', a.id, a.rc, a)
        rc_, out = la(largs, check=True, b0=b0)
        if rc_ != 0:
            _la_fail(out)
        if a.dry:
            print(f'[dry] 将撤 {a.id}「{t.get("title")}」 rc={a.rc}')
            return
        # v3.7.30 review:撤题不动权重——隐藏题后台不重算、前台不显示;留着原档,restore 时直接生效
        write_and_log(c, 'update_trending_topic', {'id': int(a.id), 'status': 3}, largs, b0, 'cull', a.id, a.rc)
        log_waivers(a, 'cull', a.id)
    finally:
        if b0:
            os.unlink(b0)
    bad = readback(c, a.id, {'status': 3})
    for b in bad:
        print('  🚨 回读不一致 ' + b)
    print(f'✔ 撤 {a.id} [{a.rc}]「{t.get("title")}」')
    if bad:
        sys.exit(6)


def cmd_check(path):
    """批量预检:文件每行一条 topic.py 命令(可带可不带开头的 topic.py;# 开头与空行跳过),逐条 --dry 跑完全部检查,
    一次列出每条被拦的全部原因。不写看板、不落账、不进 actions-rejected。末行 CHECK: 条数=N 通过=a 被拦=b;b>0 退出码 1。"""
    import shlex
    from concurrent.futures import ThreadPoolExecutor
    src = sys.stdin if path == '-' else open(path, encoding='utf-8')
    cmds = []
    for ln in src:
        ln = ln.strip()
        if not ln or ln.startswith('#'):
            continue
        # 11-16:批量文件真写时逐行 eval,双引号里的 $1/$7 会被 shell 展开吞掉(3806『$109B』→『09B』、3807『$70 to $78』→『0 to 8』)
        if re.search(r'"[^"]*\$[0-9A-Za-z_{(][^"]*"', ln):
            cmds.append((ln, None, '双引号里有「$数字/$变量」,逐行 eval 真写时会被 shell 展开吞字——美元写成「美元」或改用单引号'))
            continue
        try:
            args = shlex.split(ln)
        except ValueError as e:
            cmds.append((ln, None, f'这一行引号不配对:{e}'))
            continue
        if args and os.path.basename(args[0]) == 'topic.py':
            args = args[1:]
        if not args or args[0] not in ('create', 'update', 'publish', 'cull', 'restore'):
            cmds.append((ln, None, '只认 create/update/publish/cull/restore 开头的行'))
            continue
        cmds.append((ln, [a for a in args if a != '--dry'] + ['--dry'], None))

    def run(item):
        ln, args, err = item
        if err:
            return 2, err
        env = dict(os.environ, TOPIC_COLLECT='1')
        r = subprocess.run([sys.executable, '-W', 'ignore', os.path.abspath(__file__)] + args, capture_output=True, text=True, env=env)
        return r.returncode, (r.stdout + r.stderr).strip()

    with ThreadPoolExecutor(max_workers=4) as ex:
        res = list(ex.map(run, cmds))
    # 11-10 复盘:并发跑时偶发「退出码非 0 且一个字都没输出」(17:30 轮 1 次、23:00 轮 2 次,单跑都过;事后并发 32 次未复现)。
    #   这种没有拦截原因的失败不能当被拦——串行重跑一次;仍失败就明写「无输出、退出码 N」,不再空着一行让人猜。
    retried = set()
    for k, (item, (rc_, out)) in enumerate(zip(cmds, res)):
        if rc_ != 0 and not out and item[1] is not None:
            res[k] = run(item); retried.add(k)
    # v3.7.33 判据卡:各条命中的卡汇总,在逐条结果之前打一次——先看判据,再看哪条被拦
    picked, refs = [], {}
    for _, out in res:
        for l in out.splitlines():
            if l.startswith('CARDS-PICK:'):
                _nm, _, _rf = l[len('CARDS-PICK:'):].partition('|')
                for n in _nm.split(','):
                    if n and n not in picked:
                        picked.append(n)
                    if n and _rf:
                        refs.setdefault(n, []).append(_rf)
    if picked:
        try:
            import card
            card.emit(picked, trigger='check', ref={n: ';'.join(dict.fromkeys(v)) for n, v in refs.items()})
        except Exception:
            pass
    ok = 0
    for i, ((ln, args, _), (rc_, out)) in enumerate(zip(cmds, res), 1):
        head = ln if len(ln) <= 90 else ln[:90] + '…'
        rt = ['↻ 并发跑时无输出失败,已串行重跑一次'] if i - 1 in retried else []
        if rc_ == 0:
            ok += 1
            extra = rt + [l for l in out.splitlines() if l.strip().startswith(('⚠️', 'WARN', '↻', '⚖️'))]
            print(f'✔ #{i} {head}' + ''.join('\n    ' + l.strip() for l in extra))
        else:
            lines = [l.strip() for l in out.splitlines() if l.strip().startswith(('🚨', 'WARN', '⚠️', 'usage', 'topic.py: error'))]
            lines = rt + (lines or [l.strip() for l in out.splitlines() if l.strip()][-3:] or [f'无输出,退出码 {rc_}(不是检查拦下的,单跑这一行看原因)'])
            print(f'🚨 #{i} {head}' + ''.join('\n    ' + l for l in lines))
    print(f'CHECK: 条数={len(cmds)} 通过={ok} 被拦={len(cmds) - ok}')
    sys.exit(0 if ok == len(cmds) else 1)


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == 'check':
        if len(sys.argv) < 3:
            sys.exit('用法: topic.py check <文件|->   文件每行一条 topic.py 命令')
        cmd_check(sys.argv[2])
    try:
        _main()
    except SystemExit:
        raise
    except Exception as e:
        if COLLECT is None:
            raise
        COLLECT.append(f'预检中途出错,之后的检查没跑:{type(e).__name__}:{str(e)[:120]}')
    if COLLECT:
        _collect_exit()


def _main():
    # 回归注入:模拟一次「并发下无输出失败」——文件在就删掉它并静默退出 1(只在预检子进程里生效)
    _fk = os.environ.get('TOPIC_CHECK_FLAKE')
    if COLLECT is not None and _fk and os.path.exists(_fk):
        os.remove(_fk); sys.stdout.flush(); os._exit(1)
    p = argparse.ArgumentParser(add_help=True, description='看板写操作唯一入口(v3.7.0)')
    p.add_argument('cmd', choices=['create', 'update', 'publish', 'cull', 'restore', 'get'])
    p.add_argument('--id')
    p.add_argument('--domain')
    p.add_argument('--title')
    p.add_argument('--keywords')
    p.add_argument('--tags')
    p.add_argument('--topic-type', type=int, default=0)
    p.add_argument('--rc')
    p.add_argument('--note')
    p.add_argument('-T', dest='T')
    p.add_argument('--pct', action='append')
    p.add_argument('--pub-note')
    p.add_argument('--no-publish', action='store_true')
    p.add_argument('--no-downstream', action='store_true')
    p.add_argument('--force-system-edit', action='store_true')
    p.add_argument('--lang')
    p.add_argument('--dry', action='store_true')
    p.add_argument('--tier', help='v3.7.30 人工指定排序权重档 A/B/C/D(仅 create);可带 --tier-why 写理由')
    p.add_argument('--tier-why')
    p.add_argument('--desc', help='11-21 用户定实测:建题时写描述(≤1023 字,console 只在建题时收);默认不传')
    a = p.parse_args()
    if getattr(a, 'desc', None) and len(a.desc) > 1023:
        p.error('--desc 超过 1023 字')
    if a.cmd != 'get' and a.cmd != 'publish' and not a.rc:
        p.error('--rc 必填')
    if a.cmd not in ('get', 'publish') and not (a.note or a.T):
        p.error('--note 或 -T 必填(备注三要素:判据引用+实测证据+为何落此 reason_code)')
    if a.cmd != 'create' and not a.id:
        p.error('--id 必填(写操作一律按 id 定位)')
    if COLLECT is not None:
        a.dry = True          # 预检模式绝不写看板
    from console import Console
    c = Console()
    if a.cmd == 'get':
        t = c.get(a.id, lang=a.lang)
        print(json.dumps(t, ensure_ascii=False, indent=1) if t else f'找不到 {a.id}')
        return
    _frt = future_read_time(note_of(a), float(os.environ['TOPIC_CLOCK']) if os.environ.get('TOPIC_CLOCK') else None)
    if _frt:
        block(_frt, a.cmd, a.id or '-', a.rc, check='future_read_time')
    if a.cmd == 'create':
        if not (a.domain and a.title and a.keywords):
            p.error('create 需要 --domain --title --keywords')
        cmd_create(a, c)
        try:
            _tops = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'b0-latest.json'))).get('topics', [])
        except Exception:
            _tops = []
        for o in opposite_after_create({'title': a.title, 'keywords': a.keywords}, _tops):
            print(f'⚠️ 反向在线题 {o["id"]}「{o.get("title")}」与新题同标的/同品种、方向相反且仍在有效期内——过期题处置表:新建反向题须撤方向相反的老题(10-26 复盘;11-14 Q18:已过期的不撤)\n'
                  f'   $ ~/.trend-scout/topic.py cull --id {o["id"]} --rc 反转错向 --note "…"')
    elif a.cmd == 'update':
        cmd_update(a, c)
    elif a.cmd == 'publish':
        _rp = os.environ.get('REJ') or os.path.join(D, 'actions-rejected.tsv')
        _rows = [l.rstrip('\n').split('\t') for l in open(_rp, encoding='utf-8')] if os.path.exists(_rp) else []
        _ok = [l.rstrip('\n').split('\t') for l in open(os.path.join(D, 'actions.tsv'), encoding='utf-8')] if os.path.exists(os.path.join(D, 'actions.tsv')) else []
        _rb = recent_block(a.id, _rows, _now())
        _last_ok = max((int(r[0]) for r in _ok if len(r) > 3 and r[2] == str(a.id) and r[1] == 'update' and r[0].isdigit()), default=0)
        _last_rej = max((int(r[0]) for r in _rows if len(r) > 3 and r[3] == str(a.id) and r[0].isdigit()), default=0)
        if _rb and _last_rej > _last_ok:
            block(f'{a.id} 10 分钟内有写操作被拦且之后没有成功的 update:{_rb[:80]}——先把那次改好再 publish(10-19 PAPER 旧标题上线)', 'update', a.id, '状态修正', check='recent_block')
        a.rc = '状态修正'
        a.note = a.note or '发布三问(标的可交易/时效/去重)全过,推上线;落此code因=status改0'
        cmd_update(a, c, status=0)
    elif a.cmd == 'cull':
        cmd_cull(a, c)
    elif a.cmd == 'restore':
        cmd_update(a, c, status=0, act='restore')


if __name__ == '__main__':
    main()
