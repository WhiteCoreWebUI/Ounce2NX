"""The mesh wrappers' parts for gpu_mesh_task_args and gpu_mesh_indexed, and their per-primitive
outputs (tools/shaders/o2n_mesh.py)."""
from pathlib import Path
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import types
import unittest
from unittest import mock

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
import o2n_mesh as om  # noqa: E402
import o2n_shbuild as sb  # noqa: E402

# A translated body as the translator writes one: one local size, one shared_memory array, one main.
BODY='''#version 450
layout (local_size_x = 32, local_size_y = 1, local_size_z = 1) in;
shared uint shared_memory[%d];
void main()
{
    do
    {
        shared_memory[1] = shared_memory[1] + 1u;
    } while (shared_memory[1] < 4u);
}
'''


def task_info(payload=64, threads=32):
    return {'threads':threads,'payload':payload,'ilen':0,'lmem':0}


def mesh_info(verts=3, task=False):
    return {'threads':32,'payload':16 if task else 0,'isbe':0,'task':task,'verts':verts,'max_v':64,'max_p':126,
            'vertex':[(None,0),(None,1),(None,2),(None,3),(1,0),(1,1)],'primitive':[],'primitive_system':0,
            'ilen':0,'lmem':0}


def body_for(size):
    return BODY%((size+3)//4)


class DummyWorkgroup(unittest.TestCase):
    '''The one mesh workgroup a dispatch of none runs (meshfix_csh.glsl: max(n, 1)).'''
    def setUp(self):
        i=mesh_info(task=True)
        self.glsl=om.wrap_compute(body_for(om.memory(i)[1]),i)
        self.main=self.glsl[self.glsl.rindex('void main()'):]

    def test_skips_the_body_and_writes_only_unused_primitives(self):
        self.assertIn('if (gi >= min(o2n_mp[3], o2n_mp[2]))',self.main)
        dead,live=self.main.split('\n    else\n')
        for gone in ('o2n_mesh_body','shared_memory','barrier','o2n_mv','o2n_tmap','o2n_tpay'):
            self.assertNotIn(gone,dead)
            if gone!='o2n_mesh_body':
                self.assertIn(gone,live)
        # as many indices as the live way writes, each an unused primitive's
        self.assertIn('for (uint n = lid; n < 378u; n += 32u)',dead)
        self.assertIn('for (uint n = lid; n < 378u; n += 32u)',live)
        self.assertIn('o2n_mi[g * 378u + n] = unused;',dead)
        self.assertEqual(re.findall('uint unused = .*;',dead),re.findall('uint unused = .*;',live))
        self.assertEqual(live.count('o2n_mesh_body();'),1)
        self.assertEqual(self.main.count('{'),self.main.count('}'))

    def test_a_mesh_shader_without_a_task_has_no_such_way(self):
        i=mesh_info()
        main=om.wrap_compute(body_for(om.memory(i)[1]),i)
        main=main[main.rindex('void main()'):]
        self.assertNotIn('else',main)
        self.assertEqual(main.count('{'),main.count('}'))


class TaskArgs(unittest.TestCase):
    def setUp(self):
        i=task_info()
        self.glsl=om.wrap_task(body_for(om.task_memory(i)[1]),i)

    def test_binds_the_mesh_parameters_at_their_own_binding(self):
        self.assertIn('layout (binding = %d, std430) buffer _o2n_ta'%om.SB_TARGS,self.glsl)
        # Not one the wrapper's other buffers or the game's (below SB_TPAY) use.
        self.assertNotIn(om.SB_TARGS,(om.SB_PARAM,om.SB_VTX,om.SB_IDX))
        self.assertGreaterEqual(om.SB_TARGS,om.SB_TPAY)

    def test_only_with_task_parameter_1_and_by_the_last_workgroup(self):
        at=self.glsl.index('o2n_tp[1] != 0u && lid == 0u')
        tail=self.glsl[at:]
        self.assertIn('atomicAdd(o2n_tp[7], 1u) + 1u == max(o2n_tp[4], 1u)',tail)
        self.assertLess(tail.index('memoryBarrierBuffer()'),tail.index('atomicAdd(o2n_tp[7]'))

    def test_writes_what_meshfix_writes(self):
        meshfix=(ROOT/'src/runtime/shaders/meshfix_csh.glsl').read_text()
        fix={int(k):v.strip() for k,v in re.findall(r'par\[(\d+)\] = ([^;]+);',meshfix)}
        ours={int(k):v.strip() for k,v in re.findall(r'o2n_ta\[(\d+)\] = ([^;]+);',self.glsl)}
        # gpu_mesh_empty_skip: word 7 only for an indirect draw without tasks that has nothing to
        # run (word 15 at nvn_dk.c's MESHFIX_EMPTY), never one whose tasks write the arguments.
        self.assertIn('if (n == 0u && par[15] == 0x454D5054u)',meshfix)
        del fix[7]
        self.assertEqual(set(fix),set(ours)-{12})
        self.assertEqual(ours[12],'0u')  # an indexed indirect draw's first instance
        for k in (5,6,9,10,11):
            self.assertEqual(ours[k],fix[k])
        self.assertEqual(ours[4],'max(m, 1u)')
        self.assertEqual(ours[8],'m * o2n_ta[1]')

    def test_every_workgroup_reaches_the_count(self):
        # No return before the count: a workgroup that launches nothing still counts as finished.
        main=self.glsl[self.glsl.index('void main()'):]
        self.assertNotIn('return;',main[:main.index('o2n_tp[1] != 0u')])


class Indexed(unittest.TestCase):
    def wrapped(self,verts):
        i=mesh_info(verts)
        return om.wrap_compute(body_for(om.memory(i)[1]),i)

    def test_unused_triangles_have_no_area_only_when_asked(self):
        g=self.wrapped(3)
        self.assertIn('uint unused = (o2n_mp[7] & 1u) != 0u ? g * 64u : 0xffffffffu;',g)
        self.assertIn('uint idx = unused;',g)

    def test_points_and_lines_keep_the_old_marker(self):
        for verts in (1,2):
            g=self.wrapped(verts)
            self.assertIn('uint unused = 0xffffffffu;',g)
            # Bit 0 (gpu_mesh_indexed) is not read; bits 8-15 are, by gpu_mesh_thin.
            self.assertNotIn('o2n_mp[7] & 1u',g)
            self.assertIn('uint t = (o2n_mp[7] >> 8) & 0xffu;',g)

    def test_thinning_keeps_every_workgroup_at_zero(self):
        for verts in (1,3):
            g=self.wrapped(verts)
            self.assertIn('return t == 0u || (h & 0xffu) < t;',g)
            self.assertIn('if (o2n_thin_keep(',g)
            # No multiply or division in the hash: the hazard check reads what they compile to.
            keep=g[g.index('bool o2n_thin_keep'):g.index('void main')]
            self.assertNotIn('*',keep)
            self.assertNotIn('%',keep)

    def test_indexed_vertex_shader_reads_its_own_vertex(self):
        i=mesh_info(3)
        vs=om.vertex_shader(i,indexed=True)
        self.assertIn('uint b = uint(gl_VertexID) * 6u;',vs)
        self.assertNotIn('o2n_mi',vs)
        plain=om.vertex_shader(i)
        self.assertIn('o2n_mi[gl_VertexID]',plain)
        with self.assertRaises(ValueError):
            om.vertex_shader(mesh_info(2),indexed=True)

    def test_keys_match_the_runtime(self):
        header=(ROOT/'include/o2n/nvn_pack.h').read_text()
        xor=int(re.search(r'O2N_PACK_MESH_VSI_XOR (0x[0-9a-f]+)ull',header)[1],16)
        self.assertEqual(xor,om.MESH_VSI_XOR)
        self.assertEqual(om.vsi_key('0123456789abcdef'),'%016x'%(0x0123456789abcdef^xor))
        self.assertNotEqual(om.vsi_key('0123456789abcdef'),om.vs_key('0123456789abcdef'))


def prim_info(verts=3, max_v=128, max_p=64, prims=((0,0),(1,0),(3,0),(3,1))):
    i=mesh_info(verts)
    i.update(max_v=max_v,max_p=max_p,vertex=[(None,0),(None,1),(None,2),(None,3),(2,0),(2,1)],primitive=list(prims))
    return i


class PerPrimitive(unittest.TestCase):
    """Generic attributes of a primitive, in spare words of the workgroup's vertices."""
    def test_spare_words_hold_every_primitive_once(self):
        for max_v,max_p,npw,spare in ((128,64,4,2),(32,32,1,1),(64,126,3,6),(96,32,1,1)):
            i=prim_info(max_v=max_v,max_p=max_p,prims=[(n,0) for n in range(3,3+npw)])
            self.assertEqual((om.prim_spare(i),om.words_of(i)),(spare,6+spare))
            at=om.prim_word(i,'g','k').replace('u','').replace('/','//')
            for g in (0,3):
                seen=[eval(at,{'g':g,'k':k}) for k in range(max_p*npw)]
                self.assertEqual(len(set(seen)),max_p*npw)
                for a in seen:
                    self.assertTrue(g*max_v*(6+spare)<=a<(g+1)*max_v*(6+spare))
                    self.assertGreaterEqual(a%(6+spare),6)  # never one of the vertex's own words

    def test_without_them_nothing_changes(self):
        i=mesh_info()
        self.assertEqual((om.prim_spare(i),om.words_of(i)),(0,6))
        self.assertEqual(om.memory(i)[0][3]-om.memory(i)[0][2],2*6*32*4)
        glsl=om.wrap_compute(body_for(om.memory(i)[1]),i)
        for gone in ('per-primitive','a primitive with'):
            self.assertNotIn(gone,glsl)
        self.assertNotIn('uint p =',om.vertex_shader(i))

    def test_stage_memory_has_their_blocks_after_the_vertices(self):
        i=prim_info()
        lay=om.memory(i)[0]
        self.assertEqual(lay[3]-lay[2],(4*6+2*4)*32*4)  # 128 vertices of 6 words, 64 primitives of 4
        glsl=om.wrap_compute(body_for(om.memory(i)[1]),i)
        self.assertIn('uint b = %du + (p >> 5) * 128u + (p & 31u);'%(lay[2]//4+4*6*32),glsl)
        self.assertIn('uint b = %du + (v >> 5) * 192u + (v & 31u);'%(lay[2]//4),glsl)
        self.assertEqual(glsl.count('{'),glsl.count('}'))

    def test_vertex_shader_takes_the_primitive_from_the_vertex_number(self):
        i=prim_info()
        vs=om.vertex_shader(i)
        self.assertIn('uint p = uint(gl_VertexID) / 3u;',vs)
        for n,c in i['primitive']:
            k=i['primitive'].index((n,c))
            self.assertIn('o2n_mv[%s]'%om.prim_word(i,'pg','pk + %du'%k),re.search('o2n_a%d = .*'%n,vs)[0])
        self.assertIn('o2n_a2 = vec4(uintBitsToFloat(o2n_mv[b + 4u]), uintBitsToFloat(o2n_mv[b + 5u]), 0.0, 1.0);',vs)
        with self.assertRaises(ValueError):
            om.vertex_shader(i,indexed=True)  # a vertex shared by two primitives has one value there

    def control(self,omap=(),system=0,isbe=0):
        """A control section and code area: 3 vertices a primitive, a position and attribute 2.xy."""
        ctl=bytearray(0x80)
        ctl[0x56],ctl[0x5f],ctl[0x68]=7,3,0x80
        struct.pack_into('<3H',ctl,0x58,32,0,isbe)
        struct.pack_into('<3I',ctl,0x60,128|64<<16,0x100,0x80)
        struct.pack_into('<I',ctl,0x38,0x100)
        area=bytearray(0x180)
        area[0x35],area[0x37]=0xf0,0x03
        for n,c in omap:
            area[0x136+n//2]|=1<<(4*(n%2)+c)
        area[0x135]|=system
        return bytes(ctl),bytes(area)

    def test_mesh_info_takes_generic_ones_only(self):
        i,why=om.mesh_info(*self.control([(0,0),(1,0),(3,0),(3,1)]))
        self.assertIsNone(why)
        self.assertEqual(i['primitive'],[(0,0),(1,0),(3,0),(3,1)])
        self.assertEqual(om.words_of(i),8)
        for control,reason in ((self.control([(0,0)],system=1),'system values'),
                               (self.control([(0,0)],system=0x10),'system values'),
                               (self.control([(2,2)]),'both'),
                               (self.control([(0,0)],isbe=16),'records')):
            self.assertIn(reason,om.mesh_info(*control)[1])


class MeshBuildHost(unittest.TestCase):
    """mesh_build() must pass opts.host (xlate-host.json) to the translator and record it in stamp."""
    def _run_mesh_build(self, tmp, with_host):
        extract = tmp / 'extract'
        work = tmp / 'work'
        (extract / 'parts').mkdir(parents=True, exist_ok=True)
        work.mkdir(parents=True, exist_ok=True)
        ctl = bytearray(0x80)
        ctl[0x56], ctl[0x5f], ctl[0x68] = 7, 3, 0x80
        struct.pack_into('<3H', ctl, 0x58, 32, 0, 0)
        struct.pack_into('<3I', ctl, 0x60, 128 | (64 << 16), 0x100, 0x80)
        struct.pack_into('<I', ctl, 0x38, 0x100)
        area = bytearray(0x180)
        area[0x35], area[0x37] = 0xf0, 0x03
        part = extract / 'parts' / 'p0.bin'
        part.write_bytes(bytes(ctl) + bytes(area))
        key = '0123456789abcdef'
        (extract / 'shaders.tsv').write_text(
            'key\tstage\tpart\toffset\tctl_size\tcode_size\n'
            f'{key}\tms\tp0.bin\t0\t{len(ctl)}\t{len(area)}\n'
        )
        host = None
        if with_host:
            host = str(work / 'xlate-host.json')
            Path(host).write_text(json.dumps({'QueryHostRawWindow': False}))
        opts = types.SimpleNamespace(
            build={'mesh': 'direct-out flat-raw'},
            extract=str(extract),
            work=str(work),
            keys=[],
            uam='/fake/o2n-uam',
            xlate='/fake/o2n_xlate.dll',
            host=host,
            tools={'uam': 'u1', 'xlate': 'x1'},
        )
        seen = []
        def fake_run(argv, **kw):
            seen.append(list(argv))
            if 'glsl' in argv:
                gd = Path(argv[argv.index('glsl') + 2])
                (gd / f'{key}.glsl').write_text('// translated\n')
            else:
                out_dir = Path(argv[argv.index(str(work / 'mesh' / 'out'))])
                (out_dir / 'dksh').mkdir(parents=True, exist_ok=True)
            return subprocess.CompletedProcess(argv, 0, '', '')
        with mock.patch.object(sb.subprocess, 'run', side_effect=fake_run):
            sb.mesh_build(opts)
        return seen, json.loads((work / 'mesh' / 'stamp.json').read_text()), host

    def test_passes_opts_host_and_records_in_stamp(self):
        with tempfile.TemporaryDirectory() as d:
            seen, stamp, host = self._run_mesh_build(Path(d), with_host=True)
            xlate_cmd = seen[0]
            self.assertEqual(xlate_cmd[-1], host)
            self.assertEqual(stamp['host'], sb.file_hash([host]))

    def test_omits_host_arg_when_none(self):
        with tempfile.TemporaryDirectory() as d:
            seen, stamp, _ = self._run_mesh_build(Path(d), with_host=False)
            xlate_cmd = seen[0]
            self.assertEqual(xlate_cmd[-3], 'glsl')
            self.assertEqual(stamp['host'], '')

    def test_old_stamp_without_host_is_invalidated(self):
        with tempfile.TemporaryDirectory() as d:
            tmp = Path(d)
            seen1, stamp, _ = self._run_mesh_build(tmp, with_host=True)
            self.assertEqual(len(seen1), 2)
            # Simulate a pre-fix stamp that lacked the 'host' key
            stamp.pop('host')
            (tmp / 'work' / 'mesh' / 'stamp.json').write_text(json.dumps(stamp))
            seen2, stamp2, _ = self._run_mesh_build(tmp, with_host=True)
            self.assertEqual(len(seen2), 2)
            self.assertIn('host', stamp2)


if __name__=='__main__':unittest.main()
