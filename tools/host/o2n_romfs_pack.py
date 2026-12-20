#!/usr/bin/env python3
"""Packs a dump's RomFS folder for the SD card: an index and the file data in
a few parts (include/o2n/romfs.h, "A packed RomFS"). A RomFS of tens of
thousands of files goes to the card as a few big files, which copies far
faster than the files one by one (over USB each file costs several
requests), and the runtime reads its index at boot instead of walking every
folder on the card. scripts/sdftp.py push-romfs packs on its own when a
RomFS has more files than a RomFS folder on the card can hold, or with
--pack.

  o2n_romfs_pack.py <romfs folder> <out folder>
  o2n_romfs_pack.py --which <index> <offset>

--which names the file at an offset in the pack's data (hex with 0x): a
format 2 pack is served as one run of data, so the runtime's read log gives
offsets in "the packed RomFS's data", not file names.

<out folder> gets the index ("index") and the parts ("0", "1", ...), each
below 4 GiB (FAT32), the files' data one after the other at 16-byte aligned
offsets, a file crossing from one part into the next where it falls. The
index (format 2) ends with the RomFS metadata over that data, built here so
the console builds nothing: the runtime reads it from the index file as the
game asks for it (the idea of a RomFS image built on the PC comes from
kbdfh98uv/Ounce2NX-MKW, MIT, tools/host/o2n_romfs_image.py). Also
.o2n-pack.json, the record of the folder it was made from (each file's path,
size and date): a run over an unchanged folder writes nothing, and one over
a pack of an older index format writes only the index. Every part is
written as <name>.o2n-part and renamed when complete, the index last, so a
pack that stopped part way has no index and is never taken for a whole one.
The pack is a copy of the dump: game data, keep it outside the tree.
Exits 0 when done, 1 on an error, 2 on wrong usage."""

import bisect
import hashlib
import json
import os
import struct
import sys

MAGIC = b"O2NRPAK1"       # O2N_ROMFS_PACK_MAGIC (format 1: no metadata; still read)
MAGIC2 = b"O2NRPAK2"      # O2N_ROMFS_PACK_MAGIC2 (format 2, written)
META_HEADER = 32          # O2N_ROMFS_PACK_META
DIR_FLAG = 1              # O2N_ROMFS_PACK_DIR
MAX_ENTRIES = 1 << 20     # O2N_ROMFS_PACK_MAX_ENTRIES
PART_MAX = 64             # O2N_ROMFS_PART_MAX
PART_SIZE = 0xFFFF0000    # the parts' size (as sdftp.py's parts of big files), the last shorter
PATH_MAX = 0x300          # O2N_ROMFS_PATH_MAX: a path is shorter
ALIGN = 16
INDEX = "index"           # O2N_ROMFS_PACK_INDEX
RECORD = ".o2n-pack.json"
CHUNK = 8 << 20


class Error(Exception):
    pass


def tree(src, skip=()):
    """The files and empty folders of src in the runtime's order: [(path
    relative to src, size, date in ns, is a folder)]; files named in skip
    left out (a folder with nothing else counts as empty)."""
    out = []
    for dirpath, dirs, names in os.walk(src):
        dirs.sort()
        names = [n for n in names if n not in skip]
        rel_dir = os.path.relpath(dirpath, src).replace(os.sep, "/")
        if not dirs and not names and rel_dir != ".":
            st = os.stat(dirpath)
            out.append((rel_dir, 0, st.st_mtime_ns, True))
        for n in sorted(names):
            path = os.path.join(dirpath, n)
            st = os.stat(path)
            rel = os.path.relpath(path, src).replace(os.sep, "/")
            out.append((rel, st.st_size, st.st_mtime_ns, False))
    out.sort(key=lambda e: e[0])
    for rel, _, _, _ in out:
        if len(rel.encode("utf-8")) >= PATH_MAX:
            raise Error("%s: the path is %d bytes, a RomFS path at most %d" %
                        (rel, len(rel.encode("utf-8")), PATH_MAX - 1))
    if len(out) > MAX_ENTRIES:
        raise Error("%d files and folders, a packed RomFS holds at most %d" %
                    (len(out), MAX_ENTRIES))
    return out


