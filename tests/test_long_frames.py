"""Run gfx.c's caller priority, nvn.c's readbacks and nvn_dk.c's long-frame lines on the host, under sanitizers."""
import contextlib
import io
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


def cut(name,first,last):
    """The source from the line that starts with first up to the one that starts with last."""
    text='\n'+(ROOT/name).read_text(encoding='utf-8')
    a=text.index('\n'+first)+1
    return text[a:text.index('\n'+last,a)+1]


def run(test,program,parts,extra=()):
    with tempfile.TemporaryDirectory() as directory:
        for name,part in parts.items():
            (Path(directory)/name).write_text(part,encoding='utf-8')
        binary=Path(directory)/'t'
        subprocess.run(['cc','-O1','-g','-Wall','-Wno-unused-function','-Wno-unused-variable',
                        '-fsanitize=address,undefined','-fno-omit-frame-pointer','-I',str(ROOT/'include'),
                        '-I',directory,*extra,str(ROOT/'tests'/program),'-o',str(binary)],check=True)
        result=subprocess.run([str(binary)],capture_output=True,text=True)
        test.assertEqual(result.returncode,0,result.stdout+result.stderr)
        return result.stdout


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class LongFrames(unittest.TestCase):
    def test_a_caller_gets_its_own_priority_back(self):
        out=run(self,'caller_priority.c',
                {'gate_own.inc':cut('src/runtime/gate.c','/* The place of the thread with that id','uint32_t o2n_gate_threads('),
                 'gfx_boost.inc':cut('src/runtime/gfx.c','static bool g_own_prio;','/* A call that takes longer than this is logged')})
        self.assertIn('caller priority passed',out)

    def test_a_readback_is_cached_only_after_the_gpu(self):
        out=run(self,'readback_cached.c',
                {'readback.inc':cut('src/runtime/nvn.c','#define RB_MAX 8u',"/* --- the game's own cache flushes")})
        self.assertIn('readback passed',out)

    def test_a_long_submit_is_told_by_its_parts(self):
        out=run(self,'wait_timeline.c',
                {'ops.inc':cut('src/runtime/nvn_priv.h','enum {\n    OP_RENDER_TARGETS = 1,','/* --- host tables'),
                 'recorder.inc':cut('src/runtime/nvn_dk.c','#define FR_QUEUES 4u','/* Logs the recorded records lo..hi'),
                 'timeline.inc':cut('src/runtime/nvn_dk.c','#define WT_QUEUES 4u','/* In a stall: per queue')})
        self.assertIn('wait timeline passed',out)


class CardIni(unittest.TestCase):
    def test_the_zelda_profile_s_keys_reach_the_card(self):
        sys.path.insert(0,str(ROOT/'scripts'))
        import sdftp
        with contextlib.redirect_stdout(io.StringIO()):
            ini=sdftp.ini_text(str(ROOT/'games/oot-test/profile.ini'))[1].decode()
        self.assertIn('\ncaller_priority = own\n',ini)
        self.assertIn('\ngpu_readback_cached = on\n',ini)
        self.assertIn('\ngpu_map_quick = tight\n',ini)
        self.assertIn('\nmemory_pack_burst = on\n',ini)


if __name__=='__main__':unittest.main()
