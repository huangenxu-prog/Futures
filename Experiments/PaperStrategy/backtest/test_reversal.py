import unittest
from engine import run

def rows(prices):return [[1797000000+i*900,o,h,l,c,15] for i,(o,h,l,c) in enumerate(prices)]

class ReversalTest(unittest.TestCase):
    def test_reverse_closes_before_new_entry_without_fixed_target(self):
        data=rows([(100,102,99,101),(100,122,99,120),(120,123,118,121),(121,122,117,119),(119,120,114,115),(115,117,111,112)])
        options=[]
        for path in (False,True):
            got=run(data,{0:1,2:-1},10,1,2,0,path)
            self.assertEqual(got["exit_rule"],"stop-or-reverse-v1")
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
