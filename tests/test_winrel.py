"""memory_pack_windows: window blocks without textures go and packing takes their memory
(o2n/winrel.h, nvn_dk.c win_reap, nvn.c's fast paths, pack.c's veto)."""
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


class WinRel(unittest.TestCase):
    @unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
    def test_bitmaps_spans_veto_and_the_pin(self):
        with tempfile.TemporaryDirectory() as directory:
            for name, flags in (('asan', ['-fsanitize=address,undefined']),
                                ('tsan', ['-fsanitize=thread'])):
                binary = Path(directory) / ('winrel-' + name)
                built = subprocess.run(['cc', '-O1', '-g', '-Wall', '-Wextra', '-Werror', '-pthread',
                                        '-fno-omit-frame-pointer'] + flags +
                                       ['-I', str(ROOT / 'include'), str(ROOT / 'tests/winrel.c'),
                                        '-o', str(binary)], capture_output=True, text=True)
                if built.returncode and name == 'tsan':
                    continue  # no ThreadSanitizer runtime here
                self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
                r = subprocess.run([str(binary)], capture_output=True, text=True, timeout=120)
                self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
                self.assertIn('winrel passed', r.stdout)

    def test_game_threads_pin_a_window_before_its_address_goes_out(self):
        nvn = (ROOT / 'src/runtime/nvn.c').read_text(encoding='utf-8')
        for head in ('static uint64_t slot_range_addr(', 'static uint64_t slot_data_addr('):
            b = body(nvn, head)
            self.assertIn('o2n_win_pin(&win[w0], e, &e->pinned)', b, head)
            self.assertNotRegex(b, r'e->hi\) \{\s*return e->gpu', head)

    def test_service_side(self):
        dk = (ROOT / 'src/runtime/nvn_dk.c').read_text(encoding='utf-8')
        # Released chunks go back before any GPU map of lazy memory, timed.
        b = body(dk, 'that map is timed. */\nstatic uint32_t gpu_commit_as(')
        self.assertLess(b.index('win_unrelease('), b.index('gpu_commit_map('))
        un = body(dk, 'static uint64_t win_unrelease(NvnPoolHost *h, uint64_t addr, uint64_t size, uint64_t *packed)\n{')
        self.assertLess(un.index('o2n_winrel_clear('), un.index('o2n_pack_fence()'))
        # Packing's spans leave released chunks out; a pool that goes forgets them.
        self.assertIn('o2n_winrel_spans(&g_wr', body(dk, 'void o2n_nvn_pool_spans_pack('))
        self.assertIn('win_forget(h);', body(dk, 'static void ranges_destroy('))
        # The reaper takes the window out of the index, then reads pinned, and puts it back
        # when a game thread pinned it.
        f = body(dk, 'static bool win_free(')
        self.assertLess(f.index('win_best(h, e, w)'), f.index('o2n_win_unpinned(&e->pinned)'))
        self.assertLess(f.index('o2n_win_unpinned(&e->pinned)'), f.index('dkMemBlockDestroy(e->mb)'))
        self.assertIn('__atomic_store_n(&win[idx[i]], e, __ATOMIC_SEQ_CST)', f)
        self.assertNotIn('free(e)', f)  # the graveyard frees it later
        # Never a pool with a buffer, shader code, a whole-pool block or address.
        ok = body(dk, 'static bool win_pool_ok(')
        for word in ('use_buf', 'NVN_POOL_SHADER_CODE', 'NVN_POOL_CPU_NO_ACCESS', 'h->mb',
                     'h->state', 'cmdmem', 'g_gpu_pools_on', 'g_discard_pool'):
            self.assertIn(word, ok)
        q = body(dk, 'static void win_queue(uint32_t slot, NvnRange *e)\n{')
        for word in ('e->texrefs', 'e->pinned', 'e->fine', 'e->share'):
            self.assertIn(word, q)
        # A texture that takes a dying window back keeps it (range_make's fast path).
        rm = body(dk, 'static NvnRange *range_make(')
        self.assertIn('e->dying = false; /* memory_pack_windows', rm)

    def test_pack_asks_the_veto_under_its_lock(self):
        pack = (ROOT / 'src/runtime/pack.c').read_text(encoding='utf-8')
        b = body(pack, 'bool o2n_pack_commit(')
        self.assertLess(b.index('trylock()'), b.index('veto(chunk)'))
        self.assertLess(b.index('veto(chunk)'), b.index('o2n_commit_svc_unmap('))

    def test_switch_and_profile(self):
        boot = (ROOT / 'src/runtime/boot.c').read_text(encoding='utf-8')
        self.assertIn('o2n_nvn_set_pack_windows(pack_windows,', boot)
        self.assertRegex(boot, r'pack_windows = gi->memory_pack_windows && packer == O2N_PACKER_LZ4')
        doc = (ROOT / 'docs/engine-switches.md').read_text(encoding='utf-8')
        self.assertIn('| `memory_pack_windows` | `off`, `on` |', doc)
        sdftp = (ROOT / 'scripts/sdftp.py').read_text(encoding='utf-8')
        self.assertIn('read_on_off(profile, "memory_pack_windows")', sdftp)
        prof = (ROOT / 'games/oot-test/profile.ini').read_text(encoding='utf-8')
        self.assertTrue(re.search(r'^memory_pack_windows = on$', prof, re.M))


if __name__ == '__main__':
    unittest.main()
