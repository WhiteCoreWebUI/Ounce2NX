"""settings.ini's per-mode sections ([handheld], [docked]) with the runtime's own parser and writer, under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class ModeProfiles(unittest.TestCase):
    def test_sections_modes_round_trip_and_bad_lines(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=Path(directory)/'mode_profiles'
            # config.c and what it links to, the live switch's plan and the settings app's model.
            sources=['config','modeplan','settings_model','util','pgate','upscale','bisect','patch','peek','log']
            subprocess.run(['cc','-O1','-g','-Wall','-Wextra','-fsanitize=address,undefined',
                            '-fno-omit-frame-pointer','-I',str(ROOT/'include'),
                            str(ROOT/'tests/mode_profiles.c')]+
                           [str(ROOT/'src/common'/(s+'.c')) for s in sources]+['-o',str(binary)],check=True)
            result=subprocess.run([str(binary),directory],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('mode profiles passed',result.stdout)


if __name__=='__main__':unittest.main()
