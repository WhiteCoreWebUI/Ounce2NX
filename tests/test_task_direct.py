"""The task wrapper's direct payload, the flushes as mix() (tools/shaders/o2n_mesh.py, --direct-task and
--fast) and uam's --o2n-fast."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
import o2n_mesh as om  # noqa: E402

UAM=Path(os.environ.get('O2N_TEST_UAM',ROOT/'external/bin/o2n-uam'))


def info(payload=256, threads=32):
    return {'threads':threads,'payload':payload,'isbe':0,'task':True}


# What the translator writes for a task shader: the workgroup's number read from shared memory, a list of
# items at a computed place, words at constant places and the count's word.
def body(i, extra=''):
    lay,size=om.task_memory(i)
    return '''#version 450
layout (local_size_x = %d, local_size_y = 1, local_size_z = 1) in;
shared uint shared_memory[%d];
void main()
{
    int temp_1;
    int temp_2;
    float temp_3;
    temp_1 = (int(shared_memory[0]) << 5) + int(gl_LocalInvocationID.x);
    temp_2 = temp_1 * 4;
    if ((abs(temp_3) < 1.17549435E-38 ? 0.0 : temp_3) < 1.0)
    {
        shared_memory[int(uint(temp_2 + %d) >> 2)] = uint(temp_1);
    }
    shared_memory[%d] = floatBitsToUint(temp_3);
    shared_memory[%d] = uint(temp_1);
%s}
'''%(i['threads'],(size+3)//4,lay[2]+16,(lay[2]>>2)+2,(lay[2]>>2)+om.TASK_COUNT_AT//4,extra)


def wrap(i, direct=True, fast=False, **k):
    return om.wrap_task(body(i,**k),i,direct,fast)


class DirectPayload(unittest.TestCase):
    def setUp(self):
        self.i=info()
        self.g=wrap(self.i)
        at=self.g.rindex('void main()')
        self.body,self.main=self.g[self.g.index('void o2n_task_body()'):at],self.g[at:]

    def test_is_off_unless_asked(self):
        old=om.wrap_task(body(self.i),self.i)
        self.assertNotIn('direct payload',old)
        self.assertNotIn('mix(temp_3',old)
        self.assertIn('shared_memory[',old)

    def test_the_body_stores_in_the_payload(self):
        self.assertNotIn('shared_memory',self.g)
        self.assertIn('temp_1 = (int(o2n_group) << 5)',self.body)
        self.assertIn('o2n_item((uint(temp_2 + %d) >> 2) - %du, uint(temp_1));'%(om.INPUT+16,om.INPUT//4),self.body)
        self.assertIn('o2n_word(2u, floatBitsToUint(temp_3));',self.body)
        # the count goes to the payload as before, and to the wrapper
        self.assertIn('o2n_count(1u, uint(temp_1));',self.body)
        count=self.g[self.g.index('void o2n_count('):]
        self.assertIn('o2n_tpay[o2n_pb + w] = v;\n    o2n_launch = v;',count[:count.index('}')])

    def test_an_item_past_the_payload_is_left_out(self):
        item=self.g[self.g.index('void o2n_item('):]
        self.assertIn('if (w < 64u)',item[:item.index('}')])

    def test_the_payload_is_zeroed_before_the_body(self):
        m=self.main
        self.assertLess(m.index('o2n_tpay4[z + lid + 0u] = uvec4(0u);'),m.index('o2n_task_body();'))
        self.assertIn('if (lid < 16u) o2n_tpay4',m)  # 64 words, 16 stores
        for words in (12,64,132,136,512):
            i=info(words*4)
            m=wrap(i)
            m=m[m.rindex('void main()'):]
            got=set()
            for cond,wide,first in re.findall(r'(?:if \(lid < (\d+)u\) )?o2n_tpay(4?)\[z \+ lid \+ (\d+)u\] = ',m):
                for lid in range(int(cond or 32)):
                    n=4 if wide else 1
                    got|={(int(first)+lid)*n+k for k in range(n)}
            self.assertEqual(got,set(range(words)))

    def test_an_odd_payload_is_zeroed_a_word_at_a_time(self):
        g=wrap(info(60))
        self.assertIn('if (lid < 15u) o2n_tpay[z + lid + 0u] = 0u;',g)
        self.assertNotIn('o2n_tpay4',g)

    def test_the_counts_fit_one_word(self):
        self.assertGreaterEqual(1<<om.TASK_DONE_BITS,2*om.TASK_MAX_LAUNCH)
        self.assertLess(((1<<om.TASK_DONE_BITS-1)*om.TASK_MAX_LAUNCH)<<om.TASK_DONE_BITS,1<<32)
        tasks=int(re.search(r'#define MESH_TASK_MAX (\d+)u',(ROOT/'src/runtime/nvn_dk.c').read_text())[1])
        self.assertLessEqual(tasks,1<<om.TASK_DONE_BITS-1)

    def test_without_the_mesh_arguments_word_12_gives_the_place(self):
        self.assertIn('atomicAdd(o2n_tp[args ? 7u : 12u], args ? (n << 11) | 1u : n);',self.main)
        self.assertIn('base = args ? before >> 11 : before;',self.main)

    def test_writes_the_arguments_the_older_wrapper_writes(self):
        old=om.wrap_task(body(self.i),self.i)
        args=lambda g:sorted(re.findall(r'o2n_ta\[(\d+)\] = ',g[g.rindex('void main()'):]),key=int)
        self.assertEqual(args(self.g),args(old))
        self.assertEqual(self.g.count('{'),self.g.count('}'))

    def test_another_form_keeps_the_older_wrapper(self):
        lay,_=om.task_memory(self.i)
        w=lay[2]>>2
        for extra in ('    temp_2 = int(shared_memory[%d]);\n'%(w+2),        # reads its output
                      '    shared_memory[%d] = 1u;\n'%(w+64),                 # past the payload
                      '    shared_memory[int(uint(temp_2 + 4) >> 2)] = 1u;\n', # an item before the list
                      '    shared_memory[temp_2] = 1u;\n'):                   # a place of another form
            g=wrap(self.i,extra=extra)
            self.assertNotIn('direct payload',g,extra)
            self.assertIn(extra.strip(),g)
        self.assertNotIn('direct payload',wrap(info(threads=64)))


class PureFlush(unittest.TestCase):
    def test_a_flush_becomes_mix(self):
        self.assertEqual(om.pure_flush('a = (abs(x.y) < 1.17549435E-38 ? 0.0 : x.y) < 1.0;'),
                         ('a = mix(x.y, 0.0, abs(x.y) < 1.17549435E-38) < 1.0;',1))
        # one inside another, and one of another shape
        x='f((abs(t) < 1.17549435E-38 ? 0.0 : t))'
        got,n=om.pure_flush('(abs(%s) < 1.17549435E-38 ? 0.0 : %s)'%(x,x))
        self.assertEqual(n,1)
        self.assertNotIn('?',got)
        for other in ('(abs(x) < 1.17549435E-38 ? 0.0 : y)','(abs(x) < 1.0 ? 0.0 : x)','abs(x)'):
            self.assertEqual(om.pure_flush(other),(other,0))

    def test_only_when_asked(self):
        self.assertNotIn('mix(temp_3',wrap(info()))
        self.assertIn('mix(temp_3, 0.0, abs(temp_3) < 1.17549435E-38)',wrap(info(),fast=True))


def fast():
    if not UAM.is_file():
        return False
    r=subprocess.run([str(UAM),'--help'],capture_output=True,text=True)
    return 'o2n-fast' in r.stdout+r.stderr


@unittest.skipUnless(fast(),'build the patched uam (with --o2n-fast) first')
class UamFast(unittest.TestCase):
    HEAD='''#version 450
layout (local_size_x = 32) in;
layout (std430, binding = 0) buffer D { int a[4]; float f[4]; uint r[]; } t;
void main()
{
    uint l = gl_LocalInvocationID.x;
'''

    def code(self, text, *options):
        with tempfile.TemporaryDirectory() as d:
            g,o=Path(d)/'s.glsl',Path(d)/'s.dksh'
            g.write_text(self.HEAD+text+'}\n')
            r=subprocess.run([str(UAM),*options,'-s','comp','-o',str(o),str(g)],capture_output=True,text=True)
            self.assertEqual(r.returncode,0,r.stdout+r.stderr)
            return o.read_bytes()

    def test_changes_the_code_only_when_asked(self):
        s='    uint v = l;\n    if (t.a[0] > int(l))\n    {\n        v = v * 3u + 1u;\n    }\n    t.r[l] = v;\n'
        self.assertEqual(self.code(s),self.code(s))
        self.assertNotEqual(self.code(s),self.code(s,'--o2n-fast'))

    def test_keeps_a_not_beside_a_comparison(self):
        """Two conditions joined after the small branches went: up to 2026-12-14 the second lost its NOT."""
        s='''    int x = int(l) * 16 + t.a[2];
    bool late = int(l) > t.a[1];
    uint v = l;
    if (x != 7)
    {
        v = l + 5u;
    }
    if (x <= t.a[0] && %slate)
    {
        t.r[l] = v;
    }
    if (!(x + 8 <= t.a[0] && %slate))
    {
        return;
    }
    t.r[l + 32u] = v;
'''
        self.assertNotEqual(self.code(s%('!','!'),'--o2n-fast'),self.code(s%('',''),'--o2n-fast'))

    def test_keeps_a_flush_in_a_comparison_with_a_constant(self):
        """A copied comparison once lost its flush: 0 < x was true for a denormal."""
        s='''    float x = t.f[l & 3u];
    if (0.0 < %s)
    {
        t.r[l] = l;
    }
'''
        self.assertNotEqual(self.code(s%'mix(x, 0.0, abs(x) < 1.17549435E-38)','--o2n-fast'),
                            self.code(s%'x','--o2n-fast'))


if __name__=='__main__':unittest.main()
