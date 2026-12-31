import unittest
import csv
from pathlib import Path
from tempfile import TemporaryDirectory
from RingAudit import audit,clock_windows
from inspect_ring import extract

def packet(op,t,data):
    return op+t.to_bytes(4,'little')+data

class AuditTests(unittest.TestCase):
    def test_late_block(self):
        t=86400
        a=packet(b'\x03',t+1800,bytes(12)+(1800).to_bytes(3,'little'))
        rows=[dict(date=t+1800,frame=a),dict(date=t,frame=packet(b'\x11',t,bytes([40])*15))]
        self.assertEqual(audit(rows)[0],{(1800,900):1})
        rows.append(dict(date=t+900,frame=packet(b'\x11',t+900,bytes([99])*15)))
        self.assertEqual(audit(rows+rows[1:])[0],{(1800,1800):1})
        self.assertEqual(list(extract(dict(timestamp_utc='2026-01-01T00:00:00Z',ring_frame_hex=a.hex())))[-1][2:],(17,3,'candidate_sleep_seconds',1800))

    def test_ambiguous_clocks(self):
        pairs=[(100,10,0),(130,40,0),(300,10,0),(330,40,0)]
        self.assertIsNone(clock_windows(pairs)(20))
        self.assertIsNone(clock_windows([(100,10,0),(300,40,0)])(20))
        self.assertIsNone(clock_windows(pairs[:2])(60))

    def test_alignment(self):
        rows=[dict(date=t+100,frame=packet(b'\x03',t,bytes(15))) for t in [100,400]]
        rows.append(dict(date=999,frame=packet(b'\x16\xa0',150,bytes(2)+bytes([75])*12)))
        rows.append(dict(date=260,frame=packet(b'\x14',160,bytes([75])+bytes(14))))
        _,counts=audit(rows)
        for label in ['anchor alignment within 5s','chunks shifted over 90s','constant value matches']:
            self.assertEqual(counts[label],1)
        self.assertEqual(rows[2]['date'],999)
        with TemporaryDirectory() as directory:
            path = Path(directory)/"check.csv"
            rows.append(dict(date=1000,frame=packet(b'\x16\xa0',550,bytes(14))))
            audit(rows,path)
            with path.open() as f:
                aligned,unknown = list(csv.DictReader(f))
            self.assertEqual(float(aligned["shift_seconds"]),-749)
            self.assertEqual(unknown["estimated_utc"],"")
            self.assertEqual(path.stat().st_mode & 0o077,0)
            with self.assertRaises(FileExistsError):
                audit(rows,path)

if __name__=='__main__':
    unittest.main()
