"""memory_pack_burst = auto's decision rules (o2n/packpolicy.h) on made-up windows, under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class PackPolicy(unittest.TestCase):
    def test_bursts_back_off_while_packed_chunks_come_back(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'pack_policy'
            subprocess.run(['cc','-std=c11','-O1','-g','-Wall','-Wextra','-Werror',
                            '-fsanitize=address,undefined','-fno-omit-frame-pointer',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/pack_policy.c'),'-o',str(binary)],
                           check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('pack policy passed',result.stdout)


if __name__=='__main__':unittest.main()
