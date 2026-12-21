import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from server.profit.close_calendar import CloseLedger, close_rows, TZ

S = "DCE.p2703"
D = "2026-12-21"
C = {D: "trading", "2026-12-22": "trading"}

def fill(fid, offset, direction, price, quantity=1, fee=None, hour=14, second=0):
    return dict(id=fid,symbol=S,offset=offset,direction=direction,price=price,
                quantity=quantity,commission=fee,time_ns=int(datetime(2026,12,21,hour,0,second,tzinfo=TZ).timestamp())*10**9)

def snap(fills, long=0, short=0, cost=8000):
    return dict(fills=fills,positions=[dict(symbol=S,long=long,short=short,open_price_long=cost,open_price_short=cost)],
                instrument_metadata={S:{"volume_multiple":10}})

class RealizedCalendarTest(unittest.TestCase):
    def test_close_today_using_open_average_no_fee(self):
        rows = list(close_rows(snap([],long=1),snap([fill("f","CLOSE","SELL",8100)]),C))
        self.assertEqual(rows[0][:4], (D,"f",100000,True))

    def test_user_example_persists_two_lots_and_execution_time(self):
        f = fill("palm-1450","CLOSE","SELL",8100,2)
        f["time_ns"] = int(datetime(2026,12,21,14,50,tzinfo=TZ).timestamp())*10**9
        rows = list(close_rows(snap([],long=2),snap([f]),C))
        with tempfile.TemporaryDirectory() as folder:
            db = CloseLedger(Path(folder) / "profit.sqlite")
            db.save("a",rows)
            detail, truncated = db.details("a",D)
            self.assertFalse(truncated)
            self.assertEqual(detail[0], dict(id="palm-1450",net_cents=200000,time=f["time_ns"]//10**9,
                symbol=S,side="long",quantity=2,open_cost="8000",close_price=8100,gross_cents=200000,fee_cents=None))
            self.assertEqual(db.details("another-account",D), ([],False))

    def test_short_partial_close_fees_and_night_trading_day(self):
        rows = list(close_rows(snap([],short=3),snap([fill("f","CLOSETODAY","BUY",7900,2,3,hour=21)],short=1),C))
        self.assertEqual(rows[0][:4], ("2026-12-22","f",199700,False))

    def test_missing_basis_does_not_fake_profit(self):
        f = fill("f","CLOSE","SELL",8100)
        self.assertIsNone(list(close_rows(None,snap([f]),C))[0][2])
        self.assertIsNone(list(close_rows(snap([],long=2),snap([f]),C))[0][2])

    def test_new_open_and_close_in_same_snapshot(self):
        rows = list(close_rows(snap([]),snap([fill("a","OPEN","BUY",8000),fill("b","CLOSE","SELL",8100,second=1)]),C))
        self.assertEqual(rows[0][2],100000)

    def test_same_symbol_same_time_ambiguous(self):
        rows = list(close_rows(snap([]),snap([fill("a","OPEN","BUY",8000),fill("b","CLOSE","SELL",8100)]),C))
        self.assertIsNone(rows[0][2])

    def test_idempotent_and_separate_from_settlement(self):
        with tempfile.TemporaryDirectory() as folder:
            db = CloseLedger(Path(folder) / "profit.sqlite")
            db.put("a",D,888,1,True)
            db.save("a",[(D,"f",None,True,1),(D,"g",300,True,2)])
            db.save("a",[(D,"f",100,False,1),(D,"g",300,True,2)])
            r = db.calendar("a",D,D)[0]
            self.assertEqual((r["net_cents"],r["known_count"],r["missing_count"],r["fee_missing_count"]),(400,2,0,1))
            self.assertEqual(db.read("a",D,D)[0]["net_cents"],888)
            self.assertEqual(db.calendar("b",D,D),[])

