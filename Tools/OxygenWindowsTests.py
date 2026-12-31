import unittest
from OxygenWindows import window


class WindowsTests(unittest.TestCase):
    def check_window(self,start,broken=False,requests=None):
        anchor=bytes([3])+start.to_bytes(4,"little")+bytes(15)
        packets=[anchor,bytes([36])+bytes(19),bytes([36,0,0,0,98])+bytes(15)]
        return window(packets,[1000,60000,130000],requests or [],
                      dict(start=0,end=240000,interrupted=broken))

    def test_midnight(self):
        result=self.check_window(86400-150)
        self.assertEqual(result["coverage"],"target")
        self.assertEqual(result["in_target"],2)
        self.assertEqual(result["progress"],1)
        self.assertEqual(result["results"],1)

    def test_no_false_negatives(self):
        self.assertEqual(self.check_window(1650,True)["coverage"],"partial")
        self.assertEqual(self.check_window(1690)["coverage"],"partial")
        self.assertEqual(self.check_window(840)["coverage"],"control")
        with self.assertRaises(ValueError):
            self.check_window(1650,requests=[{}])
