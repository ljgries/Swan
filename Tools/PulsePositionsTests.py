"""Run python3 -B Tools/PulsePositionsTests.py from the project root."""
import io
import unittest
from contextlib import redirect_stdout

from PulsePositions import observations, compare, report, retained, samples
from pathlib import Path
from tempfile import TemporaryDirectory


class PulsePositionsTests(unittest.TestCase):
    def test_retention_and_overlap(self):
        def chunk(t,value):
            return b"\x16\xa0"+t.to_bytes(4,"little")+bytes(2)+bytes([value])*12
        old = [chunk(100,60),chunk(220,61),chunk(340,62),chunk(460,63)]
        new = [old[0],old[0],chunk(220,67),old[2],chunk(340,66),chunk(580,64)]
        self.assertEqual(retained(old,new),dict(identical=1,changed=1,absent=1,new=1,ambiguous=1))
        with TemporaryDirectory() as folder:
            path=Path(folder)/"capture.bin"
            pulse=b"\x14"+(106).to_bytes(4,"little")+bytes([60])+bytes(14)
            path.write_bytes(old[0]+pulse)
            p,c=observations(samples([path,path]))["wire"]
            self.assertEqual(compare(p,c)["all"],1)
            self.assertEqual(compare(p,{t-120:v for t,v in c.items()})["all"],0)
    def test_provenance_and_deduplication(self):
        rows = [
            dict(date=123456, pulse=88),
            dict(date=123450, raw=[88]*12),
            dict(date=123457, pulse=88, oxygen=99),
            dict(date=123458, pulse=88, starter=True),
            dict(date=123459, pulse=88, frame=bytes([36])+bytes(19)),
            dict(date=123460, frame=b"\x14"+(106).to_bytes(4,"little")+bytes([77])+bytes(14)),
            dict(date=200000, frame=b"\x16\xa0"+(100).to_bytes(4,"little")+bytes(2)+bytes([77])*12),
            dict(date=106, pulse=77)
        ]
        groups = observations(rows + rows)
        for pair in groups.values():
            counts = compare(*pair)
            self.assertEqual(counts["all",10],1)
            self.assertEqual(counts["all"],1)
            self.assertEqual(counts["varying"],0)
        self.assertEqual(compare(*groups["legacy"])["unmatched"],1)
        output = io.StringIO()
        with redirect_stdout(output):
            report(rows)
        self.assertNotIn("123456", output.getvalue())
        self.assertNotIn("88", output.getvalue())

    def test_slot_boundaries(self):
        pulse = {0:{50}, 9.99:{50}, 10:{60}, 119.9:{50}, 120:{50}}
        counts = compare(pulse,{0:{bytes([50,60]+[50]*10)}})
        self.assertEqual(counts["distinct chunks"],1)
        self.assertEqual(counts["unmatched"],1)
        self.assertEqual(counts["all"],4)
        self.assertEqual(counts["varying",10],4)
        self.assertEqual(counts["varying","mode"],3)
        self.assertEqual(counts["nonmodal",10],1)
        self.assertEqual(counts["nonmodal",11],0)
        self.assertEqual(counts["all",9,"outside"],1)
        self.assertEqual(counts["all",9],2)

    def test_conflicts(self):
        a,b = bytes([60]*12),bytes([70]*12)
        for pulses,chunks in [
            ({10:{60,70}}, {0:{a}}),
            ({10:{60}}, {0:{a,b}}),
            ({10:{60}}, {0:{a},5:{a}}),
        ]:
            self.assertEqual(compare(pulses,chunks)["ambiguous"],1)
        self.assertEqual(compare({0:{60}},{0:{bytes([60,70]*6)}})["tied mode"],1)


if __name__ == "__main__":
    unittest.main()
