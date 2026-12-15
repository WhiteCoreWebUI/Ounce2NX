"""Textures the game writes and never flushes, converted at a bind (tex_bind_convert, nvn.c raw_*)."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FIRST = '#define RAW_MIN 4096u\n'
LAST = '/* A GPU buffer copy into a candidate\'s storage'

# Each of these mistakes must fail the model.
FAULTS = {
    'data converted before is exchanged again': ('uint64_t had = raw_covered(h->cpu + e->base, h->size - e->base, NULL);', 'uint64_t had = 0;'),
    'a GOB already done is exchanged again': ('if (h == have[g]) {', 'if (0) {'),
    'what a flush converted is exchanged again': ('if (h && !(e->off + at >= e->lo && e->off + at + len <= e->hi)) {', 'if (h) {'),
    'data of a texture that is gone counts as converted': ('raw_holds(s + r->skip, r->size - r->skip, &r->mark, true)) {', '1) {'),
    'a second texture the GPU writes is not seen': ('__atomic_store_n(&h->raw, NVN_RAW_ALIAS, __ATOMIC_RELAXED);', ''),
    'a pool that is gone is still looked at': ('if (g_raw[i].pool_slot == pool_slot) {', 'if (0) {'),
}


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class TexBind(unittest.TestCase):
    def run_model(self, text):
        with tempfile.TemporaryDirectory() as directory:
            d = Path(directory)
            (d / 'texbind.inc').write_text(text.replace('__asm__ volatile("dsb sy" ::: "memory");', ''))
            binary = d / 'texbind'
            subprocess.run(['cc', '-O1', '-g', '-Wall', '-Wno-unused-function', '-Wno-unused-variable',
                            '-Wno-unused-but-set-variable', '-fsanitize=address,undefined', '-I',
                            str(ROOT / 'include'), '-I', directory, str(ROOT / 'tests/texbind.c'), '-o',
                            str(binary)], check=True)
            return subprocess.run([str(binary)], capture_output=True, text=True, timeout=120)

    def source(self):
        text = (ROOT / 'src/runtime/nvn.c').read_text(encoding='utf-8')
        return text[text.index(FIRST):text.index(LAST)]

    def test_the_storage_is_in_the_x1s_order_after_every_bind(self):
        r = self.run_model(self.source())
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-3000:])
        self.assertIn('texbind passed', r.stdout)
        print(r.stdout.strip())

    def test_a_list_that_grows_from_16_keeps_every_candidate(self):
        # o2n-local: the candidates' list doubles from the service thread
        # (o2n_nvn_raw_want / _take, the model's tick); from 16 it grows while
        # it holds candidates, and the index (raw_ix_*) follows every move of
        # raw_remove.
        text = self.source()
        self.assertEqual(text.count('#define RAW_MIN 4096u'), 1)
        r = self.run_model(text.replace('#define RAW_MIN 4096u', '#define RAW_MIN 16u'))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr[-3000:])
        self.assertIn('texbind passed', r.stdout)
        self.assertNotIn('grown 0 times', r.stdout)
        print(r.stdout.strip())

    def test_planted_mistakes_are_seen(self):
        for name, (a, b) in FAULTS.items():
            text = self.source()
            self.assertEqual(text.count(a), 1, name)
            self.assertNotEqual(self.run_model(text.replace(a, b)).returncode, 0, name)


if __name__ == '__main__':
    unittest.main()
