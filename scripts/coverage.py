#!/usr/bin/env python3
"""coverage.py — 漏建对账(v3.7.1):过线的涨跌,要么有题、要么有弃建记录,否则报「漏」。第一个衡量漏建的数。

为什么:此前所有指标只量「建错了没有」,不量「该建的建了没有」——少建题,每个指标都会变好。
病例(10-15 首扫):系统题「遭遇证券法违规诉讼，AST SpaceMobile Inc.跌10%」原因写错,我撤得对,
  但 ASTS 当日真跌 10.5% 且有出处(247wallst「Piper Sandler Cuts Target to $54 on SpaceX Competition」),
  撤后既没按真因另建、也没落弃建——这种「撤了错题就忘了真事」只有对账看得见。

股票池(不用全市场涨跌榜:FMP 榜单被小盘股和杠杆 ETF 占满,10-15 实测前 10 名无一可写):
  美股/亚股 = channels.json 板块矩阵 ＋ 近 36h 看板题(任何状态,含系统建、已撤)关键词里的 ticker;Yahoo 日线算涨跌,|x| ≥ 10% 过线
  币       = 币安 USDT 永续 24h 成交额 ≥ 2000 万美元且 |24h| ≥ 30%;其中成交 <1 亿且无题无弃建的记「低量弃建」不算漏(v3.7.9 用户定)
指数/板块 ETF(10-30 retro)= IDX 表各自的线(QQQ ±2.5%、SPY ±2%、SOXX ±5%);个股线 10% 永远框不住指数级大跌。
「有题」= 近 36h status=0 的题关键词/标题里有该 ticker 或公司名;「弃建」= 近 36h 台账 note 含「弃建|<ticker 或名>」。

突发事件(11-10):~/news-alert 强关联入选事件也进对账(见 NEWS_DB 段),行首「突发」。
用法: coverage.py [--hours 36]      末行 COVERAGE: 过线=N 有题=a 弃建=b 漏=c
处置: 漏的逐条 建(topic.py create) 或 弃建(log-action.sh note - 留档 "弃建|<标的>|<原因>|<日期>"),重跑到 漏=0。
注入(回归): COVERAGE_QUOTES=<json {ticker:[last,prev,"EQUITY"]}> COVERAGE_BN=<json 币安24h列表> B0JSON ACTIONS CHANNELS NEWS_ALERT_DB。
"""
import json, os, re, subprocess, sys, time, datetime
COIN_LINE = float(os.environ.get('TS_CRYPTO_LINE', '70'))   # 11-06 用户定:crypto 纯行情线 30%→50%;12-09 用户定 50%→60%;12-16 用户定 60%→70%(与 topic.CRYPTO_LINE 同值)
from concurrent.futures import ThreadPoolExecutor

D = os.path.expanduser('~/.trend-scout')
sys.path.insert(0, D)
TK = re.compile(r'^(?:[A-Z]{1,5}(?:\.[A-Z]{1,2})?|\d{4,6}\.(?:KS|KQ|T|TW|HK|SS|SZ))$')
NOT_TICKER = {'AI', 'CPI', 'PPI', 'GDP', 'ETF', 'IPO', 'WTI', 'USD', 'KOSPI', 'HBM', 'DRAM', 'CEO', 'SEC', 'FED', 'OI', 'TVL', 'RWA', 'NFT'}
CORP = re.compile(r'\b(inc|corp|corporation|ltd|limited|holdings|co|plc|class a|ordinary shares)\b\.?', re.I)
BLIND = []
MBLIND = []   # retro1213: 大宗关口两源不一致/日线取数失败,与币侧半盲分开报(原混在 BLIND 里打印「币侧未对账」误导重跑)
REJECT_WHY = {}   # retro1123:弃建被读数闸拒收时的原因,报漏时带出
NOTE_TS = {}      # 12-19:弃建备注原文 → 台账写入时刻(ms),美股个股行据此判它属于哪个交易日
# 10-30 retro:费半ETF -7.4%、纳指 -3% 无题无弃建,复审员才抓到——个股池按 |x|≥10% 对账,指数级大跌永远进不了线。
# 这是对账线(过线=要么建、要么写弃建理由),不是建题线;建题仍按 gates 双要素/诱因质量判
IDX = {'QQQ': (2.5, {'纳指', '纳斯达克', 'nasdaq'}), 'SPY': (2.0, {'标普', 's&p'}), 'DIA': (2.0, {'道指', '道琼斯', 'dow'}), 'SOXX': (5.0, {'费半', '费城半导体', 'soxx'}),
       # 11-05:KOSPI 收跌 5.3%、日经芯片链 -14% 都靠复审员补——亚洲三大指数 ±3% 进对账
       '^KS11': (3.0, {'kospi', '韩股'}), '^N225': (3.0, {'日经', '日股'}), '^HSI': (3.0, {'恒指', '恒生', '港股'}),
       # 11-09 用户定:台股加权 11-09 收涨 4.94% 无题——本机 14:58 轮与 Evose 17:30 轮都漏,因本表没有台股;同亚洲线 ±3%
       '^TWII': (3.0, {'台股', '台湾加权', '加权指数', 'taiex'}),
       # 12-28 用户定:恒生科技收跌近 4%、港股 AI 股 6 只跌超 10%,恒指只跌 1.5% 没过线,漏建对账没提示——恒生科技单列,同亚洲线 ±3%。
       # Yahoo 代码是 HSTECH.HK(^HSTECH 取不到),只给当天一根日线,前收走 prev_close_official;pct.py yahoo 不支持它,写题的数用长桥 HSTECH.HK
       'HSTECH.HK': (3.0, {'恒生科技', '恒科', '科指', 'hstech'}),
       # 11-09 用户定(周一上午榜单题少):美股期货周日 18:00 ET(周一 07:00 北京)开盘,期货过线同现货指数线对账——现货题(标普/纳指/道指)可覆盖
       'ES=F': (2.0, {'标普期货', '标普', 's&p'}), 'NQ=F': (2.5, {'纳指期货', '纳指', '纳斯达克', 'nasdaq'}), 'YM=F': (2.0, {'道指期货', '道指', '道琼斯', 'dow'})}
# 11-09 用户定(BTC 凌晨跌破 7.4 万创 8 月下旬以来新低、10 分钟爆仓数亿,因纯行情币线 50% 是按山寨定的、BTC 永远够不着而漏):
# 主流大币另设线——24h 涨跌 BTC ±5% / ETH ±7%,或创 MAJOR_DAYS 天(约 2 个月)新高/新低。单一定义在此,lint/topic 从这里读。
MAJOR = {'BTC': (5.0, {'比特币', 'bitcoin'}), 'ETH': (7.0, {'以太坊', 'ethereum'})}
MAJOR_DAYS = 60
# 11-18 用户定(现货黄金 10:06 失守 3800 美元、为 2025-09-30 以来首次,当日只跌 1.3%,没有任何线触发而漏):
# 「跌破整数位、触及新低的行情是要上的」——大宗宏观资产同 BTC/ETH:破整数关口且创 MAJOR_DAYS 天新低(或站上关口且创新高)即过线。
# step=整数关口间距。行情取 Yahoo 期货日线。单一定义在此。
MACRO = {'GC=F': (100.0, {'黄金', '金价', '现货黄金', 'xau', 'xauusd', 'xaut'}),
         'SI=F': (5.0, {'白银', '银价', '现货白银', 'xag'}),
         'CL=F': (10.0, {'原油', '美油', '油价', 'wti'}),
         'BZ=F': (10.0, {'布油', '布伦特', '油价', 'brent'})}
