"""The pack store's file on the SD card at boot: which cards are trusted (src/runtime/packcard.c)."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class PackCard(unittest.TestCase):
    def test_only_a_card_that_reads_back_right_is_used(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / 'packcard'
            subprocess.run([os.environ.get('CC', 'cc'), '-std=gnu11', '-O1', '-g', '-Wall',
                            '-Wextra', '-Werror', '-fsanitize=address,undefined',
                            '-I', str(ROOT / 'tests/packcard'), '-I', str(ROOT / 'include'),
                            str(ROOT / 'tests/packcard.c'), str(ROOT / 'src/runtime/packcard.c'),
                            str(ROOT / 'src/runtime/packcard_io.c'), '-o', str(exe)], check=True)
            r = subprocess.run([str(exe)], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


if __name__ == '__main__':
    unittest.main()
