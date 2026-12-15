"""Mesh shaders that leave out the light of hidden vertices (tools/shaders/o2n_hidden.py), and the parameter
words the runtime gives them (src/runtime/nvn_dk.c, gpu_mesh_hidden)."""
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
import o2n_hidden as oh  # noqa: E402
import o2n_meshbuild as mb  # noqa: E402

HEAD='''#version 450
layout (binding = 13, std430) buffer o2n_p { uint o2n_mp[]; };
uint o2n_np, o2n_vb, o2n_ib;
uvec4 gmem_vec;
uint o2n_vertex(uint v)
{
    return (o2n_vb + min(v, 63u)) * 7u;
}

void o2n_index(uint n, uint v)
{
    if (n < 126u)
    {
        o2n_mi[o2n_ib + n] = o2n_vb + min(v & 0xffu, 63u);
    }
}

uint fun0(uint a)
{
    gmem_vec[1] = LoadA(a + 4u);
    return LoadA(a);
}

'''
BODY='''void o2n_mesh_body()
{
    uint temp_1;
    uint temp_2;
    float temp_3;
    float temp_4;
    uint temp_5;
    bool temp_6;
    uint temp_7;
    temp_1 = gl_LocalInvocationID.x;
    temp_7 = fun0(temp_1);
    temp_2 = gmem_vec[1];
    temp_7 = fun0(temp_1 + 64u);
    temp_5 = gmem_vec[1];
    temp_3 = uintBitsToFloat(temp_2) * 2.0;
    temp_6 = temp_1 < 12u;
    temp_4 = uintBitsToFloat(LoadB(temp_5));
    if (temp_6)
    {
        o2n_mv[o2n_vertex(temp_1) + 0u] = floatBitsToUint(temp_3);
        o2n_mv[o2n_vertex(temp_1) + 1u] = floatBitsToUint(temp_3 + 1.0);
        o2n_mv[o2n_vertex(temp_1) + 2u] = 0u;
        o2n_mv[o2n_vertex(temp_1) + 3u] = 0x3F800000u;
        temp_4 = temp_4 * temp_3;
        o2n_mv[o2n_vertex(temp_1) + 4u] = floatBitsToUint(temp_4);
    }
    o2n_index(temp_1 * 3u, temp_1);
    o2n_np = 4u;
}
'''
TAIL='''void main()
{
    o2n_mesh_body();
}
'''


