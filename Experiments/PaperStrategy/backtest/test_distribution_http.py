import json
import threading
import time
import types
import unittest
from datetime import datetime, timedelta
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from unittest.mock import patch

import server


class DistributionHTTPTest(unittest.TestCase):
    def test_fit_rank_then_separate_backtest_via_http(self):
        zone = server.FIT_TZ
        day = datetime(2026, 11, 2, 9, tzinfo=zone)
        rows = []
        for d in range(48):
            current = day + timedelta(days=d)
            if current.weekday() >= 5:
                continue
            for i in range(20):
                j = len(rows)
                price = 2600 + (j % 24 if j % 48 < 24 else 24 - j % 24)
                rows.append([int((current + timedelta(minutes=15*i)).timestamp()),
                             price, price+2, price-2, price, 100])
        payload = dict(source="gateway",symbol=server.SYMBOL,direction="both",
                       fee=5,start="2026-12-14",stop=20,target=30)
        pine_calls=[]
        def signals(args, *, input, **kw):
            fitted=json.loads(input)["bars"]
            pine_calls.append((fitted[0][0],fitted[-1][0]))
            signals={str(i):1 if (i//12)%2==0 else -1 for i in range(108,len(fitted),12)}
            return types.SimpleNamespace(stdout=json.dumps(signals))
        http=server.ThreadingHTTPServer(("127.0.0.1",0),server.Handler)
        thread=threading.Thread(target=http.serve_forever,daemon=True)
        thread.start()
        def call(path,data=None):
            url=f"http://127.0.0.1:{http.server_port}"+path
            req=Request(url, None if data is None else json.dumps(data).encode(),
                        {"Content-Type":"application/json"})
            with urlopen(req,timeout=10) as response:
                return json.load(response)
        try:
            with patch.object(server,"load_gateway",return_value=dict(symbol=server.SYMBOL,
                      period=server.PERIOD,bars=rows)), patch.object(server.subprocess,"run",side_effect=signals):
                fit=call("/api/distribution",payload)
                self.assertEqual(fit["start"],"2026-11-13T21:00:00+08:00")
                self.assertEqual(fit["end"],"2026-12-11T15:00:00+08:00")
                self.assertGreater(fit["sample_count"],0)
                self.assertIn(20,fit["stop_candidates"])
                self.assertIn(30,fit["target_candidates"])
                self.assertTrue(all(a["favorable"]>=b["favorable"] and a["adverse"]>=b["adverse"]
                    for a,b in zip(fit["rows"],fit["rows"][1:])))
                self.assertEqual(len(pine_calls),1)
                self.assertLess(pine_calls[-1][1],int(datetime.fromisoformat(fit["end"]).timestamp()))
                expected={(a,b) for a in fit["stop_candidates"] for b in fit["target_candidates"]}
                for mode in ("fixed","exit_only","reverse"):
                    job=call("/api/distribution/rank/start",dict(id=fit["id"],exit_mode=mode))
                    self.assertEqual(job["total"],len(expected))
                    deadline=time.monotonic()+30
                    while job["status"]=="running" and time.monotonic()<deadline:
                        time.sleep(.03)
                        job=call("/api/grid53/status?id="+job["id"])
                    self.assertEqual(job["status"],"done",job)
                    self.assertEqual(job["result"]["exit_mode"],mode)
                    result=job["result"]["rows"]
                    self.assertEqual({(r["stop"],r["target"]) for r in result},expected)
                    self.assertEqual([r["stress"] for r in result],sorted((r["stress"] for r in result),reverse=True))
                    self.assertEqual(len(pine_calls),1)
                cutoff=int(datetime.fromisoformat(fit["end"]).timestamp())
                different_tail=[row if row[0]<cutoff else
                    [row[0],4000,4100,3900,4000,row[5]] for row in rows]
                self.assertNotEqual(rows,different_tail)
                frozen_pine=pine_calls[-1]
                with patch.object(server,"load_gateway",return_value=dict(symbol=server.SYMBOL,
                          period=server.PERIOD,bars=different_tail)):
                    other=call("/api/distribution",payload)
                self.assertEqual({k:v for k,v in fit.items() if k not in {"id","runtime_ms"}},
                                 {k:v for k,v in other.items() if k not in {"id","runtime_ms"}})
                self.assertEqual(server.FITS[fit["id"]][1:],server.FITS[other["id"]][1:])
                self.assertEqual(pine_calls,[frozen_pine,frozen_pine])
                got=call("/api/backtest",{**payload,"end":"2026-12-18","exit_mode":"fixed"})
                self.assertEqual(got["exit_mode"],"fixed")
                self.assertGreaterEqual(got["eligible_from"][:10],"2026-12-14")
                self.assertEqual(len(pine_calls),3)
                self.assertTrue(all(set(p["exits"])<={"stop","target","end"} for p in got["results"]))
                with self.assertRaises(HTTPError) as error:
                    call("/api/backtest",{**payload,"exit_mode":"invalid"})
                self.assertEqual(error.exception.code,422)
        finally:
            http.shutdown()
            http.server_close()
            thread.join(timeout=3)
