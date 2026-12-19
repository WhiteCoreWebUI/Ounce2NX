"""The GPU driver's memory for the process: refused before it runs out, and texture blocks that
go with their textures (o2n/nvroom.h, gfx_service.c, nvn_dk.c)."""
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def body(text, head):
    a = text.index(head)
    return text[a:text.index('\n}\n', a)]


class NvRoom(unittest.TestCase):
    @unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
    def test_levels_and_the_queue(self):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory) / 'nvroom'
            subprocess.run(['cc', '-O1', '-g', '-Wall', '-Wextra', '-Werror',
                            '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
                            '-I', str(ROOT / 'include'), str(ROOT / 'tests/nvroom.c'),
                            '-o', str(binary)], check=True)
            r = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn('nvroom passed', r.stdout)

    def test_every_nvmap_handle_and_mapping_call_is_wrapped(self):
        make = (ROOT / 'app/Makefile').read_text(encoding='utf-8')
        svc = (ROOT / 'src/runtime/gfx_service.c').read_text(encoding='utf-8')
        for name in ('nvMapCreate', 'nvMapClose', 'nvAddressSpaceMap', 'nvAddressSpaceMapFixed',
                     'nvAddressSpaceUnmap'):
            self.assertTrue(re.search(r'--wrap=' + name + r'(\s|$)', make), name)
            self.assertIn('__wrap_' + name + '(', svc)
        # A new handle reads GetStatus now; a mapping goes by the last reading.
        self.assertIn('nv_room(true,', body(svc, 'Result __wrap_nvMapCreate('))
        self.assertIn('nv_room(false,', body(svc, 'Result __wrap_nvAddressSpaceMap('))
        self.assertIn('nv_room(false,', body(svc, 'Result __wrap_nvAddressSpaceMapFixed('))

    def test_texture_blocks_are_counted_and_freed_on_the_service_thread(self):
        dk = (ROOT / 'src/runtime/nvn_dk.c').read_text(encoding='utf-8')
        self.assertIn('fine_unref(h);', body(dk, 'static void tex_free(uint32_t slot)\n{'))
        self.assertIn('g_range_gen[h - g_nvn.pools]++;',
                      body(dk, 'static void ranges_destroy(NvnPoolHost *h)\n{'))
        self.assertIn('fine_reap();', body(dk, 'static void present_reached('))
        # Every range enters its pool's list through range_link (prev kept right).
        self.assertEqual(len(re.findall(r'h->ranges = e;', dk)), 1)
        self.assertEqual(dk.count('range_link(h, e);'), 2)
        init = body(dk, 'static uint32_t tex_init(NvnCall *c)\n{')
        self.assertIn('e->texrefs++;', init)
        self.assertIn('h->frange_gen = g_range_gen[h->pool - 1];', init)
        free_ = body(dk, 'static void fine_free(uint32_t slot, NvnPoolHost *h, NvnRange *e)\n{')
        for step in ('o2n_nvn_gpu_span_remove(', 'o2n_nvn_ximg_destroy(e->ximg)',
                     'dkMemBlockDestroy(e->mb)', 'free(e)'):
            self.assertIn(step, free_)


if __name__ == '__main__':
    unittest.main()
