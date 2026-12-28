#!/usr/bin/env python3
"""asia-open.py —— 周一上午 A股/港股/日韩板块异动清单(12-28 用户「周一上午这一轮专门优化一下」)。
周一 09:40 时美股没开、周末题已到期,在交易的大市场只有亚洲;原通道只对账指数±3% 和固定个股,板块齐涨齐跌没人看
(回放 11-09~12-28 八个周一:10:05 前金十各报 7–18 条板块异动,首扫一道 A股/港股板块题都没建)。
只读 ~/news-alert/news.db 里的金十快讯(launchd 每 15 分钟入库,另有约 11 分钟延迟),不联网、不写任何文件。
只给候选,不是结论:成分涨跌须用长桥 quote 现拉,快讯里的涨幅是发稿那一刻的。
用法: asia-open.py [--all]   (--all 连非优先板块也逐条打印)
注入(回归): NEWS_ALERT_DB=<db>  ASIA_NOW=<epoch 秒>
末行: ASIA: 候选=N 优先=M 最新快讯=HH:MM(N 分钟前)  ;库读不到/断流 → 退出码 2、行首 ⚠️
"""
import datetime
import os
import re
import sqlite3
import sys
import time

DB = os.environ.get('NEWS_ALERT_DB') or os.path.expanduser('~/news-alert/news.db')
TZ = datetime.timezone(datetime.timedelta(hours=8))
STALE_MIN = 45                      # 15 分钟一轮 + 约 11 分钟延迟,45 分钟没新快讯=断流
# 看板读者主要看币圈/美股/科技,猪肉白酒旅游这类只计数不展开(历史上建过的 A股/港股板块题全是下面这些)
PRIOR = re.compile(r'芯片|半导体|存储|光刻|晶圆|CPO|光模块|光通信|光纤|通信设备|PCB|元件|算力|人工智能|AI|大模型|智能体|机器人|减速器|'
                   r'智能驾驶|自动驾驶|汽车|电池|锂|光伏|稀土|小金属|网络安全|量子|软件|信创|脑机|商业航天|卫星|创新药|医药|CRO|'
                   r'游戏|互联网|科技|券商|证券|数字货币|稳定币|区块链|黄金|贵金属|有色|石油|油气|航运|消费电子')
SECTOR = re.compile(r'(?:(A股|港股|日股|韩股|台股)|(?<=，)|(?<=；)|^)([^，；。：]{1,12}?)(板块|产业概念|概念股|概念|产业链|股(?!份|指|价|市|东|权))'
                    r'(?=[^，；。]{0,14}(?:走|涨|跌|升|拉|挫|低开|高开|回|反弹|反复|活跃|冲高|异动|爆发|下行|上扬|低迷|调整|延续|持续|领先))')
SKIP = re.compile(r'收评|主力资金|研报|竞价|融资|开盘，|开盘上涨|开盘下跌')
UP, DOWN = re.compile(r'涨|拉升|走强|走高|上扬|冲高|反弹|活跃|回升|高开|爆发'), re.compile(r'跌|走低|走弱|下挫|低迷|调整|下行|低开')


def parse(text):
    """一条快讯 → (市场, 板块, 方向, 涨跌停数, 最大幅度%, 原文);不是板块异动返回 None。"""
    t = re.sub(r'\s+', ' ', re.sub(r'^【[^】]*】(?:金十数据[^讯]{0,12}讯，)?', '', text or '')).strip()
    if SKIP.search(t[:40]):
        return None
    m = SECTOR.search(t[:70])
    if not m:
        return None
    mk, name = m.group(1), m.group(2).strip()
    if not mk:
        mk = '港股' if '.HK' in t else 'A股'
    name = re.sub(r'^(?:A股|港股|日股|韩股|台股)', '', name)
    if len(name) < 2 or re.search(r'指数|沪深|中证|上证|深证|科创50|三大|大盘|全市场|印度|越南|个$|多$|明星|^天普$', name):
        return None
    rest = t[m.end():]
    u, d = UP.search(rest), DOWN.search(rest)
    if not (u or d):
        return None
    way = '涨' if (u and (not d or u.start() < d.start())) else '跌'
    if re.search(r'低开高走', rest[:12]):
        way = '涨'
    if re.search(r'高开低走|冲高回落', rest[:12]):
        way = '跌'
    lim = len(re.findall(r'涨停|跌停', rest))
    pct = max([float(x) for x in re.findall(r'(?:涨|跌)(?:幅)?(?:超|逾|近|至)?\s*(\d+(?:\.\d+)?)\s*%', rest)] or [0.0])
    return mk, name, way, lim, pct, t[:150]