# 11-11 用户定(ZEC 24h -14.8%、币安合约成交 30 亿美元排加密币第 3,被 50% 线撤掉):「热点主流币大跌可以留」——
# 币安合约 24h 成交额 ≥HOT_VOL 的加密币(underlyingType=COIN),纯行情线降到 ±HOT_LINE。BTC/ETH 仍按 MAJOR。单一定义在此,topic 从这里读。
HOT_VOL = 1e9
HOT_LINE = 10.0
HOT_MCAP = 1e9   # 11-11 同日用户加:市值 ≥10 亿美元(CoinGecko)。近 30 天回放命中 5 次,INIT(0.5 亿)/JCT(0.7 亿)这类小市值合约炒作被挡,ZEC/HYPE/NEAR 留
LOWVOL = 1e8   # v3.7.9 纯行情币成交额下限(币安合约 24h,美元)
LOG = os.environ.get('COVERAGE_LOG') or os.path.join(D, 'coverage.log.tsv')

# 11-10 用户定(突发源对账):BWE/金十 不整条接进扫描(42h 1650 条、入选 3.5%,漏建主因是门槛与轮次间隔不是源),
# 改为读突发警报 ~/news-alert 已分级好的结果——强关联(linkage=3)入选事件,看板要么有题、要么有弃建。
# 当日实测:中美关税调整、谷歌 TPU 8、KKR 财报三件 L3 事件看板既无题也无弃建记录,别的漏建对账都看不到。
# 「有题」= 事件首条前 3h 起建的 status=0 题命中事件的**单名标的**(个股/山寨币)。指数/大宗/利率/汇率/BTC/ETH 这类宽标的
#   不认「有题」——首跑实测宽匹配会把中美关税调整算到『美股三大指数大涨』题、谷歌 TPU 算到 10h 前的黄仁勋题,正好盖住真漏;
#   宽标的事件已由别的题承接的,写「弃建|<event_key>|已由<题号>覆盖」。
# 「弃建」= 事件首条前 1h 起的台账 note 含「弃建|<event_key 或标的>」(宽标的也认,如『弃建|CL=F|…未过5%线』)。
NEWS_DB = os.environ.get('NEWS_ALERT_DB') or os.path.expanduser('~/news-alert/news.db')
NEWS_LINKAGE = int(os.environ.get('COVERAGE_NEWS_LINKAGE') or 3)
NEWS_ALIAS = {'WTI': {'cl=f', '原油', '美油', '油价'}, 'BRENT': {'bz=f', '布油', '布伦特', '原油', '油价'},
              'SPX': {'spy', '标普'}, 'NDX': {'qqq', '纳指', '纳斯达克'}, 'XAUUSD': {'gc=f', '黄金', '金价'},
              'DXY': {'美元指数'}, 'US10Y': {'美债'}, 'BTC': {'比特币', 'bitcoin'}, 'ETH': {'以太坊', 'ethereum'}}
NEWS_BROAD_MKT = {'index', 'commodity', 'rates', 'fx'}
NEWS_BROAD_SYM = {'BTC', 'ETH'}
NEWS_NOTE = []


def _iso_ts(s):
    try:
        return datetime.datetime.fromisoformat(str(s).replace('Z', '+00:00')).timestamp()
    except Exception:
        return None


def news_events(hours, now=None):
    """突发库里近 hours 小时的强关联入选事件 → [(event_key, 首条时间戳秒, [(标的, market)], 标题)]。
    回归注入 NEWS_ALERT_DB;注入了 COVERAGE_QUOTES 却没注入它=旧用例,不读生产库。只读打开。"""
    if not os.environ.get('NEWS_ALERT_DB') and os.environ.get('COVERAGE_QUOTES'):
        return []
    if not os.path.exists(NEWS_DB):
        NEWS_NOTE.append(f'没有突发库 {NEWS_DB},突发对账跳过')
        return []
    import sqlite3
    now = now or int(os.environ.get('COVERAGE_NOW_MS') or time.time() * 1000) / 1000
    try:
        c = sqlite3.connect(f'file:{NEWS_DB}?mode=ro', uri=True)
        its = c.execute("SELECT event_key, ts, assets, text FROM items WHERE (keep=1 OR keep_ops=1) AND linkage>=? "
                        "AND COALESCE(event_key,'')!='' ORDER BY ts", (NEWS_LINKAGE,)).fetchall()
        hl = dict(c.execute("SELECT event_key, headline FROM events WHERE COALESCE(headline,'')!=''").fetchall())
        st = dict(c.execute("SELECT k, v FROM state WHERE k IN ('jin10_last_ts','tg_since')").fetchall())
    except Exception as e:
        NEWS_NOTE.append(f'突发库读取失败({str(e)[:80]}),突发对账跳过')
        return []
    if not os.environ.get('NEWS_ALERT_DB'):   # 回归注入库时不写生产熔断台账(用例直接调 jin10_circuit)
        try:
            jin10_circuit(st.get('jin10_last_ts'), now)
        except Exception as e:
            NEWS_NOTE.append(f'金十熔断检查失败({str(e)[:60]})')
    last = max([x for x in (_iso_ts(v) for v in st.values()) if x] or [0])
    if last and now - last > 3600:
        NEWS_NOTE.append(f'突发库已 {int((now - last) / 60)} 分钟没更新(news-alert 停了?),突发对账可能缺事件')
    ev = {}
    for ek, ts, assets, text in its:
        t = _iso_ts(ts)
        if t is None:
            continue
        e = ev.setdefault(ek, [t, [], hl.get(ek) or re.sub(r'\s+', ' ', text or '')[:40]])
        e[0] = min(e[0], t)
        try:
            for a in json.loads(assets or '[]'):
                s = (a.get('symbol') or '').strip()
                if s and s not in [x[0] for x in e[1]]:
                    e[1].append((s, a.get('market') or ''))
        except Exception:
            pass
    return sorted([(k, v[0], v[1], v[2]) for k, v in ev.items() if now - v[0] <= hours * 3600], key=lambda r: r[1])


# 周报 W49(上周遗留「jin10 仍未进 circuit.sh」):金十与 TG 原来合在一起取最晚时间判断突发库停没停——金十单独停了看不出来,
#   熔断台账里也没有金十通道。改为单看 jin10_last_ts:平日 >90 分钟/周末 >180 分钟没新快讯 → circuit.sh set 金十快讯 degraded;
#   恢复后自动写回 ok。只在状态变化时写一行(台账 append-only)。回归不碰生产台账:runner/state 由用例注入。
JIN10_STALE_MIN = (90, 180)


def jin10_circuit(last_iso, now, state=None, runner=None):
    """返回 'degraded'/'ok'/None(没变化或读不到)。state=当前熔断态(None 时读 circuit-log.tsv 末行),runner(args) 执行 circuit.sh。"""
    t = _iso_ts(last_iso) if last_iso else None
    if t is None:
        return None
    wk = datetime.datetime.utcfromtimestamp(now).weekday() >= 5
    lim = JIN10_STALE_MIN[1 if wk else 0]
    gap = int((now - t) / 60)
    if state is None:
        state = 'ok'
        try:
            for ln in open(os.path.join(D, 'circuit-log.tsv'), encoding='utf-8'):
                p = ln.rstrip('\n').split('\t')
                if len(p) >= 3 and p[1] == '金十快讯':
                    state = p[2]
        except OSError:
            pass
    runner = runner or (lambda args: subprocess.run([os.path.join(D, 'circuit.sh')] + args, capture_output=True, text=True))
    if gap > lim and state == 'ok':
        runner(['set', '金十快讯', 'degraded', '1', f'news.db jin10_last_ts 已 {gap} 分钟没更新(阈值 {lim}),突发对账可能缺金十事件'])
        NEWS_NOTE.append(f'金十快讯已 {gap} 分钟没更新,熔断台账记 degraded')
        return 'degraded'
    if gap <= lim and state != 'ok':
        runner(['set', '金十快讯', 'ok', '-', f'jin10_last_ts {gap} 分钟前,已恢复'])
        return 'ok'
    return None


