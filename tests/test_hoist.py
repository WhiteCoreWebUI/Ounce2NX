"""tools/shaders/o2n_hoist.py (o2n_meshbuild.py --hoist): parts of expressions worked out as soon as their operands
are known, with the same results and fewer values alive at once."""
from pathlib import Path
import os, re, subprocess, sys, tempfile, unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
import o2n_hoist as oh

UAM=Path(os.environ.get('O2N_TEST_UAM',ROOT/'external/bin/o2n-uam'))

HEAD='''#version 450 core
layout (local_size_x = 32, local_size_y = 1, local_size_z = 1) in;
layout (binding = 3, std140) uniform _cp_c3
{
    precise vec4 data[4096];
} cp_c3;
layout (binding = 0, std430) buffer _cp_s0
{
    uint data[];
} cp_s0;
layout (binding = 1, std430) buffer _cp_s1
{
    uint data[];
} cp_s1;
uint gmem_vec[3];
int Load(int a)
{
    gmem_vec[0] = cp_s0.data[a + 1];
    gmem_vec[1] = cp_s0.data[a + 2];
    gmem_vec[2] = cp_s0.data[a + 3];
    return int(cp_s0.data[a]);
}
'''


def shader(probes=8,rows=6,extra=None):
    """A body in the translator's way that loads probes (four numbers a row) and their weights first and then
    sums each number over them, as Ocarina of Time's ground grass does (3fa631a86435d3e8)."""
    decl,body=[],[]
    def f(n): decl.append('    precise float temp_%d;'%n)
    def i(n): decl.append('    int temp_%d;'%n)
    i(1); body.append('    temp_1 = int(gl_LocalInvocationID.x) * 512;')
    for p in range(probes):
        w=100+p; i(w); f(w+50)
        body.append('    temp_%d = Load(temp_1 + %d);'%(w,p*64))
        body.append('    temp_%d = intBitsToFloat(temp_%d) * cp_c3.data[%d].x;'%(w+50,w,p))
        for r in range(rows):
            n=1000+p*40+r*4
            i(n); f(n+1); f(n+2); f(n+3)
            body.append('    temp_%d = Load(temp_1 + %d);'%(n,p*64+4+r*4))
            for c in range(3):
                body.append('    temp_%d = uintBitsToFloat(gmem_vec[%d]);'%(n+1+c,c))
    f(90); body.append('    temp_90 = 1.0 / (%s);'%' + '.join('temp_%d'%(150+p) for p in range(probes)))
    for r in range(rows):
        for c in range(4):
            def v(p):
                n=1000+p*40+r*4
                return 'intBitsToFloat(temp_%d)'%n if c==0 else 'temp_%d'%(n+c)
            e='%s * temp_150'%v(0)
            for p in range(1,probes):
                e='fma(%s, temp_%d, %s)'%(v(p),150+p,e)
            o=2000+r*4+c; f(o)
            body.append('    temp_%d = temp_90 * %s;'%(o,e))
            body.append('    cp_s1.data[gl_LocalInvocationID.x * %du + %du] = floatBitsToUint(temp_%d * temp_%d);'%(rows*4,r*4+c,o,o))
    if extra:
        body+=extra
    return HEAD+'void o2n_mesh_body()\n{\n'+'\n'.join(decl+body)+'\n}\n\nvoid main()\n{\n    o2n_mesh_body();\n}\n'


def body_of(g,name='o2n_mesh_body'):
    L=g.split('\n')
    a=L.index('void %s()'%name)+1
    return L[a+1:L.index('}',a+1)]


def regs(g):
    """uam's registers for the shader."""
    with tempfile.TemporaryDirectory() as d:
        src=os.path.join(d,'s.glsl'); out=os.path.join(d,'s.dksh')
        open(src,'w').write(g)
        r=subprocess.run([str(UAM),'-s','comp','-o',out,src],capture_output=True,text=True)
        if r.returncode:
            raise AssertionError(r.stdout+r.stderr)
        b=open(out,'rb').read()
        po=int.from_bytes(b[16:20],'little')
        return int.from_bytes(b[po+8:po+12],'little')


