"""Synthetic checks for python3 -B Tools/BatchIntervalsTests.py."""
import unittest

from BatchIntervals import DAY, checkpoints, fits, sweep, next_batch


def le(n):
    return n.to_bytes(4,"little")


def capture(t, slots, steps, seconds):
    return [(b"\x10"+le(DAY)+bytes(slots)).ljust(20,b"\x00"),
            (b"\x03"+le(DAY+t)+le(steps)).ljust(20,b"\x00"),
            (b"\x13"+le(DAY+t)+bytes(8)+le(seconds)).ljust(20,b"\x00")]


class BatchTests(unittest.TestCase):
    def test_open_minute_excluded_and_duplicate_polls_collapsed(self):
        a = capture(119,[12,17],12,60)
        b = capture(120,[12,28],40,120)
        samples, conflicts = checkpoints([a,a,b])
        self.assertFalse(conflicts)
        self.assertEqual(samples,[(DAY+119,(60,),60),(DAY+120,(60,120),120)])
        self.assertTrue(fits(samples,1,0))
        self.assertFalse(fits(samples,2,0))
        self.assertFalse(checkpoints([capture(119,[12,17],29,60)])[0])

    def test_conflicting_completed_prefix_rejects_day(self):
        a = capture(119,[12],12,60)
        b = capture(181,[11,19],30,120)
        self.assertEqual(checkpoints([a,b]),([], {1}))
        self.assertEqual(checkpoints([a,capture(119,[12],12,0)]),([], {1}))
        self.assertFalse(fits([],1,0))

    def test_period_and_phase(self):
        samples, _ = checkpoints([capture(3*60,[11],11,0),capture(4*60,[11],11,60)])
        results = sweep(samples)
        self.assertEqual(results[10],[4])
        self.assertEqual(results[4],[0])
        self.assertEqual(results[1],[])
        self.assertEqual(set(results),set(range(1,61)))

    def test_timestamp_uncertainty(self):
        samples = [(DAY+10*60+17,(7*60,),0),
                   (DAY+15*60+16,(7*60,14*60),120)]
        self.assertFalse(fits(samples,5,0))
        self.assertFalse(fits(samples,5,0,lag=17))
        self.assertTrue(fits(samples,5,0,lag=17,jitter=1))
        self.assertTrue(fits(samples,15,0))
        self.assertFalse(fits(samples,1,0,lag=17,jitter=1))

    def test_prediction(self):
        self.assertIsNone(next_batch([]))
        self.assertEqual(next_batch([(DAY+910,(60,900),120)]),(890,0))
        self.assertEqual(next_batch([(DAY+1070,(60,960,1020),60)]),(730,120))
        self.assertIsNone(next_batch([(DAY+1070,(60,960,1020),180)]))
        self.assertIsNone(next_batch([(2*DAY-1,(60,),60)]))

    def test_impossible_summary(self):
        for seconds in (59,120):
            self.assertFalse(fits([(DAY+90,(60,),seconds)],1,0))
        # Even with large jitter the tick cannot fall between two minutes
        # that are always batched together.
        self.assertFalse(fits([(DAY+120,(60,120),60)],5,0,jitter=240))


if __name__ == "__main__":
    unittest.main()