def _created_ts(t):
    try:
        return datetime.datetime.strptime(t['created_at'], '%Y-%m-%d %H:%M:%S').timestamp()
    except Exception:
        return 0


def news_covered(ek, t0, syms, tp, lrows):
    """事件对账:event_key 与全部标的找弃建;单名标的另找题(宽标的不认有题,见 NEWS_DB 段)。"""
    lv = [t for t in tp if t.get('status') == 0 and _created_ts(t) >= t0 - 3 * 3600]
    nts = [r[4] for r in lrows if r[0] >= (t0 - 3600) * 1000 and r[1] == 'note' and '弃建' in r[4]]
    keys = [(ek, set(), False)] + [(s, NEWS_ALIAS.get(s.upper(), set()), m in NEWS_BROAD_MKT or s.upper() in NEWS_BROAD_SYM)
                                    for s, m in syms]
    for s, names, broad in keys:
        v, ref = covered(s, names, [] if broad or s == ek else lv, nts)
        if v:
            return v, ref
    return None, None


def _curl(url):
    r = subprocess.run(['curl', '-sS', '--max-time', '15', '-A', 'Mozilla/5.0', url], capture_output=True, text=True)
    return json.loads(r.stdout) if r.returncode == 0 and r.stdout.strip() else None


def norm_name(s):
    return re.sub(r'\s+', ' ', CORP.sub('', s or '')).strip(' .,').lower()


def b0_start(now=None, hours=36):
    """11-02 首扫:现拉看板只拉近 2 天,周一早上拉不到周五建的 AAOI/COHR/COIN/SOXX 题,股票窗口(stock_hours)放宽了也匹配不上→全报漏。
    起始日 = min(今天-2 天, 股票窗口起点的本地日期)。"""
    import datetime as _dt
    now = now or time.time()
    w = _dt.datetime.fromtimestamp(now - stock_hours(hours, now) * 3600).date()
    return min(_dt.date.fromtimestamp(now) - _dt.timedelta(days=2), w)


def b0():
    # 现拉看板(近 2 天),不读 b0-latest.json:那是开跑时的快照,本轮新建的题在里面看不到,会被误报成漏(10-15 14:52 轮首跑实证)
    p = os.environ.get('B0JSON')
    if not p:
        import tempfile, datetime as _dt
        p = os.path.join(tempfile.gettempdir(), 'coverage-b0.json')
        t = _dt.date.today()
        r = subprocess.run([sys.executable, os.path.join(D, 'b0-fetch.py'), b0_start().isoformat(), t.isoformat(), '--out', p],
                           capture_output=True, text=True)
        if r.returncode != 0:
            p = os.path.join(D, 'b0-latest.json')
            print('⚠️ 现拉看板失败,退回开跑快照(本轮新建题可能被误报成漏)')
    d = json.load(open(p, encoding='utf-8'))
    return d if isinstance(d, list) else d.get('topics') or []


def age_h(t):
    try:
        return (time.time() - datetime.datetime.strptime(t['created_at'], '%Y-%m-%d %H:%M:%S').timestamp()) / 3600
    except Exception:
        return 999


def stock_hours(hours, now=None):
    """11-01 首扫:周日对账把周五收盘 INTC/COIN/AAOI/COHR/SOXX/QQQ 全报「漏」——题都在,只是建于 >36h 前;周末/节假日
    最近一次美股收盘仍是最新事实。股票/指数行的匹配窗口放宽到「最近一次美股收盘(20:00 UTC,只认工作日) 往前 26h」,
    覆盖当天盘前/盘中/收盘题与前一晚盘后题;不短于 hours。币不受影响。"""
    now = now or time.time()
    d = datetime.datetime.utcfromtimestamp(now)
    close = d.replace(hour=20, minute=0, second=0, microsecond=0)
    if close > d:
        close -= datetime.timedelta(days=1)
    while close.weekday() >= 5:
        close -= datetime.timedelta(days=1)
    start = close.replace(tzinfo=datetime.timezone.utc).timestamp() - 26 * 3600
    return max(hours, (now - start) / 3600)


def matrix_tickers():
    p = os.environ.get('CHANNELS') or os.path.join(D, 'channels.json')
    c = next((x for x in json.load(open(p, encoding='utf-8'))['channels'] if x['key'].startswith('板块矩阵')), None)
    return set(re.findall(r'\b[A-Z]{2,5}\b', (c or {}).get('call', ''))) - {'B1', 'B2', 'B3', 'B4', 'B5', 'B6', 'ASML'} | {'ASML'}


# 10-15 retro:矿企/AI 算力托管板块 10-14 集体跌 12% 首扫漏建,对账池(矩阵+题 ticker)里没有它们,对账也没抓到
EXTRA = ['IREN', 'CIFR', 'WULF', 'CORZ', 'HUT', 'APLD', 'BTDR', 'MARA', 'RIOT', 'CLSK', 'CRWV', 'NBIS']
# 10-31 复审:QCOM 10-30 收 -11.1% 不在对账池(矩阵与近 36h 题里都没有它)——芯片大票补进池
EXTRA += ['QCOM', 'AMD', 'MU', 'AVGO', 'TXN', 'ARM', 'INTC', 'MRVL', 'SNDK', 'WDC', 'STX']
# 11-05:亚洲大票单名 ±10% 一直不在池里(丰田 +17%、爱德万 -15%、Lasertec -14% 都是复审员补的)——日韩港市值前列补进池
ASIA = ['7203.T', '6758.T', '6857.T', '8035.T', '6920.T', '285A.T', '9984.T', '6861.T', '9983.T', '7267.T', '8306.T', '6501.T',
        '4063.T', '6146.T', '7974.T', '005930.KS', '000660.KS', '042700.KS', '373220.KS', '006400.KS', '005380.KS', '035420.KS',
        '0700.HK', '9988.HK', '3690.HK', '1810.HK', '9618.HK', '1211.HK', '0981.HK']
EXTRA += ASIA


def yh_movers(min_cap=None, line=10.0):
    """11-05:对账池只认「矩阵+手写名单+看板已有 ticker」,熟人之外的美股大异动(DJT -25%、DOX -30%、FIS -24%、AEHR +27%)全靠复审员补。
    Yahoo 预设榜 day_gainers/day_losers(全市场,带市值)补进池:EQUITY、市值≥200 亿美元(11-05 用户定)、|涨跌|≥10%。
    注入 COVERAGE_YH=json 列表 [[sym,pct,cap,type],...];注入了 COVERAGE_QUOTES 而没注入它=回归旧用例,不联网返回空。"""
    inj = os.environ.get('COVERAGE_YH')
    if inj:
        raw = json.load(open(inj))
    elif os.environ.get('COVERAGE_QUOTES'):
        return []
    else:
        raw = []
        for sid in ('day_gainers', 'day_losers'):
            d = _curl(f'https://query1.finance.yahoo.com/v1/finance/screener/predefined/saved?scrIds={sid}&count=100')
            try:
                qs = d['finance']['result'][0]['quotes']
            except Exception:
                BLIND.append(f'Yahoo {sid} 没取到')
                continue
            raw += [[q.get('symbol'), q.get('regularMarketChangePercent'), q.get('marketCap'), q.get('quoteType')] for q in qs]
    if min_cap is None:   # 11-05 用户定 A:市值 200 亿美元以上才单独对账(11-04 轮动日 ≥10 亿 118 只、≥200 亿 20 只);COVERAGE_YH_MINCAP 可覆盖
        min_cap = float(os.environ.get('COVERAGE_YH_MINCAP') or 2e10)
    out = []
    for sym, pct, cap, typ in raw:
        if sym and typ == 'EQUITY' and (cap or 0) >= min_cap and pct is not None and abs(pct) >= line:
            out.append(sym)
    return out


