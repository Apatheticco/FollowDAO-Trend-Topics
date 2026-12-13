#!/usr/bin/env python3
"""blind_facts.py — 盲审题面附「关键事实」(周报 W50,12-12 用户「盲审题面附上关键事实，改吧」)。

为什么:W50 盲审 3 道分歧里 2 道(AVGO 财报题、Sandisk 涨5%)是信息差——生产撤题时查过实际收盘/诱因时间线,
  盲审只给题面,你按题面判留很正常;比出来的是「谁看到的事实多」,不是判断差。
怎么做(不泄答案):
  - 留题和撤题**一律**附,口径一样;只附从行情原始数据算出的中性读数,不抄生产备注(备注里有判据/撤因措辞)。
  - 美股/亚股:建题所属交易日的收盘 vs 前一交易日收盘(美股按美东交易日:建题时刻美东时间减 4 小时取日期,周末归周五)。
  - 加密:币安 USDT 永续 1h K 线,建题前 24h 涨跌、建题后 8h 涨跌。
  - 取不到数就写「取数失败」,同样对称。诱因发布时间不自动附(没有可靠的中性来源)。
用法:blind_facts.py <domain> <created_at_ms> <关键词…>   (调试用;正式由 blind-audit.py sample 调)
"""
import datetime as dt
import json
import re
import subprocess
import sys

ET = dt.timezone(dt.timedelta(hours=-5))      # 冬令时口径够用:只用来定交易日
CST = dt.timezone(dt.timedelta(hours=8))
TK_US = re.compile(r'^[A-Z]{1,5}$')
TK_ASIA = re.compile(r'^\d{4,6}\.(KS|KQ|T|TW|TWO|HK|SS|SZ)$')
NOT_TICKER = {'AI', 'ETF', 'CEO', 'IPO', 'US', 'USA', 'FDA', 'SEC', 'CPI', 'PCE', 'GDP', 'FOMC', 'OKX', 'USDT', 'USDC'}


def _curl(url):
    p = subprocess.run(['curl', '-s', '-m', '12', '-A', 'Mozilla/5.0', url], capture_output=True, text=True)
    return json.loads(p.stdout)


def _kws(kws):
    if isinstance(kws, str):
        kws = re.split(r'[,，、\s]+', kws)
    return [k.strip() for k in (kws or []) if k and k.strip()]


def tickers(domain, kws):
    out = []
    for k in _kws(kws):
        if k in NOT_TICKER:
            continue
        if domain == 'tradfi' and (TK_US.match(k) or TK_ASIA.match(k)):
            out.append(k)
        elif domain == 'crypto' and re.match(r'^[A-Z0-9]{2,12}$', k):
            out.append(k)
    return out[:2]


def trade_date(sym, created_ms):
    t = dt.datetime.fromtimestamp(created_ms / 1000, dt.timezone.utc)
    if TK_ASIA.match(sym):
        d = t.astimezone(CST).date()
    else:
        d = (t.astimezone(ET) - dt.timedelta(hours=4)).date()
    while d.weekday() >= 5:
        d -= dt.timedelta(days=1)
    return d


def yahoo_bars(sym, day):
    p1 = int(dt.datetime.combine(day - dt.timedelta(days=10), dt.time()).replace(tzinfo=dt.timezone.utc).timestamp())
    p2 = int(dt.datetime.combine(day + dt.timedelta(days=2), dt.time()).replace(tzinfo=dt.timezone.utc).timestamp())
    r = _curl(f'https://query1.finance.yahoo.com/v8/finance/chart/{sym}?interval=1d&period1={p1}&period2={p2}')['chart']['result'][0]
    off = r['meta'].get('gmtoffset', 0)
    closes = r['indicators']['quote'][0]['close']
    return [(dt.datetime.fromtimestamp(ts + off, dt.timezone.utc).date(), c) for ts, c in zip(r['timestamp'], closes) if c]


def bn_klines(sym, start_ms, hours):
    return _curl(f'https://fapi.binance.com/fapi/v1/klines?symbol={sym}USDT&interval=1h&startTime={start_ms}&limit={hours}')


def fmt_pct(x):
    return ('+' if x >= 0 else '') + ('%.0f' % x if abs(x) >= 10 else '%.1f' % x) + '%'


def fact_tradfi(sym, created_ms, bars_fn=yahoo_bars):
    day = trade_date(sym, created_ms)
    bars = [b for b in bars_fn(sym, day) if b[0] <= day]
    if len(bars) < 2 or bars[-1][0] != day:
        return f'{sym} {day:%m-%d} 收盘未取到'
    (d0, c0), (d1, c1) = bars[-2], bars[-1]
    return f'{sym} {d1:%m-%d} 常规盘收盘 {fmt_pct((c1 / c0 - 1) * 100)}(前收 {d0:%m-%d})'


def fact_crypto(sym, created_ms, kl_fn=bn_klines):
    h = 3600 * 1000
    t0 = created_ms - created_ms % h
    k = kl_fn(sym, t0 - 24 * h, 33)
    if not isinstance(k, list) or len(k) < 25:
        return f'{sym} 币安永续无数据'
    base, at = float(k[0][1]), float(k[24][4])
    s = f'{sym} 建题前24h {fmt_pct((at / base - 1) * 100)}'
    if len(k) >= 33:
        s += f'、建题后8h {fmt_pct((float(k[32][4]) / at - 1) * 100)}'
    return s


def to_ms(created):
    """看板 created_at 是北京时间字符串「YYYY-MM-DD HH:MM:SS」(12-11 09:40 轮建的题记 09:45 实证);也接受毫秒数。"""
    s = str(created).strip()
    if s.isdigit():
        return int(s)
    t = dt.datetime.strptime(s[:19], '%Y-%m-%d %H:%M:%S').replace(tzinfo=CST)
    return int(t.timestamp() * 1000)


def facts_of(domain, created, kws, bars_fn=yahoo_bars, kl_fn=bn_klines):
    out = []
    created_ms = to_ms(created)
    for sym in tickers(domain, kws):
        try:
            out.append(fact_tradfi(sym, created_ms, bars_fn) if domain == 'tradfi' else fact_crypto(sym, created_ms, kl_fn))
        except Exception:
            out.append(f'{sym} 取数失败')
    return '实测:' + ';'.join(out) if out else '实测:无可交易代码'


if __name__ == '__main__':
    if len(sys.argv) < 4:
        print(__doc__); sys.exit(1)
    print(facts_of(sys.argv[1], sys.argv[2], sys.argv[3:]))
