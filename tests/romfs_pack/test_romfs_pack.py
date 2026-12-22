"""Packed RomFS, index format 2: tools/host/o2n_romfs_pack.py writes the
RomFS metadata into the index, and it is the metadata src/common/romfs.c
builds from the same entries (tests/romfs_pack/romfs_host.c), so the
console can serve it without building anything.

O2N_ROMFS_INDEX=<index> also checks a real pack's index (and prints the
runtime heap its build would need)."""

import os
import pathlib
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "host"))
import o2n_romfs_pack as pk  # noqa: E402

FILES = {
    "a/b/x.bin": 17,
    "a/b/y.bin": 0,
    "a/c.txt": 100,
    "a-c/z": 1,          # '-' sorts before '/': "/a-c" lies between "/a" and "/a/b"
    "a/b/deep/d/e/f.dat": 300,
    "top.bin": 64,
    "été/café.txt": 33,
    "big.dat": 1000,
}
EMPTY_DIRS = ["a/empty", "zz/nothing"]


def make_tree(root):
    for rel, size in FILES.items():
        p = os.path.join(root, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f:
            f.write(bytes((len(rel) * 7 + i) & 0xFF for i in range(size)))
    for rel in EMPTY_DIRS:
        os.makedirs(os.path.join(root, rel), exist_ok=True)


def index_v1(entries, offs, total, sizes):
    """The index as format 1 wrote it (no metadata)."""
    out = bytearray(pk.MAGIC + struct.pack("<IIQ", len(entries), len(sizes), total))
    for s in sizes:
        out += struct.pack("<Q", s)
    for (rel, size, _, is_dir), off in zip(entries, offs):
        out += bytes(-len(out) % 8)
        p = rel.encode("utf-8")
        out += struct.pack("<QQHH", off, 0 if is_dir else size, pk.DIR_FLAG if is_dir else 0,
                           len(p))
        out += p
    return bytes(out)


class PackTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="o2n-romfs-test-")
        self.src = os.path.join(self.tmp, "romfs")
        self.out = os.path.join(self.tmp, "romfs.o2n-pack")
        make_tree(self.src)
        self.part_size = pk.PART_SIZE
        pk.PART_SIZE = 256  # several parts, files crossing from one to the next

    def tearDown(self):
        pk.PART_SIZE = self.part_size
        shutil.rmtree(self.tmp, ignore_errors=True)

    def data(self):
        out = b""
        k = 0
        while os.path.exists(os.path.join(self.out, str(k))):
            with open(os.path.join(self.out, str(k)), "rb") as f:
                out += f.read()
            k += 1
        return out

    def test_index_holds_entries_and_metadata(self):
        sizes, written = pk.build(self.src, self.out, log=lambda m: None)
        self.assertTrue(written)
        self.assertGreater(len(sizes), 1)
        index = os.path.join(self.out, pk.INDEX)
        with open(index, "rb") as f:
            self.assertEqual(f.read(8), pk.MAGIC2)
        got_sizes, entries, meta = pk.read_index(index, with_meta=True)
        self.assertEqual(got_sizes, sizes)
        data = self.data()
        files = {rel: (off, size) for rel, off, size, d in entries if not d}
        self.assertEqual(set(files), set(FILES))
        for rel, (off, size) in files.items():
            with open(os.path.join(self.src, rel), "rb") as f:
                self.assertEqual(data[off:off + size], f.read(), rel)
        self.assertEqual(sorted(rel for rel, _, _, d in entries if d), EMPTY_DIRS)
        dh, dt, fh, ft, ndirs, nfiles = meta
        self.assertEqual(nfiles, len(FILES))
        # root, a, a/b, a/b/deep, .../d, .../e, a/empty, a-c, ete, zz, zz/nothing
        self.assertEqual(ndirs, 11)
        self.assertEqual(len(dh), 4 * pk.romfs_buckets(ndirs))
        self.assertEqual(len(fh), 4 * pk.romfs_buckets(nfiles))
        # The root's entry first: parent 0, no sibling, no name.
        parent, sibling, _, _, _, name_len = struct.unpack_from("<6I", dt, 0)
        self.assertEqual((parent, sibling, name_len), (0, 0xFFFFFFFF, 0))
        # Each file entry's data offset is its offset in the pack's data.
        at, offs = 0, set()
        while at < len(ft):
            _, _, off, size, _, n = struct.unpack_from("<IIQQII", ft, at)
            offs.add((off, size))
            at += 0x20 + ((n + 3) & ~3)
        self.assertEqual(offs, set(files.values()))
        self.assertEqual(pk.which(index, files["a/c.txt"][0] + 5), ("a/c.txt", 5, 100))

    def test_old_index_rewritten_alone(self):
        pk.build(self.src, self.out, log=lambda m: None)
        entries = pk.tree(self.src)
        offs, total, sizes = pk.layout(entries)
        index = os.path.join(self.out, pk.INDEX)
        with open(index, "wb") as f:
            f.write(index_v1(entries, offs, total, sizes))
        old_sizes, old_entries = pk.read_index(index)  # format 1 is still read
        self.assertEqual(old_sizes, sizes)
        self.assertEqual(len(old_entries), len(entries))
        self.assertIsNone(pk.read_index(index, with_meta=True)[2])
        stamps = [os.stat(os.path.join(self.out, str(k))).st_mtime_ns for k in range(len(sizes))]
        logs = []
        _, written = pk.build(self.src, self.out, log=logs.append)
        self.assertTrue(written)
        self.assertEqual(len(logs), 1)
        self.assertIn("parts are unchanged", logs[0])
        self.assertEqual(stamps, [os.stat(os.path.join(self.out, str(k))).st_mtime_ns
                                  for k in range(len(sizes))])
        with open(index, "rb") as f:
            self.assertEqual(f.read(8), pk.MAGIC2)
        self.assertFalse(pk.build(self.src, self.out, log=logs.append)[1])

    def test_plan_matches_build(self):
        sizes, index, parts = pk.plan(self.src)
        pk.build(self.src, self.out, log=lambda m: None)
        with open(os.path.join(self.out, pk.INDEX), "rb") as f:
            self.assertEqual(f.read(), index)
        streamed = b"".join(p.open().read() for p in parts)
        self.assertEqual(streamed, self.data())

    def test_damaged_metadata_refused(self):
        pk.build(self.src, self.out, log=lambda m: None)
        index = os.path.join(self.out, pk.INDEX)
        with open(index, "rb") as f:
            d = f.read()
        with open(index, "wb") as f:
            f.write(d[:-4])
        with self.assertRaises(pk.Error):
            pk.read_index(index)


