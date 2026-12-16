"""The offline GameChat path supplies distinct handles for blank camera frames."""

import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
CHECK = r"""
#include <assert.h>
#include <string.h>
#include "o2n/log.h"
#include "o2n/s2only.h"

void o2n_log(int level, const char *message, ...) { (void)level; (void)message; }

int main(void)
{
    _Alignas(4096) uint8_t work[4096];
    uint32_t video = 0;
    int32_t width, height;

    o2n_s2_chat_initialize();
    assert(!o2n_s2_chat_is_chatting());
    o2n_s2_chat_screen_sharing_mode(0);
    o2n_s2_chat_screen_sharing_mode(1);
    o2n_s2_chat_screen_sharing_mode(-1);
    assert(!o2n_s2_chat_is_chatting());
    uint8_t room[242];
    memset(room, 0xa5, sizeof(room));
    assert(o2n_s2_chat_room_info(room + 1, 240));
    assert(room[0] == 0xa5 && room[241] == 0xa5);
    for (unsigned i = 1; i < 241; ++i) assert(room[i] == 0);
    assert(!o2n_s2_chat_room_info(NULL, 240));
    assert(!o2n_s2_chat_room_info(room + 1, 0));
    assert(!o2n_s2_chat_room_info(room + 1, 4097));
    o2n_s2_chat_full_screen(false);
    o2n_s2_chat_end_full_screen();
    o2n_s2_chat_set_sharing_key(NULL);
    o2n_s2_chat_clear_sharing_key();
    assert(!o2n_s2_chat_is_chatting());
    assert(o2n_s2_chat_video_size(384, 216, 3) == sizeof(work));
    assert(o2n_s2_chat_video_size(384, 216, 5) == 0);
    o2n_s2_chat_video_initialize(&video, 384, 216, 3, work, sizeof(work));
    uint32_t first = o2n_s2_chat_video_image(&video, 0);
    uint32_t second = o2n_s2_chat_video_image(&video, 1);
    assert(first && second && first != second);
    assert(!o2n_s2_chat_video_image(&video, -1));
    assert(!o2n_s2_chat_video_image(&video, 3));
    assert(o2n_s2_chat_image_size(second, &width, &height));
    assert(width == 384 && height == 216);
    uint64_t sync[4] = {0xaaaa, 0xbbbb, 0xcccc, 0xdddd};
    o2n_s2_chat_start_local();
    assert(o2n_s2_chat_request_blank(sync + 1, &video, 1, 0, 0));
    assert(sync[0] == 0xaaaa && sync[1] == 0 && sync[2] == 0 && sync[3] == 0xdddd);
    assert(o2n_s2_chat_request_blank(sync + 1, &video, 2, 0x123456789abcdef0ull, 0xfedcba9876543210ull));
    assert(sync[1] == 0x123456789abcdef0ull && sync[2] == 0xfedcba9876543210ull);
    assert(!o2n_s2_chat_request_blank(sync + 1, &video, 3, 0, 0));
    assert(!o2n_s2_chat_request_blank(NULL, &video, 0, 0, 0));
    assert(sync[1] == 0x123456789abcdef0ull && sync[2] == 0xfedcba9876543210ull);
    o2n_s2_chat_stop_local();
    assert(o2n_s2_chat_start_remote(NULL) == 0x4e2);
    o2n_s2_chat_stop_remote(NULL);
    assert(o2n_s2_chat_show_start(NULL) == 0x32e2);
    o2n_s2_chat_show_guide();
    for (uint32_t mode = 0; mode < 3; ++mode)
        assert(o2n_s2_chat_show_config(mode) == 0x32e2);
    assert(!o2n_s2_chat_is_chatting());
    assert(!o2n_s2_chat_is_chatting());

    o2n_s2_chat_video_finalize(&video);
    assert(!video && !o2n_s2_chat_image_size(first, &width, &height));
    assert(!o2n_s2_chat_request_blank(sync + 1, &video, 0, 0, 0));
    o2n_s2_chat_video_initialize(&video, 640, 480, 1, work, sizeof(work));
    uint32_t reused = o2n_s2_chat_video_image(&video, 0);
    assert(reused && reused != first);
    assert(!o2n_s2_chat_image_size(first, &width, &height));
    assert(o2n_s2_chat_image_size(reused, &width, &height));
    assert(width == 640 && height == 480);

    o2n_s2_chat_video_initialize(&video, 384, 216, 3, work, sizeof(work));
    assert(!o2n_s2_chat_image_size(reused, &width, &height));
    o2n_s2_chat_video_finalize(&video);
    o2n_s2_chat_finalize();
    return 0;
}
"""


class Sdk21Chat(unittest.TestCase):
    def test_blank_frame_handles_and_lifetime(self):
        with tempfile.TemporaryDirectory() as temp:
            src = pathlib.Path(temp) / "chat.c"
            out = pathlib.Path(temp) / "chat"
            src.write_text(CHECK)
            subprocess.run([
                os.environ.get("CC", "cc"), "-std=gnu11", "-O2", "-Wall", "-Wextra",
                "-Werror", "-ffunction-sections", "-fdata-sections", "-Iinclude", str(src),
                "src/runtime/s2only.c", "src/common/util.c", "-Wl,--gc-sections", "-o", str(out),
            ], cwd=ROOT, check=True)
            subprocess.run([str(out)], check=True)


if __name__ == "__main__":
    unittest.main()
