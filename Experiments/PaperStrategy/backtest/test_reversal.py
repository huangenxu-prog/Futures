import unittest
from engine import run

def rows(prices):return [[1797000000+i*900,o,h,l,c,15] for i,(o,h,l,c) in enumerate(prices)]

class ReversalTest(unittest.TestCase):
    def test_reverse_closes_before_new_entry_when_target_not_touched(self):
        data=rows([(100,102,99,101),(100,122,99,120),(120,123,118,121),(121,122,117,119),(119,120,114,115),(115,117,111,112)])
        options=[]
        for path in (False,True):
            got=run(data,{0:1,2:-1},10,50,2,0,path)
            self.assertEqual(got["exit_rule"],"stop-target-or-reverse-v1")
            self.assertEqual(got["exits"],{"反向出字":1,"end":1})
            a,b=got["trades"]
            self.assertEqual((a["entry_bar"],a["exit_bar"],a["exit"],b["entry_bar"],b["sign"],b["entry"]),(1,3,121,3,-1,121))
            self.assertEqual(got["fees_CNY"],8)
            options.append(got["net_CNY"])
        self.assertEqual(options[0],options[1])

    def test_wick_stops_on_entry_bar_despite_recovered_close(self):
        data=rows([(100,102,99,101),(100,111,86,103),(103,105,99,104),(104,105,102,103),(103,106,102,105)])
        for path in (False,True):
            got=run(data,{0:1},10,50,2,0,path)
            self.assertEqual(got["exits"],{"stop":1})
            self.assertEqual(got["trades"][0]["exit_bar"],1)
            self.assertLessEqual(got["trades"][0]["exit"],90)

    def test_stop_priority_on_same_open_as_reversal(self):
        data=rows([(100,102,99,101),(100,105,98,104),(104,105,102,103),(86,89,84,88),(88,92,87,91),(91,94,90,92)])
        got=run(data,{0:1,2:-1},10,50,2,0,False)
        self.assertEqual(got["exits"],{"stop":1})
        self.assertEqual(len(got["trades"]),1)
        self.assertEqual(got["trades"][0]["exit_bar"],3)
        self.assertLessEqual(got["trades"][0]["exit"],86)

    def test_target_wick_and_simultaneous_stop_path(self):
        data=rows([(100,100,100,100),(100,110,95,108),(108,108,108,108)])
        hi=run(data,{0:1},5,10,5,0,True)
        lo=run(data,{0:1},5,10,5,0,False)
        self.assertEqual((hi["exits"],hi["trades"][0]["exit"]),({"target":1},110))
        self.assertEqual((lo["exits"],lo["trades"][0]["exit"]),({"stop":1},95))

    def test_one_way_reversal_closes_without_forbidden_entry(self):
        data=rows([(100,101,99,100)]*8)
        for high_first in (False,True):
            for direction,signal in (("long",1),("short",-1)):
                with self.subTest(direction=direction,high_first=high_first):
                    got=run(data,{0:-signal,1:signal,3:-signal},10,50,2,0,high_first,direction=direction)
                    self.assertEqual(got["direction"],direction)
                    self.assertEqual(got["exits"],{"反向出字":1})
                    self.assertEqual([(x["sign"],x["entry_bar"],x["exit_bar"]) for x in got["trades"]],[(signal,2,4)])
                    self.assertEqual(got["fees_CNY"],4)

    def test_preserves_default_and_rejects_unknown_direction(self):
        data=rows([(100,101,99,100)]*5)
        self.assertEqual(run(data,{0:-1},10,50,0,0)["direction"],"both")
        with self.assertRaises(ValueError):run(data,{},10,50,0,0,direction="sideways")

    def test_exit_modes_keep_targets_and_choose_opposite_behavior(self):
        data=rows([(100,101,99,100)]*8)
        for h in (False,True):
            by_mode={mode:run(data,{0:1,2:-1},20,40,2,0,h,exit_mode=mode)
                     for mode in ("fixed","exit_only","reverse")}
            self.assertEqual(by_mode["fixed"]["exits"],{"end":1})
            self.assertEqual(by_mode["exit_only"]["exits"],{"反向出字":1})
            self.assertEqual(by_mode["reverse"]["exits"],{"反向出字":1,"end":1})
            self.assertEqual([by_mode[m]["fees_CNY"] for m in by_mode],[4,4,8])
            self.assertEqual([by_mode[m]["exit_mode"] for m in by_mode],list(by_mode))
