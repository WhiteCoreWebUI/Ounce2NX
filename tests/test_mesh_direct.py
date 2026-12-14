"""The mesh wrapper's direct output and its shorter shifts (tools/shaders/o2n_mesh.py, --direct-out)."""
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
import o2n_mesh as om  # noqa: E402


def info(verts=3, task=False, threads=32):
    return {'threads':threads,'payload':16 if task else 0,'isbe':0,'task':task,'verts':verts,'max_v':64,'max_p':126,
            'vertex':[(None,0),(None,1),(None,2),(None,3),(1,0),(1,1)],'primitive':[],'primitive_system':0,
            'ilen':0,'lmem':0}


# What the translator writes for a mesh shader: the 8-bit store helper, a vertex base with the
# vertex's number in it and one computed elsewhere, words at base + constant, index bytes and the
# primitive count's byte.
def body(i, extra='', helper='(int(uint(temp_3) >> 5)) * %d + (124 & int(temp_3) * 4)', skip=()):
    lay,size=om.memory(i)
    out,prim,span=lay[2],lay[3],om.words_of(i)*128
    words=''.join('    shared_memory[int(uint(temp_4 + 0x%X) >> 2)] = floatBitsToUint(temp_7);\n'%(out+128*k)
                  for k in range(om.words_of(i)) if k not in skip)
    return '''#version 450
layout (local_size_x = %d, local_size_y = 1, local_size_z = 1) in;
shared uint shared_memory[%d];
void dmsh_shared_store8_0(int a0, int a1);
void dmsh_shared_store8_0(int a0, int a1)
{
    shared_memory[a0 >> 2] = uint(a1);
}
void main()
{
    int temp_3;
    int temp_4;
    int temp_5;
    temp_3 = int(gl_LocalInvocationID.x);
    temp_4 = %s;
%s    temp_5 = temp_9;
    shared_memory[int(uint(temp_5 + 0x%X) >> 2)] = 0x3F800000u;
    dmsh_shared_store8_0(temp_3 * 3 + 0x%X, temp_3 + 1);
    dmsh_shared_store8_0(0x%X, 2);
%s}
'''%(i['threads'],(size+3)//4,helper%span if '%d' in helper else helper,words,out+128*4,prim+5,prim+3,extra)


def wrap(i, **k):
    return om.wrap_compute(body(i,**k),i,direct=True)


class Direct(unittest.TestCase):
    def setUp(self):
        self.i=info()
        self.g=wrap(self.i)
        self.body=self.g[self.g.index('void o2n_mesh_body()'):self.g.index('void main()')]
        self.main=self.g[self.g.rindex('void main()'):]

    def test_is_off_unless_asked(self):
        old=om.wrap_compute(body(self.i),self.i)
        self.assertNotIn('direct output',old)
        self.assertNotIn('o2n_shr64',old)
        self.assertIn('dmsh_shared_store8_0(0x',old)

    def test_the_body_stores_in_the_buffers(self):
        self.assertIn('direct output',self.g)
        self.assertNotIn('shared_memory',self.body)
        self.assertNotIn('dmsh_shared_store8',self.g)
        for k in range(6):
            self.assertIn('o2n_mv[o2n_at_4 + %du] = floatBitsToUint(temp_7);'%k,self.body)
        self.assertIn('o2n_mv[o2n_at_5 + 4u] = 0x3F800000u;',self.body)
        # byte 1 of the index area is the workgroup's index 1 + 3 * the thread
        self.assertIn('o2n_index(uint(temp_3 * 3) + 1u, uint(temp_3 + 1));',self.body)
        self.assertIn('o2n_np = uint(2) & 0xffu;',self.body)

    def test_a_base_is_worked_out_where_it_is_defined(self):
        self.assertRegex(self.body,r'temp_4 = .*;\n +o2n_at_4 = o2n_vertex\(uint\(temp_3\)\);')
        # one whose definition does not say its vertex goes through o2n_base
        self.assertRegex(self.body,r'temp_5 = temp_9;\n +o2n_at_5 = o2n_vertex\(o2n_base\(uint\(temp_5\)\)\);')
        for b in (4,5):
            self.assertEqual(self.body.count('uint o2n_at_%d = 0u;'%b),1)

    def test_base_of_another_stride_is_not_taken_for_a_vertex_number(self):
        g=wrap(self.i,helper='(int(uint(temp_3) >> 5)) * 256 + (124 & int(temp_3) * 4)')
        self.assertIn('o2n_at_4 = o2n_vertex(o2n_base(uint(temp_4)));',g)

    def test_vertex_and_index_numbers_stay_in_the_workgroups_part(self):
        self.assertIn('return (o2n_vb + min(v, 63u)) * 6u;',self.g)
        self.assertIn('if (n < 378u)',self.g)
        self.assertIn('o2n_mi[o2n_ib + n] = o2n_vb + min(v & 0xffu, 63u);',self.g)

    def test_order_clears_then_body_then_unused_primitives(self):
        m=self.main
        at=[m.index(x) for x in ('o2n_np = 0u;','o2n_mv[o + 0u] = 0u;','o2n_mi[o2n_ib + n] = o2n_vb;',
                                 'o2n_mesh_body();','np = min(o2n_np, 126u) * 3u;','o2n_mi[o2n_ib + n] = unused;')]
        self.assertEqual(at,sorted(at))
        between=m[at[2]:at[3]],m[at[3]:at[4]]
        for part in between:
            self.assertEqual(part.count('memoryBarrierShared();\n        barrier();'),1)
        self.assertEqual(m.count('{'),m.count('}'))

    def test_the_position_and_words_never_stored_are_zeroed(self):
        z=lambda g:sorted(int(k) for k in re.findall(r'o2n_mv\[o \+ (\d+)u\] = 0u;',g))
        self.assertEqual(z(self.g),[0,1,2,3])
        self.assertEqual(z(wrap(self.i,skip=(5,))),[0,1,2,3,5])

    def test_shared_memory_shrinks_to_what_the_body_reads(self):
        lay,size=om.memory(self.i)
        n=int(re.search(r'shared uint shared_memory\[(\d+)\]',self.g)[1])
        self.assertEqual(n,(lay[2]>>2)+1)
        self.assertLess(4*n,size)

    def test_payload_reads_stay_in_shared_memory(self):
        i=info(task=True)
        i['payload']=64
        low=om.memory(i)[0][2]>>2
        read='    temp_8 = int(shared_memory[int(uint(int(shared_memory[4]) * 4 + 32) >> 2)]) + int(shared_memory[5]);\n'
        g=wrap(i,extra=read)
        self.assertIn('int(shared_memory[min(uint(int(uint(int(shared_memory[4]) * 4 + 32) >> 2)), %du)]) + int(shared_memory[5]);'%low,g)
        # and the word past the payload is one of the array's, zeroed
        self.assertEqual(int(re.search(r'shared uint shared_memory\[(\d+)\]',g)[1]),low+1)
        self.assertIn('if (lid < 5u)\n        {\n            shared_memory[lid < 4u ? lid : %du] = lid == 0u ? kk : 0u;'%low,g)
        self.assertIn('for (uint w = lid; w < 5u; w += 32u)',wrap(info()).split('void main()')[-1])
        # an index inside an index
        self.assertEqual(om._payload_reads('x = shared_memory[int(shared_memory[temp_1])];',8),
                         ('x = shared_memory[min(uint(int(shared_memory[min(uint(temp_1), 8u)])), 8u)];',None))
        self.assertIsNotNone(om._payload_reads('x = shared_memory[8];',8)[1])
        self.assertIsNotNone(om._payload_reads('shared_memory[temp_1] = 1u;',8)[1])

    def test_a_dead_workgroup_of_a_task_writes_unused_primitives_only(self):
        i=info(task=True)
        m=wrap(i)
        m=m[m.rindex('void main()'):]
        live=m[m.index('if (gi < min(p3, p2))'):m.index('// From this thread')]
        self.assertIn('o2n_mesh_body();',live)
        after=m[m.index('// From this thread'):]
        for gone in ('o2n_mesh_body','o2n_mv','barrier','shared_memory'):
            self.assertNotIn(gone,after)

    def test_points_and_lines_keep_the_old_marker(self):
        for verts in (1,2):
            self.assertIn('uint unused = 0xffffffffu;',wrap(info(verts)))
        self.assertIn('uint unused = (p7 & 1u) != 0u ? o2n_vb : 0xffffffffu;',self.g)

    def test_another_form_keeps_the_older_wrapper(self):
        lay,_=om.memory(self.i)
        old=lambda g:self.assertNotIn('direct output',g)
        # a word between two components, a read of an output, a byte before the count, 64 threads
        old(wrap(self.i,extra='    shared_memory[int(uint(temp_4 + 0x%X) >> 2)] = 1u;\n'%(lay[2]+4)))
        old(wrap(self.i,extra='    temp_8 = shared_memory[int(uint(temp_4 + 0x%X) >> 2)];\n'%lay[2]))
        old(wrap(self.i,extra='    dmsh_shared_store8_0(0x%X, 1);\n'%(lay[3]+1)))
        old(wrap(info(threads=64)))
        i=info()
        i['primitive']=[(3,0)]  # per-primitive outputs
        self.assertEqual(om.direct_out(body(i),i),(None,'per-primitive outputs'))


# Lines as the translator writes them.
SHR64=('temp_4 = min(uint(temp_3%s), 64u);','temp_5 = int(temp_4) - 32;',
       'temp_9 = temp_4 < 32u ? (int(temp_4) == 0 ? floatBitsToInt(temp_1) : int(floatBitsToUint(temp_1) >> int(temp_4)) | '
       'floatBitsToInt(temp_2) << 32 - int(temp_4)) : (uint(temp_5) < 32u ? int(floatBitsToUint(temp_2) >> temp_5) : 0);')
SHL1=('temp_4 = min(uint(temp_3%s), 64u);','temp_5 = int(temp_4) - 32;',
      'temp_9 = temp_4 < 32u ? (int(temp_4) == 0 ? -1 : -1 << int(temp_4) | int(0u >> 32 - int(temp_4))) : (uint(temp_5) < 32u ? 0 << temp_5 : 0);')
SHR=('temp_4 = uint(temp_3%s);','temp_5 = 0;','temp_9 = temp_4 < 32u ? int(uint(temp_1) >> int(temp_4)) : 0;')
SHL=('temp_4 = uint(temp_3%s);','temp_5 = 0;','temp_9 = temp_4 < 32u ? int(temp_1) << int(temp_4) : 0;')
MASK=('temp_4 = min(uint(temp_3%s), 64u);','temp_5 = int(temp_4) - 32;',
      'temp_9 = !(uint(temp_3) > 31u) ? ~(temp_4 < 32u ? (int(temp_4) == 0 ? -1 : -1 << int(temp_4) | int(0u >> 32 - int(temp_4))) '
      ': (uint(temp_5) < 32u ? 0 << temp_5 : 0)) : -1;')
DECL='    uint temp_4;\n'


def text(lines, mask=''):
    return DECL+''.join('    %s\n'%(l%mask if '%s' in l else l) for l in lines)


class Shifts(unittest.TestCase):
    def test_which_form_is_written(self):
        for lines,name in ((SHR64,'o2n_shr64(floatBitsToInt(temp_1), floatBitsToInt(temp_2), uint(temp_4))'),
                           (SHL1,'o2n_shl(-1, uint(temp_4))'),(SHR,'o2n_shr(int(temp_1), uint(temp_4))'),
                           (SHL,'o2n_shl(int(temp_1), uint(temp_4))')):
            got,n=om.short_shifts(text(lines))
            self.assertEqual(n,1)
            self.assertIn(name,got)
        # a masked amount is under 32: no last choice
        got,n=om.short_shifts(text(SHR64,' & 31'))
        self.assertIn('o2n_shr64w(',got)

    def test_other_text_stays(self):
        other=list(SHR64)
        other[1]='temp_5 = int(temp_4) - 31;'  # not the amount - 32
        self.assertNotIn('o2n_shr64',om.short_shifts(text(other))[0])
        other[1]=SHR64[1]
        other[2]=SHR64[2].replace('floatBitsToUint(temp_1) >>','floatBitsToUint(temp_6) >>')  # two low words
        self.assertEqual(om.short_shifts(text(other))[0].count('o2n_shr64'),0)
        signed=text(SHR).replace('uint(temp_1) >>','temp_1 >>')  # a signed shift: temp_1 is not declared uint
        self.assertNotIn('o2n_shr(',om.short_shifts(signed)[0])

    @unittest.skipUnless(shutil.which('g++'),'needs g++')
    def test_same_values_for_every_amount(self):
        """Both texts compiled as C++ (the same words in both languages) and compared."""
        cpp='''#include <cstdint>
#include <cstdio>
#include <cstring>
typedef uint32_t uint;
static int mix(int a, int b, bool c) { return c ? b : a; }
static int floatBitsToInt(float f) { int i; memcpy(&i, &f, 4); return i; }
static uint floatBitsToUint(float f) { uint i; memcpy(&i, &f, 4); return i; }
static uint min(uint a, uint b) { return a < b ? a : b; }
'''+''.join('static '+l+'\n' if l.startswith('int o2n_') else l+'\n' for l in om.SHORT_SHIFTS.strip().split('\n'))
        n=0
        for lines in (SHR64,SHL1,SHR,SHL,MASK):
            for mask in ('',' & 31'):
                t=text(lines,mask)
                new,c=om.short_shifts(t)
                self.assertEqual(c,1)
                for name,b in (('a',t),('b',new)):
                    b=b.replace('    uint temp_4;\n','    uint temp_4;\n    int temp_5, temp_9;\n')
                    ty='float' if lines is SHR64 else 'int'
                    cpp+='static int %s%d(int x, int y, int temp_3)\n{\n    %s temp_1, temp_2;\n    memcpy(&temp_1, &x, 4);\n    memcpy(&temp_2, &y, 4);\n%s    (void)temp_5; (void)temp_2;\n    return temp_9;\n}\n'%(name,n,ty,b)
                n+=1
        cpp+='''int main()
{
    uint s = 1, bad = 0;
    for (int t = -40; t < 140; t++)
        for (int k = 0; k < 400; k++) {
            int x = int(s = s * 1664525u + 1013904223u), y = int(s = s * 1664525u + 1013904223u);
            if (k < 4) { x = k & 1 ? -1 : 0; y = k & 2 ? -1 : 0; }
'''+''.join('            bad += a%d(x, y, t) != b%d(x, y, t);\n'%(k,k) for k in range(n))+'''        }
    printf("%u\\n", bad);
    return bad != 0;
}
'''
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)
            (p/'t.cpp').write_text(cpp)
            r=subprocess.run(['g++','-fwrapv','-O1','-o',str(p/'t'),str(p/'t.cpp')],capture_output=True,text=True)
            self.assertEqual(r.returncode,0,r.stderr[:2000])
            r=subprocess.run([str(p/'t')],capture_output=True,text=True)
            self.assertEqual((r.returncode,r.stdout),(0,'0\n'))


if __name__=='__main__':unittest.main()
