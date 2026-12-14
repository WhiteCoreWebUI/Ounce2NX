"""The smaller fog grid's scales (o2n/foggrid.h), on the host under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class FogGrid(unittest.TestCase):
    def test_scales_and_pairs(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'fog_grid'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror','-fsanitize=address,undefined',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/fog_grid.c'),'-lm','-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('fog grid passed',result.stdout)


if __name__=='__main__':unittest.main()