def load(now):
    day = datetime.datetime.fromtimestamp(now, TZ).replace(hour=9, minute=15, second=0, microsecond=0)
    c = sqlite3.connect(f'file:{DB}?mode=ro', uri=True)
    iso = lambda e: datetime.datetime.fromtimestamp(e, datetime.timezone.utc).isoformat()
    rows = c.execute("SELECT ts,text FROM items WHERE src='jin10' AND ts>=? AND ts<=? ORDER BY ts", (iso(day.timestamp()), iso(now))).fetchall()
    last = c.execute("SELECT max(ts) FROM items WHERE src='jin10' AND ts<=?", (iso(now),)).fetchone()[0]
    ep = lambda s: datetime.datetime.fromisoformat(s.replace('Z', '+00:00')).timestamp()
    return [(ep(a), b) for a, b in rows], (ep(last) if last else 0)


def merge(rows):
    """同市场同板块并一条:取最新方向,涨跌停/幅度取最大;先后方向相反标「⚠️反向」。"""
    out = {}
    for ts, text in rows:
        p = parse(text)
        if not p:
            continue
        mk, name, way, lim, pct, raw = p
        e = out.setdefault((mk, name), dict(mk=mk, name=name, way=way, lim=0, pct=0.0, n=0, flip=False, raw=raw, ts=ts))
        e['flip'] = e['flip'] or e['way'] != way
        if e['way'] != way:
            e['lim'], e['pct'] = 0, 0.0
        e.update(way=way, lim=max(e['lim'], lim), pct=max(e['pct'], pct), n=e['n'] + 1, raw=raw, ts=ts)
    for e in out.values():
        e['prior'] = bool(PRIOR.search(e['name']))
    return sorted(out.values(), key=lambda e: (not e['prior'], -(e['n'] + e['lim'] * 2 + e['pct'] / 5)))


def main():
    now = float(os.environ.get('ASIA_NOW') or time.time())
    hm = lambda e: datetime.datetime.fromtimestamp(e, TZ).strftime('%H:%M')
    if datetime.datetime.fromtimestamp(now, TZ).weekday() >= 5:
        print('ASIA: 候选=0 优先=0(周末休市)')
        return 0
    try:
        rows, last = load(now)
    except Exception as e:
        print(f'⚠️ ASIA: 读不到突发库({str(e)[:80]})→ 改用长桥 top_movers / news_search')
        return 2
    gap = int((now - last) / 60) if last else 9999
    R = merge(rows)
    pr = [e for e in R if e['prior']]
    show = R if '--all' in sys.argv else pr
    for e in show:
        print(f"- {hm(e['ts'])} {e['mk']}·{e['name']} {e['way']}{'⚠️反向(先后方向不同,以现价为准)' if e['flip'] else ''} 快讯{e['n']}条 涨跌停{e['lim']} 最大{e['pct']:g}%｜{e['raw']}")
    rest = [e for e in R if not e['prior']]
    if rest and '--all' not in sys.argv:
        print('- 其他(不优先):' + '、'.join(f"{e['mk']}{e['name']}{e['way']}" for e in rest))
    if not R:
        print('- 没有板块快讯:可能是休市日、还没开盘或快讯没入库,用长桥 top_movers 核一下再填 0')
    stale = gap > STALE_MIN
    print(f"{'⚠️ ' if stale else ''}ASIA: 候选={len(R)} 优先={len(pr)} 最新快讯={hm(last) if last else '无'}({gap} 分钟前{',断流' if stale else ''})")
    return 2 if stale else 0


if __name__ == '__main__':
    sys.exit(main())
