"""Play the game's environment map list with the runtime's answers (o2n/cubefaces.h), under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class CubeFaces(unittest.TestCase):
    def test_every_map_is_whole_and_faces_wait(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'cube_faces'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror','-fsanitize=address,undefined',
                            '-fno-omit-frame-pointer','-I',str(ROOT/'include'),
                            str(ROOT/'tests/cube_faces.c'),'-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('cube faces passed',result.stdout)
            print(result.stdout)


if __name__=='__main__':unittest.main()