def universe(tp, hours):
    """{ticker: {名字集合}}"""
    u = {t: set() for t in matrix_tickers()}
    for t in EXTRA:
        u.setdefault(t, set())
    for t in tp:
        if age_h(t) > hours or t.get('domain') != 'tradfi':
            continue
        kws = [k.strip() for k in re.split(r'[,，]', t.get('keywords') or '') if k.strip()]
        tks = [k for k in kws if TK.match(k) and k not in NOT_TICKER]
        names = {norm_name(k) for k in kws if not TK.match(k) and re.search(r'[A-Za-z]{3}', k)}
        for k in tks:
            u.setdefault(k, set()).update(names if len(tks) == 1 else set())
    return u


def prev_close(rows, meta):
    """10-22 CRCL 误报 +10.2%:Yahoo 日线还没长出最新交易日那根时,最后一根就是昨收,原逻辑仍取倒数第二根(=前天收)。
    按交易所时区比对最后一根 K 线日期与 regularMarketTime 日期:同一天→前收取倒数第二根;不同天→最后一根就是前收。
    10-23 复盘:Yahoo 日线还会**缺中间一天**(10-22 早上 MTSI/ENTG/SVRN 缺 10-21 那根,倒数第二根是前天收,
    SVRN 报 +36% 实为 -3.9%)。取到的前收那根与「今天」之间隔着一个以上工作日 → 返回 None,由调用方改用 range=1d 的官方前收补。"""
    off = int(meta.get('gmtoffset') or 0)
    day = lambda ts: time.strftime('%Y-%m-%d', time.gmtime(int(ts) + off))
    rmt = meta.get('regularMarketTime')
    if rows and rmt and day(rows[-1][0]) != day(rmt):
        ref, cur = rows[-1], rmt
    elif len(rows) >= 2:
        ref, cur = rows[-2], rows[-1][0]
    else:
        return None
    if _weekday_gap(day(ref[0]), day(cur)) > 1:
        return None
    return ref[1]


def _weekday_gap(d0, d1):
    """d0 到 d1 之间相隔的工作日数(d1 当天算,d0 不算);相邻交易日=1,跨周末的周五→周一也=1。"""
    import datetime as _dt
    a, b = _dt.date.fromisoformat(d0), _dt.date.fromisoformat(d1)
    n, x = 0, a
    while x < b:
        x += _dt.timedelta(days=1)
        n += x.weekday() < 5
    return n


def prev_close_official(sym):
    """日线缺天时的兜底:range=1d 的 meta.chartPreviousClose 就是交易所官方前收。
    10-23 复盘先用过 5 天小时线末根,KER.PA 得 215.10、官方收盘 213.50——小时线不含收盘竞价,不可用。"""
    d = _curl(f'https://query1.finance.yahoo.com/v8/finance/chart/{sym}?interval=1d&range=1d')
    try:
        return d['chart']['result'][0]['meta'].get('chartPreviousClose')
    except Exception:
        return None


def official_stale(rows, meta, off):
    """fix1224:日线缺前一天时改用官方前收,但它对亚洲指数常是更早几天的旧值(12-23 台股拿 12-18 收盘算成 -3.0%,实为 -3.6%)。
    等于「今天之前最后一根」以前的某根收盘 = 旧值(同 pct.prev_from_bars 的判法)。"""
    o = int(meta.get('gmtoffset') or 0)
    day = lambda ts: time.strftime('%Y-%m-%d', time.gmtime(int(ts) + o))
    today = day(meta.get('regularMarketTime') or rows[-1][0])
    prior = [c for t, c in rows if day(t) < today]
    return any(abs(off / c - 1) < 0.0005 for c in prior[:-1])


def futures_prev(rows, meta, pc, off):
    """fix1224b:Yahoo 连续期货换月后,现价已是新合约、日线前一根还是旧合约——12-24 布油 87.70(3月)÷90.65(2月)=-3.2%,
    同合约前收 88.45 实为 -0.8%。官方前收(range=1d)跟着现价那张合约走,相差 >0.1% 且不是旧值时以它为准(同 pct.pick_prev)。"""
    if off and abs(pc / off - 1) * 100 > 0.1 and not official_stale(rows, meta, off):
        return off
    return pc


NOPREV = []


def quote(sym):
    inj = os.environ.get('COVERAGE_QUOTES')
    if inj:
        q = json.load(open(inj)).get(sym)
        return tuple(q) if q else None
    d = _curl(f'https://query1.finance.yahoo.com/v8/finance/chart/{sym}?interval=1d&range=10d')
    try:
        r = d['chart']['result'][0]
        m = r['meta']
        rows = [(t, c) for t, c in zip(r.get('timestamp') or [], r['indicators']['quote'][0]['close']) if c is not None]
        cl = [c for _, c in rows]
        pc = prev_close(rows, m)
        if pc is not None and sym.endswith('=F'):
            pc = futures_prev(rows, m, pc, prev_close_official(sym))
        if pc is None:
            pc = prev_close_official(sym)
            if pc and rows and official_stale(rows, m, pc):
                pc = None
            if not pc:
                NOPREV.append(sym)
        if not pc:
            return None
        return (m.get('regularMarketPrice') or cl[-1], pc, m.get('instrumentType'), m.get('regularMarketTime'))
    except Exception:
        return None


STALE = []


def stale_min(x):
    """同 pct.stale_min:币安 24hr 行情 closeTime 距今 >30 分钟＝冻结(下架结算/停牌)。没有 closeTime 当新鲜。COVERAGE_NOW_MS 注入回归用。"""
    try:
        ct = int(x['closeTime'])
    except Exception:
        return None
    now = int(os.environ.get('COVERAGE_NOW_MS') or time.time() * 1000)
    age = (now - ct) // 60000
    return age if age > 30 else None


def bn_equity():
    """11-03:币安 TradFi 股票永续(MVLL=2倍做多MRVL的ETF)混在 24hr 表里,被当币报「漏」。
    exchangeInfo 里 underlyingType 不是 COIN 的剔除(11-11 由只剔 EQUITY 扩大:KR_EQUITY 的 SKHYNIX、COMMODITY 的 XAU/CL、
    HK/CN_EQUITY、INDEX、FX、PREMARKET 原先都被当币;主流币线降到 10% 后会误报);注入 COVERAGE_BN_EQUITY=逗号分隔;取不到=不剔(保守)。"""
    inj = os.environ.get('COVERAGE_BN_EQUITY')
    if inj is not None:
        return {x.strip() for x in inj.split(',') if x.strip()}
    if os.environ.get('COVERAGE_BN'):
        return set()
    try:
        d = _curl('https://fapi.binance.com/fapi/v1/exchangeInfo')
        return {x['symbol'] for x in d.get('symbols', []) if x.get('underlyingType') not in (None, 'COIN')}
    except Exception:
        return set()


