"""Pick a dump's RomFS (o2n/dump.h) with the runtime's own code, under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class DumpRomfs(unittest.TestCase):
    def test_folder_pack_and_image(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'dump_romfs'
            games=Path(directory)/'games'
            games.mkdir()
            sources=['dump','util']
            subprocess.run(['cc','-O1','-g','-fsanitize=address,undefined','-fno-omit-frame-pointer',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/dump_romfs.c')]+
                           [str(ROOT/'src/common'/(s+'.c')) for s in sources]+['-o',str(binary)],check=True)
            result=subprocess.run([str(binary),str(games)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('dump romfs passed',result.stdout)


if __name__=='__main__':unittest.main()
