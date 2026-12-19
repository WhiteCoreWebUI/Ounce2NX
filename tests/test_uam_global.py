"""Compiler integration checks: global ops must survive and retain 64-bit addresses."""
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
UAM = Path(os.environ.get('O2N_TEST_UAM', ROOT / 'external/bin/o2n-uam'))


def decode_gm107_ldg(binary, stage='comp'):
    """Return GM107 LDG widths ('32', '64', '128', ...) emitted in a dksh binary."""
    _, _, ctrl_sz, code_sz, _, _ = struct.unpack_from('<IIIIII', binary, 0)
    start = ctrl_sz + (0 if stage == 'comp' else 0x50)
    szname = {0: 'U8', 1: 'S8', 2: 'U16', 3: 'S16', 4: '32', 5: '64', 6: '128'}
    out = []
    for idx, off in enumerate(range(start, ctrl_sz + code_sz, 8)):
        if idx % 4 == 0:
            continue
        word = struct.unpack_from('<Q', binary, off)[0]
        if (word >> 51) == (0xeed0 >> 3):
            ext = '.E' if ((word >> 45) & 1) else ''
            out.append(szname.get((word >> 48) & 7, '?') + ext)
    return out


@unittest.skipUnless(UAM.is_file(), 'build the patched uam first')
class UamGlobal(unittest.TestCase):
    def compile(self, source, stage='comp', extra_args=()):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            glsl, tgsi, binary = directory / 'shader.glsl', directory / 'shader.tgsi', directory / 'shader.dksh'
            glsl.write_text(source)
            result = subprocess.run(
                [str(UAM), *extra_args, '-s', stage, '-t', str(tgsi), '-o', str(binary), str(glsl)],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertGreater(binary.stat().st_size, 0x100)
            return tgsi.read_text(), binary.read_bytes()

    def test_loads_stores_and_atomics_reach_global_memory(self):
        source = '''#version 450 core
layout(local_size_x=1) in;
layout(std430,binding=0) buffer Data { uvec2 address; uint result; uint value; } t;
void main() {
  uvec4 a=o2nGlobalLoad4(t.address);
  uvec3 b=o2nGlobalLoad3(t.address);
  uvec2 c=o2nGlobalLoad2(t.address);
  uint v=o2nGlobalLoad(t.address)+a.x+a.y+a.z+a.w+b.x+b.y+b.z+c.x+c.y;
  o2nGlobalStore(t.address,t.value);
  v+=o2nGlobalAtomicAdd(t.address,t.value);
  v+=o2nGlobalAtomicAnd(t.address,t.value);
  v+=o2nGlobalAtomicOr(t.address,t.value);
  v+=o2nGlobalAtomicXor(t.address,t.value);
  v+=o2nGlobalAtomicMinU(t.address,t.value);
  v+=o2nGlobalAtomicMaxU(t.address,t.value);
  v+=uint(o2nGlobalAtomicMinS(t.address,int(t.value)));
  v+=uint(o2nGlobalAtomicMaxS(t.address,int(t.value)));
  v+=o2nGlobalAtomicExchange(t.address,t.value);
  v+=o2nGlobalAtomicCompSwap(t.address,t.value,v);
  t.result=v;
}
'''
        tgsi, _ = self.compile(source)
        self.assertRegex(tgsi, r'DCL MEMORY\[\d+\], GLOBAL')
        for op in ['LOAD', 'STORE', 'ATOMUADD', 'ATOMAND', 'ATOMOR', 'ATOMXOR',
                   'ATOMUMIN', 'ATOMUMAX', 'ATOMIMIN', 'ATOMIMAX', 'ATOMXCHG', 'ATOMCAS']:
            lines = [line for line in tgsi.splitlines() if re.search(r'\b' + op + r'\b', line) and 'MEMORY[' in line]
            self.assertTrue(lines, (op, tgsi))
        self.assertRegex(tgsi, r'LOAD TEMP\[\d+\](?:\.xyzw)?, MEMORY\[')

    def test_graphics_stages_can_read_global_memory(self):
        for stage in ['vert', 'frag']:
            with self.subTest(stage=stage):
                output = 'gl_Position' if stage == 'vert' else 'color'
                prefix = '' if stage == 'vert' else 'layout(location=0) out vec4 color;\n'
                tgsi, _ = self.compile('''#version 450 core
layout(std430,binding=0) buffer Data { uvec2 address; } t;
''' + prefix + 'void main(){' + output + '=vec4(float(o2nGlobalLoad(t.address)));}', stage)
                self.assertRegex(tgsi, r'DCL MEMORY\[\d+\], GLOBAL')
                self.assertRegex(tgsi, r'LOAD .*MEMORY\[')

    def test_high_address_word_changes_machine_code(self):
        source = '''#version 450 core
layout(local_size_x=1) in;
layout(std430,binding=0) buffer Data { uint result; } t;
void main(){t.result=o2nGlobalLoad(uvec2(4096u,HIGH_WORD));}
'''
        first_tgsi, first = self.compile(source.replace('HIGH_WORD', '1u'))
        second_tgsi, second = self.compile(source.replace('HIGH_WORD', '2u'))
        self.assertRegex(first_tgsi, r'LOAD .*MEMORY\[')
        self.assertRegex(second_tgsi, r'LOAD .*MEMORY\[')
        self.assertNotEqual(first, second, 'high 32 bits were discarded by code generation')

    def test_compute_raw_vector_loads_emit_wide_ldg_and_respect_alignment(self):
        tpl = '''#version 460
layout(local_size_x = 32) in;
layout(binding = 0, std430) buffer Out { uint o[]; };
layout(binding = 1, std430) readonly buffer In { uvec2 a[]; };
void main() {
    uint i = gl_GlobalInvocationID.x;
    %s
}
'''
        # First two 32.E LDGs are the uvec2 address load from SSBO `a[i]`.
        cases = [
            ('load4_xyzw',
             'uvec4 v = o2nGlobalLoad4(a[i]); o[i] = v.x ^ v.y ^ v.z ^ v.w;',
             ['32.E', '32.E', '128.E']),
            ('load2_xy',
             'uvec2 v = o2nGlobalLoad2(a[i]); o[i] = v.x ^ v.y;',
             ['32.E', '32.E', '64.E']),
            ('load4_xyz_dead_w',
             'uvec4 v = o2nGlobalLoad4(a[i]); o[i] = v.x ^ v.y ^ v.z;',
             ['32.E', '32.E', '64.E', '32.E']),
            ('load4_zw_aligned8',
             'uvec4 v = o2nGlobalLoad4(a[i]); o[i] = v.z ^ v.w;',
             ['32.E', '32.E', '64.E']),
            ('load4_yz_unaligned4',
             'uvec4 v = o2nGlobalLoad4(a[i]); o[i] = v.y ^ v.z;',
             ['32.E', '32.E', '32.E', '32.E']),
            ('two_independent_scalars',
             'uvec2 p = a[i]; uvec2 q = uvec2(p.x + 4u, p.y + (p.x + 4u < p.x ? 1u : 0u)); '
             'o[i] = o2nGlobalLoad(p) ^ o2nGlobalLoad(q);',
             ['32.E', '32.E', '32.E', '32.E']),
        ]
        for extra in ((), ('--o2n-fast',)):
            for name, body, expected in cases:
                with self.subTest(case=name, extra=extra):
                    _, binary = self.compile(tpl % body, 'comp', extra)
                    self.assertEqual(decode_gm107_ldg(binary, 'comp'), expected)

    def test_split_raw_vector_load_keeps_its_address(self):
        # A channel the backend finds dead (v.y & 0u: GLSL keeps it, nv50_ir's
        # AlgebraicOpt drops it) makes DeadCodeElim::checkSplitLoad split the
        # 128-bit load by cloning it; the clone must keep the 64-bit address
        # (Instruction::clone dropped indirect sources: emitLDG crashed on
        # getIndirect(0), uam SIGSEGV in Zelda's vertex shaders).
        tpl = '''#version 460
layout(binding = 1, std430) readonly buffer In { uvec2 a[]; };
void main() {
    uvec4 v = o2nGlobalLoad4(a[uint(gl_VertexID)]);
    gl_Position = vec4(float(%s));
}
'''
        cases = [
            ('late_dead_y', 'v.x ^ (v.y & 0u) ^ v.z ^ v.w', ['64.E', '32.E', '64.E']),
            ('late_dead_w', 'v.x ^ v.y ^ v.z ^ (v.w & 0u)', ['64.E', '64.E', '32.E']),
            ('all', 'v.x ^ v.y ^ v.z ^ v.w', ['64.E', '128.E']),
        ]
        for name, expr, expected in cases:
            with self.subTest(case=name):
                _, binary = self.compile(tpl % expr, 'vert')
                _, _, ctrl_sz, code_sz, _, _ = struct.unpack_from('<IIIIII', binary, 0)
                widths = []
                for off in range(ctrl_sz, ctrl_sz + code_sz, 8):
                    word = struct.unpack_from('<Q', binary, off)[0]
                    if (word >> 51) == (0xeed0 >> 3):
                        widths.append({4: '32', 5: '64', 6: '128'}.get((word >> 48) & 7, '?')
                                      + ('.E' if (word >> 45) & 1 else ''))
                # The first 64.E is the address, read from the SSBO.
                self.assertEqual(widths, expected)

    def test_generic_compute_ssbo_uvec4_stays_scalar(self):
        source = '''#version 460
layout(local_size_x = 32) in;
layout(binding = 0, std430) buffer Out { uint o[]; };
layout(binding = 1, std430) readonly buffer In { uvec4 d[]; };
void main() {
    uint i = gl_GlobalInvocationID.x;
    uvec4 v = d[i];
    o[i] = v.x ^ v.y ^ v.z ^ v.w;
}
'''
        for extra in ((), ('--o2n-fast',)):
            with self.subTest(extra=extra):
                _, binary = self.compile(source, 'comp', extra)
                self.assertEqual(decode_gm107_ldg(binary, 'comp'), ['32.E', '32.E', '32.E', '32.E'])


if __name__ == '__main__':
    unittest.main()