def coin_mcaps(syms):
    """11-11:热点主流币市值门槛用。CoinGecko /coins/markets?symbols= 批量取,同符号多币取最大市值;1000PEPE 这类去掉倍数前缀。
    注入 COVERAGE_MCAP=json 路径({"ZEC":1.65e10});回归注入了 COVERAGE_BN 却没注入它时返回空(不连网)。取不到的符号不在返回里。"""
    inj = os.environ.get('COVERAGE_MCAP')
    if inj:
        return json.load(open(inj))
    if os.environ.get('COVERAGE_BN') or not syms:
        return {}
    base = {s: re.sub(r'^1(000)+', '', s) for s in syms}
    d = _curl('https://api.coingecko.com/api/v3/coins/markets?vs_currency=usd&per_page=250&symbols=' + ','.join(sorted({b.lower() for b in base.values()})))
    if not isinstance(d, list):
        return {}
    best = {}
    for c in d:
        k = (c.get('symbol') or '').upper()
        if c.get('market_cap'):
            best[k] = max(best.get(k, 0), float(c['market_cap']))
    return {s: best[b] for s, b in base.items() if b in best}


def bn_movers():
    inj = os.environ.get('COVERAGE_BN')
    d = json.load(open(inj)) if inj else _curl('https://fapi.binance.com/fapi/v1/ticker/24hr')
    out = []
    hot = []
    eq = bn_equity()
    if not isinstance(d, list):
        # 10-21 15:53 实测:币安限流返回 {"code":-1003,...} 字典,原逻辑逐字符迭代直接崩;改为标半盲,不得报「币侧漏=0」
        BLIND.append(f'币安24hr取数失败:{str(d)[:120]}')
        return out
    for x in d or []:
        s = x.get('symbol', '')
        if not s.endswith('USDT') or s in eq:
            continue
        try:
            pc, qv = float(x['priceChangePercent']), float(x['quoteVolume'])
        except Exception:
            continue
        _ml = MAJOR.get(s[:-4], (None,))[0]
        _hot = not _ml and qv >= HOT_VOL and HOT_LINE <= abs(pc) < COIN_LINE   # 11-11 用户定:热点主流币(成交≥10亿)±10%,市值门槛下面批量核
        if _hot:
            hot.append((s, pc, qv, x))
            continue
        if (abs(pc) >= COIN_LINE and qv >= 2e7) or (_ml and abs(pc) >= _ml):   # 11-06 用户定 30→50;11-09 BTC/ETH 用 MAJOR 线
            age = stale_min(x)
            if age is not None:   # 10-21:下架结算的合约(EPICUSDT SETTLING)行情冻结,不算过线,单列提示
                STALE.append(f'{s[:-4]}({pc:+.1f}% 已 {age} 分钟没更新)')
                continue
            out.append((s[:-4], pc, qv))
    if hot:   # 11-11:热点主流币另需市值 ≥HOT_MCAP;取不到市值的宁可报过线(记半盲)也不漏
        mc = coin_mcaps([h[0][:-4] for h in hot])
        miss = []
        for s, pc, qv, x in hot:
            sym = s[:-4]
            if stale_min(x) is not None:
                continue
            if sym not in mc:
                miss.append(sym)
                out.append((sym, pc, qv))
            elif mc[sym] >= HOT_MCAP:
                out.append((sym, pc, qv))
        if miss:
            BLIND.append(f'热点主流币市值取不到(按过线报,人工核市值≥{HOT_MCAP / 1e8:g}亿美元):' + ','.join(miss))
    return out



def major_milestones(days=None):
    """11-09:主流大币创 MAJOR_DAYS 天新高/新低也算过线。比较对象=今天与昨天两根币安永续日线的最低/最高 vs 再往前 days 根日线的极值。
    返回 [(sym, '新低'|'新高', 极值, 对照日期)];取数失败记半盲。注入(回归):COVERAGE_KLINES=<json {sym:[[openTime,o,h,l,c],...]}>"""
    days = days or MAJOR_DAYS
    inj = os.environ.get('COVERAGE_KLINES')
    if not inj and os.environ.get('COVERAGE_BN'):   # 回归注入了币安榜却没给 K 线:不联网
        return []
    allk = json.load(open(inj)) if inj else None
    out = []
    for sym in MAJOR:
        k = (allk or {}).get(sym) if allk is not None else _curl(f'https://fapi.binance.com/fapi/v1/klines?symbol={sym}USDT&interval=1d&limit={days + 2}')
        if not isinstance(k, list) or len(k) < days + 2:
            if allk is None:
                BLIND.append(f'{sym} 日线取数失败(阶段新高低未核)')
            continue
        recent, prior = k[-2:], k[-(days + 2):-2]
        lo, hi = min(float(r[3]) for r in recent), max(float(r[2]) for r in recent)
        plo, phi = min(float(r[3]) for r in prior), max(float(r[2]) for r in prior)
        if lo < plo:
            out.append((sym, '新低', lo, datetime.datetime.fromtimestamp(int(prior[0][0]) / 1000).strftime('%m-%d')))
        if hi > phi:
            out.append((sym, '新高', hi, datetime.datetime.fromtimestamp(int(prior[0][0]) / 1000).strftime('%m-%d')))
    return out


# 周报 W49(10000004256「布伦特跌破90」:Yahoo BZ=F 换月串价,实际没破——金十 UKOIL 最低 90.00,12-05 07:00 撤):
#   原油关口与新高低改以 OKX 永续日线(1Dutc)为主、Yahoo 交叉;只 Yahoo 报的进 BLIND 不计,OKX 取不到才退回 Yahoo。
#   金银仍用 Yahoo 期货(本次只修油,金银口径另议)。注入:COVERAGE_MACRO_KLINES 里 'okx:CL=F' 键是 OKX 那条。
OKX_MACRO = {'CL=F': 'CL-USDT-SWAP', 'BZ=F': 'BZ-USDT-SWAP'}


def _yahoo_k(sym):
    j = _curl(f'https://query1.finance.yahoo.com/v8/finance/chart/{sym}?range=6mo&interval=1d')
    try:
        r = j['chart']['result'][0]; q = r['indicators']['quote'][0]
        return [[t * 1000, q['open'][i], q['high'][i], q['low'][i], q['close'][i]] for i, t in enumerate(r['timestamp'])
                if q['low'][i] and q['high'][i] and q['close'][i]]
    except Exception:
        return None


def _okx_k(inst):
    j = _curl(f'https://www.okx.com/api/v5/market/history-candles?instId={inst}&bar=1Dutc&limit=100')
    try:
        return [[int(x[0]), x[1], x[2], x[3], x[4]] for x in reversed(j['data'])]
    except Exception:
        return None


def _milestones(k, step, days):
    """一条日线(旧→新)上的「破整数关口+创 days 根新低/新高」:[(kind, 关口, 极值, 对照日期)];数据不足返回 None。"""
    import math
    if not isinstance(k, list) or len(k) < days + 3:
        return None
    recent, prior, ref = k[-2:], k[-(days + 2):-2], float(k[-3][4])
    lo, hi = min(float(x[3]) for x in recent), max(float(x[2]) for x in recent)
    plo, phi = min(float(x[3]) for x in prior), max(float(x[2]) for x in prior)
    since = datetime.datetime.fromtimestamp(int(prior[0][0]) / 1000).strftime('%m-%d')
    out = []
    # retro1119:报「击穿的最深一档」而非 ref 下方第一档——11-19 金价从 3853 跌到 3694 同时破 3800/3700,
    # 原写法报「跌破3800」,对上了已过期的 3859(3800 题),3700 新题靠人工补
    if lo < plo:
        lv = (math.floor(lo / step) + 1) * step
        if lo < lv <= ref:
            out.append(('新低', lv, lo, since))
    if hi > phi:
        lv = (math.ceil(hi / step) - 1) * step
        if ref <= lv < hi:
            out.append(('新高', lv, hi, since))
    return out


