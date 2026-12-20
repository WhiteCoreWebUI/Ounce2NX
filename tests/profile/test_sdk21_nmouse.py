"""SDK 21 pointer initialization and its no-device behavior on Switch 1."""

import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
FIXTURE = r"""
#include <assert.h>
#include "o2n/log.h"
#include "o2n/s2only.h"

void o2n_log(int level, const char *fmt, ...) { (void)level; (void)fmt; }

int main(void)
{
    int width, height;
    uint64_t handle = 0x1234;
    o2n_s2_nmouse_initialize_type(NULL, 0, 1920, 1080, 1);
    o2n_s2_nmouse_get_ranges(&width, &height);
    assert(width == 1920 && height == 1080);

    o2n_s2_nmouse_set_ranges(1280, 720);
    o2n_s2_nmouse_area(0, 0, 640, 360);
    o2n_s2_nmouse_restrict();
    o2n_s2_nmouse_get_ranges(&width, &height);
    assert(width == 1280 && height == 720);
    /* The standard mouse's pointer is the merged handle 0, with no states. */
    assert(o2n_s2_nmouse_standard(&handle) && handle == 0);
    assert(!o2n_s2_nmouse_state(NULL, handle));

    o2n_s2_nmouse_finalize();
    return 0;
}
"""


class Sdk21Nmouse(unittest.TestCase):
    def test_configuration_and_standard_handle(self):
        with tempfile.TemporaryDirectory() as temp:
            src = pathlib.Path(temp) / "test.c"
            out = pathlib.Path(temp) / "test"
            src.write_text(FIXTURE)
            subprocess.run([
                os.environ.get("CC", "cc"), "-std=gnu11", "-O2", "-Wall", "-Wextra",
                "-Werror", "-ffunction-sections", "-fdata-sections", "-Iinclude", str(src),
                "src/runtime/s2only.c", "-Wl,--gc-sections", "-o", str(out),
            ], cwd=ROOT, check=True)
            subprocess.run([str(out)], check=True)


if __name__ == "__main__":
    unittest.main()
