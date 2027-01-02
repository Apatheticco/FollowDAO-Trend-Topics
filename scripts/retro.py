#!/usr/bin/env python3
"""retro.py — 学习闭环:干一轮 → 记错 → 每晚复盘 → 修 → 次日开跑先读 → 每周验证有没有学会(v3.7.2,用户 10-15 定)。

为什么:错误原本散在 6 处(复审员挑战/自审发现/纠错-自纠/工具拦截/下游错标/漏建),只有单轮自审与周报,
没有「每天」这一层;复盘靠用户提醒才做(10-15 当天 8 个错里 4 个是用户推着修的),改完也不验证——
撤题 rc 记错 10-14(VCSEL)、10-15(硬件板块)连犯两天,没有任何环节看得见「这是重犯」。

授权(用户 10-15):每晚复盘里,脚本/测试用例/数据层的修复我可以直接改,前提是 run-tests 全过且补一条能拦住同类错的用例;
规则文字的改动只起草,用 ask.py 发群等用户批(默认不合入)。

用法:
  retro.py collect                 从 7 个来源抽错误(第 7 个＝盲审分歧,retro1130),增量写 errors.tsv(去重,可反复跑)
  retro.py day [YYYY-MM-DD]        当日复盘:按错类分组 + 历史重犯次数 + 是否修过 + 修后是否又犯 → retro/<日期>.md
  retro.py fix <错类> <层:用例|脚本|规则|数据|预期> "<修了什么/在哪>"   登记一次修复(fixes.tsv);
                                   「预期」只给工具拦截类:写前当轮拦下并给出改法、判定不再加层,此后该类记 🟢 不计重犯(retro1130)
  retro.py tag <错误id> <错类>      人工改错类(启发式分错了时)
  retro.py brief                   次日首扫 §0 读:最近一份复盘的「今天注意」
  retro.py week [天数=7]           学习有效性:每个修过的错类,修复后又犯几次(周报 ⑨)
  retro.py prune [天数=30]         减法候选(v3.7.22,用户 11-03 定):零拦截/多靠豁免/反复拦下未修/越修越多,day 末尾也会打印
  retro.py shadow restore|delete <检查名> ["说明"]   影子退役收尾(12-01):day 自动把零拦截满 30 天的检查放进影子期,
                                   满 14 天 0 命中自动开问默认删除;有命中的复核后 restore 恢复拦截,删完代码记 delete
错类 = 来源·子类,如「复审挑战·撤因码」「复审挑战·数字」「工具拦截·涨跌幅不符」「漏建」「下游错标」「盲审·多撤·<撤因码>」。
注入(回归):ACTIONS REJ UNLOGGED DOWNSTREAM_LOG COVERAGE_LOG BLIND_DISAGREE BLIND_RELABEL BLIND_DIR ERRORS FIXES RETRO_DIR CHECK_HITS GATE_USAGE GATES。
"""
import os, re, sys, time, json, glob, hashlib, datetime, collections

D = os.path.expanduser('~/.trend-scout')
sys.path.insert(0, D)


def _kind(msg):
    """11-04 复盘:拦截消息直接截前 20 字当错类,带题号/引号内容/数字的同类拦截被拆成多类
    (「13827 10 分钟内…」「标题「24小时涨41%」与币安现读…」「tradfi 单名涨跌 4.8% < 5」)。去掉这些再截。"""
    k = msg.split(':')[0].split('：')[0]
    k = re.sub(r'^\d{4,}\s*', '', k)
    k = re.sub(r'「[^」]*」', '「…」', k)
    k = re.sub(r'[+-]?\d+(?:\.\d+)?', 'N', k)
    return k[:20] or '未知'


def _p(env, name):
    return os.environ.get(env) or os.path.join(D, name)


ERR = _p('ERRORS', 'errors.tsv')
FIX = _p('FIXES', 'fixes.tsv')
RD = _p('RETRO_DIR', 'retro')

# 子类启发式:按备注关键词归类(分错了用 tag 改)。顺序=优先级。
SUBCLASS = [
    # retro0101:更正时刻笔误「首报时间应为12-31 21:47,误写成19:47」被「应为」抢归撤因码(15128)——时刻/数字笔误先归数字
    ('数字', r'应为[^;；。]{0,12}\d{1,2}:\d{2}|误写成\s*\d'),
    ('撤因码', r'\brc\b|撤因|reason_code|分类|码不贴|应记 |应为'),
    ('价格腿', r'价格腿|价格反应|缺价格'),
    ('数字', r'舍入|四舍五入|计数|算错|算成|写成\d|数字不符|数字错'),   # 不认单独的「%」:几乎每条备注都带百分数
    ('归因', r'归因|借源|因果|原因|同句源'),
    ('时效口径', r'盘中|收盘|过期|窗口|时段|口径'),
    ('重复碎片', r'重复|碎片|同标的'),
    ('流程', r'先写|并行|同批|漏办|没跑|顺序|落账'),
]


def _fmt_day(ms):
    return time.strftime('%Y-%m-%d', time.localtime(int(ms) / 1000))


def _sub(text):
    for name, pat in SUBCLASS:
        if re.search(pat, text):
            return name
    return '其他'


def _tsv(path):
    if not os.path.exists(path):
        return []
    return [l.rstrip('\n').split('\t') for l in open(path, encoding='utf-8') if l[:1].isdigit()]


def _eid(*parts):
    return hashlib.sha1('|'.join(str(x) for x in parts).encode()).hexdigest()[:10]


GATE_NAME = {'闸1': '闸1归因', '闸2': '闸2双要素', '闸3': '闸3疑问句', '闸4': '闸4时段', '闸5': '闸5数字', '闸6': '闸6板块'}
TAG_RE = re.compile(r'^(\d+)\|处置有误\|\s*\[(闸[1-6]|撤因码|漏送|前台不一致|豁免误用)\]')


def _review_tags():
    """{题id: [(复审 run_ts, 标签)]},从归档的复审员输出(reports/review-<run_ts>.md)读「处置有误」行的依据标签(12-01 起模板要求带)。"""
    rd = os.environ.get('REPORTS_DIR') or os.path.join(D, 'reports')
    out = collections.defaultdict(list)
    for f in glob.glob(os.path.join(rd, 'review-*.md')):
        m = re.search(r'review-(\d+)\.md$', f)
        if not m:
            continue
        try:
            for l in open(f, encoding='utf-8'):
                t = TAG_RE.match(l)
                if t:
                    out[t.group(1)].append((int(m.group(1)), t.group(2)))
        except OSError:
            pass
    return out