def digest(entries):
    h = hashlib.sha256()
    for rel, size, mtime, is_dir in entries:
        h.update(("%s\0%d\0%d\0%d\n" % (rel, size, mtime, is_dir)).encode("utf-8"))
    return h.hexdigest()


def layout(entries):
    """(offset of each entry in the data, the data's size, the parts' sizes)."""
    offs, at = [], 0
    for _, size, _, is_dir in entries:
        if is_dir:
            offs.append(0)
            continue
        at = (at + ALIGN - 1) // ALIGN * ALIGN
        offs.append(at)
        at += size
    total = max(at, ALIGN)  # at least one part, and parts are never empty
    sizes = [min(PART_SIZE, total - k) for k in range(0, total, PART_SIZE)]
    if len(sizes) > PART_MAX:
        raise Error("%d parts of data, the runtime reads at most %d" % (len(sizes), PART_MAX))
    return offs, total, sizes


def romfs_buckets(n):
    """o2n_romfs_buckets: a hash table's bucket count for n entries."""
    if n < 3:
        return 3
    if n < 19:
        return n | 1
    while any(n % p == 0 for p in (2, 3, 5, 7, 11, 13, 17)):
        n += 1
    return n


def romfs_hash(parent, name):
    """o2n_romfs_hash: of an entry's name (bytes) and its parent's entry offset."""
    h = parent ^ 123456789
    for b in name:
        h = ((h >> 5) | (h << 27)) & 0xFFFFFFFF
        h ^= b
    return h


def romfs_meta(entries, offs):
    """The four RomFS tables over the pack's data, as o2n_romfs_build makes
    them from the same entries (src/common/romfs.c), with each file's data at
    its offset in the data: (directory hash, directory table, file hash, file
    table, directory count, file count)."""
    empty = 0xFFFFFFFF
    files, dirs = [], {b""}
    for (rel, size, _, is_dir), off in zip(entries, offs):
        p = rel.encode("utf-8")
        parts = p.split(b"/")
        for k in range(1, len(parts)):
            dirs.add(b"/" + b"/".join(parts[:k]))
        if is_dir:
            dirs.add(b"/" + p)
        else:
            files.append((b"/" + p, size, off))
    dirs = sorted(dirs)
    files.sort()
    for a, b in zip(files, files[1:]):
        if a[0] == b[0]:
            raise Error("%s: twice in the RomFS" % a[0].decode("utf-8", "replace"))
    dir_set = set(dirs)
    for f in files:
        if f[0] in dir_set:
            raise Error("%s: a file and a directory" % f[0].decode("utf-8", "replace"))

    def leaf(p):
        return p.rpartition(b"/")[2]

    def parent(p):
        return p.rpartition(b"/")[0]

    def pad4(n):
        return (n + 3) & ~3

    dir_off, at = {}, 0
    for d in dirs:
        dir_off[d] = at
        at += 0x18 + pad4(len(leaf(d)))
    dir_table = bytearray(at)
    file_off, at = [], 0
    for p, _, _ in files:
        file_off.append(at)
        at += 0x20 + pad4(len(leaf(p)))
    file_table = bytearray(at)
    if len(dir_table) + len(file_table) + 4 * (romfs_buckets(len(dirs)) +
                                               romfs_buckets(len(files))) > 0xFFFFFFFF:
        raise Error("the RomFS metadata is too large")
    # Children in path order: the first child the smallest.
    child, first_file, dsib, fsib = {}, {}, {}, [empty] * len(files)
    for i in range(len(files) - 1, -1, -1):
        par = parent(files[i][0])
        fsib[i] = first_file.get(par, empty)
        first_file[par] = file_off[i]
    for d in reversed(dirs[1:]):
        par = parent(d)
        dsib[d] = child.get(par, empty)
        child[par] = dir_off[d]
    fbk = romfs_buckets(len(files))
    fhash = [empty] * fbk
    for i, (p, size, off) in enumerate(files):
        name = leaf(p)
        par = dir_off[parent(p)]
        b = romfs_hash(par, name) % fbk
        struct.pack_into("<IIQQII", file_table, file_off[i], par, fsib[i], off, size, fhash[b],
                         len(name))
        file_table[file_off[i] + 0x20:file_off[i] + 0x20 + len(name)] = name
        fhash[b] = file_off[i]
    dbk = romfs_buckets(len(dirs))
    dhash = [empty] * dbk
    for d in dirs:
        name = leaf(d)
        par = dir_off[parent(d)] if d else 0
        b = romfs_hash(par, name) % dbk
        struct.pack_into("<6I", dir_table, dir_off[d], par, dsib.get(d, empty),
                         child.get(d, empty), first_file.get(d, empty), dhash[b], len(name))
        dir_table[dir_off[d] + 0x18:dir_off[d] + 0x18 + len(name)] = name
        dhash[b] = dir_off[d]
    return (struct.pack("<%dI" % dbk, *dhash), bytes(dir_table),
            struct.pack("<%dI" % fbk, *fhash), bytes(file_table), len(dirs), len(files))


