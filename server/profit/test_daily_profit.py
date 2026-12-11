import tempfile
import unittest
from pathlib import Path
from daily_profit import Ledger, net_cents, settlement_record, trade_date

class LedgerTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.db = Ledger(Path(temp.name)/"profit.sqlite3")

    def test_money(self):
        self.assertEqual(net_cents("100.10","-20.05","3.20"),7685)
        self.assertEqual(net_cents(0,0,0),0)
        for bad in (None, "NaN", "Infinity"):
            with self.assertRaises(ValueError):
                net_cents(bad,0,0)

    def test_one_row_and_settlement_priority(self):
        self.db.put("test","20261214",123,10)
        self.db.put("test","20261214",456,20)
        self.db.put("test","20261214",100,15)
        self.db.put("test","20261214",500,21,settled=True)
        self.db.put("test","20261214",0,30)
        self.assertEqual(self.db.read("test","20261214","20261214"),
                         [{"trading_day":"2026-12-14","net_cents":500,"observed_at":21,"settled":True}])
        self.db.put("test","20261214",450,31,settled=True)
        self.assertEqual(self.db.summary("test","20261201","20261231")["net_cents"],450)

    def test_isolation_and_missing_days(self):
        self.db.put("a","20261214",0,10,settled=True)
        self.db.put("a","20261215",-120,11,settled=True)
        self.db.put("a","20261216",999,12)
        self.db.put("b","20261214",900,10,settled=True)
        s=self.db.summary("a","20261201","20261231")
        self.assertEqual((s["net_cents"],s["zero_days"],s["losing_days"],s["provisional_days"]),(-120,1,1,1))
        self.assertEqual(len(self.db.read("a","20261201","20261231")),3)

    def test_statement_scope_and_date(self):
        statement={"trading_day":"20261214","account":{"account_id":"fixture",
                   "currency":"CNY","realized_profit":"100","mtm_profit":"20",
                   "commission":"5","deposit_withdrawal":"9000"}}
        self.assertEqual(settlement_record(statement,"2026-12-14","fixture"),("2026-12-14",11500))
        for day,account in (("20261215","fixture"),("20261214","other")):
            with self.assertRaises(ValueError):
                settlement_record(statement,day,account)
        with self.assertRaises(ValueError):
            trade_date("")

if __name__ == "__main__":
    unittest.main()