class Hidden(unittest.TestCase):
    def cut(self,own,body=BODY):
        out,facts=oh.skip_hidden(HEAD+body+TAIL,own)
        inner=out[out.index('void o2n_mesh_body()'):out.index('void main()')]
        at=inner.index('    if (o2n_see)\n')
        return out,inner[:at],inner[at:],facts

    def test_positions_come_first_and_the_light_behind_the_test(self):
        for own in (True,False):
            out,a,b,facts=self.cut(own)
            self.assertTrue(out.endswith(TAIL))
            # Positions, indices and the count need one load; the light the other two.
            self.assertIn('    temp_7 = fun0(temp_1);\n    temp_2 = gmem_vec[1];\n',a)
            for text in ('LoadB','temp_5 = ','temp_4 = ','+ 4u] = '):
                self.assertNotIn(text,a)
                self.assertIn(text,b)
            for text in ('o2n_index(','o2n_np = ','temp_3 = '):
                self.assertIn(text,a)
                self.assertNotIn(text,b)
            # The second part reads gmem_vec only after its own load.
            self.assertLess(b.index('fun0(temp_1 + 64u);'),b.index('temp_5 = gmem_vec[1];'))
            self.assertEqual(facts['vertices'],1)
            # A hidden vertex stands outside the clip volume.
            for k,word in enumerate(('0x40000000u','0x40000000u','0x40000000u','0x3F800000u')):
                self.assertIn('o2n_mv[o2n_o0 + %du] = o2n_see ? o2n_q0[%d] : %s;'%(k,k,word),a)

    def test_threads_test_their_own_box_or_every_triangle(self):
        out,a,_,_=self.cut(True)
        self.assertNotIn('barrier();',a)
        self.assertNotIn('o2n_sp',out)
        out,a,_,_=self.cut(False)
        # Shared words are cleared, filled and read with a barrier between each two.
        order=[a.index(t) for t in ('o2n_sv[n] = 0u;','o2n_sp[o2n_v0 * 4u + 0u]','o2n_tris(','o2n_sv[o2n_v0] != 0u')]
        self.assertEqual(order,sorted(order))
        for lo,hi in zip(order,order[1:]):
            self.assertIn('    memoryBarrierShared();\n    barrier();\n',a[lo:hi])
        self.assertIn('o2n_mi[o2n_ib + n] = o2n_vb + min(v & 0xffu, 63u);\n',out)
        self.assertIn('o2n_si[n] = min(v & 0xffu, 63u);',out)
        self.assertLess(out.index('shared uint o2n_si[126];'),out.index('void o2n_index('))

    @unittest.skipUnless(shutil.which('c++'), 'host C++ compiler required')
    def test_a_triangle_with_a_pixel_is_never_left_out(self):
        """The shader's own text compiled as C++ and run on random triangles (tests/mesh_hidden.cpp)."""
        shared=oh.SHARED%{'pos':256,'idx':126,'verts':64}
        text=(oh.TEST+shared).replace('shared ','static ')
        text=re.sub(r'\.xy\b','.xy()',text)
        text=re.sub(r'(?<![\w.])(\d+\.\d+|\d+e-?\d+)(?![\w.])',lambda m: m[1]+'f' if '.' in m[1] else 'float(%s)'%m[1],text)
        with tempfile.TemporaryDirectory() as directory:
            (Path(directory)/'hidden_test.inc').write_text(text,encoding='utf-8')
            for name,change in (('as it is',None),('a pixel too few',('o2n_hi.xy() - 0.4f','o2n_hi.xy() - 1.4f')),
                                ('a depth range too narrow',('float o2n_pad = float(8e-6) + 0.5f *','float o2n_pad = -0.3f *')),
                                ('rows of the width',('* o2n_pitch +','* o2n_mp[20] +')),
                                ('a fourth vertex off the plane forgotten',('o2n_off += abs(','o2n_off += 0.0f * abs(')),
                                ('the plane leans the other way',('+ o2n_gy * float(o2n_y)','- o2n_gy * float(o2n_y)')),
                                ('the box alone',('if (o2n_sn < 3u || o2n_sn > 4u || !(abs(o2n_det)','if (true || !(abs(o2n_det)')),
                                ('a line taken the wrong way round',('o2n_side(c, o2n_s2.xy(), o2n_s0.xy())','o2n_side(c, o2n_s0.xy(), o2n_s2.xy())'))):
                if change:
                    self.assertEqual(text.count(change[0]),1,change[0])
                    (Path(directory)/'hidden_test.inc').write_text(text.replace(*change),encoding='utf-8')
                binary=Path(directory)/'mesh_hidden'
                subprocess.run(['c++','-O1','-Wall','-Wno-unused-function','-Wno-unused-variable','-Wno-parentheses','-Werror','-ffp-contract=off','-I',directory,
                                str(ROOT/'tests/mesh_hidden.cpp'),'-o',str(binary)],check=True)
                result=subprocess.run([str(binary)],capture_output=True,text=True)
                if change:
                    self.assertNotEqual(result.returncode,0,'not seen: '+name)
                else:
                    self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                    self.assertIn('hidden test passed',result.stdout)
                print(name+':',result.stdout.splitlines()[0])

    def test_with_the_word_unset_every_vertex_is_seen(self):
        on='o2n_mp[%du] == 0x%Xu'%(oh.HIDDEN_AT,oh.HIDDEN_ON)
        self.assertIn('bool o2n_see = !(%s) || o2n_seen();'%on,self.cut(True)[1])
        a=self.cut(False)[1]
        self.assertIn('bool o2n_on = %s;'%on,a)
        self.assertIn('bool o2n_see = !o2n_on;',a)

    def test_refuses_what_it_cannot_order(self):
        # An attribute of a value that the positions set again later.
        late=BODY.replace('    o2n_index(','    if (temp_6)\n    {\n        o2n_mv[o2n_vertex(temp_1) + 5u] = temp_2;\n    }\n'
                          '    temp_2 = 7u;\n    o2n_index(temp_2, temp_2);\n    o2n_index(')
        for body in (late,BODY.replace('    o2n_np = 4u;','    memoryBarrier();\n    o2n_np = 4u;'),
                     BODY.replace('+ 3u] = 0x3F800000u','+ 6u] = 0u'),
                     BODY.replace('    o2n_np = 4u;','    for (;;)\n    {\n    }')):
            with self.assertRaises(oh.Refused):
                oh.skip_hidden(HEAD+body+TAIL,True)

    def test_the_runtime_writes_the_words_the_shader_reads(self):
        c=(ROOT/'src/runtime/nvn_dk.c').read_text(encoding='utf-8')
        self.assertEqual(int(re.search(r'#define MH_AT (\d+)u',c)[1]),oh.HIDDEN_AT)
        self.assertEqual(int(re.search(r'#define MH_ON (0x\w+)u',c)[1],16),oh.HIDDEN_ON)
        self.assertEqual(int(re.search(r'#define MH_WORDS (\d+)u',c)[1]),12)
        words=dict(re.findall(r'    w\[(\d)\] = (.+);\n',c[c.index('static bool mh_draw('):c.index('static void mh_window_log(')]))
        for name,v in (('ML_AT',oh.LIGHT_AT),('ML_SB',oh.SB_LIGHT),('ML_STEP1',oh.LIGHT_1),('ML_STEP2',oh.LIGHT_2)):
            self.assertEqual(int(re.search(r'#define %s (\w+?)u\b'%name,c)[1],0),v)
        self.assertEqual(words,{'0':'MH_ON','1':'(uint32_t)a','2':'(uint32_t)(a >> 32)','3':'d->pitch','4':'vw','5':'vh'})

    def test_zeldas_list_and_its_profile_name_the_same_shaders(self):
        listed={k for k in mb.hidden_list(ROOT/'games/oot-test/hidden-mesh.txt')}
        profile=(ROOT/'games/oot-test/profile.ini').read_text(encoding='utf-8')
        keys=' '.join(re.findall(r'^gpu_mesh_hidden_shaders = (.+)$',profile,re.M)).split()
        self.assertEqual({str(k) for k in listed},set(keys))


class RingRoom(unittest.TestCase):
    """What a mesh draw has room for (nvn_dk.c mesh_cap): the meadow's plants launched 1947 workgroups of 128
    vertices of 25 words from one indirect draw, and those past the room were not drawn (EVT176)."""
    def test_an_indirect_draw_has_room_for_the_meadows_plants(self):
        c=(ROOT/'src/runtime/nvn_dk.c').read_text(encoding='utf-8')
        ring=int(re.search(r'#define MESH_RING \((\d+)u << 20\)',c)[1])<<20
        most=int(re.search(r'#define MESH_IND_GROUPS (\d+)u',c)[1])
        self.assertIn('cap = (MESH_RING - pay - 0x400u) / (vper + iper + 8u);',c)
        vper,iper=128*25*4,192*4
        self.assertGreaterEqual(min(most,(ring-0x400)//(vper+iper+8)),1947+1947//2)


if __name__=='__main__':unittest.main()