class Hoist(unittest.TestCase):
    def test_the_sums_grow_as_the_probes_arrive(self):
        g=shader()
        h,facts=oh.hoist(g)
        self.assertEqual(facts['functions'],1)
        self.assertFalse(facts['refused'])
        a,b=facts['alive']
        self.assertEqual(a,oh.alive(body_of(g)))
        self.assertGreater(a,oh.LEAST_ALIVE)
        self.assertLess(b,a//2)
        self.assertIsNone(oh.verify(body_of(g),body_of(h)))
        # Only precise float temporaries are made, declared first.
        new=body_of(h)
        made=[l for l in new if oh.PREFIX in l and oh._DECL.match(l)]
        self.assertTrue(made and all(l.startswith('    precise float %s'%oh.PREFIX) for l in made))
        self.assertEqual(new[:len(made)],made)
        # Every line with an effect is still there, in the same order.
        eff=lambda L:[l for l in L if not oh._DECL.match(l) and (not oh._ASSIGN.match(l) or 'Load(' in l)]
        self.assertEqual(eff(body_of(g)),eff(new))

    def test_below_the_threshold_nothing_changes(self):
        g=shader(probes=2,rows=2)
        self.assertLessEqual(oh.alive(body_of(g)),oh.LEAST_ALIVE)
        h,facts=oh.hoist(g)
        self.assertEqual(h,g)
        self.assertEqual(facts['functions'],0)

    def test_repeated_parts_are_taken_out_once(self):
        # The translator repeats parts, as in sqrt(x * x + y * y): both copies read the same temporary.
        g=shader(extra=['    temp_3000 = sqrt(fma(%s, %s, 1.0));'%((('fma(temp_1001, temp_151, temp_1041 * temp_150)',)*2))])
        g=g.replace('    int temp_1;','    int temp_1;\n    precise float temp_3000;')
        h,facts=oh.hoist(g)
        self.assertIsNone(oh.verify(body_of(g),body_of(h)))
        # fma(x, x, 1.0) with x taken out once: x's temporary is read twice in one part.
        defs=[l for l in body_of(h) if re.match(r'    %s\d+ = fma\((%s\d+), \1, 1\.0\);$'%(oh.PREFIX,oh.PREFIX),l)]
        self.assertEqual(len(defs),1)

    def test_statements_that_are_not_precise_float_stay_whole(self):
        g=shader(extra=['    temp_3001 = int(fma(temp_1001, temp_151, temp_1041 * temp_150));'])
        g=g.replace('    int temp_1;','    int temp_1;\n    int temp_3001;')
        h,_facts=oh.hoist(g)
        self.assertIn('    temp_3001 = int(fma(temp_1001, temp_151, temp_1041 * temp_150));',body_of(h))

    def test_nothing_moves_past_a_write_of_its_operands(self):
        # temp_150 is written again by a line with an effect, after which the sums read it.
        g=shader(probes=8,rows=6,extra=None)
        L=g.split('\n')
        at=L.index('    temp_90 = 1.0 / (%s);'%' + '.join('temp_%d'%(150+p) for p in range(8)))
        L.insert(at,'    temp_150 = uintBitsToFloat(cp_s0.data[temp_1]);')
        g='\n'.join(L)
        h,facts=oh.hoist(g)
        self.assertFalse(facts['refused'])
        new=body_of(h)
        w=new.index('    temp_150 = uintBitsToFloat(cp_s0.data[temp_1]);')
        for n,l in enumerate(new[:w]):
            m=oh._ASSIGN.match(l)
            if m and m[2].startswith(oh.PREFIX):
                self.assertNotRegex(l,r'\btemp_150\b')

    def test_verify_sees_wrong_results(self):
        g=shader()
        old=body_of(g)
        new=body_of(oh.hoist(g)[0])
        parts=[n for n,l in enumerate(new) if re.match(r'\s*%s\d+ = '%oh.PREFIX,l)]
        loads=[n for n,l in enumerate(new) if 'Load(' in l]
        faults={}
        b=list(new); n=parts[3]; b.insert(loads[0],b.pop(n)); faults['a part before its operand is loaded']=b
        b=list(new); b[0]=b[0].replace('precise float','float'); faults['a part that is not precise']=b
        b=list(new); n=[p for p in parts if '*' in new[p]][0]; b[n]=b[n].replace('*','+',1); faults['an operator changed']=b
        b=list(new); n=[k for k,l in enumerate(new) if 'gmem_vec[1]' in l][5]; ld=max(k for k in loads if k<n)
        b.insert(ld,b.pop(n)); faults['a read of a load moved before it']=b
        b=list(new); n=[k for k,l in enumerate(new) if l.startswith('    cp_s1.data')][0]; del b[n]; faults['a line with an effect lost']=b
        b=list(new); n=[k for k,l in enumerate(new) if l.startswith('    cp_s1.data')]; b[n[0]],b[n[1]]=b[n[1]],b[n[0]]; faults['lines with effects swapped']=b
        b=list(new); n=parts[-1]; name=oh._ASSIGN.match(new[n])[2]
        use=next(k for k in range(n+1,len(new)) if re.search(r'\b%s\b'%name,new[k]))
        b.insert(use,b.pop(n)); faults['a part after its use']=b
        b=list(new); b.insert(len(made(new)),'    precise float temp_9999;'); faults['a line added']=b
        for name,b in faults.items():
            with self.subTest(name):
                self.assertIsNotNone(oh.verify(old,b))

    def test_build_switch(self):
        sb=(ROOT/'tools/shaders/o2n_shbuild.py').read_text()
        self.assertIn('"hoist")',sb)
        self.assertIn('"o2n_hoist.py")',sb)  # a change of the pass builds the shaders again
        mb=(ROOT/'tools/shaders/o2n_meshbuild.py').read_text()
        self.assertIn('"--hoist")',mb)

    @unittest.skipUnless(UAM.is_file(),'build the patched uam first')
    def test_fewer_registers(self):
        g=shader()
        h,_facts=oh.hoist(g)
        self.assertLess(regs(h),regs(g)*3//4)


def made(body):
    return [l for l in body if oh._DECL.match(l) and oh._DECL.match(l)[2].startswith(oh.PREFIX)]


if __name__=='__main__':
    unittest.main()