def _review_tag(tid, ts, note, tags):
    """12-01 学习回路 review 第 6 条:复审挑战按依据标签分错类(闸1~6/撤因码/漏送/前台不一致/豁免误用),取不到再退回备注正则。
    先看我落账的备注里有没有抄标签,再看该题在挑战之前最近一份复审输出里的标签。"""
    m = re.search(r'\[(闸[1-6]|撤因码|漏送|前台不一致|豁免误用)\]', note or '')
    tag = m.group(1) if m else None
    if not tag:
        cand = [x for x in tags.get(str(tid), []) if x[0] <= int(ts)]
        tag = max(cand)[1] if cand else None
    return GATE_NAME.get(tag, tag) if tag else None


def gather():
    """[(ts, eid, 错类, 题id, 摘要, 来源)]"""
    import ledger
    out = []
    tags = _review_tags()
    for r in ledger.rows():
        ts, act, tid, rc, note = r[0], r[1], r[2], r[3], r[4]
        if rc == '复审员挑战' and re.search(r'成立', note) and not re.search(r'不成立', note):
            out.append((ts, _eid('rv', ts, tid), '复审挑战·' + (_review_tag(tid, ts, note, tags) or _sub(note)), tid, note[:160], '复审员'))
        elif rc == '自审发现' and not routine_self(note):   # 10-15 retro:七查例行留痕不是错误,曾被误归「价格腿」;11-25 带轮次前缀(「23:00轮自审七查」)也认
            out.append((ts, _eid('self', ts, tid), '自审发现·' + _sub(note), tid, note[:160], '自审'))
        elif act == 'update' and rc == '纠错-自纠':
            out.append((ts, _eid('fix', ts, tid), '纠错·' + _sub(note + r[5]), tid, (r[5] or note)[:160], '纠错-自纠'))
    for p in _tsv(_p('REJ', 'actions-rejected.tsv')):
        msg = p[1] if len(p) > 1 else ''
        kind = _kind(msg)
        out.append((int(p[0]), _eid('rej', p[0]), '工具拦截·' + kind, p[3] if len(p) > 3 else '', msg[:160], '工具拦截'))
    for p in _tsv(_p('UNLOGGED', 'actions-unlogged.tsv')):
        out.append((int(p[0]), _eid('unl', p[0]), '看板已写未落账', p[3] if len(p) > 3 else '', (p[1] if len(p) > 1 else '')[:160], '未落账'))
    _dl = _tsv(_p('DOWNSTREAM_LOG', 'downstream.log.tsv'))
    _fa = {}                                     # 11-10:登记过「误报更正」的题,更正之前的错标行是检测器判错,不算错误
    for p in _dl:
        if len(p) >= 4 and p[3] == '误报更正':
            _fa[p[2]] = max(_fa.get(p[2], 0), int(p[0]))
    for p in _dl:
        if len(p) >= 4 and p[3] in ('错标', '域不符') and int(p[0]) > _fa.get(p[2], 0):
            out.append((int(p[0]), _eid('ds', _fmt_day(p[0]), p[2], p[3]), '下游错标', p[2], (p[4] if len(p) > 4 else '')[:160], '下游回读'))
    # 漏建:同一天同一标的只要有一次对账报「漏」就算一次(最后补上了也算——对账抓到的是本该自己发现的漏)
    for p in _tsv(_p('COVERAGE_LOG', 'coverage.log.tsv')):
        if len(p) >= 5 and p[4] == '漏':
            out.append((int(p[0]), _eid('cov', _fmt_day(p[0]), p[2]), '漏建', p[2], f'{p[1]} {p[2]} {p[3]}%', '漏建对账'))
    return out + blind_errors()


def _blind_context_rcs():
    """要附背景才判得了的撤因码,与 blind-audit.py 的 CONTEXT 同源(读不到时用 11-30 的三个)。"""
    try:
        import importlib.util as u
        sp = u.spec_from_file_location('blind_audit', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'blind-audit.py'))
        m = u.module_from_spec(sp)
        sp.loader.exec_module(m)
        return tuple(m.CONTEXT)
    except Exception:
        return ('重复', '反转错向', '事实错误')


_BC = {}


def _blind_ctx():
    if not _BC:
        import ledger
        cull = {}
        for r in ledger.rows():
            if r[1] == 'cull' and r[2] not in ('-', ''):
                m = re.match(r'\s*(?:判据=)?\s*『([^』]+)』', r[4] or '')
                cull[str(r[2])] = (r[3], m.group(1).strip() if m else None)
        _BC.update(cull=cull, bd=_p('BLIND_DIR', 'blind'), samples={}, ctx=_blind_context_rcs())
    return _BC


def classify_blind(wk, tid, you):
    """一道盲审分歧 → (错类, 说明)。you 取「撤」「留」或「你=撤」「你=留」。qualify.py 资格线①也用这个口径扣掉抽样口径。
    你=撤 生产=留 → 盲审·少撤
    你=留 生产=撤 → 不是我撤的 / 撤题时题面≠抽样题面(撤后被系统改写) / 撤因要背景但抽样没附 → 盲审·抽样口径
                  → 其余 → 盲审·多撤·<撤因码>(按撤因码分组,看是哪条规则偏严)"""
    c = _blind_ctx()
    if str(you).endswith('撤'):
        return '盲审·少撤', ''
    tid = str(tid)
    if tid not in c['cull']:
        return '盲审·抽样口径', '非我撤(后台/团队隐藏)'
    rc, ct = c['cull'][tid]
    if wk not in c['samples']:
        try:
            c['samples'][wk] = {str(x['id']): x for x in json.load(open(os.path.join(c['bd'], f'{wk}.json'), encoding='utf-8'))['items']}
        except (OSError, ValueError, KeyError, TypeError):
            c['samples'][wk] = {}
    it = c['samples'][wk].get(tid) or {}
    st = it.get('title')
    if ct and st and ct != st:
        return '盲审·抽样口径', f'撤时『{ct[:30]}』≠抽样题面'
    if rc.startswith(c['ctx']) and not it.get('context'):
        return '盲审·抽样口径', f'撤因{rc}要背景才判得了,抽样没附'
    return '盲审·多撤·' + rc, ''


