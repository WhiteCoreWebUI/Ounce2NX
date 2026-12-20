"""Packed memory with the exception entry itself, on an emulated Horizon kernel (qemu-aarch64)."""
from pathlib import Path
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CC = shutil.which('aarch64-linux-gnu-gcc')
QEMU = shutil.which('qemu-aarch64')
TLS = ('mrs     \\1, tpidr_el0\n'
       '    add     \\1, \\1, :tprel_hi12:t_tls, lsl #12\n'
       '    add     \\1, \\1, :tprel_lo12_nc:t_tls')


def build(root, directory, change=None):
    """The test of the sources at root (a tree of the repo): its binary. change: (pattern,
    replacement) for the assembly, to put a fault back in."""
    asm = (root / 'src/runtime/commit_asm.s').read_text()
    if change:
        asm, n = re.subn(*change, asm)
        assert n == 1
    asm = re.sub(r'\bsvc(\s+)#', r'brk\1#', asm)
    asm, n = re.subn(r'mrs\s+(x\d+), tpidrro_el0', TLS, asm)
    assert n
    (directory / 'commit_asm.S').write_text(asm)
    binary = directory / 'section_fault'
    old = 'o2n_pause_thread' not in (root / 'include/o2n/reclaim.h').read_text()
    no_card = not (root / 'include/o2n/packcard.h').exists()
    no_batch = 'o2n_pack_batch_begin' not in (root / 'include/o2n/pack.h').read_text()
    no_over = 'o2n_pack_section_over' not in (root / 'include/o2n/pack.h').read_text()
    no_raw = 'o2n_pack_is_raw' not in (root / 'include/o2n/pack.h').read_text()
    no_upstream = 'g_o2n_pin_helpers' not in asm
    no_writev = no_card or 'o2n_packcard_writev' not in (root / 'include/o2n/packcard.h').read_text()
    selftest = root / 'src/runtime/packtest.c'
    subprocess.run([CC, *(['-DO2N_TEST_OLD'] if old else []),
                    *(['-DO2N_TEST_NO_CARD'] if no_card else []),
                    *(['-DO2N_TEST_NO_BATCH'] if no_batch else []),
                    *(['-DO2N_TEST_NO_OVER'] if no_over else []),
                    *(['-DO2N_TEST_NO_RAW'] if no_raw else []),
                    *(['-DO2N_TEST_NO_UPSTREAM'] if no_upstream else []),
                    *(['-DO2N_TEST_NO_WRITEV'] if no_writev else []),
                    *([str(selftest)] if selftest.exists() else ['-DO2N_TEST_NO_SELF']),
                    '-O2', '-g', '-Wall', '-static', '-pthread', '-fno-builtin-printf',
                    '-I', str(ROOT / 'tests/section_fault'), '-I', str(root / 'include'),
                    str(ROOT / 'tests/section_fault_aarch64.c'), str(directory / 'commit_asm.S'),
                    str(root / 'src/runtime/pack.c'), str(root / 'src/common/commit.c'),
                    str(root / 'src/common/giveback.c'), '-o', str(binary)], check=True)
    return binary


