import unittest
from OxygenTiming import sequences


class TimingTests(unittest.TestCase):
    blank = bytes([36])+bytes(19)
    pulse = bytes([36,71])+bytes(18)
    final = bytes([36,71,2,1,99])+bytes(15)
    end = bytes([40])+bytes(19)

    def test_boundaries(self):
        items=[self.pulse,self.blank,self.pulse,self.final,self.end,self.final]
        req=[dict(kind="oxygen",time=125,notificationsBefore=1)]
        first,second=sequences(items,[100,200,300,400,401,800],req)
        self.assertEqual(first["progress"],2)
        self.assertEqual(first["request_to_final_ms"],275)
        self.assertEqual(first["progress_interval_ms"],100)
        self.assertEqual(first["first_pulse_to_final_ms"],100)
        self.assertTrue(first["final_matches_last"] and first["followed_by_28"])
        self.assertEqual(second["request"],"no local request")
        self.assertEqual(second["progress"],0)

    def test_truncated_sequence(self):
        result,=sequences([self.blank,self.pulse],[10,20],
                          [dict(kind="daily(0)",time=15,notificationsBefore=1)])
        self.assertEqual(result["progress"],2)
        self.assertEqual(result["request"],"no local request")
        self.assertIsNone(result["completed"])

    def test_missing_log(self):
        partial,result=sequences([self.pulse,self.end,self.final],[0,1,2],None)
        self.assertFalse(partial["completed"])
        self.assertTrue(result["completed"])
        self.assertEqual(result["request"],"unknown")
        self.assertIsNone(result["final_matches_last"])
        with self.assertRaises(ValueError):
            list(sequences([self.final],[],[]))
