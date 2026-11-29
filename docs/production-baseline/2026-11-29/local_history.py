import sqlite3
from contextlib import closing

DB = "/root/tq_test/data/futures_history.db"

def read_history(symbol, period, count, before=None):
    with closing(sqlite3.connect("file:" + DB + "?mode=ro", uri=True, timeout=0.5)) as conn:
        conn.execute("PRAGMA query_only=ON")
        sql = "SELECT ts,o,h,l,c,v,open_oi,close_oi FROM candles WHERE symbol=? AND period=?"
        args = [symbol, period]
        if before is not None:
            sql += " AND ts<?"
            args.append(before)
        sql += " ORDER BY ts DESC LIMIT ?"
        args.append(count)
        rows = conn.execute(sql,args).fetchall()
    result = []
    for ts,o,h,l,c,v,oi,ci in reversed(rows):
        bar = dict(time=ts,open=o,high=h,low=l,close=c,volume=v)
        if oi is not None:
            bar["openInterest"] = oi
        if ci is not None:
            bar["closeInterest"] = ci
        result.append(bar)
    return result