def blind_errors():
    """retro1130:盲审分歧(用户每周只看题面判留/撤,唯一的外部真值)接进每晚复盘——此前只进周报规则梳理,
    每晚复盘看不到「多撤/少撤」。先把不是生产判错的抽样口径问题分出来,否则会把抽样误差读成规则偏严
    (11-30 架构 review 就把 W42–W48 的 19 道「你留生产撤」读成了系统性多撤;逐条核撤题时题面后,真判断分歧只剩 7 道)。
    分类口径见 classify_blind。"""
    dis = _tsv(_p('BLIND_DISAGREE', 'blind-disagree.tsv'))
    out = []
    for p in dis:
        if len(p) < 5:
            continue
        wk, tid, you, title = p[1], p[2], p[3], (p[6] if len(p) > 6 else '')
        cls, why = classify_blind(wk, tid, you)
        text = f'{wk} {you}/{p[4]}' + (f' [{why}]' if why else '') + f' {title}'
        out.append((int(p[0]), _eid('blind', wk, tid), cls, tid, text[:160], '盲审'))
    return out


def blind_settle(errs):
    """12-27(用户「修」):用户事后改判过的盲审题(blind-relabel.tsv)不再算判错。12-26 复盘把 W52 已改判的 3 道和题面写错的 1 道
    记成「重犯,未修」、又列回周报要用户裁——改判表只有 eval-build.py 读,这里没读。errors.tsv 只追加,所以读时改类。
    新判与生产一致 → 盲审·已改判;新判「题面错」 → 盲审·抽样口径;仍与生产不一致 → 不动(还是真分歧)。
    不改 classify_blind:盲审一致率照当时作答算。"""
    for p in _tsv(_p('BLIND_RELABEL', 'blind-relabel.tsv')):
        e = errs.get(_eid('blind', p[1], p[2])) if len(p) >= 4 else None
        if not e:
            continue
        m = re.search(r'生产=(留|撤)', e['text'])
        if p[3] == '题面错':
            e['cls'] = '盲审·抽样口径'
        elif m and p[3] == m.group(1):
            e['cls'] = BLIND_SETTLED


def load_errors():
    rows = _tsv(ERR)
    tags = {}
    errs = {}
    for r in rows:
        if len(r) >= 3 and r[1] == 'TAG':
            tags[r[2]] = r[3]
        elif len(r) >= 7:
            if r[5] == '自审' and routine_self(r[4]):   # 11-25:已入册的例行七查留痕(旧筛漏掉的)读时剔除,errors.tsv 仍 append-only
                continue
            if r[5] == '纠错-自纠' and finalize_only(r[4]):   # 12-01:收盘定稿只改数字(差≤0.2)不是错
                continue
            errs[r[1]] = dict(ts=int(r[0]), eid=r[1], cls=r[2], tid=r[3], text=r[4], src=r[5], day=r[6])
    for e, c in tags.items():
        if e in errs:
            errs[e]['cls'] = c
    # 10-17 复盘:对账报「漏」后同日同标的又出现 有题/弃建 = 当轮拦下(流程起作用了),不与真正流出的漏建混算重犯
    caught = set()
    for p in _tsv(_p('COVERAGE_LOG', 'coverage.log.tsv')):
        if len(p) >= 5 and p[4] in ('有题', '弃建'):
            caught.add((_fmt_day(p[0]), p[2], int(p[0])))
    for e in errs.values():
        # retro1117:「标题与币安现读差」是工具在真写前拦下行情漂移(拦下即未流出),同 漏建·当轮拦下 记 🟢,不算重犯
        if e['cls'].startswith('工具拦截·标题「…」与币安现读'):
            e['cls'] = '行情漂移·当轮拦下'
    for e in errs.values():
        if e['cls'] == '漏建' and any(d == e['day'] and tk == e['tid'] and ts > e['ts'] for d, tk, ts in caught):
            e['cls'] = '漏建·当轮拦下'
    ds_split(errs, tags)
    rc_split(errs, tags)
    blind_settle(errs)
    return errs


DS_RE = re.compile(r'下游挂到\s*([^,，]+?)\s*[,，]\s*本题标的\s*(.*)')


def _clash_map():
    out = collections.defaultdict(list)
    for r in _tsv(_p('DS_CLASH', 'ds-clash.tsv')):
        if len(r) >= 3:
            out[r[2].upper()].append(r[1])
    return out


def ds_cause(text, clash):
    """下游错标按原因分(12-01 用户「拆吧」):挂错的符号 X 与本题标的 Y 的关系。
    代码前缀撞=某个 Y 以 X 开头(FERG→FER、PDD→PD、HPE→HP、FLIP→FLP,下游按代码前缀模糊匹配);
    名称撞=撞名表里有英文整词触发(Rocket Lab→LAB、Mask→MASK、Momentum→MASS);中文词带偏=撞名表里是中文触发词(比特币矿企→BTC);
    都对不上=未定位。"""
    m = DS_RE.search(text or '')
    if not m:
        return '未定位'
    if m.group(1).strip().startswith('$'):
        return '检测器误报'   # 「$HUT」=股票永续,等效不算错标(11-07 起检测器先去美元号)
    xs = [x.strip().upper() for x in re.split(r'[/、]', m.group(1)) if x.strip()]
    ys = [y.strip().upper() for y in re.split(r'[,，]', m.group(2)) if y.strip()]
    code = lambda y: re.fullmatch(r'[A-Z0-9.]+', y)
    for x in xs:   # 两个方向都算:FERG→FER(下游截短)、DOOD→DOODLE(下游挂到更长的同前缀代码)
        if any(y != x and code(y) and (y.startswith(x) or (len(y) >= 3 and x.startswith(y))) for y in ys):
            return '代码前缀撞'
    for x in xs:
        trig = clash.get(x, [])
        if any(not t.isascii() for t in trig):
            return '中文词带偏'
        if any(t.upper() != x and t.upper().startswith(x) for t in trig):
            return '代码前缀撞'
        if trig:
            return '名称撞'
    if any(re.fullmatch(r'[A-Z]{4,}', x) for x in xs):
        return '名称撞'   # 挂到的是英文名称词(OPTIMUS/BLOOM/ROBINHOOD/MASS),来自英文标题里的公司/产品名
    return '未定位'