@unittest.skipUnless(shutil.which("cc"), "no C compiler")
class RuntimeMetaTest(unittest.TestCase):
    """The C side: the runtime's parser opens a format 2 index, and its
    metadata is byte for byte o2n_romfs_build's over the same entries."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="o2n-romfs-c-")
        cls.exe = os.path.join(cls.tmp, "romfs_host")
        subprocess.run(["cc", "-O1", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                        "-I", str(ROOT / "include"), "-o", cls.exe,
                        str(ROOT / "tests" / "romfs_pack" / "romfs_host.c"),
                        str(ROOT / "src" / "common" / "romfs.c"),
                        str(ROOT / "src" / "common" / "util.c"),
                        "-Wl,--wrap=malloc,--wrap=calloc,--wrap=free"], check=True)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def run_host(self, *args):
        return subprocess.run([self.exe, *args], capture_output=True, text=True)

    def pack(self, files, dirs=(), part_size=256):
        src = tempfile.mkdtemp(dir=self.tmp)
        out = src + ".o2n-pack"
        for rel, size in files.items():
            p = os.path.join(src, rel)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "wb") as f:
                f.write(b"\x5a" * size)
        for rel in dirs:
            os.makedirs(os.path.join(src, rel), exist_ok=True)
        old, pk.PART_SIZE = pk.PART_SIZE, part_size
        try:
            pk.build(src, out, log=lambda m: None)
        finally:
            pk.PART_SIZE = old
        return os.path.join(out, pk.INDEX)

    def test_same_metadata_as_the_builder(self):
        r = self.run_host("check", self.pack(FILES, EMPTY_DIRS))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("ok:", r.stdout)

    def test_many_files_and_directories(self):
        files = {"d%02d/s%d/f%04d.bin" % (i % 37, i % 5, i): i % 97 for i in range(3000)}
        r = self.run_host("check", self.pack(files, ["e%d" % i for i in range(20)], 1 << 16))
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_one_empty_file(self):
        r = self.run_host("check", self.pack({"only": 0}))
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_damaged_index_refused(self):
        index = self.pack(FILES, EMPTY_DIRS)
        with open(index, "rb") as f:
            d = bytearray(f.read())
        bad = os.path.join(self.tmp, "bad-index")
        for cut in (d[:-4], d[:len(d) - 1] + b"\x01", d[:0x18] + b"\xff" * 8 + d[0x20:]):
            with open(bad, "wb") as f:
                f.write(cut)
            r = self.run_host("check", bad)
            self.assertNotEqual(r.returncode, 0)

    @unittest.skipUnless(os.environ.get("O2N_ROMFS_INDEX"), "O2N_ROMFS_INDEX not set")
    def test_real_index(self):
        index = os.environ["O2N_ROMFS_INDEX"]
        r = self.run_host("check", index)
        self.assertEqual(r.returncode, 0, r.stderr)
        r = self.run_host("measure", index)
        self.assertEqual(r.returncode, 0, r.stderr)
        print("\n" + r.stdout, file=sys.stderr)


if __name__ == "__main__":
    unittest.main()
