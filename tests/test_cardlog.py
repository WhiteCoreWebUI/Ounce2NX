"""Execute the pack store's file as a log (o2n/cardlog.h) under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class CardLog(unittest.TestCase):
    def test_slots_go_one_after_the_other_and_never_twice(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'cardlog'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror',
                            '-fsanitize=address,undefined','-fno-omit-frame-pointer',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/cardlog.c'),
                            '-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('cardlog passed',result.stdout)


if __name__=='__main__':unittest.main()