@unittest.skipUnless(CC and QEMU, 'aarch64-linux-gnu-gcc and qemu-aarch64 required')
class SectionFault(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.binary = build(ROOT, Path(cls.temp.name))

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def run_mode(self, *mode):
        r = subprocess.run([QEMU, '-cpu', 'cortex-a57', str(self.binary), *mode],
                           capture_output=True, text=True, timeout=300)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return r.stdout

    def boot(self, card, how, build_id='1111222233334444', binary=None, code=0):
        """One start's boot self-test (packtest.c) with the SD card's folder at card: what it
        logged."""
        r = subprocess.run([QEMU, '-cpu', 'cortex-a57', str(binary or self.binary), 'self', how,
                            build_id], capture_output=True, text=True, timeout=60, cwd=card,
                           env={**os.environ, 'O2N_TEST_LOG': '1'})
        self.assertEqual(r.returncode, code, r.stdout + r.stderr)
        if not code:
            self.assertIn('self passed: ' + how, r.stdout)
        return r.stdout + r.stderr

    def card(self):
        """A new SD card, and where the self-test's mark goes on it."""
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        folder = Path(temp.name) / 'sdmc:/switch/ounce2nx'
        folder.mkdir(parents=True)
        return Path(temp.name), folder / 'memory-pack.test'

    def test_every_fault_in_a_section_is_served(self):
        out = self.run_mode('unit')
        self.assertIn('unit passed', out)
        # Upstream's helper threads take such a fault only when they are on.
        self.assertIn("with upstream's helper threads on, a fault in a section went to them", out)

    def test_a_packed_chunk_in_a_section_does_not_loop(self):
        self.assertIn('came through', self.run_mode('loop'))

    def test_a_count_left_set_does_not_refuse_pauses_for_good(self):
        self.assertIn('held passed', self.run_mode('held'))

    def test_a_lock_in_a_packed_chunk_is_taken_once(self):
        self.assertIn('locks passed', self.run_mode('locks', '5'))

    def test_no_write_is_lost_while_chunks_are_packed(self):
        self.assertIn('stress passed', self.run_mode('stress', '5'))

    def test_a_thread_without_memory_keeps_no_other_fault_out(self):
        self.assertIn('aside passed', self.run_mode('aside'))

    def test_chunks_come_back_whole_from_the_card(self):
        self.assertIn('card passed', self.run_mode('card'))

    def test_the_card_layouts_and_whole_pages_keep_every_write(self):
        self.assertIn('card passed', self.run_mode('card', 'scatter'))
        self.assertIn('card passed', self.run_mode('card', 'page'))
        self.assertIn('stress passed', self.run_mode('stress', '5', 'card', 'page'))
        self.assertIn('stress passed', self.run_mode('stress', '5', 'card', 'scatter'))
        self.assertIn('reader passed', self.run_mode('reader', 'page'))

    def test_a_card_read_keeps_no_fault_out(self):
        self.assertIn('reader passed', self.run_mode('reader'))

    def test_no_pack_pause_is_lost_to_a_card_read(self):
        self.assertIn('batch passed', self.run_mode('batch'))

    def test_threads_that_share_a_core_with_a_pinned_one_go_on(self):
        self.assertIn('cores passed', self.run_mode('cores'))

    def test_many_threads_wait_for_memory_and_go_on(self):
        self.assertIn('crowd passed', self.run_mode('crowd', '5'))

    def test_no_write_is_lost_with_the_store_on_a_bad_card(self):
        self.assertIn('stress passed', self.run_mode('stress', '5', 'card'))
        self.assertIn('locks passed', self.run_mode('locks', '5', 'card'))

    def test_the_boot_self_test_passes_and_leaves_nothing(self):
        for how in ('good', 'cardonly', 'wait'):
            card, _ = self.card()
            out = self.boot(card, how)
            self.assertIn('every register and byte right', out, how)
            self.assertIn('store empty, 0 KiB more in use than before', out, how)
            self.assertNotIn('FAILED', out, how)

    def test_the_boot_self_test_finds_what_is_wrong(self):
        for how, what in (('wrong', 'a chunk back from the card: '),
                          ('fails', 'a chunk back from the card: '),
                          ('short', 'a chunk back from the card: '),
                          ('unwritten', 'writing to the card: packed bytes are still in memory'),
                          ('register', 'a chunk back from the card: x20 = 0xbad'),
                          ('inside', 'a wait for memory: it did not wait outside the exception')):
            card, _ = self.card()
            out = self.boot(card, how)
            self.assertIn('self-test: ' + what, out, how)
            self.assertIn('-> FAILED', out, how)
            self.assertIn('are off for this run', out, how)

    def test_no_boot_self_test_without_its_mark_or_its_switches(self):
        card, mark = self.card()
        self.assertNotIn('self-test', self.boot(card, 'off'))
        mark.parent.rmdir()
        self.assertIn('memory-pack.test: could not be written', self.boot(card, 'fails'))

    def test_a_start_that_dies_in_the_boot_self_test_is_the_only_one(self):
        # EVT168's entry: SynchronizePreemptionState from every thread.
        with tempfile.TemporaryDirectory() as d:
            evt168 = build(ROOT, Path(d), (r'(\n +ldrh +w10, \[x10, #0x102\])\n +cbz +w10, 1f',
                                           r'\1'))
            for how in ('good', 'wait'):
                card, mark = self.card()
                self.assertIn('the process dies', self.boot(card, how, binary=evt168, code=1))
                self.assertEqual(mark.read_text(), '1111222233334444')
                for _ in range(2):
                    out = self.boot(card, how, binary=evt168)
                    self.assertIn('an earlier start of this build (1111222233334444)', out)
                    self.assertIn('left out', out)
                # Another build is tested again.
                self.assertIn('all well', self.boot(card, how, '5555666677778888'))
                self.assertFalse(mark.exists())


if __name__ == '__main__':
    if len(sys.argv) > 2 and sys.argv[1] == '--build':
        out = Path(sys.argv[3])
        out.mkdir(parents=True, exist_ok=True)
        print(build(Path(sys.argv[2]), out))
    else:
        unittest.main()
