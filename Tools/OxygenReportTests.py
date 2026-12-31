import json
import tempfile
import unittest
from pathlib import Path
from OxygenReport import checks, summarize


class OxygenTests(unittest.TestCase):
    progress = bytes([36,0,0,1])+bytes(16)
    final = bytes([36,71,2,1,99])+bytes(15)

    def test_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            capture=root/"startup.bin"
            capture.write_bytes(self.progress+self.final)
            (root/"received-ms.json").write_text(json.dumps([1000,2000]))
            report=summarize(checks(capture))
            self.assertEqual(report,(1,1,1,[3],[2]))
            csv=root/"data.csv"
            csv.write_text("timestamp_utc,ring_frame_hex,oxygen_progress_utc_hex\n"
                f"1970-01-01T00:00:02Z,{self.final.hex()},1970-01-01T00:00:01Z={self.progress.hex()}\n")
            self.assertEqual(summarize(checks(csv)),report)
            capture.write_bytes(self.final)
            with self.assertRaises(ValueError):
                summarize(checks(capture))

    def test_invalid_progress(self):
        for event in [(2,self.progress),(0,self.final),(0,b'')]:
            with self.assertRaises(ValueError):
                summarize([([event],(1,self.final))])
