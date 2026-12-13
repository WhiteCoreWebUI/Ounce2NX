"""Execute the pack store's room (o2n/packstore.h) under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class PackStore(unittest.TestCase):
    def test_blobs_keep_their_bytes_and_fill_the_pages(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'packstore'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror',
                            '-fsanitize=address,undefined','-fno-omit-frame-pointer',
                            '-I',str(ROOT/'include'),str(ROOT/'tests/packstore.c'),
                            '-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('packstore passed',result.stdout)


if __name__=='__main__':unittest.main()
