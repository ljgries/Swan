"""Synthetic JRING checks. Run with python3 -B Tools/SignalReportTests.py."""
import base64
import contextlib
from datetime import timezone
import io
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from SignalReport import movement_duration, movement_evidence, capture_evidence, cadence_results, capture_states, checkpoint_evidence
from SignalReport import archived_activity
from inspect_ring import extract

from SignalReport import movement_report, sleep_coverage, sleep_payload_report, sleep_records, sleep_stats, stored_groups, startup_report


def le(value):
    return value.to_bytes(4,"little")


def pad(data):
    return data.ljust(20,b"\0")


class SignalTests(unittest.TestCase):
    def test_archive_and_export_summary(self):
        t = le(87300)
        live = pad(b"\x03"+t+le(58))
        summary = pad(b"\x13"+t+le(12)+le(60)+le(60))
        with TemporaryDirectory() as tmp:
            archive = Path(tmp)/"ring.json"
            export = Path(tmp)/"ring.csv"
            archive.write_text(json.dumps({"rows":[{"date":1,
                "ringFrame":base64.b64encode(live).decode(),
                "activitySummary":base64.b64encode(summary).decode()}]}))
            row = dict(timestamp_utc="2026-12-31T10:00:00Z",ring_frame_hex=live.hex(),
                       activity_summary_hex=summary.hex())
            export.write_text(",".join(row)+"\n"+",".join(row.values())+"\n")
            for path in (archive,export):
                self.assertEqual(list(archived_activity(path)),[live,summary])
            self.assertEqual([x[-1] for x in extract(row) if x[1]=="0x13"],[12,60,60])
            row["activity_summary_hex"] = pad(b"\x13"+le(87301)).hex()
            export.write_text(",".join(row)+"\n"+",".join(row.values())+"\n")
            with self.assertRaises(ValueError):
                list(archived_activity(export))
            with self.assertRaises(ValueError):
                list(extract(row))

    def test_two_summary_fields_at_quarter_hour(self):
        def sample(t,high,total):
            now = le(86400+t)
            return [pad(b"\x10"+le(86400)+bytes([49,51,16])),
                    pad(b"\x03"+now+le(116)),
                    pad(b"\x13"+now+le(10)+le(high)+le(total))]
        captures=[sample(600,0,0),sample(900,60,180)]
        self.assertEqual(cadence_results(captures),{60:(1,2),300:(1,2),900:(2,2)})
        self.assertEqual(checkpoint_evidence(*capture_states(captures,900))[2],[50,51])

    def test_summary_cadence(self):
        def capture(second,duration,live=30):
            t=le(86400+second)
            return [pad(b"\x10"+le(86400)+bytes([10,20])),
                    pad(b"\x03"+t+le(live)),pad(b"\x13"+t+bytes(8)+le(duration))]
        early=capture(180,0)
        middle=capture(301,0)
        late=capture(900,120)
        self.assertEqual(cadence_results([early,middle,late,late,capture(1200,0,40)]),
                         {60:(1,3),300:(2,3),900:(3,3)})

    def test_duration_requires_completed_minutes(self):
        block = pad(b"\x10"+le(86400)+bytes([0]*14+[10]))
        def poll(t,n,total):
            return [pad(b"\x03"+le(86400+t)+le(n)),
                    pad(b"\x13"+le(86400+t)+bytes(8)+le(total))]
        self.assertEqual(movement_duration([block]+poll(5,10,60)),(0,0))
        self.assertEqual(movement_duration([block]+poll(899,10,60)),(0,0))
        self.assertEqual(movement_duration([block]+poll(900,10,60)),(1,1))
        self.assertEqual(movement_duration([block]+poll(900,10,120)+poll(902,10,60)),(0,1))
        self.assertEqual(movement_duration([block]+poll(900,10,60)+poll(902,0,0)),(0,0))

    def test_movement_changes_and_thresholds(self):
        packet = pad(b"\x10"+le(86400)+bytes([49,51]))
        rows = [packet]
        for sec,steps,duration,high in [(60,49,60,0),(120,100,120,60),(150,100,120,60)]:
            t=le(86400+sec)
            rows += [pad(b"\x03"+t+le(steps)),pad(b"\x13"+t+le(0)+le(high)+le(duration))]
        self.assertEqual(movement_evidence(rows*2),(1,1,[50,51],0))
        self.assertEqual(movement_duration(rows*2),(1,1))
        earlier = [pad(b"\x10"+le(86400)+bytes([49,7]))]+rows[1:3]
        self.assertEqual(capture_evidence([earlier,rows,rows]),(1,1,[50,51],0))
        self.assertEqual(movement_duration(earlier+[packet]),(1,1))

    def test_movement_duration(self):
        t = le(86400+900)
        activity = pad(b"\x03"+t+le(42))
        summary = b"\x13"+t+bytes(8)
        steps = pad(b"\x10"+le(86400)+bytes([17,0,25]))
        rows = [activity,steps,pad(summary+le(120))]
        self.assertEqual(movement_duration(rows+rows),(1,1))
        self.assertEqual(movement_duration([activity,steps,pad(summary+le(60))]),(0,1))
        self.assertEqual(movement_duration(rows+[pad(b"\x10"+le(86400))]),(0,0))
        self.assertEqual(movement_duration(rows[1:]),(0,0))

    def test_startup_pair(self):
        status = pad(bytes.fromhex("0c8a00aabbccddeeff3a002a00"))
        model = pad(bytes.fromhex("f60000008a002a00"))
        identity = pad(bytes.fromhex("f6aabbccddeeff"))
        with contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(startup_report([status,model,identity])["match"],1)
            self.assertEqual(startup_report([status,identity,model])["match"],1)
            self.assertFalse(startup_report([status,identity,identity])["match"])
            self.assertFalse(startup_report([status,model,identity[:-1]])["match"])
        self.assertNotIn("aabbcc",output.getvalue().lower())

    def test_groups(self):
        items = [
            pad(bytes([22,240])+le(1800)+bytes([1])),
            pad(bytes([22,170,1])+le(1800)+bytes([2])),
            pad(bytes([22,160])+le(1800)+bytes([0])),
            pad(bytes([22,160])+le(1920)+bytes([1])),
        ]
        self.assertEqual(stored_groups(items), (1,1,2))
        self.assertEqual(stored_groups(items[:-1]), (1,0,1))
        self.assertEqual(stored_groups(items[:-1]+items[2:3]), (1,0,2))
        self.assertEqual(stored_groups(items*2), (2,2,4))

    def test_day_header(self):
        def stream(header,first):
            return [pad(b"\x16\xf0"+le(header)+bytes([1])),
                    pad(b"\x16\xaa\x01"+le(first)+bytes([1])),
                    pad(b"\x16\xa0"+le(first))]
        self.assertEqual(stored_groups(stream(86400,114000)),(1,1,1))
        for header,first in [(86401,114000),(86400,172800),(86400,86399),(0,300)]:
            self.assertEqual(stored_groups(stream(header,first)),(1,0,1))

    def test_movement(self):
        data = pad(bytes([16])+le(1800)+bytes([8,3]))
        text = io.StringIO()
        with contextlib.redirect_stdout(text):
            movement_report([data],[(1864,9),(1864,15),(1800,0),(1950,11),(3100,5)])
        self.assertIn("3/4; nonzero slots: 2/3", text.getvalue())
        self.assertIn("1 without matching movement", text.getvalue())

    def test_record_modes(self):
        data = pad(bytes([17])+le(36000)+bytes([40,99,77]))
        rows = [(None,(1,1),False,data), (None,(1,1),False,data),
                (36900,(15,0),False,b""), (37800,(0,15),False,b"")]
        for hour in [9,10,20,21]:
            rows.append((hour*3600+14*60,None,True,b""))
        stats, payloads = sleep_stats(rows)
        for k, expected in {"total":3,"aligned":3,"inconsistent":0,"without_frame":2,
                            "after10":3,"light":1,"deep":1,"overnight_markers":2,
                            "daytime_markers":2}.items():
            self.assertEqual(stats[k],expected)
        text = io.StringIO()
        with contextlib.redirect_stdout(text):
            sleep_payload_report(payloads,"Test")
        self.assertIn("mixed stages: 1; empty slots: 12; unidentified slots: 1",text.getvalue())
        self.assertIn("4D=1",text.getvalue())
        self.assertEqual(sleep_stats([(None,(2,1),False,data)])[0]["inconsistent"],1)

    def test_sleep_coverage(self):
        # Two episodes straddle midnight with one unrecorded 15-minute slot.
        evening = 86400-900
        frames = {evening: bytes([40])*15, 87300: bytes([99])*15, 88200: bytes(15),
                  129600: bytes([40,99,77])+bytes(12), 129601: bytes(15)}
        coverage = sleep_coverage(frames,[86340,87240])
        for key, expected in {"windows":2,"blocks":4,"span":5,"missing":1,"covered_by_a0":1,
                              "uniform":3,"light_slots":16,"deep_slots":16,"invalid":1}.items():
            self.assertEqual(coverage[key],expected)
        self.assertEqual(sleep_coverage(frames,[86280])["covered_by_a0"],0)
        self.assertEqual(sleep_coverage({})["span"],0)

    def test_formats(self):
        with TemporaryDirectory() as tmp:
            data = pad(bytes([17])+le(900)+bytes([40,99]))
            archive = Path(tmp)/"archive.json"
            archive.write_text(json.dumps({"rows":[
                {"lightMinutes":1,"deepMinutes":1,"ringFrame":base64.b64encode(data).decode()},
                {"starter":True,"lightMinutes":15,"deepMinutes":0,"originalRingDate":12345}
            ]}))
            csv = Path(tmp)/"export.csv"
            csv.write_text("light_min,deep_min,ring_frame_hex\n1,1,"+data.hex()+"\n")
            one = sleep_stats(sleep_records(archive,timezone.utc))
            two = sleep_stats(sleep_records(csv,timezone.utc))
            self.assertEqual(one,two)
            self.assertEqual(one[0]["total"],1)


if __name__ == "__main__":
    unittest.main()
