"""The pack store's file on the SD card at boot: which cards are trusted (src/runtime/packcard.c)."""
from pathlib import Path
import importlib.util
import os
import struct
import subprocess
import sys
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
                            str(ROOT / 'src/runtime/packcard_io.c'), '-pthread', '-o', str(exe)], check=True)
            r = subprocess.run([str(exe)], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_pack_game_cache_storage_nacp(self):
        scripts_dir = str(ROOT / 'scripts')
        if scripts_dir not in sys.path:
            sys.path.insert(0, scripts_dir)
        spec = importlib.util.spec_from_file_location('pack_game', ROOT / 'scripts/pack-game.py')
        pg = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(pg)
        with tempfile.TemporaryDirectory() as d:
            nacp_path = Path(d) / 'control.nacp'
            buf = bytearray(0x4000)
            tid = 0x0100123456780000
            struct.pack_into('<Q', buf, pg.NACP_SAVE_OWNER, tid)
            struct.pack_into('<Q', buf, pg.NACP_PRESENCE_GROUP, tid)
            struct.pack_into('<q', buf, pg.NACP_USER_SAVE, 0x3e00000)
            struct.pack_into('<q', buf, pg.NACP_USER_JOURNAL, 0x180000)
            nacp_path.write_bytes(buf)
            pg.fix_nacp(str(nacp_path), tid, {
                'cache_storage_size': 0x42000000,
                'cache_storage_journal_size': 0x8000000,
            })
            out = nacp_path.read_bytes()
            self.assertEqual(struct.unpack_from('<q', out, 0x3170)[0], 0x42000000)
            self.assertEqual(struct.unpack_from('<q', out, 0x3178)[0], 0x8000000)
            self.assertEqual(struct.unpack_from('<q', out, 0x3180)[0], 0x4a000000)


if __name__ == '__main__':
    unittest.main()
