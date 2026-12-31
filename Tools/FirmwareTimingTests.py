import json
import tempfile
import unittest
from pathlib import Path
from FirmwareTiming import host_errors, timed_point


class FirmwareTests(unittest.TestCase):
    def test_fixed_baseline(self):
        points=[(1010,10),(2020,1010),(3030,2010),(4040,3010),(5020,4010)]
        self.assertEqual(host_errors(reversed(points),3),([-10,0,10],[20,0]))
        for bad in [(4040,3050),(6010,30),(2**24+1010,5000)]:
            with self.assertRaises(ValueError):
                host_errors(points+[bad],3)

    def test_identity_arrival(self):
        with tempfile.TemporaryDirectory() as folder:
            path=Path(folder)/"startup.bin"
            identity=bytes.fromhex("0c8a00")+bytes(6)+bytes.fromhex("3a002a00010203")+bytes(4)
            path.write_bytes(bytes(20)+identity+bytes([3])+bytes(19))
            times=path.with_name("received-ms.json")
            times.write_text(json.dumps([10,45.5,78]))
            self.assertEqual(timed_point(path),(45.5,0x030201))
            for bad in [[10,40],[10,45,42]]:
                times.write_text(json.dumps(bad))
                with self.assertRaises(ValueError):
                    timed_point(path)
