"""Synthetic checks for python3 -B Tools/SleepResetTests.py."""
import unittest

from SleepReset import DAY, candidates, observations, ranges


def counter(t, n):
    return {"frame": b"\x03"+t.to_bytes(4,"little")+bytes(12)+n.to_bytes(3,"little")}


def block(t, data=bytes([40])*15):
    return {"frame": b"\x11"+t.to_bytes(4,"little")+data}


class ResetTests(unittest.TestCase):
    def test_zero_constrains_boundary(self):
        t = DAY + 8*3600
        rows = [block(t), counter(t+899,0), counter(t+900,900), counter(t+3600,0)]
        minutes = candidates(*observations(rows*2))
        self.assertEqual(minutes, list(range(8*60+16,9*60+1)))
        self.assertEqual(ranges(minutes), "08:16–09:00")
        self.assertIn(0,candidates(*observations(rows[:-1])))

    def test_overnight_and_delayed_block(self):
        t = DAY - 900
        rows = [block(t),counter(DAY,900),counter(DAY+900,1800)]
        self.assertEqual(candidates(*observations(rows)),[])
        rows.append(block(DAY))
        minutes = candidates(*observations(rows))
        self.assertNotIn(0,minutes)
        self.assertIn(23*60+45,minutes)
        self.assertNotIn(23*60+46,minutes)

    def test_midnight_reset_range(self):
        rows = [block(DAY-1800),counter(DAY-1,900),counter(DAY,0)]
        self.assertEqual(candidates(*observations(rows)),[0])
        self.assertEqual(ranges([0,1,1439]),"00:00–00:01, 23:59")

    def test_known_codes_only(self):
        rows = [block(DAY,bytes([99,40,255])+bytes(12)),counter(DAY+900,120)]
        self.assertIn(0,candidates(*observations(rows)))

    def test_conflicts_and_invalid_frames(self):
        self.assertEqual(observations([{},counter(0,123),block(0xffffffff)]),({},{}))
        for rows in ([counter(DAY,0),counter(DAY,900)],
                     [block(DAY),block(DAY,bytes(15))],
                     [block(DAY),block(DAY+120)],
                     [counter(DAY,DAY+1)]):
            with self.assertRaises(ValueError):
                observations(rows)


if __name__ == "__main__":
    unittest.main()