def macro_milestones(days=None):
    """11-18:大宗宏观资产「破整数关口+创 days 天新低/新高」。recent=今天与昨天两根日线,prior=再往前 days 根;
    ref=recent 之前那根的收盘。新低且 (最低价, ref] 之间有 step 的整数倍 → 过线;新高同理。
    返回 [(sym, '新低'|'新高', 关口, 极值, 对照日期)]。注入(回归):COVERAGE_MACRO_KLINES=<json {sym:[[ts,o,h,l,c],...]}>"""
    days = days or MAJOR_DAYS
    inj = os.environ.get('COVERAGE_MACRO_KLINES')
    if not inj and (os.environ.get('COVERAGE_BN') or os.environ.get('COVERAGE_KLINES')):   # 回归跑别的段:不联网
        return []
    allk = json.load(open(inj)) if inj else None
    out = []
    for sym, (step, _) in MACRO.items():
        ky = allk.get(sym) if allk is not None else _yahoo_k(sym)
        my = _milestones(ky, step, days)
        if sym in OKX_MACRO:
            ko = allk.get('okx:' + sym) if allk is not None else _okx_k(OKX_MACRO[sym])
            mo = _milestones(ko, step, days)
            if mo is not None:
                for kd, lv, ex, since in mo:
                    out.append((sym, kd, lv, ex, since))
                for kd, lv, ex, _ in my or []:
                    if not any(kd == a and lv == b for a, b, _, _ in mo):
                        MBLIND.append(f'{sym} 只有 Yahoo 显示{kd}关口 {lv:g}(极值 {ex:g}),OKX {OKX_MACRO[sym]} 没破——疑换月串价,不计')
                continue
            if allk is None or my is not None:
                MBLIND.append(f'{sym} OKX 日线取数失败,退回 Yahoo 期货(可能换月串价,建题前用金十/OKX 核)')
        if my is None:
            if allk is None:
                MBLIND.append(f'{sym} 日线取数失败(关口新高低未核)')
            continue
        for kd, lv, ex, since in my:
            out.append((sym, kd, lv, ex, since))
    return out


def _dir(title):
    up, dn = bool(re.search(r'涨|走高|飙', title or '')), bool(re.search(r'跌|走低|下挫', title or ''))
    return 1 if up and not dn else (-1 if dn and not up else 0)


def _note_dir(note):
    """弃建备注的方向:原因段里第一个带符号的百分数(-30.63%)定方向,没有就看涨/跌字;都没有或都有=0 不判。"""
    seg = note.split('|', 2)[2] if note.count('|') >= 2 else note
    m = re.search(r'(?<![\d.])([+-])\d+(?:\.\d+)?%', seg)
    if m:
        return 1 if m.group(1) == '+' else -1
    return _dir(seg)


def created_notes(hours=48):
    """{真实题号: 建题备注}。11-05:板块题把样本写在备注(NBIS/ALAB/LITE…),同名代币的题关键词只留公司名(DASH→DoorDash),
    对账只看关键词+标题就报漏;股票对账把建题备注一并当草堆。COVERAGE_CNOTES 注入 json {id: note}。"""
    inj = os.environ.get('COVERAGE_CNOTES')
    if inj:
        return json.load(open(inj))
    if os.environ.get('COVERAGE_QUOTES'):
        return {}
    try:
        import ledger
        rs = ledger.rows()
        cut = int((time.time() - hours * 3600) * 1000)
        return {rid: r[4] for ts, rid, r in ledger.created(rs, since_ms=cut)}
    except Exception:
        return {}


ASIA_IDX = {'^KS11', '^N225', '^HSI', '^TWII', 'HSTECH.HK'}

def _caps():
    """12-16 复盘(NVDA 收跌3.6%、ANT 收涨4.9% 在 12-15 美股收盘后就够格,07:00/09:40 两轮都没建,15:15 才补):
    有诱因单名门槛分档(市值前10 3% / bigcap 5%),对账只看 ±10% 抓不到。名单内的票按各自门槛进对账——
    过线就要么有题、要么写「弃建|<代码>|<理由,如无诱因>|<日期>」。名单与门槛单点在 megacap.json / bigcap.json。"""
    out = {}
    for f, key in (('bigcap.json', 'floor_pct'), ('megacap.json', 'floor_pct')):
        try:
            d = json.load(open(os.environ.get('COVERAGE_' + f.split('.')[0].upper()) or os.path.join(D, f), encoding='utf-8'))
        except Exception:
            continue
        line = float(d.get(key) or (3 if f.startswith('mega') else 5))
        for sym, al in (d.get('names') or {}).items():
            out[sym] = (line, {a.lower() for a in al if len(a) >= 3 or re.search(r'[\u4e00-\u9fff]{2}', a)})
    return out


CAPS = _caps()
SESSION = {}   # 美股个股 → 本次行情所在交易日(美东,Yahoo regularMarketTime)


def _today_cst():
    now = int(os.environ.get('COVERAGE_NOW_MS') or time.time() * 1000) / 1000
    return time.strftime('%Y-%m-%d', time.gmtime(now + 8 * 3600))


def _et_date(ts, shift_h=0):
    try:
        from zoneinfo import ZoneInfo
        d = (datetime.datetime.fromtimestamp(ts, ZoneInfo('America/New_York')) - datetime.timedelta(hours=shift_h)).date()
    except Exception:
        d = (datetime.datetime.utcfromtimestamp(ts) - datetime.timedelta(hours=4 + shift_h)).date()
    while d.weekday() >= 5:
        d -= datetime.timedelta(days=1)
    return d


def topic_us_day(t):
    """建题时刻归属的美股交易日(同 topic._us_day:美东时间减 4 小时取日期,周末归周五)。取不到返回 None。"""
    try:
        return _et_date(datetime.datetime.strptime(t['created_at'], '%Y-%m-%d %H:%M:%S').timestamp(), 4)
    except Exception:
        return None


