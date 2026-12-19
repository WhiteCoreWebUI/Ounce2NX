"""The uncompressed alias of a block-compressed level (o2n/bcalias.h) against deko3d's layout code, under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class BcAlias(unittest.TestCase):
    def test_alias_lies_on_the_level(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'bc_alias'
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-Werror','-fsanitize=address,undefined',
                            '-fno-omit-frame-pointer','-I',str(ROOT/'include'),
                            str(ROOT/'tests/bc_alias.c'),'-o',str(binary)],check=True)
            result=subprocess.run([str(binary)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('bc alias passed',result.stdout)
            self.assertIn('64x64 BC4 array, 4 layers, 2 levels: layer stride 0xc00',result.stdout)
            print(result.stdout)

    def test_header_builds_as_cpp(self):
        """third_party/deko3d/o2n_dk_alias.cpp includes it."""
        if not shutil.which('c++'):
            self.skipTest('host C++ compiler required')
        with tempfile.TemporaryDirectory() as directory:
            source=Path(directory)/'h.cpp'
            source.write_text('#include "o2n/bcalias.h"\nint main(){O2nBcaChain c={64,64,1,7,4,4,4,8,1,0};'
                              'return o2n_bca_alias_matches(&c,0)?0:1;}\n')
            binary=Path(directory)/'h'
            subprocess.run(['c++','-std=gnu++17','-Wall','-Wextra','-Werror','-I',str(ROOT/'include'),
                            str(source),'-o',str(binary)],check=True)
            self.assertEqual(subprocess.run([str(binary)]).returncode,0)


if __name__=='__main__':unittest.main()