def index_bytes(entries, offs, total, sizes):
    """The index, format 2: header, entries, then the RomFS metadata."""
    body = bytearray()
    head = len(MAGIC2) + 16 + 8 * len(sizes) + META_HEADER
    for (rel, size, _, is_dir), off in zip(entries, offs):
        body += bytes(-(head + len(body)) % 8)
        p = rel.encode("utf-8")
        body += struct.pack("<QQHH", off, 0 if is_dir else size, DIR_FLAG if is_dir else 0, len(p))
        body += p
    body += bytes(-(head + len(body)) % 16)
    dh, dt, fh, ft, ndirs, nfiles = romfs_meta(entries, offs)
    out = bytearray(MAGIC2 + struct.pack("<IIQ", len(entries), len(sizes), total))
    for s in sizes:
        out += struct.pack("<Q", s)
    out += struct.pack("<QIIIIII", head + len(body), len(dh), len(dt), len(fh), len(ft), ndirs,
                       nfiles)
    out += body
    for t in (dh, dt, fh, ft):
        out += t
    return bytes(out)


def parts_up_to_date(out, entries, sizes):
    """Whether out holds the parts of a pack of this tree (its index aside)."""
    try:
        with open(os.path.join(out, RECORD)) as f:
            rec = json.load(f)
    except (OSError, ValueError):
        return False
    if rec.get("tree") != digest(entries) or rec.get("parts") != sizes:
        return False
    return all(os.path.getsize(os.path.join(out, str(k))) == s if os.path.isfile(
        os.path.join(out, str(k))) else False for k, s in enumerate(sizes))


def index_up_to_date(out, data):
    try:
        with open(os.path.join(out, INDEX), "rb") as f:
            return f.read() == data
    except OSError:
        return False


def write_index(out, data):
    tmp = os.path.join(out, INDEX + ".o2n-part")
    with open(tmp, "wb") as f:
        f.write(data)
    os.replace(tmp, os.path.join(out, INDEX))


def plan(src, skip=()):
    """What a pack of src (without the files named in skip) holds, without
    writing it: (part sizes, index bytes, the parts as PackPart)."""
    if not os.path.isdir(src):
        raise Error("%s is not a folder" % src)
    entries = tree(src, skip)
    offs, total, sizes = layout(entries)
    files = [(os.path.join(src, rel), size, off)
             for (rel, size, _, is_dir), off in zip(entries, offs) if not is_dir and size]
    parts = [PackPart(files, k * PART_SIZE, s) for k, s in enumerate(sizes)]
    return sizes, index_bytes(entries, offs, total, sizes), parts


class PackPart:
    """One part of a pack read straight from the RomFS folder, as build
    would write it: the files at their offsets, zeros between them. For a
    copy that needs no room for the pack (scripts/o2n_card.py reads it as a
    file)."""

    def __init__(self, files, start, size):
        self.files, self.start, self.size = files, start, size
        self.starts = [off for _, _, off in files]

    def __repr__(self):
        return "<pack part at %d, %d bytes>" % (self.start, self.size)

    def open(self):
        return PackPartReader(self)