def ds_split(errs, tags=None):
    """「下游错标」原是一个类,修了 12 次、每次修的是一个具体触发词,下一道题换个词又错,周表修后重犯率被它一直往上拉。
    读时按原因拆细类;同一道题隔天又被读到挂错=上次修法没修住,单列「同题未修好」(最该看的一类)。人工 tag 过的不动。"""
    tags = tags or {}
    clash = _clash_map()
    fa = {p[2] for p in _tsv(_p('DOWNSTREAM_LOG', 'downstream.log.tsv')) if len(p) >= 4 and p[3] == '误报更正'}
    seen = set()
    for e in sorted((e for e in errs.values() if e['cls'] == '下游错标' and e['eid'] not in tags), key=lambda e: e['ts']):
        tid = e.get('tid') or ''
        if tid in fa:
            e['cls'] = '下游错标·检测器误报'   # 该题后来登记过误报更正(检测器判错,不是挂错;更正之后又报的那几行也是)
        elif tid and tid != '-' and tid in seen:
            e['cls'] = '下游错标·同题未修好'
        else:
            e['cls'] = '下游错标·' + ds_cause(e['text'], clash)
        if tid and tid != '-':
            seen.add(tid)


# 原来登记在「下游错标」下的 12 次修复,按各自修的原因归到细类(12-01 拆类时逐条对过说明)
DS_FIX_MAP = {
    1792049128381: ('名称撞',), 1793197114245: ('名称撞',), 1793806547882: ('名称撞',), 1793850027805: ('名称撞',),
    1794059215311: ('检测器误报',), 1794285272582: ('代码前缀撞', '名称撞'), 1795014560366: ('名称撞',),
    1795102369642: ('代码前缀撞',), 1795352731991: ('同题未修好',), 1795792431898: ('检测器误报',),
    1796051761956: ('中文词带偏',), 1796053134225: ('同题未修好',),
}


# v3.7.51(12-05 用户批 Q29):「撤因码」修了 12 次仍重犯,其中多数是撤对了、只是码贴偏——与真撤错混在一类,
#   真撤错被淹掉。读时按备注拆两类:撤结论不变→「·撤对码偏」(🟢 只进周报统计,不计重犯);撤结论被推翻→「·撤错」(照常计重犯)。
#   两边都不像的(改题/建题 rc、备注笔误)留原类。「先恢复再按正确码重撤」算码偏,不算撤错。人工 tag 过的不动。
RC_OK = re.compile(r'结论不变|撤题本身(?:对|成立)|撤的?本身对|撤是对的|仍应撤|重撤|码贴偏|贴偏|贴错|码不对|仅\s*rc|'
                   r'rc\s*(?:以本|应记|应为|应落)|以本(?:行|条)(?:订正|更正)|撤因应记|撤因(?:[^,，;；。]{0,30})(?:不受影响|不变|仍成立)|不恢复')
RC_BAD = re.compile(r'不该撤|不应撤|撤错|误撤|应恢复|应留|改判留|撤早了|回滚为\s*status\s*=\s*0|当场恢复')
RC_SPLIT_OK = '撤对码偏'


def rc_split(errs, tags=None):
    tags = tags or {}
    for e in errs.values():
        if e['eid'] in tags or not e['cls'].endswith('·撤因码'):
            continue
        t = e['text'] or ''
        if RC_BAD.search(t) and '重撤' not in t:
            e['cls'] += '·撤错'
        elif RC_OK.search(t):
            e['cls'] += '·' + RC_SPLIT_OK


def cmd_collect():
    have = load_errors()
    new = [g for g in gather() if g[1] not in have]
    new.sort()
    with open(ERR, 'a', encoding='utf-8') as f:
        for ts, eid, cls, tid, text, src in new:
            f.write('\t'.join([str(ts), eid, cls, str(tid), text.replace('\t', ' '), src, _fmt_day(ts)]) + '\n')
    print(f'ERRORS: 新增 {len(new)} 条,累计 {len(have) + len(new)} 条')
    return len(new)


def load_fixes():
    out = collections.defaultdict(list)
    for r in _tsv(FIX):
        if len(r) >= 4:
            if r[1] == '下游错标':   # 12-01 拆类:旧登记按 DS_FIX_MAP 归细类,没对上的归「未定位」
                for sub in DS_FIX_MAP.get(int(r[0]), ('未定位',)):
                    out['下游错标·' + sub].append(dict(ts=int(r[0]), layer=r[2], desc=r[3]))
                continue
            out[r[1]].append(dict(ts=int(r[0]), layer=r[2], desc=r[3]))
    return out


LEGACY_EXPECTED = ('不加层', '不再加层')
# 当轮拦下/抽样口径这几类出现越多说明闸越起效,day/prune/week 都不计「修后又犯」(retro1130:week 原来没排除,
#   周报 ⑨ 把「漏建·当轮拦下×371」列成修后又犯)
GREEN_CLASSES = ('漏建·当轮拦下', '行情漂移·当轮拦下', '盲审·抽样口径', '下游错标·检测器误报')   # 12-01:检测器判错不是挂错
BLIND_SETTLED = '盲审·已改判'   # 12-27:用户事后改判成与生产一致(blind-relabel.tsv)
GREEN_CLASSES += (BLIND_SETTLED,)
GREEN_CLASSES += ('复审挑战·撤因码·撤对码偏', '自审发现·撤因码·撤对码偏')   # v3.7.51 Q29:撤对了只是码贴偏,只进周报统计


def expected_since(cls, fx):
    """retro1130:工具拦截类最近一次登记是「预期」(或旧写法「不加层…/不再加层…」)→ 返回登记时刻(ms),否则 None。
    由来:涨跌幅漂移、标题超长、准入线复测这类是工具写前当轮拦下并给出确切改法(没流出),每晚只能记「不加层」,
    却仍被标 🔴「修过仍重犯」、逼着「换一层修」——11-16 起这样记了 10 次。只认工具拦截类:复审挑战/下游错标/纠错
    是写后才发现的,不能判预期。之后再登记真修复(非预期层)即恢复正常判定。"""
    if not cls.startswith('工具拦截') or not fx:
        return None
    last = max(fx, key=lambda f: f['ts'])
    if last['layer'] == '预期' or last['desc'].startswith(LEGACY_EXPECTED):
        return last['ts']
    return None


RELAPSE_DAYS = int(os.environ.get('RELAPSE_DAYS', '30'))
RELAPSE_DEDUP_MS = 10 * 60000


def bucket(cls):
    """「·其他」类是大杂烩(什么错都往里装),修了其中一种、别的照样进来——不能据此判「修后又犯」,只提示去归类。"""
    return cls == '其他' or cls.endswith('·其他')


