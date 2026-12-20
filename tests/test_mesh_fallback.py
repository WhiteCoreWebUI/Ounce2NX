"""tools/shaders/o2n_meshbuild.py: a shader the lists or --hoist cannot build is built again without them (then
without --fast too), so the pack never lacks it. A tester's pack without Ocarina of Time's moss, stones and flowers
(eb021183bf9b0092, bc9d26e29a45e6b6, 4c7d6be5a7717c8d) drew their depth pre-passes alone: white, glowing shapes
over the Sacred Forest Meadow and Kokiri Forest (fork issue #11)."""
from pathlib import Path
import json, os, sys, tempfile, unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools/shaders'))
import o2n_meshbuild as mb


class Fallback(unittest.TestCase):
    def run_main(self, build, extra=()):
        with tempfile.TemporaryDirectory() as d:
            jobs = os.path.join(d, 'jobs.json')
            json.dump([{'key': k} for k in ('aaaaaaaaaaaaaaaa', 'bbbbbbbbbbbbbbbb', 'cccccccccccccccc')],
                      open(jobs, 'w'))
            probe = os.path.join(d, 'probe.txt')
            open(probe, 'w').write('aaaaaaaaaaaaaaaa temp_1\nbbbbbbbbbbbbbbbb temp_2\ncccccccccccccccc temp_3\n')
            out = os.path.join(d, 'out')
            argv = ['o2n_meshbuild.py', 'uam', jobs, d, out, '--fast', '--hoist', '--one-probe=' + probe] + list(extra)
            with mock.patch.object(mb, 'build', side_effect=build), mock.patch.object(sys, 'argv', argv):
                rc = mb.main()
            return (rc, open(os.path.join(out, 'failed.txt')).read(),
                    open(os.path.join(out, 'fallback.txt')).read())

    def test_a_refused_list_builds_the_game_s_form(self):
        calls = []

        def build(uam, gdir, out, j, indexed, direct, direct_task, fast, flat, hidden, light, probe, regs, hoist):
            calls.append((j['key'], fast, bool(probe), hoist))
            if j['key'] == 'aaaaaaaaaaaaaaaa' and probe:
                raise ValueError('--one-probe: the seed temp_1 is not the shader\'s')
            if j['key'] == 'bbbbbbbbbbbbbbbb' and fast:
                raise ValueError('uam (comp): Shader failed to compile.')

        rc, failed, plain = self.run_main(build)
        self.assertEqual(rc, 0)
        self.assertEqual(failed, '')
        self.assertIn('aaaaaaaaaaaaaaaa\t--one-probe: the seed temp_1', plain)
        self.assertIn('bbbbbbbbbbbbbbbb\tuam (comp)', plain)
        self.assertNotIn('cccccccccccccccc', plain)
        a = [c for c in calls if c[0] == 'aaaaaaaaaaaaaaaa']
        self.assertEqual(a, [('aaaaaaaaaaaaaaaa', True, True, True), ('aaaaaaaaaaaaaaaa', True, False, False)])
        b = [c for c in calls if c[0] == 'bbbbbbbbbbbbbbbb']
        self.assertEqual(b[-1], ('bbbbbbbbbbbbbbbb', False, False, False))

    def test_only_what_no_form_builds_fails(self):
        def build(uam, gdir, out, j, *rest):
            if j['key'] == 'cccccccccccccccc':
                raise ValueError('a storage buffer of the game\'s at binding 9 or above')

        rc, failed, plain = self.run_main(build)
        self.assertEqual(rc, 1)
        self.assertEqual(failed, 'cccccccccccccccc\ta storage buffer of the game\'s at binding 9 or above\n')
        self.assertEqual(plain, '')

    def test_the_mesh_build_is_kept_only_when_nothing_failed(self):
        src = (ROOT / 'tools/shaders/o2n_shbuild.py').read_text()
        self.assertIn('if not nonempty(os.path.join(out, "failed.txt")):', src)
        self.assertIn('"FALLBACK"', src)


if __name__ == '__main__':
    unittest.main()
