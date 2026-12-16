"""o2n_rawflat.py: which vertex and pixel shaders get flat raw helpers."""
from pathlib import Path
import sys
import unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
sys.path.insert(0,str(ROOT/'tests'))
import o2n_rawflat as rf  # noqa: E402
from test_flat_raw import HELPER, REST  # noqa: E402


class RawFlat(unittest.TestCase):
    def test_a_shader_with_raw_helpers_is_rebuilt(self):
        t,n=rf.flat_text('int LoadMultiRaw(int a0, int a1);\n'+HELPER+'\n'+REST)
        self.assertEqual(n,1)
        self.assertIn('o2nGlobalLoad(o2n_p)',t)
        self.assertTrue(t.startswith('int LoadMultiRaw(int a0, int a1);\n'))

    def test_without_raw_helpers_it_is_left(self):
        self.assertEqual(rf.flat_text(REST),(None,0))

    def test_one_helper_flat_raw_refuses_leaves_the_shader(self):
        bad=HELPER.replace('return 0;','return 1;')
        self.assertEqual(rf.flat_text(HELPER+'\n'+bad.replace('LoadMultiRaw(','LoadMultiRawV4(')+'\n'+REST),(None,0))


if __name__=='__main__':
    unittest.main()
