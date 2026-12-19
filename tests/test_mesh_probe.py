"""tools/shaders/o2n_probe.py (o2n_meshbuild.py --one-probe): a mesh shader that blends the light of eight probes
takes one of them, picked with the odds their weights give."""
from pathlib import Path
import re, sys, unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
import o2n_probe as op
import o2n_meshbuild as mb


def shader(rows=3,late=False,extra=''):
    """A body with one block: probe i is temp_(10+i), its flag word temp_(20+i), its weight temp_(30+i), and
    number c of row j temp_(1000+100*i+10*j+c). late: the last probe's number read inside the sum."""
    L=['    temp_1 = shared_memory[0];','    temp_2 = 4096;','    temp_3 = 1;']
    for i in range(8):
        L+=['    temp_%d = (temp_1 + %d) * 8;'%(10+i,i),'    temp_%d = temp_%d * 16;'%(50+i,10+i),
            '    temp_%d = temp_%d + temp_2;'%(60+i,50+i),'    temp_%d = temp_%d + 12;'%(70+i,60+i),
            '    temp_%d = LoadMultiRaw(temp_%d, temp_3);'%(20+i,70+i),
            '    temp_%d = temp_4 * (int(bitfieldExtract(uint(temp_%d), 0, 1)) != 0 ? 1.0 : 9.99999975E-06);'%(30+i,20+i)]
    for i in range(8):
        for j in range(1,rows+1):
            n=1000+100*i+10*j
            L+=['    temp_%d = temp_%d + %d;'%(n+4,10+i,j),'    temp_%d = temp_%d * 16;'%(n+5,n+4),'    temp_%d = temp_%d + temp_2;'%(n+6,n+5),
                '    temp_%d = LoadMultiRawV4(temp_%d, int(Helper_MultiplyHighU32(uint(temp_%d), 16u)) + temp_3 + (uint(temp_%d) < uint(temp_%d) ? 1 : 0));'%(n,n+6,n+4,n+6,n+5)]
            if not (late and i==7 and j==rows):
                L+=['    temp_%d = uintBitsToFloat(gmem_vec[1]);'%(n+1)]
    L+=extra.split('\n') if extra else []
    L+=['    temp_40 = 1.0 / (temp_37 + (temp_30 + temp_31 + temp_32 + temp_33 + temp_34 + temp_35 + temp_36));']
    for j in range(1,rows+1):
        e='temp_%d * temp_30'%(1000+10*j+1)
        for i in range(1,8):
            v='uintBitsToFloat(gmem_vec[1])' if late and i==7 and j==rows else 'temp_%d'%(1000+100*i+10*j+1)
            e='fma(%s, temp_%d, %s)'%(v,30+i,e)
        L+=['    temp_%d = temp_40 * %s;'%(40+j,e)]
    return 'uint x;\nvoid o2n_mesh_body()\n{\n'+'\n'.join(L)+'\n}\nvoid main()\n{\n}\n'


class OneProbe(unittest.TestCase):
    def test_one_probe_is_read_and_the_sums_stay(self):
        for late in (False,True):
            t,f=op.one_probe(shader(late=late),['temp_1'])
            self.assertEqual(f['probe blocks'],1)
            self.assertEqual(t.count('LoadMultiRawV4('),3)
            self.assertEqual(t.count('LoadMultiRaw('),8) # the flags: the weights need all eight
            self.assertEqual(t.count('gmem_vec['),3)
            for j in (41,42,43):
                s=re.search(r'temp_%d = (.+);'%j,t)[1]
                used=set(re.findall(r'temp_\d+',s))-{'temp_40'}-{'temp_%d'%(30+i) for i in range(8)}
                self.assertEqual(len(used),1,s) # the same number eight times
                self.assertIn(' %s = uintBitsToFloat(gmem_vec[1]);'%used.pop(),t)
            # Every number is set before the sums read it.
            self.assertLess(t.rindex('LoadMultiRawV4('),t.index('temp_41 = '))

    def test_each_probe_has_the_odds_of_its_own_weight(self):
        t,_=op.one_probe(shader(),['temp_1'])
        order=re.findall(r'o2n_p0k = (?:o2n_p0u >= o2n_p0c \? )?(temp_\d+)',t)
        adds=re.findall(r'o2n_p0c = (?:o2n_p0c \+ )?(temp_\d+);',t)
        self.assertEqual(len(order),8)
        # The limit before the pick of probe i + 1 is the sum of the weights up to probe i.
        self.assertEqual([int(x[5:])-10 for x in order][:7],[int(x[5:])-30 for x in adds])
        self.assertEqual({int(x[5:])-10 for x in order},set(range(8)))

    def test_what_it_does_not_know_is_refused(self):
        base=shader()
        bad=[base.replace('temp_2 = 4096;','temp_2 = 4096;\n    temp_5 = temp_1011;'),           # read before its place
             base.replace('temp_15 = (temp_1 + 5) * 8;','temp_15 = temp_14;'),                    # the same probe twice: no
             base.replace('    temp_1011 = uint','    temp_1011 = 0.0;\n    temp_1011 = uint'),  # set twice
             base.replace('temp_1124 = temp_11 + 2;','temp_1124 = temp_11 + 7;'),                  # another row
             base.replace('void o2n_mesh_body()','void other()')]
        for b in bad:
            self.assertNotEqual(b,base)
        for b in (bad[0],bad[2],bad[3],bad[4]):
            with self.assertRaises(op.Refused):
                op.one_probe(b,['temp_1'])
        with self.assertRaises(op.Refused):
            op.one_probe(base,['temp_999999'])

    def test_zeldas_lists(self):
        p=mb.key_list(ROOT/'games/oot-test/one-probe.txt',lambda v:[x.strip() for x in v.split(';')])
        r=mb.key_list(ROOT/'games/oot-test/maxregs.txt',int)
        self.assertEqual(len(p),8)
        self.assertTrue(all(v for v in p.values()))
        self.assertTrue(all(64<=v<=128 for v in r.values()))
        self.assertTrue(set(p)<=set(r))
        hidden=mb.hidden_list(ROOT/'games/oot-test/hidden-mesh.txt')
        self.assertTrue(set(hidden)<=set(p))

    def test_dominant_probe_in_main_needs_no_seeds(self):
        vs = shader().replace('void o2n_mesh_body()', 'void main()').replace('void main()\n{\n}\n', '')
        t, f = op.one_probe(vs, None, body='main')
        self.assertEqual(f['probe blocks'], 1)
        self.assertEqual(t.count('LoadMultiRawV4('), 3)
        self.assertEqual(t.count('LoadMultiRaw('), 8)
        self.assertNotIn('o2n_p0h', t)
        self.assertNotIn('o2n_p0u', t)
        order = re.findall(r'o2n_p0k = (?:temp_\d+ > o2n_p0c \? )?(temp_\d+)', t)
        cmps = re.findall(r'o2n_p0k = (temp_\d+) > o2n_p0c \?', t)
        self.assertEqual(len(order), 8)
        self.assertEqual(len(cmps), 7)
        self.assertEqual({int(x[5:]) - 10 for x in order}, set(range(8)))
        self.assertEqual([int(x[5:]) - 30 for x in cmps], [int(x[5:]) - 10 for x in order][1:])


if __name__=='__main__':unittest.main()