def covered(sym, names, live, notes, pct=None, line=None, cnotes=None, idx=False, title_only=False, session_day=None):
    """pct 给了就比方向(10-22 复盘:AGT 当日 +34% 被匹配到 10-21『AGT 24小时跌35%』算有题,漏建被盖住)——
    题目标题只含涨(或只含跌)且与当前涨跌方向相反,不算有题;涨跌都含或都不含的不判。"""
    keys = {sym.lower(), sym.split('.')[0].lower()} | {n for n in names if len(n) >= 3 or re.search(r'[\u4e00-\u9fff]{2}', n)}
    if re.fullmatch(r'\d+\.[A-Z]+', sym):                      # 0992.HK ↔ 992.HK(10-15 弃建写成 992.HK 对账认不出)
        keys |= {sym.lstrip('0').lower(), sym.split('.')[0].lstrip('0').lower()}
    def _hit(k, hay):
        # 11-06 复盘:「纳指100」里的「纳指」被 (?![a-z0-9]) 挡掉(后面跟数字)——中文名不需要 ascii 边界
        if re.search(r'[\u4e00-\u9fff]', k):
            return k in hay
        return re.search(r'(?<![a-z0-9])' + re.escape(k) + r'(?![a-z0-9])', hay) is not None
    for t in live:
        # 11-06 复盘:QQQ +2.6% 被『纳斯达克批准INJ质押ETF上市』(crypto 题,交易所名)算有题——指数只认 tradfi 题
        if idx and (t.get('domain') or '').lower() == 'crypto':
            continue
        # 12-18 15:15 复盘:AMD 12-17 收涨 11.6% 在 07:00/09:40 被 12-16 23:14 建的「SOXX盘中涨5.1%」(关键词列了 AMD)算有题,
        # 前一交易日的题盖住了当天的行情,到 15:15 旧题出窗口才报漏。美股个股行:建于本次行情所在交易日之前的题不算覆盖
        if session_day is not None:
            _td = topic_us_day(t)
            if _td is not None and _td < session_day:
                continue
        hay = ((t.get('keywords') or '') + ' ' + (t.get('title') or '') + ' ' + (t.get('original_title') or '') + ' '
               + ((cnotes or {}).get(str(t['id'])) or '')).lower()
        if title_only:
            # 12-17 07:00 轮:大盘股 NVDA/MU 被关键词里顺带写了英伟达/MU 的台股题、SOXX 题算成有题——大盘股只认题面写了它
            hay = ((t.get('title') or '') + ' ' + (t.get('original_title') or '')).lower()
        if any(_hit(k, hay) for k in keys):
            d = _dir(t.get('title') or t.get('original_title'))
            if pct is not None and d and d * pct < 0:
                continue
            return '有题', str(t['id'])
    for n in notes:
        low = n.lower()
        if any(re.search(r'弃建[|｜]' + re.escape(k) + r'(?![a-z0-9])', low) for k in keys):   # 11-05:P 被『弃建|PWR』前缀盖住
            # 12-19 16:00 自审:BTDR 12-18 收涨 12% 被 12-17 写的『弃建|BTDR|回落线内+10.3→<10%』盖住,07:00 报已处置、漏到下午。
            # 同 retro1218 的题面规则:美股个股行只认本次行情所在交易日及之后写的弃建
            if session_day is not None and n in NOTE_TS and _et_date(NOTE_TS[n] / 1000, 4) < session_day:
                continue
            # 10-23 复盘:AKE 当日 +40% 被匹配到 10-22『弃建|AKE|…-30.63%…』,漏建被盖住——弃建记录也比方向
            if pct is not None and _note_dir(n) * pct < 0:
                continue
            # 10-31 复审:SNDK 收盘 -13.5% 被前一天『弃建|SNDK|盘后跌8.9%…<10%』盖住——弃建时还没过线、现在过线了,
            # 弃建理由(未达线)已不成立,须重判;弃建时就已过线的(AKE -30.6% 弃建、现 -35%)照算已处置
            _nums = [abs(float(x)) for x in re.findall(r'(?<![<>≥≤＜＞\d.])[-+]?\d+(?:\.\d+)?(?=%)', n)]   # 「<10%」是线不是读数
            if line and pct is not None and _nums and max(_nums) < line <= abs(pct):
                # retro1123:矿企/TSLA 弃建备注里引的是 BTC +4.5%、纳指 +5.9%(别的标的),被当成本标的「弃建时未过线」静默不认,重写两趟——报漏时说明原因
                REJECT_WHY[sym] = f'有弃建但备注里最大读数 {max(_nums):g}% < 线 {line:g}%,按「弃建时未过线」不认;若那是别的标的的数,补写本标的现读数'
                continue
            # 11-06 用户点名(美股指数大跌是重点题,不要漏):SPY 收跌 4.4% 被前晚盘中 -2.7% 写的『弃建|SPY』盖住——
            # 指数的弃建只在当时读数与现读数相差 ≤1 个百分点时算数,行情明显扩大就得重判(多半该建)
            if idx and pct is not None and (not _nums or abs(pct) - max(_nums) > 1.0):
                continue
            # 11-11 复盘:台股今收 +3.6% 被 11-10 的『弃建|台股加权|Yahoo 显示+7.6%系前收取错…今收+2.5%…|2026-11-10』盖住——
            # 备注里引的错读数(7.6)当了 max,≤1pp 闸失效。亚洲指数每天一个交易日:弃建只认备注日期=今天(北京时间)的
            if idx and sym in ASIA_IDX:
                _d = re.search(r'[|｜]\s*(\d{4}-\d{2}-\d{2})\s*$', n.strip())
                if _d and _d.group(1) != _today_cst():
                    continue
            return '弃建', n[:40]
    return None, None


def sticky_misses(log_rows, day_start_ms, current):
    """10-17 复盘(ZEREBRO):20:35 报 -30.0% 漏,我没处理;下一次对账它掉回 -28% 就从漏表里消失,再没人提醒。
    今日早前报过「漏」、之后没再出现 有题/弃建、且这次不在过线表里的标的 → 返回 [(kind, sym, 最后一次涨跌幅)],仍算漏。"""
    last = {}
    for r in log_rows:
        if len(r) < 5 or not r[0].isdigit() or int(r[0]) < day_start_ms:
            continue
        last[(r[1], r[2])] = (r[4], r[3])
    return [(k, s, float(x)) for (k, s), (v, x) in last.items() if v == '漏' and (k, s) not in current]


