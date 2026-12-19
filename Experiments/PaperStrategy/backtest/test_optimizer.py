import unittest
from unittest.mock import patch
import server,engine

class OptimizationTest(unittest.TestCase):
    def compare(self, weak=False, baseline_better=False):
        rows=[]
        for d in range(60):
            for j in range(16):
                rows.append([1797000000+d*86400+j*900,100,101,99,100,10])
        calls=[]
        def fake_run(bars,signals,stop,target,fee,eligible,high,**kwargs):
            self.assertEqual(kwargs["direction"],"long")
            self.assertEqual(fee,5)
            n=len(bars)
            calls.append((stop,target,n,eligible))
            win=20 if (stop,target)==(30,150) else 14 if (stop,target)==(50,100) else 10
            if n==len(rows) and (stop,target)==(30,150) and (weak or baseline_better):
                win=0 if weak else 13
            pp=[dict(net=win,exit_bar=i) for i in range(eligible+1,n,16)]
            return dict(trades=pp,net_CNY=len(pp)*win)
        with patch.object(server,"prepare",return_value=("gateway",rows,"DCE.jm2705",1,1,5,"long",0,100,{})), patch.object(engine,"run",side_effect=fake_run):
            out=server.optimize(dict(source="gateway",symbol="DCE.jm2705",direction="long",fee=5))
        return out, calls, len(rows)
    def test_only_train_winner_and_baseline_use_validation_bars(self):
        out,calls,n=self.compare()
        self.assertTrue(out["accepted"])
        self.assertEqual((out["candidate"]["stop"],out["candidate"]["target"]),(30,150))
        self.assertEqual({(a,b) for a,b,count,e in calls if count==n},{(30,150),(50,100)})
        self.assertGreater(out["candidate"]["validation_net"],out["candidate"]["baseline_net"])
    def test_rejected_validation_does_not_promote_second_candidate(self):
        for opts in ({"weak":True},{"baseline_better":True}):
            out,calls,n=self.compare(**opts)
            self.assertFalse(out["accepted"])
            self.assertIsNone(out["candidate"])
            self.assertEqual({(a,b) for a,b,count,e in calls if count==n},{(30,150),(50,100)})
    def test_invalid_grid_baseline_or_source(self):
        for payload in (dict(source="upload"),dict(source="gateway",stop=0,target=100),dict(source="gateway",stop=50)):
            with self.assertRaises(ValueError):server.optimize(payload)
