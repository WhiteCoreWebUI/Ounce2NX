"""The mist's velocity in every other frame (o2n/flowhalf.h), on the host under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class FlowHalf(unittest.TestCase):
    def test_rounds(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'flow_half'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror','-fsanitize=address,undefined',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/flow_half.c'),'-lm','-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('flow half passed',result.stdout)


if __name__=='__main__':unittest.main()