def relapses(cls, fx, errs, now=None):
    """12-01(用户「改吧」):「修后又犯」只认同一细类、最近一次修复之后、近 30 天内的错误;同一题号 10 分钟内的算一次。
    不计:🟢 类(当轮拦下/抽样口径)、预期拦截、全部「工具拦截·」类(写前拦下=工具起效,没流出)、「·其他」大杂烩类。
    由来:12-01 盘点 10 个 🔴 类共 18 次「修后又犯」,真同一机制再犯只有 2 次(ADI 并列归因、收尾顺序);其余是大杂烩类混入
    无关错误 10 次、例行留痕/工具拦下/收盘定稿/系统改写误记 6 次,另有 10 月的旧账因不限时间一直算。"""
    if not fx or cls in GREEN_CLASSES or expected_since(cls, fx) or cls.startswith('工具拦截') or bucket(cls):
        return []
    now = now or int(time.time() * 1000)
    last = max(f['ts'] for f in fx)
    cut = now - RELAPSE_DAYS * 86400000
    out, seen = [], {}
    for e in sorted((e for e in errs.values() if e['cls'] == cls and e['ts'] > last and e['ts'] >= cut), key=lambda e: e['ts']):
        k = e.get('tid') or e['eid']
        if k not in ('', '-') and k in seen and e['ts'] - seen[k] <= RELAPSE_DEDUP_MS:
            continue
        seen[k] = e['ts']
        out.append(e)
    return out


def cmd_fix(a):
    if len(a) < 3 or a[1] not in ('用例', '脚本', '规则', '数据', '预期'):
        sys.exit('用法: retro.py fix <错类> <用例|脚本|规则|数据|预期> "<修了什么/在哪>"')
    if a[1] == '预期' and not a[0].startswith('工具拦截'):
        sys.exit('「预期」只给工具拦截类(写前当轮拦下);复审挑战/下游错标/纠错是写后才发现的,不能判预期')
    with open(FIX, 'a', encoding='utf-8') as f:
        f.write(f'{int(time.time() * 1000)}\t{a[0]}\t{a[1]}\t{a[2]}\n')
    print(f'✔ 已登记修复:{a[0]} → {a[1]}')


ROUTINE_RE = re.compile(r'^\s*(?:自审\s*[|｜]\s*)?(?:\d{1,2}-\d{1,2}\s*)?(?:\d{1,2}:\d{2})?\s*(?:轮|轻扫|首扫|刷新|完整轮)?\s*(?:自审七查|七查\s*[:：])')  # retro1228:「自审|自审七查:①…」(-T 模板前缀)也是例行留痕;retro1208:「七查:①…」不带「自审」也是例行留痕;retro1205:「07:00轻扫自审七查」也是例行留痕


def routine_self(note):
    """11-25 retro:自审七查例行留痕(可带「23:00轮」这类轮次前缀)不是错误;正文里提到七查的真发现照算。
    12-01:原来只看开头 12 字,「11-28 22:00轮自审七查」前缀正好 12 字,七查落在第 13 字起,被记成「自审发现·价格腿」
    还算了一次修后又犯——改成按「[月-日] [时:分][轮]自审七查」开头匹配。"""
    return bool(ROUTINE_RE.match(note or ''))


_NUM = re.compile(r'\d+(?:\.\d+)?')


def finalize_only(text):
    """12-01:纠错-自纠里「只改了数字、每处差 ≤0.2」的是收盘定稿(KOSPI 收跌3.2%→3.3%、涨6.2%→6.3%),不是错——
    盘中题收盘后按收盘价定稿本来就是规定动作,却被记成「纠错·时效口径」、算了修后又犯。题面骨架变了的(补字/换词)照算。"""
    if '→' not in (text or ''):
        return False
    a, b = text.split('→', 1)
    if _NUM.sub('#', a).strip() != _NUM.sub('#', b).strip():
        return False
    na, nb = [float(x) for x in _NUM.findall(a)], [float(x) for x in _NUM.findall(b)]
    diffs = [abs(x - y) for x, y in zip(na, nb) if x != y]
    return len(na) == len(nb) and bool(diffs) and max(diffs) <= 0.2


def cmd_tag(a):
    if len(a) < 2:
        sys.exit('用法: retro.py tag <错误id> <错类>')
    with open(ERR, 'a', encoding='utf-8') as f:
        f.write(f'{int(time.time() * 1000)}\tTAG\t{a[0]}\t{a[1]}\n')
    print(f'✔ {a[0]} 改归 {a[1]}')


