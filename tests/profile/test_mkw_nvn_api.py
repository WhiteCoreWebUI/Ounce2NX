"""The NVN2 API version follows the verified SDK, including the ID's trailing bytes."""

import ctypes
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
VERSION_INI = ROOT / "games/mario-kart-world/versions/917504/version.ini"


def _module_ids():
    ids = {}
    for line in VERSION_INI.read_text().splitlines():
        key, _, value = line.partition("=")
        if key.strip() == "module_id":
            name, hexid = value.split()[:2]
            ids[name] = hexid.ljust(64, "0")
    return ids


EXPECTED_MODULE_IDS = _module_ids()


class NvnApiVersion(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        lib = pathlib.Path(temp.name) / "nvn_sdk.so"
        subprocess.run([
            os.environ.get("CC", "cc"), "-std=c11", "-O2", "-Wall", "-Wextra", "-Werror",
            "-shared", "-fPIC", "-Iinclude", "src/common/nvn_sdk.c", "src/common/util.c",
            "-o", str(lib),
        ], cwd=ROOT, check=True)
        dll = ctypes.CDLL(str(lib))
        cls.api_minor = dll.o2n_nvn_sdk_api_minor
        cls.room_bytes = dll.o2n_sdk_chat_room_bytes
        cls.room_bytes.argtypes = (ctypes.c_char_p,)
        cls.room_bytes.restype = ctypes.c_uint32
        cls.api_minor.argtypes = (ctypes.c_char_p,)
        cls.api_minor.restype = ctypes.c_int32

    def test_known_sdk_and_full_build_id_match(self):
        sdk = bytes.fromhex(EXPECTED_MODULE_IDS["sdk"])
        self.assertEqual(self.api_minor(sdk), 39)
        self.assertEqual(self.api_minor(sdk[:-1] + b"\x01"), 30)
        self.assertEqual(self.api_minor(bytes.fromhex(EXPECTED_MODULE_IDS["main"])), 30)
        self.assertEqual(self.room_bytes(sdk), 240)
        self.assertEqual(self.room_bytes(sdk[:-1] + b"\x01"), 0)
        self.assertEqual(self.room_bytes(bytes.fromhex(EXPECTED_MODULE_IDS["main"])), 0)


if __name__ == "__main__":
    unittest.main()
