"""settings.ini's language key with the runtime's own parser and writer, under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class LanguageSetting(unittest.TestCase):
    def test_parse_precedence_round_trip_and_model(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'language_setting'
            # config.c and what it links to, and the settings app's model.
            sources=['config','modeplan','settings_model','util','pgate','upscale','bisect','patch','peek','log']
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-fsanitize=address,undefined',
                            '-fno-omit-frame-pointer','-I',str(ROOT/'include'),
                            str(ROOT/'tests/language_setting.c')]+
                           [str(ROOT/'src/common'/(s+'.c')) for s in sources]+['-o',str(binary)],check=True)
            result=subprocess.run([str(binary),directory],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('language setting passed',result.stdout)


if __name__=='__main__':unittest.main()