class PackPartReader:
    def __init__(self, part):
        self.p, self.pos, self.f, self.fi = part, 0, None, -1

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def close(self):
        if self.f:
            self.f.close()
            self.f = None

    def seek(self, pos, whence=0):
        self.pos = pos if whence == 0 else self.pos + pos if whence == 1 else self.p.size + pos
        return self.pos

    def tell(self):
        return self.pos

    def read(self, n=-1):
        left = self.p.size - self.pos
        n = left if n is None or n < 0 else min(n, left)
        out = bytearray()
        while n > 0:
            at = self.p.start + self.pos
            i = bisect.bisect_right(self.p.starts, at) - 1
            path, size, off = self.p.files[i] if i >= 0 else (None, 0, 0)
            if i >= 0 and at < off + size:
                if self.fi != i:
                    self.close()
                    self.f, self.fi = open(path, "rb"), i
                k = min(n, off + size - at)
                self.f.seek(at - off)
                b = self.f.read(k)
                if len(b) != k:
                    raise Error("%s changed while it was sent" % path)
            else:
                nxt = self.p.starts[i + 1] if i + 1 < len(self.p.starts) else self.p.start + self.p.size
                k = min(n, nxt - at)
                b = bytes(k)
            out += b
            self.pos += k
            n -= k
        return bytes(out)


def build(src, out, log=print, skip=()):
    """Packs src (without the files named in skip) into out unless out holds
    a pack of the same tree. Returns (part sizes, written: whether anything
    was written)."""
    if not os.path.isdir(src):
        raise Error("%s is not a folder" % src)
    entries = tree(src, skip)
    offs, total, sizes = layout(entries)
    index = index_bytes(entries, offs, total, sizes)
    if parts_up_to_date(out, entries, sizes):
        if index_up_to_date(out, index):
            return sizes, False
        # An index of an older format beside the same parts: only it changes.
        write_index(out, index)
        log("romfs pack: %s/%s written again (format 2); the parts are unchanged" % (out, INDEX))
        return sizes, True
    os.makedirs(out, exist_ok=True)
    # The index goes first, so no stale index stays beside new parts.
    for n in (INDEX, RECORD):
        try:
            os.unlink(os.path.join(out, n))
        except FileNotFoundError:
            pass
    files = [(os.path.join(src, rel), size, off)
             for (rel, size, _, is_dir), off in zip(entries, offs) if not is_dir]
    log("romfs pack: %d files, %.2f GiB -> %s (%d part%s)" %
        (len(files), total / (1 << 30), out, len(sizes), "" if len(sizes) == 1 else "s"))
    fi = 0           # the next file to copy
    left = 0         # bytes of file fi still to copy
    src_f = None
    pos = 0          # offset in the data
    for k, part_size in enumerate(sizes):
        tmp = os.path.join(out, "%d.o2n-part" % k)
        end = pos + part_size
        with open(tmp, "wb") as dst:
            while pos < end:
                if src_f is None and fi < len(files) and files[fi][2] <= pos:
                    src_f = open(files[fi][0], "rb")
                    left = files[fi][1]
                if src_f is not None:
                    n = min(left, end - pos, CHUNK)
                    buf = src_f.read(n)
                    if len(buf) != n:
                        raise Error("%s changed while it was packed" % files[fi][0])
                    dst.write(buf)
                    pos += n
                    left -= n
                    if left == 0:
                        src_f.close()
                        src_f = None
                        fi += 1
                    continue
                gap = (files[fi][2] if fi < len(files) else total) - pos
                n = min(gap, end - pos)
                dst.write(bytes(n))
                pos += n
        os.replace(tmp, os.path.join(out, str(k)))
        log("romfs pack: part %d done (%d of %d)" % (k, k + 1, len(sizes)))
    for name in os.listdir(out):
        if name.isdigit() and int(name) >= len(sizes):
            os.unlink(os.path.join(out, name))  # a part of an earlier, larger pack
    write_index(out, index)
    with open(os.path.join(out, RECORD), "w") as f:
        json.dump({"source": os.path.abspath(src), "tree": digest(entries), "parts": sizes}, f)
    return sizes, True


