import sys,threading,time,types,unittest
from collections import Counter
from datetime import datetime,timezone
from unittest.mock import patch
import server

class GridTest(unittest.TestCase):
    def test_exact_grid(self):
        self.assertEqual(Counter(s for s,_ in server.GRID53),{20:12,30:11,40:10,50:10,60:10})
        self.assertEqual(len(set(server.GRID53)),53)
        self.assertNotIn((40,50),server.GRID53)
        self.assertIn((60,300),server.GRID53)

    def test_separate_holdout_and_no_retry_of_alternates(self):
        start=1797000000
        bars=[[start+(i//20)*86400+(i%20)*900,1000,1002,999,1000,10] for i in range(700)]
        signals={i:1 for i in range(len(bars))}
        seen=[]; progress=[]
        def sim(rows,signals,stop,target,fee,eligible,high,**kwargs):
            assert kwargs['direction']=='short'
            assert all(eligible<=i<len(rows) for i in signals)
            seen.append(((stop,target),len(rows),eligible))
            if eligible==100 and len(rows)<700:
                amount=40 if (stop,target)==(20,30) else 20
            elif eligible>100:
                amount=15 if (stop,target)==(20,30) else 40
            else:
                amount=90 if (stop,target)==(60,300) else 10
            trades=[dict(net=amount-int(high),exit_bar=i) for i in range(eligible+5,len(rows),10)]
            return dict(trades=trades,closed=len(trades))
        fake=types.SimpleNamespace(run=sim,stamp=lambda t:datetime.fromtimestamp(t,timezone.utc).isoformat())
        with patch.dict(sys.modules,{'engine':fake}),patch.object(server,'prepare',return_value=('gateway',bars,'DCE.jm2705',1,5,3,'short',0,100,signals)):
            result=server.grid53(dict(source='gateway'),progress.append)
        self.assertEqual(progress,list(range(1,54)))
        self.assertEqual(len(result['rows']),53)
        self.assertEqual((result['rows'][0]['stop'],result['rows'][0]['target']),(60,300))
        self.assertEqual({p for p,_,i in seen if i>100},{(20,30),(50,100)})
        self.assertIsNone(result['candidate'])
        self.assertGreater(result['validation_bars'],149)
        for row in result['rows']:self.assertEqual(row['early']+row['late'],row['net'])

    def test_background_worker_excludes_other_work_and_expires(self):
        entered=threading.Event(); finish=threading.Event()
        def fake(payload,progress):
            progress(11); entered.set()
            if not finish.wait(5):raise RuntimeError('test worker timed out')
            progress(53); return {'rows':[{}]*53}
        with patch.object(server,'grid53',side_effect=fake):
            job=server.grid_start({'source':'gateway'})
            self.assertEqual(job['status'],'running')
            try:
                self.assertTrue(entered.wait(2))
                key=job['id']; self.assertEqual(server.grid_status(key)['completed'],11)
                self.assertIsNone(server.grid_start({'source':'gateway'}))
                self.assertFalse(server.LOCK.acquire(blocking=False))
            finally:finish.set()
            for _ in range(100):
                state=server.grid_status(key)
                if state['status']!='running':break
                time.sleep(.01)
            self.assertEqual((state['status'],state['completed']),('done',53))
            with patch.object(server,'GRID_TTL',0):self.assertIsNone(server.grid_status(key))
