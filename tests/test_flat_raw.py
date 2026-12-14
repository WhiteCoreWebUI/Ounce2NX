"""o2n_mesh.py flat_raw: a raw helper with one rare branch and a load that is always made."""
from pathlib import Path
import re
import sys
import unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
import o2n_mesh as om  # noqa: E402

# A helper as compact_raw leaves it: the kept entry is tested, then the address, then the load is made or 0 returned.
HELPER='''int LoadMultiRaw(int a0, int a1)
{
    int temp_1;
    uint temp_2;
    bool temp_3;
    if (o2n_rl0_s0 > uint(a0))
    {
        o2n_rl0_d0 = gmem_table.data[temp_1 * 8 + 4];
        o2n_rl0_d1 = gmem_table.data[temp_1 * 8 + 5];
    }
    if (temp_3)
    {
        temp_2 = uint(a0) + o2n_rl0_d0;
        return int(o2nGlobalLoad(uvec2(uint(temp_2), uint(temp_1 + (temp_3 ? 1 : 0)))));
    }
    return 0;
}'''
REST='''void main()
{
    int temp_1 = LoadMultiRaw(1, 2);
}'''


class FlatRaw(unittest.TestCase):
    def test_one_rare_branch_then_the_load(self):
        g,n=om.flat_raw(HELPER+'\n'+REST)
        self.assertEqual(n,1)
        self.assertEqual(g.count('o2nGlobalLoad('),1)
        # the load is the function's last statement, under no condition
        f=g[:g.index('\n}\n')]
        self.assertEqual(f.split('\n')[-1],'    return int(o2nGlobalLoad(o2n_p));')
        self.assertNotIn('return 0;',f)
        self.assertEqual(len(re.findall(r'^    if ',f,re.M)),1)
        self.assertTrue(g.endswith(REST))
        self.assertNotIn('TAB',g)
        self.assertNotIn('RL_',g)

    def test_the_index_is_the_one_of_the_header(self):
        g,_=om.flat_raw(HELPER)
        h=(ROOT/'include/o2n/gmem.h').read_text(encoding='utf-8')
        self.assertIn('0x1fff',h.lower())
        self.assertIn('gmem_table.data[(o2n_c & 0x1FFFu) * 8u + 7u]',g)
        self.assertIn('o2n_h >> 17 == (o2n_c >> 13) + 1u',g)
        self.assertIn('o2n_h >> 13 & 15u',g)

    def test_another_form_stays(self):
        for old,new in (('return 0;','return 1;'),('o2nGlobalLoad(uvec2','o2nGlobalLoad(1, uvec2')):
            t=HELPER.replace(old,new)
            self.assertEqual(om.flat_raw(t),(t,0))
        t=HELPER.replace('LoadMultiRaw(','StoreMultiRaw(')
        self.assertEqual(om.flat_raw(t),(t,0))

    def test_is_off_unless_asked(self):
        self.assertNotIn('flat_raw',om.raw_body(REST,False))


if __name__=='__main__':
    unittest.main()