def main():
    a = sys.argv[1:]
    hours = float(a[a.index('--hours') + 1]) if '--hours' in a else 36
    tp = b0()
    live = [t for t in tp if t.get('status') == 0 and age_h(t) <= hours]
    import ledger
    cut = int((time.time() - hours * 3600) * 1000)
    notes = [r[4] for r in ledger.rows() if r[0] >= cut and r[1] == 'note' and '弃建' in r[4]]
    sh = stock_hours(hours, int(os.environ.get('COVERAGE_NOW_MS') or time.time() * 1000) / 1000)
    live_s = [t for t in tp if t.get('status') == 0 and age_h(t) <= sh]
    cut_s = int((time.time() - sh * 3600) * 1000)
    notes_s = [r[4] for r in ledger.rows() if r[0] >= cut_s and r[1] == 'note' and '弃建' in r[4]]
    for r in ledger.rows():
        if r[0] >= cut_s and r[1] == 'note' and '弃建' in r[4]:
            NOTE_TS[r[4]] = max(NOTE_TS.get(r[4], 0), r[0])
    rows = []
    u = universe(tp, hours)
    _yh = [s for s in yh_movers() if s not in u]
    for s in _yh:
        u[s] = set()
    for s in CAPS:
        u.setdefault(s, set())
    if _yh:
        print(f'   全市场榜补入对账池 {len(_yh)} 只(不在矩阵/名单/看板里):' + ','.join(_yh[:20]))
    with ThreadPoolExecutor(8) as ex:
        qs = dict(zip(u, ex.map(quote, list(u))))
    for sym, q in qs.items():
        if not q or q[2] not in (None, 'EQUITY') or not q[1]:
            continue
        x = (q[0] / q[1] - 1) * 100
        if len(q) > 3 and q[3] and '.' not in sym:
            SESSION[sym] = _et_date(int(q[3]))
        if abs(x) >= 10:
            rows.append(('股', sym, x, u[sym]))
        elif sym in CAPS and abs(x) >= CAPS[sym][0]:
            rows.append(('大盘股', sym, x, set(u[sym]) | CAPS[sym][1]))
    for sym, (thr, nm) in IDX.items():
        q = quote(sym)
        if q and q[1]:
            x = (q[0] / q[1] - 1) * 100
            if abs(x) > 40:   # 11-05 SOXX 3 拆 1,Yahoo 前收未复权报 -69.7%——指数/ETF 单日 >40% 当拆股口径错位,不算过线
                print(f'⏸ {sym} 读数 {x:+.1f}% 疑似拆股前收未复权,不计入')
            elif abs(x) >= thr:
                rows.append(('指数', sym, x, set(nm)))
    qvs = {}
    for sym, pc, qv in bn_movers():
        rows.append(('币', sym, pc, set(MAJOR.get(sym, (0, set()))[1])))
        qvs[sym] = qv
    _ms = {}
    for sym, kd, lvl, since in major_milestones():
        if not any(r[0] == '币' and r[1] == sym for r in rows):   # 幅度已过线的不重复列
            rows.append(('币', sym, -0.001 if kd == '新低' else 0.001, set(MAJOR[sym][1])))
        _ms[sym] = f'{kd} {lvl:g}(对照 {since} 起 {MAJOR_DAYS} 天)'
    _mlv = {}
    for sym, kd, lv, ext, since in macro_milestones():
        rows.append(('大宗', sym, -0.001 if kd == '新低' else 0.001, set(MACRO[sym][1])))
        _mlv[sym] = lv
        _ms[sym] = f'{"跌破" if kd == "新低" else "站上"}{lv:g}关口·{kd} {ext:g}(对照 {since} 起 {MAJOR_DAYS} 天)'
    n_t = n_d = n_m = 0
    _cn = created_notes()
    now = int(time.time() * 1000)
    out = []
    for kind, sym, x, names in sorted(rows, key=lambda r: -abs(r[2])):
        _lv, _nt = (live, notes) if kind == '币' else (live_s, notes_s)
        if kind == '大宗' and sym in _mlv:
            # retro1119:大宗关口行只认标题写了这一档的题——旧关口题(3859 跌破3800)不算覆盖新关口 3700。
            # 不排除已过期题:recent 窗含昨天,昨天破关口建的题今天过期了仍算已处置(试过排除,11-18 白银 3869 被误报漏)
            _lvs = f'{_mlv[sym]:g}'
            _lv = [t for t in _lv if _lvs in ((t.get('title') or '') + (t.get('original_title') or ''))]
        _line = (MAJOR[sym][0] if kind == '币' and sym in MAJOR else None) or (HOT_LINE if kind == '币' and qvs.get(sym, 0) >= HOT_VOL else None) \
            or {'股': 10, '币': COIN_LINE}.get(kind) or (CAPS[sym][0] if kind == '大盘股' else None) or IDX.get(sym, (None,))[0]
        v, ref = covered(sym, names, _lv, _nt, x, _line, _cn if kind == '股' else None, idx=(kind == '指数'), title_only=(kind == '大盘股'),
                         session_day=SESSION.get(sym) if kind in ('股', '大盘股') else None)
        if sym in _ms and kind in ('币', '大宗'):
            ref = ((ref or '') + ' ' + _ms[sym]).strip()
        if not v and kind == '币' and qvs.get(sym, 1e9) < LOWVOL:
            # v3.7.9(10-21 用户定):无诱因的币 24h 合约成交 <1 亿默认弃建,不算漏;有诱因/硬事件的照建(对账看不出诱因,只提示)
            v, ref = '低量弃建', f'成交{qvs[sym] / 1e8:.2f}亿<1亿·无诱因默认不建(有诱因/硬事件仍要建)'
        if v == '有题':
            n_t += 1
        elif v in ('弃建', '低量弃建'):
            n_d += 1
        else:
            n_m += 1
        out.append((kind, sym, x, v or '漏', ref or ('' if v else REJECT_WHY.get(sym, ''))))
    _lr = ledger.rows()
    for ek, t0, syms, hl in news_events(hours):
        v, ref = news_covered(ek, t0, syms, tp, _lr)
        if v == '有题':
            n_t += 1
        elif v == '弃建':
            n_d += 1
        else:
            n_m += 1
        _at = time.strftime('%m-%d %H:%M', time.localtime(t0))
        out.append(('突发', ek, 0.0, v or '漏', f'{(ref + " ") if ref else ""}「{hl}」{_at} 标的:{",".join(x[0] for x in syms) or "无"}'.strip()))
    try:
        _rows = [l.rstrip('\n').split('\t') for l in open(LOG, encoding='utf-8')]
    except FileNotFoundError:
        _rows = []
    _d0 = int(time.mktime(time.strptime(time.strftime('%Y-%m-%d'), '%Y-%m-%d')) * 1000)
    _nm = {(r[0], r[1]): r[3] for r in rows}
    for kind, sym, x in sticky_misses(_rows, _d0, {(o[0], o[1]) for o in out}):
        if kind == '突发':   # 事件按窗口对账,出窗口不再追
            continue
        # 12-16 09:40 复盘:这里原来不传名字(set()),^TWII 只认「^twii」字样,中文名建的台股题 10000004373 一直报漏;
        # 名字按主循环同一套来源补(本轮行/IDX/MAJOR/MACRO/超大盘名单),窗口与主循环一致(币用 36h,其余用股票窗)
        names = set(_nm.get((kind, sym)) or ()) | set(IDX.get(sym, (0, ()))[1]) | set(MAJOR.get(sym, (0, ()))[1]) \
            | set(MACRO.get(sym, (0, ()))[1]) | set(CAPS.get(sym, (0, ()))[1])
        _lv, _nt = (live, notes) if kind == '币' else (live_s, notes_s)
        v, ref = covered(sym, names, _lv, _nt, idx=(kind == '指数'), title_only=(kind == '大盘股'))
        if v == '弃建':
            n_d += 1
        elif v == '有题':
            n_t += 1
        else:
            n_m += 1
        out.append((kind, sym, x, v or '漏', ref or '今日早前报漏·现已回落线内仍未处置'))
    with open(LOG, 'a', encoding='utf-8') as f:
        for kind, sym, x, v, ref in out:
            f.write(f'{now}\t{kind}\t{sym}\t{x:+.1f}\t{v}\t{ref}\n')
    for kind, sym, x, v, ref in out:
        mark = '🚨' if v == '漏' else '✔'
        print(f'{mark} {kind} {sym} → {v} {ref}' if kind == '突发' else f'{mark} {kind} {sym} {x:+.1f}% → {v} {ref}')
    if n_m:
        print('   处置:逐条 topic.py create 建,或 log-action.sh note - 留档 "弃建|<标的>|<原因>|<日期>",重跑到 漏=0')
        if any(o[0] in ('股', '大盘股') and o[3] == '漏' for o in out):
            print('   个股行:先查原因,查到才建;只有涨跌幅的单只股票不进榜单(12-25 用户定)——没原因、没有同板块同向可并、也没创近期新高/新低 → 写弃建,带现读涨跌幅')
        if any(o[0] == '突发' and o[3] == '漏' for o in out):
            print('   突发行:按 gates 双要素判;不建就写 "弃建|<event_key>|<原因,如价格未过线/非看板范围>|<日期>"')
    if NEWS_NOTE:
        print('⏸ 突发对账:' + ';'.join(NEWS_NOTE))
    if STALE:
        print('⏸ 冻结合约不算过线(行情超过 30 分钟没更新,多半下架结算/停牌;要写这个币改用现货或 Gate 实测):' + '、'.join(STALE))
    if NOPREV:
        print('⚠️ 前收不可信,没对账(雅虎缺前一天收盘,官方前收又取不到或是旧值):' + '、'.join(sorted(set(NOPREV))) + ' ——逐个用金十/长桥查前一天收盘,pct.py calc <现价> <前收> 算完按线判')
    if BLIND:
        print('⚠️ 半盲:' + ';'.join(BLIND) + ' ——币侧未对账,隔几分钟重跑,不得据此报漏=0')
    if MBLIND:
        print('⚠️ 大宗半盲:' + ';'.join(MBLIND) + ' ——只关大宗关口这一项(以 OKX 为准、只 Yahoo 破的不计;取数失败的建题前用金十/OKX 核),不是币侧未对账,不必为此重跑')
    print(f'COVERAGE: 过线={len(out)} 有题={n_t} 弃建={n_d} 漏={n_m}' + (' 半盲=币' if BLIND else '') + (' 半盲=大宗' if MBLIND else ''))
    sys.exit(2 if n_m else 0)


if __name__ == '__main__':
    main()
