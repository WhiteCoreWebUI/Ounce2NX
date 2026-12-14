"""How the marks of the GPU's queues are split into turns (o2n/queuetimes.h), on the host under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class QueueTimes(unittest.TestCase):
    def test_turns(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'queue_times'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror','-fsanitize=address,undefined',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/queue_times.c'),'-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('queue times passed',result.stdout)


if __name__=='__main__':unittest.main()
