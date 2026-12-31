"""Synthetic fixtures only. Run with python3 -B Tools/PulseSignalTests.py."""
import base64
from datetime import timezone, timedelta
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from PulseSignal import (APPLE_EPOCH, aligned, check_capture, check_indices, index_directions,
                         packet_profile, records, score)


class PulseChecks(unittest.TestCase):
    def test_packet_profile(self):
        raw = bytes(range(12))
        rows = []
        for index, start in enumerate((1680, 1800)):
            frame = b"\x16\xa0" + start.to_bytes(4, "little") + bytes([index, 0]) + raw
            rows.append(dict(date=start, frame=frame, raw=raw))
        direct = b"\x14" + (1680).to_bytes(4, "little") + bytes([70]) + bytes(14)
        rows.append(dict(date=1680.7, pulse=70, frame=direct))
        for i in (0, 1):
            frame = bytes([0x24, 70, 10+i, 5, 98, 7, 24, 0, 50, i]) + bytes(10)
            rows.append(dict(date=1920+i, frame=frame, pulse=70, oxygen=98))
        counts, phase = packet_profile(rows, timezone.utc)
        self.assertEqual(phase, {(1680, 0): 1, (0, 1): 1})
        self.assertEqual(counts["payload_agree"], 2)
        self.assertEqual(counts["found_starts"], 1)
        self.assertEqual(counts["fresh_pulses"], 3)
        self.assertEqual(counts["fresh_overlap"], 1)
        self.assertEqual(counts["direct_agree"], 1)
        self.assertEqual(counts["close_clock"], 1)
        self.assertEqual(counts["distinct_2"], 2)
        self.assertEqual(counts["distinct_3"], 1)
        self.assertEqual(counts["present_7"], 0)
        self.assertEqual(counts["tail"], 1)

    def test_nonmonotonic_index(self):
        rows = [dict(oxygen=o, pulse=p, stress=s) for o, p, s in
                [(96, 70, 30), (96, 85, 19), (96, 60, 19), (89, 70, 22)]]
        self.assertEqual(index_directions(rows, "stress"), {"higher": 1, "lower": 1, "equal": 1})

    def test_boundaries(self):
        rows = [{"date": 0, "raw": bytes(range(1, 13))}]
        rows.extend({"date": t, "pulse": n} for t, n in [
            (-1, 1), (9.9, 1), (10, 2), (119.9, 12), (120, 12)])
        self.assertEqual(score(list(aligned(rows))), (3, 3, 0, 0, 0))

    def test_oxygen_mapping(self):
        packet = bytes([0x24, 60, 0, 0, 98, 5, 30, 0, 75] + [0]*11)
        row = dict(frame=packet, pulse=60, oxygen=98, fatigue=5, stress=30, reportedHRV=75)
        self.assertEqual(check_indices([row, dict(row, stress=20), dict(row, frame=b"")]),
                         {"exact": 1, "different": 1, "unavailable": 1})

    def test_archive_collision_and_clock(self):
        start = 123456
        raw = bytes(range(12))
        packet = bytes([0x16, 0xa0]) + start.to_bytes(4, "little") + bytes(2) + raw
        original = dict(originalRingDate=start+3600, raw=raw)
        corrected = dict(frame=packet, date=0, raw=raw)
        zone = timezone(timedelta(hours=-1))
        self.assertEqual(check_capture([original], [packet], timezone.utc), {"unmatched": 1})
        self.assertEqual(check_capture([original, corrected], [packet], zone), {"exact": 1})
        self.assertEqual(check_capture([dict(original, raw=bytes(12))], [packet], zone),
                         {"different": 1})
        self.assertEqual(check_capture([dict(original, raw=bytes(12)), corrected], [packet], zone),
                         {"ambiguous": 1})

    def test_file_formats(self):
        packet = bytes([0x24, 60, 0, 0, 98, 5, 30, 0, 75] + [0]*11)
        with TemporaryDirectory() as work:
            archive = Path(work)/"archive.json"
            archive.write_text(json.dumps({"rows": [
                {"starter": True, "pulse": 82},
                {"date": 0, "originalRingDate": -1, "pulse": 60, "oxygen": 98,
                 "ringFrame": base64.b64encode(packet).decode("ascii"), "reportedHRV": 75}
            ]}))
            saved = list(records(archive))
            self.assertEqual(len(saved), 1)
            self.assertEqual(saved[0]["date"], APPLE_EPOCH)
            export = Path(work)/"export.csv"
            for column in ("experimental_hrv_ms", "experimental_hrv_raw"):
                export.write_text(f"timestamp_utc,original_ring_time_utc,pulse_bpm,oxygen_pct,{column},ring_frame_hex\n"
                                  f"2001-01-01T00:00:00Z,2000-12-31T23:59:59Z,60,98,75,{packet.hex()}\n")
                row, = records(export)
                for key in ("date", "originalRingDate", "pulse", "oxygen", "reportedHRV", "frame"):
                    self.assertEqual(row[key], saved[0][key])


if __name__ == "__main__":
    unittest.main()
