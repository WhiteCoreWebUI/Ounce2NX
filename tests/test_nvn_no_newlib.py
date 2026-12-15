"""nvn.c runs on the game's threads, which have no newlib thread state (o2n-local).

45c531314f815ff7 called realloc from raw_add on a game thread and stopped with
libnx error 0x1959 at the first growth of tex_bind_convert's list. The object's
undefined symbols must name no newlib function that needs a thread's reent.
"""
from pathlib import Path
import re
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
NM = Path('/opt/devkitpro/devkitA64/bin/aarch64-none-elf-nm')
OBJ = ROOT / 'app/build/game/nvn.o'
# newlib functions that read the calling thread's reent (__getreent).
BANNED = {'malloc', 'realloc', 'calloc', 'free', 'memalign', 'aligned_alloc', 'posix_memalign',
          '_malloc_r', '_realloc_r', '_calloc_r', '_free_r', '__getreent', '__errno', 'strdup',
          'printf', 'sprintf', 'snprintf', 'vsnprintf', 'fopen', 'fwrite', 'fprintf'}


class NvnNoNewlib(unittest.TestCase):
    def test_the_source_calls_no_allocator(self):
        text = (ROOT / 'src/runtime/nvn.c').read_text(encoding='utf-8')
        code = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
        for name in ('malloc', 'realloc', 'calloc', 'free', 'strdup'):
            self.assertIsNone(re.search(r'(?<![\w.>])' + name + r'\s*\(', code), name)

    @unittest.skipUnless(NM.exists() and OBJ.exists(), 'devkitA64 nm and a built nvn.o required')
    def test_the_object_names_no_newlib_function_with_thread_state(self):
        out = subprocess.run([str(NM), '-u', str(OBJ)], capture_output=True, text=True,
                             check=True).stdout
        used = {line.split()[-1] for line in out.splitlines() if line.strip()}
        self.assertEqual(used & BANNED, set())


if __name__ == '__main__':
    unittest.main()