def cmd_day(a):
    cmd_collect()
    day = a[0] if a else time.strftime('%Y-%m-%d')
    errs = load_errors()
    fixes = load_fixes()
    today = [e for e in errs.values() if e['day'] == day]
    by = collections.defaultdict(list)
    for e in today:
        by[e['cls']].append(e)
    L = [f'# 复盘 {day}', '', f'当日错误 {len(today)} 条,{len(by)} 类(来源:复审员挑战/自审发现/纠错-自纠/工具拦截/下游错标/漏建/盲审)。', '']
    watch = []
    for cls, es in sorted(by.items(), key=lambda kv: -len(kv[1])):
        hist = [e for e in errs.values() if e['cls'] == cls and e['day'] < day]
        fx = fixes.get(cls, [])
        last_fix = max((f['ts'] for f in fx), default=None)
        _rl = {e['eid'] for e in relapses(cls, fx, errs)}
        after = [e for e in es if e['eid'] in _rl]
        ex = expected_since(cls, fx)
        if cls == '漏建·当轮拦下':
            state = '🟢 对账当轮拦下并已补建/弃建(流程起效,不计流出)'
        elif cls == '行情漂移·当轮拦下':
            state = '🟢 真写前工具重读拦下行情漂移(未流出,不计重犯)'
        elif cls == '下游错标·检测器误报':
            state = '🟢 检测器判错(等效代码/生态相关,已登记误报更正),不是挂错'
        elif cls.endswith('·撤因码·' + RC_SPLIT_OK):
            state = '🟢 撤题结论对、只是撤因码贴偏(Q29:只进周报统计,不计重犯;多因按 gates 撤因码多因取码条取码)'
        elif cls == BLIND_SETTLED:
            state = '🟢 你已改判成与生产一致(blind-relabel.tsv),不计重犯、不用再裁'
        elif cls == '盲审·抽样口径':
            state = '🟢 抽样口径问题,不是生产判错(非我撤/撤后题面被改写/撤因要背景但没附;v3.7.18、v3.7.40 已改出题)'
        elif ex:
            state = f'🟢 预期拦截({time.strftime("%m-%d", time.localtime(ex / 1000))} 判定:工具写前当轮拦下并给出改法,不计重犯)'
        elif bucket(cls):
            state = '🟡 「·其他」大杂烩类——先 retro.py tag 归到细类再判重犯(不计修后又犯)'
        elif after:
            state = f'🔴 修过({len(fx)}次)仍重犯——上次修法无效,换一层修(规则文字→脚本/用例)'
        elif fx and last_fix and all(e['ts'] <= last_fix for e in es):
            state = '🟢 当天已修'
        elif hist:
            state = f'🟠 重犯(此前 {len(hist)} 次,最早 {min(e["day"] for e in hist)}),未修'
        else:
            state = '🟡 首次出现,未修'
        L.append(f'## {cls} ×{len(es)}  {state}')
        for e in es[:6]:
            L.append(f'- {e["tid"] or "-"} [{e["src"]}] {e["text"][:120]}  `{e["eid"]}`')
        for f in fx[-2:]:
            L.append(f'  - 修复记录:{time.strftime("%m-%d %H:%M", time.localtime(f["ts"] / 1000))} [{f["layer"]}] {f["desc"][:100]}')
        L.append('')
        if not state.startswith('🟢'):
            watch.append(f'- **{cls}**({state.split("—")[0].strip()}):{es[0]["text"][:80]}')
    L.append('## 今天注意(次日首扫 §0 由 retro.py brief 读出)')
    L += watch or ['- 无未修错类']
    L += [''] + prune(errs=errs, fixes=fixes)
    L += [''] + shadow_cycle()
    L += ['', '## 修复动作(每晚复盘时填写)',
          '- 脚本/用例/数据层:直接改 → run-tests 全过 → 补一条能拦住同类错的用例 → `retro.py fix <错类> <层> "<说明>"`',
          '- 规则文字:起草补丁 → `ask.py open --q "合入规则补丁:…" --default "不合入" --deadline <次日 23:00>` → `ask.py post`',
          '- 判断类(没法机械化):写进「今天注意」,次日首扫照看']
    os.makedirs(RD, exist_ok=True)
    path = os.path.join(RD, f'{day}.md')
    open(path, 'w', encoding='utf-8').write('\n'.join(L) + '\n')
    print('\n'.join(L))
    print(f'\n→ {path}')


def check_inventory():
    """在册检查 = topic.py 里所有 check='…' 与撤题闸 + lint.py 会 FAIL 的标题闸。log-action 内部闸没有清单,只计拦截不判零拦截。"""
    here = os.path.dirname(os.path.abspath(__file__))
    names = set()
    try:
        src = open(os.path.join(here, 'topic.py'), encoding='utf-8').read()
        names |= set(re.findall(r"check='([^']+)'", src)) | set(re.findall(r"\('(\w+)', lambda", src))
        names |= set(re.findall(r"\('[^']+', '(\w+)'\)", src.split('WAIVERS = ', 1)[1].split('\n\n', 1)[0]))
    except (OSError, IndexError):
        pass
    try:
        names |= {'lint:' + g for g in re.findall(r"\('FAIL',\s*'([^']+)',", open(os.path.join(here, 'lint.py'), encoding='utf-8').read())}
    except OSError:
        pass
    names.discard('未命名')
    return names


def _gate_names():
    g = os.environ.get('GATES') or os.path.expanduser('~/Desktop/FollowDAO-Trend-Topics/skills/create-trending-topic/references/gates.md')
    if os.path.isdir(g):   # 同 gate.sh:GATES 在 run-tests 里是目录
        g = os.path.join(g, 'references', 'gates.md')
    try:
        return [l[len('## 闸:'):].strip() for l in open(g, encoding='utf-8') if l.startswith('## 闸:')]
    except OSError:
        return []


# 12-01 每晚复盘:topic.py 11-21 起只在检查真会触发时记「豁免」(WAIVER_APPLIES),但 check-hits.tsv 里 11-21 以前的旧行
#   (预告题/状态修正建题时带「豁免价格腿」、改数字-定稿带「方向不明确」)仍被读成豁免,减法②报「succession_price_leg 靠豁免过 8 次」,
#   实际按触发条件算只有 1 次。读时按同一口径过滤,与 topic.WAIVER_APPLIES 的 rc 条件一致。
WAIVER_RC_OK = {'succession_price_leg': lambda rc: rc == '承接更新'}