def read_index(path, with_meta=False):
    """(part sizes, [(path, offset, size, is a folder)]) of an index, and
    with with_meta its RomFS metadata (the four tables' bytes, the directory
    and file counts; None for format 1); Error for a damaged one. The same
    checks as the runtime's parser."""
    with open(path, "rb") as f:
        d = f.read()
    if len(d) < 0x18 or d[:8] not in (MAGIC, MAGIC2):
        raise Error("%s: not a packed RomFS index" % path)
    v2 = d[:8] == MAGIC2
    count, nparts, total = struct.unpack_from("<IIQ", d, 8)
    head = 0x18 + 8 * nparts + (META_HEADER if v2 else 0)
    if not 0 < nparts <= PART_MAX or len(d) < head or count > MAX_ENTRIES:
        raise Error("%s: bad counts" % path)
    sizes = list(struct.unpack_from("<%dQ" % nparts, d, 0x18))
    if sum(sizes) != total or any(not 0 < s < 1 << 32 for s in sizes):
        raise Error("%s: the part sizes do not add up" % path)
    end, meta = len(d), None
    if v2:
        meta_off, *tables = struct.unpack_from("<Q4I", d, 0x18 + 8 * nparts)
        ndirs, nfiles = struct.unpack_from("<II", d, 0x18 + 8 * nparts + 24)
        if (meta_off % 16 or meta_off < head or meta_off + sum(tables) != len(d) or
                any(t % 4 for t in tables) or not ndirs or nfiles > count or
                tables[0] != 4 * romfs_buckets(ndirs) or tables[2] != 4 * romfs_buckets(nfiles) or
                tables[1] < 0x18 * ndirs or tables[3] < 0x20 * nfiles):
            raise Error("%s: bad RomFS metadata" % path)
        end, at, cut = meta_off, meta_off, []
        for t in tables:
            cut.append(d[at:at + t])
            at += t
        meta = (*cut, ndirs, nfiles)
    at, out = head, []
    for i in range(count):
        at += -at % 8
        if at + 20 > end:
            raise Error("%s: entry %d is cut short" % (path, i))
        off, size, flags, n = struct.unpack_from("<QQHH", d, at)
        if at + 20 + n > end:
            raise Error("%s: entry %d is cut short" % (path, i))
        rel = d[at + 20:at + 20 + n].decode("utf-8")
        is_dir = bool(flags & DIR_FLAG)
        if (flags & ~DIR_FLAG or not rel or len(rel.encode("utf-8")) != n or
                (is_dir and (off or size)) or (not is_dir and off + size > total)):
            raise Error("%s: entry %d is damaged" % (path, i))
        out.append((rel, off, size, is_dir))
        at += 20 + n
    if at > end or end - at > (15 if v2 else 0) or any(d[at:end]):
        raise Error("%s: bytes after the last entry" % path)
    return (sizes, out, meta) if with_meta else (sizes, out)


def which(index, off):
    """The file holding byte off of the pack's data: (path, offset in it,
    size), or None in padding."""
    _, entries = read_index(index)
    files = sorted((o, size, rel) for rel, o, size, is_dir in entries if not is_dir)
    i = bisect.bisect_right([f[0] for f in files], off) - 1
    if i >= 0 and off < files[i][0] + files[i][1]:
        return files[i][2], off - files[i][0], files[i][1]
    return None


def main(argv):
    if len(argv) == 3 and argv[0] == "--which":
        try:
            hit = which(argv[1], int(argv[2], 0))
        except (Error, OSError, ValueError) as e:
            print("o2n_romfs_pack: error: %s" % e, file=sys.stderr)
            return 1
        print("%s +0x%x of 0x%x bytes" % hit if hit else "padding between files")
        return 0
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        sizes, written = build(argv[0], argv[1])
    except (Error, OSError) as e:
        print("o2n_romfs_pack: error: %s" % e, file=sys.stderr)
        return 1
    if not written:
        print("romfs pack: %s is up to date (%d part%s)" %
              (argv[1], len(sizes), "" if len(sizes) == 1 else "s"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
