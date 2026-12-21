"""o2n_rawflat.py and o2n_shbuild.py: flat_raw and --o2n-fast on VS/PS/CS shaders."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import types
import unittest
from unittest import mock

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools/shaders'))
sys.path.insert(0,str(ROOT/'tests'))
import o2n_rawflat as rf  # noqa: E402
import o2n_shbuild as sb  # noqa: E402
from test_flat_raw import HELPER, REST  # noqa: E402
from test_mesh_probe import shader  # noqa: E402

FLUSH_EXPR = '(abs(x) < 1.17549435E-38 ? 0.0 : x)'

FLUSH_EXPR = '(abs(x) < 1.17549435E-38 ? 0.0 : x)'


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

    def test_compute_stage_is_supported(self):
        self.assertEqual(rf.UAM_STAGE.get('cs'), 'comp')

    def test_fast_transforms_without_raw_helpers_and_applies_pure_flush(self):
        src = 'void main() { float y = ' + FLUSH_EXPR + '; }\n'
        t, n_raw, n_flush = rf.transform_glsl(src, fast=True)
        self.assertIsNotNone(t)
        self.assertEqual(n_raw, 0)
        self.assertEqual(n_flush, 1)
        self.assertIn('mix(x, 0.0, abs(x) < 1.17549435E-38)', t)

    def test_fast_combines_flat_raw_and_pure_flush(self):
        src = 'int LoadMultiRaw(int a0, int a1);\n' + HELPER + '\n' + REST + '\n// ' + FLUSH_EXPR + '\n'
        t, n_raw, n_flush = rf.transform_glsl(src, fast=True)
        self.assertEqual(n_raw, 1)
        self.assertEqual(n_flush, 1)
        self.assertIn('o2nGlobalLoad(o2n_p)', t)
        self.assertIn('mix(x, 0.0, abs(x) < 1.17549435E-38)', t)


class RawFlatOneProbe(unittest.TestCase):
    VS = shader().replace('void o2n_mesh_body()', 'void main()').replace('void main()\n{\n}\n', '')

    def test_probe_text_cuts_a_vertex_shaders_eight_probes(self):
        t, n = rf.probe_text(self.VS)
        self.assertEqual(n, 1)
        self.assertEqual(t.count('LoadMultiRawV4('), 3)
        self.assertEqual(rf.probe_text(REST), (None, 0))

    def _one(self, stage, one_probe):
        with tempfile.TemporaryDirectory() as td:
            work, out = Path(td) / 'work', Path(td) / 'out'
            for d in (work / 'glsl', out / 'glsl', out / 'dksh'):
                d.mkdir(parents=True)
            key = '0123456789abcdef'
            (work / 'glsl' / (key + '.glsl')).write_text(self.VS)
            (work / 'glsl' / (key + '.json')).write_text(json.dumps({'stage': stage}))

            def uam(cmd, **kw):
                Path(cmd[cmd.index('-o') + 1]).write_bytes(b'DKSH')
                return types.SimpleNamespace(returncode=0, stdout='', stderr='')
            opts = types.SimpleNamespace(work=str(work), uam='uam', fast=True, one_probe=one_probe)
            with mock.patch.object(rf.subprocess, 'run', side_effect=uam), \
                    mock.patch.object(rf.sp, 'entry', return_value=(b'entry', 0, 0)):
                _k, _st, e, why = rf.one(opts, str(out), key)
            return e, why, (out / 'glsl' / (key + '.glsl')).read_text()

    def test_one_probe_takes_vertex_shaders_only(self):
        e, why, text = self._one('vs', True)
        self.assertEqual(e, b'entry')
        self.assertIn('1 probe blocks', why)
        self.assertEqual(text.count('LoadMultiRawV4('), 3)
        for stage, on in (('ps', True), ('vs', False)):
            e, why, text = self._one(stage, on)
            self.assertNotIn('probe', why)
            self.assertEqual(text.count('LoadMultiRawV4('), 24)


class ShBuildFastFlatRaw(unittest.TestCase):
    def test_profile_build_parses_shaders_switches(self):
        with tempfile.TemporaryDirectory() as td:
            (Path(td) / 'shaders.ini').write_text('shaders = fast flat-raw\n')
            conf = sb.profile_build(td)
            self.assertEqual(conf['shaders'], 'fast flat-raw')

    def test_compiler_prepare_glsl_applies_to_vs_ps_cs_only(self):
        with tempfile.TemporaryDirectory() as td:
            opts = types.SimpleNamespace(
                work=td, uam='/bin/true', mem=1 << 30, timeout=60,
                tools={'uam': 'a' * 16, 'uam_id': ''}, maxregs={},
                fast=True, flat_raw=True,
            )
            with mock.patch.object(sb, 'uam_has', return_value=True):
                c = sb.Compiler(opts)
            src = ('int LoadMultiRaw(int a0, int a1);\n' + HELPER + '\n' + REST +
                   '\nfloat y = ' + FLUSH_EXPR + ';\n').encode()
            for st in ('vs', 'ps', 'cs'):
                out = c.prepare_glsl(st, src).decode()
                self.assertIn('o2nGlobalLoad(o2n_p)', out)
                self.assertIn('mix(x, 0.0, abs(x) < 1.17549435E-38)', out)
            self.assertEqual(c.prepare_glsl('gs', src), src)

    def test_compiler_reused_invalidates_on_fast_or_flat_raw_change(self):
        with tempfile.TemporaryDirectory() as td:
            for d in ('glsl', 'dksh', 'comp'):
                (Path(td) / d).mkdir()
            key = '0123456789abcdef'
            data = b'void main() {}\n'
            (Path(td) / 'glsl' / f'{key}.glsl').write_bytes(data)
            (Path(td) / 'dksh' / f'{key}.dksh').write_bytes(b'DKSHxxxx')
            memo = {
                'glsl': hashlib.sha1(data).hexdigest(),
                'uam': 'a' * 16, 'rc': 0, 'err': '', 'secs': 0.1, 'note': '',
            }
            (Path(td) / 'comp' / f'{key}.json').write_text(json.dumps(memo))
            job = {'key': key, 'stage': 'cs'}
            base_opts = dict(
                work=td, uam='/bin/true', mem=1 << 30, timeout=60,
                tools={'uam': 'a' * 16, 'uam_id': ''}, maxregs={},
            )
            # Plain build reuses plain memo
            c_plain = sb.Compiler(types.SimpleNamespace(**base_opts, fast=False, flat_raw=False))
            self.assertIsNotNone(c_plain.reused(job))
            # Fast build does NOT reuse plain memo
            with mock.patch.object(sb, 'uam_has', return_value=True):
                c_fast = sb.Compiler(types.SimpleNamespace(**base_opts, fast=True, flat_raw=False))
            self.assertIsNone(c_fast.reused(job))
            # Flat-raw build does NOT reuse plain memo
            c_flat = sb.Compiler(types.SimpleNamespace(**base_opts, fast=False, flat_raw=True))
            self.assertIsNone(c_flat.reused(job))
            # After updating memo with fast+flat_raw, fast+flat_raw build reuses it
            memo['fast'] = True
            memo['flat_raw'] = True
            (Path(td) / 'comp' / f'{key}.json').write_text(json.dumps(memo))
            with mock.patch.object(sb, 'uam_has', return_value=True):
                c_both = sb.Compiler(types.SimpleNamespace(**base_opts, fast=True, flat_raw=True))
            self.assertIsNotNone(c_both.reused(job))


if __name__=='__main__':
    unittest.main()
