"""Run python3 -B Tools/MovementSlotsTests.py for synthetic movement checks."""
import contextlib
import io
import unittest

from MovementSlots import DAY, observed, cumulative, report, score


def le(n):
    return n.to_bytes(4,"little")


def counter(t,steps,offset=0):
    return {"date":t+offset, "frame":b"\x03"+le(t)+le(steps)+le(steps*7//8)+bytes(7)}


def block(t,data):
    return {"date":t+999,"frame":b"\x10"+le(t)+bytes(data).ljust(15,b"\0")}


class MovementTests(unittest.TestCase):
    def test_window_order(self):
        t = DAY+900
        rows = [block(t,[5,10]),counter(t+10,3),counter(t+60,8),counter(t+120,15)]
        blocks,periods = observed(rows*2)
        self.assertEqual(len(blocks),1)
        self.assertEqual(len(periods),1)
        data = cumulative(blocks,False)
        self.assertEqual(score(data,periods[0]),(3,1))
        self.assertEqual(score(cumulative(blocks,True),periods[0]),(0,0))
        self.assertEqual(score(data,periods[0],-900),(1,1))

    def test_completed_slot_and_new_day(self):
        rows = [block(DAY-900,[8]),counter(DAY-840,7),counter(DAY-830,8),
                block(DAY,[3]),counter(DAY+75,3)]
        blocks,periods = observed(rows)
        self.assertEqual(score(cumulative(blocks,False),periods[0]),(2,2))

    def test_clock_break_and_missing_day(self):
        rows = [counter(DAY,7),counter(DAY+100,8,1),counter(DAY+120,9,100),
                block(DAY+86400,[]),counter(DAY*2,0,100)]
        blocks,periods = observed(rows)
        self.assertEqual(list(map(len,periods)),[2,2])
        self.assertFalse(cumulative(blocks,False))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            report(rows)
        self.assertEqual(out.getvalue().count("0/2 polls on days"),2)
        self.assertNotIn("in range",out.getvalue())

    def test_invalid_or_conflicting_data(self):
        self.assertEqual(observed([{},block(0,[9]),counter(0xffffffff,4)]),({},[]))
        for rows in ([block(DAY,[8]),block(DAY,[7])],
                     [counter(DAY,2),counter(DAY,3)],[block(DAY+5,[2])]):
            with self.assertRaises(ValueError):
                observed(rows)


if __name__ == "__main__":
    unittest.main()
