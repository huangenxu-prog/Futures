from datetime import datetime, date
from unittest import TestCase
from unittest.mock import patch
import sys
import types

import server

class DistributionTest(TestCase):
    def test_friday_night_window(self):
        now=datetime(2026,12,19,12,tzinfo=server.FIT_TZ)
        start,end,monday=server.fit_window("2026-12-14",now)
        self.assertEqual((start.isoformat(),end.isoformat(),monday),
                         ("2026-11-13T21:00:00+08:00","2026-12-11T15:00:00+08:00",date(2026,11,16)))
        self.assertEqual(server.fit_window(None,now)[1].isoformat(),"2026-12-18T15:00:00+08:00")
        self.assertEqual(server.fit_window(None,now.replace(day=18,hour=14))[1],end)
        self.assertEqual(server.fit_window("2026-12-18",now)[1],end)

    def test_gap_and_no_unclosed_or_exit_bar_wicks(self):
        bars=[[i,o,h,l,o,1] for i,(o,h,l) in enumerate(
              [(100,100,100),(100,105,96),(110,200,100),(107,112,103),(90,1000,1),(110,1000,1)])]
        signals={0:1,1:-1,3:1}
        self.assertEqual(list(server.label_excursions(bars,signals,0,"both",1)),[(5,4),(10,90)])
        self.assertEqual(list(server.label_excursions(bars,signals,0,"long",1)),[(5,4)])
        self.assertEqual(list(server.label_excursions(bars,signals,0,"short",1)),[(10,90)])

    def test_last_confirmed_opposite_ends_leg_without_next_open(self):
        bars=[[0,100,100,100,100,1],[1,100,107,98,102,1],[2,102,110,99,104,1]]
        self.assertEqual(list(server.label_excursions(bars,{0:1,2:-1},0,"both",1)),[(10,2)])
        self.assertEqual(list(server.label_excursions(bars,{0:1},0,"both",1)),[])

    def test_candidate_limit_and_current(self):
        self.assertEqual(server.excursion_candidates([0,0,2000,9000],50,1000),[1,2,50,1000])
        self.assertEqual(server.excursion_candidates([6]*100,6,9),[5,6,7])

    def test_frozen_cartesian_and_mode(self):
        bars=[[i,100,102,98,100,1] for i in range(10)]
        seen=[]
        def run(r,signals,stop,target,fee,eligible,high,**kw):
            self.assertIs(r,bars)
            self.assertEqual(kw["exit_mode"],"exit_only")
            seen.append((stop,target,high))
            return {"trades":[{"net":9,"exit_bar":9}],"closed":1}
        frozen=(0,("gateway",bars,"DCE.v2705",1,5,2,"short",0,0,{}),(8,20),(30,70),"start","end",8,30)
        progress=[]
        with patch.dict(sys.modules,{"engine":types.SimpleNamespace(run=run)}):
            result=server.rank_distribution(frozen,"exit_only",progress.append)
        self.assertEqual(progress,[1,2,3,4])
        self.assertEqual(len(set(seen)),8)
        self.assertEqual(result["rows"][0]["stress"],-1)
        self.assertIsNone(result["candidate"])
        self.assertEqual(result["validation_bars"],0)
