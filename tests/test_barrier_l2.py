"""gpu_barrier_l2 = compute and waits (o2n/barrierl2.h), on the host under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class BarrierL2(unittest.TestCase):
    def test_due_queues(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'barrier_l2'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror','-fsanitize=address,undefined',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/barrier_l2.c'),'-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('barrier l2 passed',result.stdout)


if __name__=='__main__':unittest.main()