def prune(days=30, errs=None, fixes=None, now=None):
    """v3.7.22 减法出口(用户 11-03 定):每晚复盘原来只有「换一层修」一条路,只加不减——10-15→11-02 topic.py 471→836 行、
    回归 284→369 条,每日错误 10~29 条没有往下走,工具拦截占比反而上升。这里列出该复核要不要留的规则,四类:
    ① 零拦截:在册检查 / gates 闸记满 days 天仍为 0(不满不判,只报还差几天)——零拦截≠没用,可能是写法已被教会;
    ② 多靠豁免:拦+豁免 ≥3 次且豁免过半——口子比闸常用,口径可能定错了;
    ③ 反复拦下未修:工具拦截类近 days 天 ≥5 次、一次没修过——要么限制定错了,要么这一步该交给工具做;
    ④ 越修越多:修过 ≥3 次、最后一次修后仍重犯——停止再加一层,先审规则本身。
    只列不删:退役/放宽是规则改动,起草后走 ask.py 群批(默认不合入)。"""
    now = now or time.time()
    cut = (now - days * 86400) * 1000
    errs = load_errors() if errs is None else errs
    fixes = load_fixes() if fixes is None else fixes
    L = [f'## 减法候选(近 {days} 天;只列不删——退役/放宽起草后走 ask.py 群批,默认不合入)']
    out = []

    def _span(rows):
        ts = [int(r[0]) for r in rows if r and r[0].isdigit()]
        return (now * 1000 - min(ts)) / 86400e3 if ts else 0

    def _due(span):
        return time.strftime('%m-%d', time.localtime(now + (days - span) * 86400))

    hits = _tsv(_p('CHECK_HITS', 'check-hits.tsv'))
    inv = check_inventory()
    blk, wv = collections.Counter(), collections.Counter()
    for r in hits:
        if len(r) >= 3 and int(r[0]) >= cut:
            if r[2] == '拦':
                blk[r[1]] += 1
            elif r[2] == '豁免' and WAIVER_RC_OK.get(r[1], lambda rc: True)(r[5] if len(r) > 5 else ''):
                wv[r[1]] += 1
    span = _span(hits)
    if span >= days:
        # 12-19 周报 W51:原来只数拦/豁免,不排除亲定名单、不按各检查首次在册计天(本周 24 项里 3 项亲定、4 项才上线 1–3 天)
        #   ——改为与影子退役同口径:zero_hit_checks(各检查自己满 days 天、影子命中也算命中)再去掉亲定名单
        zz = zero_hit_checks(days, now) or []
        pin = user_pinned()
        z = [n for n in zz if n not in pin]
        if z:
            out.append(f'- ① 零拦截检查 {len(z)}/{len(inv)}:{"、".join(z)}'
                       + (f'(另 {len(zz) - len(z)} 项是你亲定的门槛,不列)' if len(zz) > len(z) else ''))
    else:
        L.append(f'- ① 检查计数第 {span:.0f} 天,满 {days} 天(约 {_due(span)})起列零拦截;在册 {len(inv)} 个')
    usage = _tsv(_p('GATE_USAGE', 'gate-usage.tsv'))
    gq = collections.Counter(r[2] for r in usage if len(r) >= 3 and r[1] == 'gate' and int(r[0]) >= cut)
    gs, gn = _span(usage), _gate_names()
    if gs >= days:
        z = [g for g in gn if not gq[g]]
        if z:
            out.append(f'- ① 零查询闸(gates.md){len(z)}/{len(gn)}:{"、".join(z)}——脚本强制的闸不经 gate.sh,零查询只是「该复核」信号')
    elif gn:
        L.append(f'- ① gates 查询计数第 {gs:.0f} 天,满 {days} 天(约 {_due(gs)})起列零查询闸;在册 {len(gn)} 个')
    for n in sorted(wv, key=lambda n: -wv[n]):
        if blk[n] + wv[n] >= 3 and wv[n] * 2 > blk[n] + wv[n]:
            out.append(f'- ② {n}:拦 {blk[n]} 次、靠豁免过 {wv[n]} 次——口子比闸常用,收窄触发条件、放宽或删')
    win = [e for e in errs.values() if e['ts'] >= cut]
    by = collections.Counter(e['cls'] for e in win)
    for cls, k in by.most_common():
        if cls.startswith('工具拦截') and k >= 5 and not fixes.get(cls):
            out.append(f'- ③ {cls}:近 {days} 天拦 {k} 次、一次没修——要么限制定错了(放宽/删),要么这一步交给工具做')
    for cls, fx in fixes.items():
        if cls in GREEN_CLASSES or expected_since(cls, fx):   # 11-07 复盘:🟢 类=当轮捞出,出现越多说明闸越起效,不是「越修越多」;retro1130 加预期拦截与抽样口径
            continue
        again = relapses(cls, fx, errs, int(now * 1000))   # prune 的 now 是秒
        if len(fx) >= 3 and again:
            out.append(f'- ④ {cls}:修了 {len(fx)} 次、最后一次修后又犯 {len(again)} 次——停止再加一层,先审规则本身(口径对不对、该不该合并/删)')
    return L + (out or ['- 本晚无达标候选'])


SHADOW_DAYS = 14


def _shadow_path():
    return _p('SHADOW_RETIRE', 'shadow-retire.tsv')


def shadow_state():
    """{检查名: (最后动作, 该动作时刻 ms, 备注)}"""
    out = {}
    for r in _tsv(_shadow_path()):
        if len(r) >= 3:
            out[r[2]] = (r[1], int(r[0]), r[3] if len(r) > 3 else '')
    return out


def zero_hit_checks(days=30, now=None):
    """在册检查里近 days 天零拦截零豁免(零影子)的;检查计数不满 days 天返回 None。口径同 prune ①。"""
    now = now or time.time()
    cut = (now - days * 86400) * 1000
    hits = _tsv(_p('CHECK_HITS', 'check-hits.tsv'))
    ts = [int(r[0]) for r in hits if r and r[0].isdigit()]
    if not ts or (now * 1000 - min(ts)) / 86400e3 < days:
        return None
    live = {r[1] for r in hits if len(r) >= 3 and int(r[0]) >= cut}
    # 周报 W50(12-12):原来只看计数日志最早一行满不满 30 天,新加的检查上线第二天就被判「零拦截满 30 天」进影子
    #   (macro_expect 12-10 上线、12-11 进影子;12-06 上线的 5 个当晚进影子)。改为每条检查从自己首次在册算起满 days 天。
    since = check_since(now)
    return sorted(n for n in check_inventory() if n not in live and since.get(n, now * 1000) <= cut)


def check_since(now=None):
    """{检查名: 首次在册 ms};清单里有、登记表没有的按「现在」登记(从今天起算)。登记表 check-first-seen.tsv:ms\t检查名。"""
    now = now or time.time()
    p = _p('CHECK_SINCE', 'check-first-seen.tsv')
    out = {}
    for r in _tsv(p):
        if len(r) >= 2:
            out.setdefault(r[1], int(r[0]))
    new = sorted(n for n in check_inventory() if n not in out)
    if new:
        with open(p, 'a', encoding='utf-8') as f:
            for n in new:
                f.write('%d\t%s\n' % (now * 1000, n)); out[n] = int(now * 1000)
    return out


def user_pinned():
    """12-05 用户「按你的建议」:用户亲定的门槛不参与自动影子(零拦截多半是大家都照做)。清单在 user-pinned-checks.tsv。"""
    try:
        f = _p('USER_PINNED', 'user-pinned-checks.tsv')   # _tsv 只收数字开头的行,这里自己读
        return {l.split('\t')[0].strip() for l in open(f, encoding='utf-8') if l.strip() and not l.startswith('#')}
    except Exception:
        return set()


