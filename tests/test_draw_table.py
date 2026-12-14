"""The draw timing table (o2n/passtime.h), under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class DrawTable(unittest.TestCase):
    def test_pieces_waits_and_mesh_draws(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'draw_table'
            subprocess.run(['cc','-O1','-g','-Wall','-fsanitize=address,undefined','-fno-omit-frame-pointer',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/draw_table.c'),
                            str(ROOT/'src/common/passtime.c'),'-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('draw table passed',result.stdout)


if __name__=='__main__':unittest.main()
