"""Run nvn_dk.c's mesh draws, alone and in batches (gpu_mesh_batch), on a model GPU, under sanitizers."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]

# The code under test, in the file's order: from the line that starts with the first text up to the
# one that starts with the second.
PARTS=(
    ('static uint32_t g_data_inval_mode;','static uint32_t g_shaders_loaded'),
    ('static void note_uncached_buf(','/* With diagnostics on: a texture binding given a pitch-linear'),
    ('static const uint8_t k_dk_stage[NVN_STAGES]','/* The shaders\' own constants'),
    ('static bool reads_bank(','static uint32_t g_c1_missing'),
    ('#define C0_ROW ','/* Before a draw: the vertex stage'),
    ('static bool c0_cs_groups(','/* After the bindings of an indirect dispatch'),
    ('#define STANDIN_SIZE ','static uint64_t standin_gpu('),
    ('#define RING_SLICES 64','/* A queue block of at least need bytes'),
    ('static uint64_t g_prog_skipped, g_prog_waited;','/* Sends what the queue'),
    ('#define LIST_ENTS_MAX 384u','static void ts_submitted('),
    ('static void ring_submit(','/* --- report timestamps in nanoseconds'),
    ('/* gpu_bind_cache (o2n/config.h): with it on, a draw','#define CO_KEYS_CS_MAX'),
    ('static void compute_idle(NvnQueueHost *q)\n{','/* Before a dispatch of compute shader key on q'),
    ('static void bc_clear(uint32_t qi)\n{','/* Immutable compact global-memory tables.'),
    ('static bool shader_raw(','/* --- the big-scratch queue'),
    ('/* The shader bound at deko3d graphics stage st','/* A pass-through geometry shader forwards'),
    ('static uint64_t stage_key(uint32_t prog, uint32_t dk_stage)\n{','/* gpu_marks (o2n/gfx.h): before each draw'),
    ('static uint32_t g_vtx_logged;','/* --- geometry shader fold'),
    ('static bool draw_ready(NvnQueueHost *q, uint32_t prim)\n{','/* --- NVN2 mesh draws'),
    ('#define MESH_RING (40u << 20)','/* Commands the render (0), compute (1)'),
    ('static bool g_pass_mesh;','static bool meshfix_ready(void)\n{'),
    ('static void meshfix_run(','/* gpu_mesh_cull (EVT153): shaders/meshcull_csh.glsl'),
    ('#define MCULL_KEYS 64u','static bool mcull_ready(void)\n{'),
    ('static uint32_t mcull_slot(','/* The counts since the last call, for the mesh shaders'),
    ('/* size bytes of q\'s mesh ring','/* One mesh draw\'s outputs to the readback block'),
    ('static void mesh_skip(','/* The mesh trail. EVT99'),
    ('#define TT_SLOTS 1024u','/* Compute trail (EVT106'),
    ('/* The pass time mark of queue','/* gpu_barrier_l2 (o2n/config.h): the mode'),
    ('static uint64_t gpu_us(uint64_t ticks)\n{','/* GPU time from t0 to t1 in us'),
    ('static bool tt_step_made(const TtDraw *t, uint32_t s)\n{','static void tt_draw_log('),
    ('static uint64_t fp_stage_key(const NvnQueueHost *q, uint32_t st)\n{','/* A draw that was passed on, on queue q'),
)


def cut(text,first,last):
    a=text.index('\n'+first)+1
    return text[a:text.index('\n'+last,a)+1]


def raw_kind():
    """The shader loader's raw_kind rule, which the model's shaders take too."""
    return cut((ROOT/'src/runtime/nvn_dk.c').read_text(encoding='utf-8'),
               '    s->raw_kind = 0;\n','    sh_light(s, buf + hdr, dh);')


def source():
    text=(ROOT/'src/runtime/nvn_dk.c').read_text(encoding='utf-8')
    parts='\n'.join(cut(text,first,last) for first,last in PARTS)
    return parts.replace('__asm__ volatile("dsb st" ::: "memory");','__sync_synchronize();')


def swap(text,old,new):
    assert text.count(old)==1,(text.count(old),old)
    return text.replace(old,new)


def small(text):
    """The command ring comes round every few lists, and spills."""
    text=swap(text,'#define RING_SLICE (256u << 10)','#define RING_SLICE (12u << 10)')
    text=swap(text,'#define RING_SLICES 64','#define RING_SLICES 12')
    text=swap(text,'#define MB_TAIL (16u << 10)','#define MB_TAIL (4u << 10)')
    text=swap(text,'#define ML_BYTES (6u << 20)','#define ML_BYTES (300u << 10)')
    text=swap(text,'#define ML_DRAW (2u << 20)','#define ML_DRAW (100u << 10)')
    return swap(text,'#define MB_DRAWS_MAX 64u','#define MB_DRAWS_MAX 11u')


# Faults put into the code: the model must see each of them.
FAULTS={
    'no wait after the tasks':
        ('mb_wait(b->cb[MB_TASK], DkBarrier_Full, false);',''),
    'a wait for idle only after the tasks (the command front end reads what they wrote)':
        ('mb_wait(b->cb[MB_TASK], DkBarrier_Full, false);',
         'mb_wait(b->cb[MB_TASK], DkBarrier_Primitives, false);'),
    'no wait after the mesh workgroups':
        ('mb_wait(b->cb[MB_MESH], DkBarrier_Primitives, false);',''),
    'no wait before the tasks':
        ('mb_wait(b->cb[MB_PUSH], DkBarrier_Full, code);',''),
    'no wait at a batch\'s start':
        ('    dkCmdBufBarrier(pc, DkBarrier_Full, 0);\n',''),
    'the primitive checks run with the mesh workgroups':
        ('mesh_cull(mb_buf(q, MB_CHECK), p,','mesh_cull(mb_buf(q, MB_MESH), p,'),
    'a uniform buffer update stays in the batch':
        ('        *why = MB_WHY_UPDATE;\n        return false;','        return true;'),
    'a dispatch stays in the batch':
        ('        *why = MB_WHY_COMPUTE;\n        return false;\n    case OP_BARRIER:\n'
         '        *why = MB_WHY_BARRIER;\n        return false;','    case OP_BARRIER:\n        return true;'),
    'a condition reported in the batch does not end it':
        ('} else if ((gate || gate_ind) &&\n                       (o->blind || rcw_need(qi, rs->rc_addr) < RCW_WHY_N)) {',
         '} else if (false) {'),
    'a wait inside the batch hides such a condition':
        ('(o->blind || rcw_need(','(rcw_need('),
    'a draw that stores does not end it':
        ('            mb_close(q, MB_WHY_STORE);\n',''),
    'the step buffers keep their memory over lists':
        ('    if (b->in_list[k] != b->n_list) {','    if (b->in_list[k] != b->n_list && !b->cb[k]->cmds_ever) {'),
    'the lists of a batch go after the open one':
        ('    mb_send(q); /* the lists that come before this one (gpu_mesh_batch) */\n    dkQueueSubmitCommands(q->q, list);',
         '    dkQueueSubmitCommands(q->q, list);\n    mb_send(q);'),
    'draws that run alone start in the open batch':
        ('        mb_close(q, MB_WHY_ALONE); /* its steps go into q->cb, after the batch\'s draws */\n',''),
    'a new raw-address table stays in the batch':
        ('} else if (raw && raw->map.addr != o->map) {','} else if (false) {'),
    'a batch outlives the list that was given up':
        ('    if (g_mb_cur == b) {\n        g_mb_cur = NULL;\n        b->open = false;\n    }\n',''),
    'a draw may write the depth and its copy stays':
        ('        if (s.depthTestEnable && s.depthWriteEnable) {\n            d->fresh = false;','        if (false) {\n            d->fresh = false;'),
    'the depth is copied with the batch open':
        ('        mb_close(q, MB_WHY_COPY); /* the copy goes','        /* the copy goes'),
    'no wait after the depth is copied':
        ('        shader_inval(q->cb, DkBarrier_Full, 0);\n        rcw_clear((uint32_t)(q - g_nvn.queues));\n        d->w','        d->w'),
    'the copy outlives its render target':
        ('    case OP_RENDER_TARGETS:\n    case OP_CLEAR_DS:\n    case OP_CLEAR_TEX:','    case OP_CLEAR_DS:\n    case OP_CLEAR_TEX:'),
    'no wait between the mesh workgroups and their light step':
        ('mb_wait(b->cb[MB_MESH], DkBarrier_Full, false);',''),
    'a wait for idle only before the light step (the command front end reads its arguments)':
        ('mb_wait(b->cb[MB_MESH], DkBarrier_Full, false);','mb_wait(b->cb[MB_MESH], DkBarrier_Primitives, false);'),
    'no wait after the light step':
        ('mb_wait(b->cb[MB_LIGHT], DkBarrier_Primitives, false);',''),
    'no wait before the light step of a draw that runs alone':
        ('            shader_inval(cb, DkBarrier_Full, 0);\n            dkCmdBufBindStorageBuffers(cb, DkStage_Compute, MESH_SB_PARAM, &blpar, 1);',
         '            dkCmdBufBindStorageBuffers(cb, DkStage_Compute, MESH_SB_PARAM, &blpar, 1);'),
    'the notes come round inside a batch':
        ('    if (m->used + skip + size > ML_BYTES) {','    if (false) {'),
    'no wait between a held-back room and the meshfix run that reads it (gpu_mesh_cond_ind, alone)':
        ('                shader_inval(cb, DkBarrier_Full, 0);\n                rcw_clear(qi);\n            }\n'
         '            /* The game\'s record {workgroups, first} to the arguments. */',
         '            }\n            /* The game\'s record {workgroups, first} to the arguments. */'),
    'a held-back room is pushed in the meshfix step (gpu_mesh_cond_ind, in a batch)':
        ('                DkCmdBuf pc = mb_buf(q, MB_PUSH);\n                o2n_dkCmdBufSetRenderEnable(pc, rs->rc_mode, rs->rc_addr);\n'
         '                dkCmdBufPushData(pc, par + 8, &room, 4);',
         '                DkCmdBuf pc = mb_buf(q, MB_FIX);\n                o2n_dkCmdBufSetRenderEnable(pc, rs->rc_mode, rs->rc_addr);\n'
         '                dkCmdBufPushData(pc, par + 8, &room, 4);'),
    'a held-back room lands whatever the condition says (gpu_mesh_cond_ind, alone)':
        ('                bool rcg = rc_begin(q);\n                dkCmdBufPushData(cb, par + 8, &room, 4);',
         '                bool rcg = false;\n                dkCmdBufPushData(cb, par + 8, &room, 4);'),
    'the mesh ring comes round inside a batch':
        ('            } else if (q->mesh_off + size > MESH_RING) {\n                mb_close(q, MB_WHY_ROOM);',
         '            } else if (q->mesh_off + size > MESH_RING) {\n                q->mesh_off = 0;'),
}


@unittest.skipUnless(shutil.which('cc'), 'host C compiler required')
class MeshBatch(unittest.TestCase):
    def build(self,directory,name,text,*flags):
        where=Path(directory)/name
        where.mkdir()
        (where/'deko3d.h').write_text('#include "%s"\n'%(ROOT/'tests/mesh_batch_dk.h'),encoding='utf-8')
        (where/'mesh_batch.inc').write_text(text,encoding='utf-8')
        (where/'raw_kind.inc').write_text(raw_kind(),encoding='utf-8')
        binary=where/'mesh_batch'
        subprocess.run(['cc','-O1','-g','-Wall','-Wno-unused-function','-Wno-unused-variable',
                        '-Wno-unused-but-set-variable','-Werror',*flags,'-I',str(where),'-I',str(ROOT/'include'),
                        '-I',str(ROOT/'src/runtime'),str(ROOT/'tests/mesh_batch.c'),'-o',str(binary)],check=True)
        return binary

    SANE=('-fsanitize=address,undefined','-fno-omit-frame-pointer')

    def run_one(self,binary,*args):
        return subprocess.run([str(binary),*map(str,args)],capture_output=True,text=True,timeout=600)

    def test_every_step_sees_the_same_in_a_batch(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=self.build(directory,'sane',source(),*self.SANE)
            for seed in range(1,7):
                result=self.run_one(binary,seed,60)
                self.assertEqual(result.returncode,0,result.stdout[-4000:]+result.stderr[-4000:])
                self.assertIn('mesh batch passed',result.stdout)
                print(result.stdout,end='')

    def test_small_rings(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=self.build(directory,'small',small(source()),*self.SANE)
            for seed in range(1,5):
                result=self.run_one(binary,seed,40)
                self.assertEqual(result.returncode,0,result.stdout[-4000:]+result.stderr[-4000:])

    def test_a_wrong_task_list_only_leaves_workgroups_out(self):
        with tempfile.TemporaryDirectory() as directory:
            binary=self.build(directory,'wrong',source(),*self.SANE)
            result=self.run_one(binary,3,60,'wrong-list')
            self.assertEqual(result.returncode,0,result.stdout[-4000:]+result.stderr[-4000:])
            self.assertIn('mesh batch passed',result.stdout)
            print(result.stdout.splitlines()[-2])

    def test_the_model_sees_faults(self):
        text=source()
        with tempfile.TemporaryDirectory() as directory:
            for i,(what,(old,new)) in enumerate(FAULTS.items()):
                seen=None
                for ring in ('real','small'):
                    fault=swap(text,old,new)
                    binary=self.build(directory,'f%d%s'%(i,ring),fault if ring=='real' else small(fault))
                    for seed in range(1,7):
                        result=self.run_one(binary,seed,60)
                        if result.returncode:
                            seen=(ring,seed,(result.stdout+result.stderr).strip().splitlines()[-1][:150])
                            break
                    if seen:
                        break
                self.assertIsNotNone(seen,'not seen: '+what)
                print('%s: seen with the %s ring, seed %d: %s'%(what,*seen))


if __name__=='__main__':unittest.main()