def shadow_cycle(now=None):
    """12-01 学习回路 review 第 2 条(用户「按你的建议都做」):减法默认值翻过来——
    零拦截满 30 天的检查自动进影子期(只提示不拦,topic.py block 读 shadow-retire.tsv);影子满 SHADOW_DAYS 天:
    期间 0 命中 → 开「要你定」默认删除(删代码要等问题到期/答复);有命中 → 列出来复核那几次是不是真错,是就恢复。返回报告行。"""
    now = now or time.time()
    st = shadow_state()
    L = ['## 影子退役(零拦截满 30 天 → 只提示不拦 14 天 → 0 命中默认删)']
    z = zero_hit_checks(now=now)
    pin = user_pinned()
    back = [n for n, (act, _, _) in st.items() if act == '影子' and n in pin]
    if back:
        with open(_shadow_path(), 'a', encoding='utf-8') as f:
            for n in back:
                f.write(f'{int(now * 1000)}\t恢复\t{n}\t用户亲定门槛不参与自动影子(12-05)\n')
                st[n] = ('恢复', int(now * 1000), '')
        L.append(f'- 用户亲定门槛恢复拦截 {len(back)} 个:{"、".join(sorted(back))}')
    new = [n for n in (z or []) if n not in st and n not in pin]
    if new:
        with open(_shadow_path(), 'a', encoding='utf-8') as f:
            for n in new:
                f.write(f'{int(now * 1000)}\t影子\t{n}\t零拦截满 30 天自动进影子期\n')
                st[n] = ('影子', int(now * 1000), '')
        L.append(f'- 新进影子期 {len(new)} 个:{"、".join(new)}')
    elif z is None:
        L.append('- 检查计数不满 30 天,还不判零拦截')
    hits = _tsv(_p('CHECK_HITS', 'check-hits.tsv'))
    for n, (act, ts, _) in sorted(st.items()):
        if act != '影子':
            continue
        sh = [r for r in hits if len(r) >= 3 and r[1] == n and r[2] == '影子' and int(r[0]) >= ts]
        age = (now * 1000 - ts) / 86400e3
        if age < SHADOW_DAYS:
            L.append(f'- {n}:影子第 {age:.0f} 天,命中 {len(sh)} 次' + ('(看这几次是不是真错)' if sh else ''))
        elif sh:
            L.append(f'- {n}:影子期满,期间命中 {len(sh)} 次——复核这几次,真错就 `retro.py shadow restore {n}` 恢复拦截')
        else:
            try:
                import subprocess
                r = subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'ask.py'), 'open',
                                    '--q', f'删除检查 {n}:零拦截满 30 天＋影子期 {SHADOW_DAYS} 天 0 命中',
                                    '--default', '删除', '--options', '删除|恢复',
                                    '--deadline', time.strftime('%Y-%m-%d 23:00', time.localtime(now + 2 * 86400))],
                                   capture_output=True, text=True)
                q = (re.search(r'Q\d+', r.stdout) or [None])[0] if r.returncode == 0 else None
            except Exception:
                q = None
            with open(_shadow_path(), 'a', encoding='utf-8') as f:
                f.write(f'{int(now * 1000)}\t待删问\t{n}\t{q or "开问失败"}\n')
            L.append(f'- {n}:影子期满 0 命中 → 已开「要你定」{q or "(开问失败,手动 ask.py open)"},默认删除——记得 ask.py post')
    return L if len(L) > 1 else L + ['- 无']


def cmd_shadow(a):
    """retro.py shadow restore|delete <检查名> "<说明>":手动收尾一条影子期(恢复拦截 / 已删代码)。"""
    if len(a) < 2 or a[0] not in ('restore', 'delete'):
        sys.exit('用法: retro.py shadow restore|delete <检查名> ["说明"]')
    act = '恢复' if a[0] == 'restore' else '删除'
    with open(_shadow_path(), 'a', encoding='utf-8') as f:
        f.write(f'{int(time.time() * 1000)}\t{act}\t{a[1]}\t{a[2] if len(a) > 2 else ""}\n')
    print(f'✔ {a[1]} → {act}')


def cmd_prune(a):
    print('\n'.join(prune(int(a[0]) if a else 30)))


def cmd_brief():
    if not os.path.isdir(RD):
        print('RETRO: 还没有复盘记录')
        return
    fs = sorted(f for f in os.listdir(RD) if re.fullmatch(r'\d{4}-\d{2}-\d{2}\.md', f))
    if not fs:
        print('RETRO: 还没有复盘记录')
        return
    txt = open(os.path.join(RD, fs[-1]), encoding='utf-8').read()
    m = re.search(r'## 今天注意[^\n]*\n(.*?)(\n## |\Z)', txt, re.S)
    print(f'📓 最近复盘 {fs[-1][:-3]} 的「今天注意」:')
    print((m.group(1).strip() if m else '- (无)'))


def week(days=7):
    cmd_collect() if os.environ.get('RETRO_COLLECT', '1') == '1' else None
    errs = load_errors()
    fixes = load_fixes()
    cut = int((time.time() - days * 86400) * 1000)
    wk = [e for e in errs.values() if e['ts'] >= cut]
    rows = []
    for cls, fx in fixes.items():
        first = min(f['ts'] for f in fx)
        after = relapses(cls, fx, errs)
        _green = cls in GREEN_CLASSES or expected_since(cls, fx) or cls.startswith('工具拦截')
        rows.append((cls, len(fx), len(after), '预期' if _green else ('待归类' if bucket(cls) else max(fx, key=lambda f: f['ts'])['layer'])))
    return len(wk), len({e['cls'] for e in wk}), rows


def cmd_week(a):
    n, c, rows = week(int(a[0]) if a else 7)
    print(f'近期错误 {n} 条 / {c} 类;修过的错类 {len(rows)} 个:')
    _cut = int((time.time() - (int(a[0]) if a else 7) * 86400) * 1000)
    _rc = collections.Counter(e['cls'].rsplit('·', 1)[1] for e in load_errors().values()
                              if e['ts'] >= _cut and re.search(r'·撤因码·(?:撤对码偏|撤错)$', e['cls']))
    print(f"  撤因码(Q29 拆类):撤对码偏 {_rc.get(RC_SPLIT_OK, 0)} 条(只统计,不计重犯)/ 撤错 {_rc.get('撤错', 0)} 条")
    for cls, nf, na, layer in sorted(rows, key=lambda r: -r[2]):
        if layer == '预期':
            print(f"  🟢 {cls}:当轮拦下/预期拦截/工具拦截类,写前拦下不计重犯")
        elif layer == '待归类':
            print(f"  🟡 {cls}:大杂烩类,修 {nf} 次——先 retro.py tag 归细类,不计修后又犯")
        else:
            print(f"  {'🔴' if na else '🟢'} {cls}:修 {nf} 次(最近一次在{layer}层),修后又犯 {na} 次")


def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        sys.exit(2)
    c, rest = a[0], a[1:]
    cmds = {'collect': lambda r: cmd_collect(), 'day': cmd_day, 'fix': cmd_fix, 'tag': cmd_tag,
            'brief': lambda r: cmd_brief(), 'week': cmd_week, 'prune': cmd_prune, 'shadow': cmd_shadow}
    if c not in cmds:
        print(__doc__)
        sys.exit(2)
    cmds[c](rest)


if __name__ == '__main__':
    main()
