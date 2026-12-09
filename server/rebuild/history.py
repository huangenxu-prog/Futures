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
        if bars:
            self.save_many(((key,bars),))

    def save_many(self,batches):
        """Commit queued completed candles in arrival order, atomically."""
        if self.pilot is None or not batches:
            return
        with closing(sqlite3.connect(self.pilot,timeout=.2)) as conn,conn:
            conn.executemany(UPSERT,(
                (key[0],key[1],*(b.get(f) for f in FIELDS))
                for key,bars in batches for b in bars))

    def read(self,key,count,before=None):
        # SQLite owns filtering, overlap detection, precedence and ordering.
        # Both archive files are attached read-only; no migration or copy.
        columns = "ts,o,h,l,c,v,open_oi,close_oi"
        empty = "SELECT NULL AS ts,NULL AS o,NULL AS h,NULL AS l,NULL AS c,NULL AS v,NULL AS open_oi,NULL AS close_oi WHERE 0"
        with closing(sqlite3.connect(":memory:",uri=True,timeout=1)) as conn:
            pages = {}
            for alias,path in (("legacy",self.source),("current",self.pilot)):
                if path is not None and path.exists():
                    conn.execute("ATTACH DATABASE ? AS "+alias,(path.as_uri()+"?mode=ro",))
                    pages[alias] = (
                        "SELECT "+columns+" FROM "+alias+".candles "
                        "WHERE symbol=:symbol AND period=:period "
                        + ("AND ts<:before " if before is not None else "")
                        + "ORDER BY ts DESC LIMIT :count"
                    )
                else:
                    pages[alias] = empty
            conn.execute("PRAGMA query_only=ON")
            sql = f"""
                WITH a AS ({pages['legacy']}), b AS ({pages['current']}),
                overlap AS (SELECT 1 FROM a JOIN b USING(ts) LIMIT 1),
                merged AS (
                    SELECT * FROM b
                    WHERE NOT EXISTS (SELECT 1 FROM a)
                       OR EXISTS (SELECT 1 FROM overlap)
                       OR (SELECT MAX(ts) FROM b)>(SELECT MAX(ts) FROM a)
                    UNION ALL
                    SELECT * FROM a
                    WHERE NOT EXISTS (SELECT 1 FROM b)
                       OR (EXISTS (SELECT 1 FROM overlap)
                           AND NOT EXISTS (SELECT 1 FROM b WHERE b.ts=a.ts))
                       OR (NOT EXISTS (SELECT 1 FROM overlap)
                           AND (SELECT MAX(ts) FROM a)>=(SELECT MAX(ts) FROM b))
                )
                SELECT * FROM merged ORDER BY ts DESC LIMIT :count
            """
            rows=conn.execute(sql,dict(symbol=key[0],period=key[1],before=before,count=count)).fetchall()
        return [dict(zip(FIELDS,row)) for row in reversed(rows)]
