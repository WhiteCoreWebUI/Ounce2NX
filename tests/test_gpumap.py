"""gpu_map_quick's at-once rule and the tight floor (o2n/gpumap.h, nvn_dk.c gpu_commit_map)."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class GpuMap(unittest.TestCase):
    @unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
    def test_policy(self):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / 'gpumap'
            subprocess.run(['cc', '-O1', '-g', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
                            '-I', str(ROOT / 'include'), str(ROOT / 'tests/gpumap.c'),
                            '-o', str(binary)], check=True)
            r = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn('gpumap passed', r.stdout)

    def test_runtime_uses_it(self):
        src = (ROOT / 'src/runtime/nvn_dk.c').read_text()
        a = src.index('static uint32_t gpu_commit_map(NvnPoolHost *h, uint32_t slot, uint64_t addr, uint64_t size,\n                               uint64_t buf_room, bool quick_ok)\n{')
        body = src[a:src.index('\n}\n', a)]
        # The floor of the at-once map, of the waits and of a hold's end is the one rule's.
        self.assertIn('o2n_gpu_map_floor(g_map_tight, GPU_MAP_WAIT_KEEP)', body)
        self.assertIn('o2n_gpu_map_now(used, total, need, keep, floor)', body)
        self.assertIn('o2n_gpu_map_early_ns(g_map_tight,', body)
        self.assertNotIn('keep = GPU_MAP_WAIT_KEEP', body)
        cfg = (ROOT / 'src/common/config.c').read_text()
        self.assertIn('{"off", "on", "tight"}', cfg)


if __name__ == '__main__':
    unittest.main()
