"""SQLite-backed history adapter. Existing production DB is read-only.

Pilot writes completed bars to a separate SQLite WAL database using standard
transactions and UPSERT. No custom file cache or exchange calendar.
"""
import sqlite3
from contextlib import closing
from pathlib import Path

FIELDS=("time","open","high","low","close","volume","openInterest","closeInterest")
SCHEMA="""CREATE TABLE IF NOT EXISTS candles(
symbol TEXT NOT NULL, period INTEGER NOT NULL, ts INTEGER NOT NULL,
o REAL NOT NULL,h REAL NOT NULL,l REAL NOT NULL,c REAL NOT NULL,v INTEGER NOT NULL,
open_oi REAL,close_oi REAL,PRIMARY KEY(symbol,period,ts)) WITHOUT ROWID"""
UPSERT="""INSERT INTO candles(symbol,period,ts,o,h,l,c,v,open_oi,close_oi)
VALUES(?,?,?,?,?,?,?,?,?,?)
ON CONFLICT(symbol,period,ts) DO UPDATE SET
o=excluded.o,h=excluded.h,l=excluded.l,c=excluded.c,v=excluded.v,
open_oi=excluded.open_oi,close_oi=excluded.close_oi"""

def combine_page(older,newer,before,count):
    """Merge overlapping windows only. Prefer current SDK rows on overlap."""
    a={x["time"]:x for x in older if before is None or x["time"]<before}
    b={x["time"]:x for x in newer if before is None or x["time"]<before}
    if not a:
        merged=b
    elif not b:
        merged=a
    elif a.keys() & b.keys():
        merged=a|b
    else:
        # Without overlap, cannot prove the seam contains no missing bars.
        merged=b if max(b)>max(a) else a
    return [merged[t] for t in sorted(merged)[-count:]]

class Archive:
    def __init__(self,source,pilot=None):
        self.source=Path(source).resolve()
        self.pilot=Path(pilot).resolve() if pilot is not None else None
        if self.pilot==self.source or (self.pilot and self.pilot.exists() and
                self.source.exists() and self.pilot.samefile(self.source)):
            raise ValueError("pilot archive must not be production archive")

    def initialize(self):
        if self.pilot is None:
            return
        self.pilot.parent.mkdir(parents=True,exist_ok=True)
        with closing(sqlite3.connect(self.pilot,timeout=2)) as conn,conn:
            conn.execute("PRAGMA journal_mode=WAL")
            conn.execute(SCHEMA)

    def save(self,key,bars):
        if self.pilot is None or not bars:
            return
        with closing(sqlite3.connect(self.pilot,timeout=.2)) as conn,conn:
            conn.executemany(UPSERT,[(key[0],key[1],*(b.get(f) for f in FIELDS))
                                     for b in bars])

    @staticmethod
    def read_one(path,key,count,before):
        with closing(sqlite3.connect(path.as_uri()+"?mode=ro",uri=True,timeout=1)) as conn:
            conn.execute("PRAGMA query_only=ON")
            sql="SELECT ts,o,h,l,c,v,open_oi,close_oi FROM candles WHERE symbol=? AND period=?"
            args=list(key)
            if before is not None:
                sql+=" AND ts<?"
                args.append(before)
            rows=conn.execute(sql+" ORDER BY ts DESC LIMIT ?",args+[count]).fetchall()
        return [dict(zip(FIELDS,row)) for row in reversed(rows)]

    def read(self,key,count,before=None):
        a=self.read_one(self.source,key,count,before) if self.source.exists() else []
        b=self.read_one(self.pilot,key,count,before) if self.pilot and self.pilot.exists() else []
        return combine_page(a,b,before,count)
