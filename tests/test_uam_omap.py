"""Compiler integration checks for #pragma o2n_omap (including zero-output PS)."""
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
UAM = Path(os.environ.get('O2N_TEST_UAM', ROOT / 'external/bin/o2n-uam'))


def decode_ps_sph(binary):
    """Return (omap_target, omap_sample_mask, omap_depth, kills_pixels, does_global_store) from a PS dksh."""
    _, _, ctrl_sz, _, poff, _ = struct.unpack_from('<6I', binary, 0)
    _, entry = struct.unpack_from('<2I', binary, poff)
    sph = struct.unpack_from('<20I', binary, ctrl_sz + entry)
    w0 = sph[0]
    kills = (w0 >> 15) & 1
    gstore = (w0 >> 16) & 1
    omap_target = sph[18]
    omap_sample_mask = sph[19] & 1
    omap_depth = (sph[19] >> 1) & 1
    return omap_target, omap_sample_mask, omap_depth, kills, gstore


@unittest.skipUnless(UAM.is_file(), 'build the patched uam first')
class UamOmap(unittest.TestCase):
    def compile_ps(self, source):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            glsl, binary = directory / 'shader.frag', directory / 'shader.dksh'
            glsl.write_text(source)
            result = subprocess.run(
                [str(UAM), '-s', 'frag', '-o', str(binary), str(glsl)],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            return decode_ps_sph(binary.read_bytes())

    def test_zero_omap_pragma_leaves_omap_target_zero_on_discard_ps(self):
        source = '''#version 450 core
#pragma o2n_omap 0x00000000
layout(location=0) in float v;
void main() {
    if (v > 0.5) discard;
}
'''
        omap, smask, depth, kills, _ = self.compile_ps(source)
        self.assertEqual(omap, 0x00000000)
        self.assertEqual(smask, 0)
        self.assertEqual(depth, 0)
        self.assertEqual(kills, 1)

    def test_zero_omap_pragma_leaves_omap_target_zero_on_atomic_ps(self):
        source = '''#version 450 core
#pragma o2n_omap 0x00000000
layout(std430, binding=0) buffer Out { uint counter; } b;
void main() {
    atomicAdd(b.counter, 1u);
}
'''
        omap, smask, depth, kills, gstore = self.compile_ps(source)
        self.assertEqual(omap, 0x00000000)
        self.assertEqual(smask, 0)
        self.assertEqual(depth, 0)
        self.assertEqual(kills, 0)
        self.assertEqual(gstore, 1)

    def test_zero_output_ps_without_pragma_keeps_legacy_uam_fallback(self):
        source = '''#version 450 core
layout(location=0) in float v;
void main() {
    if (v > 0.5) discard;
}
'''
        omap, _, depth, kills, _ = self.compile_ps(source)
        self.assertEqual(omap, 0x0000000f)
        self.assertEqual(depth, 0)
        self.assertEqual(kills, 1)

    def test_partial_omap_pragma_still_masks_components(self):
        source = '''#version 450 core
#pragma o2n_omap 0x00000003
layout(location=0) out vec4 c;
void main() {
    c = vec4(1.0, 2.0, 3.0, 4.0);
}
'''
        omap, _, depth, _, _ = self.compile_ps(source)
        self.assertEqual(omap, 0x00000003)
        self.assertEqual(depth, 0)

    def test_normal_color_ps_keeps_full_mask(self):
        source = '''#version 450 core
layout(location=0) out vec4 c;
void main() {
    c = vec4(1.0);
}
'''
        omap, _, depth, _, _ = self.compile_ps(source)
        self.assertEqual(omap, 0x0000000f)
        self.assertEqual(depth, 0)


if __name__ == '__main__':
    unittest.main()
