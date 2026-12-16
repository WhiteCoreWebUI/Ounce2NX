"""Rebuilds the vertex and pixel shaders that read memory through raw addresses with the mesh
shaders' raw helpers (o2n_mesh.raw_body: compact_raw, then flat_raw), into a fix pack.

usage: o2n_rawflat.py --work DIR --base PACK --out PACK [--keys FILE ...] [--uam PATH]
                      [--gfx-scratch-max N] [-j N]

--work DIR   an o2n_shbuild.py work dir: the translation, glsl/<key>.glsl(.gz) and <key>.json
--base PACK  the pack the card runs now (its shaders.fix.pack, or shaders.pack when it has none)
--out PACK   the new pack: every entry of --base, with the rebuilt shaders' entries in place of
             theirs (and added when --base has none: the runtime reads a fix pack first). Write
             it outside the source tree; it holds game data. The sources compiled and the modules
             go to <out dir>/rawflat/.
--keys FILE  only these keys (the first word of each line: the game's logs/shaders-loaded.txt);
             may be given more than once. Default: every shader of the work dir
--uam PATH   default external/bin/o2n-uam
--gfx-scratch-max N   as o2n_shpack.py's (Ocarina of Time: 0xe000, see there)
-j N         uam processes at once (default: every CPU thread but two)

A shader is rebuilt when it is a vertex or pixel shader, its translation has raw helpers
(LoadMultiRaw*) and flat_raw takes every one of them. One that does not compile keeps its entry.
In EVT164 the same shaders got compact_raw alone, from a script outside the tree; flat_raw came in
EVT172 for the mesh and task shaders only. Its loads all go out without waiting on the test of the
one before. Needs a runtime whose table has the chunk index (include/o2n/gmem.h, o2n_gmem_index;
Zelda, EVT172): with an older one these shaders' raw loads fault.

Ocarina of Time (EVT203): 119 of the shaders it loads in Kakariko (69 vertex, 50 pixel), 13.0 MB of
entries down to 11.7 MB. Their vertices cost 0.17 to 0.22 us each instead of 0.25 to 0.26: 3.5 to
5 ms of a 60 to 80 ms frame. The shaders' other passes are where they were. Compute shaders with raw
helpers are left out: not tried.
"""
import argparse
import concurrent.futures as cf
import gzip
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "host"))
import o2n_mesh as om  # noqa: E402
import o2n_shpack as sp  # noqa: E402

UAM_STAGE = {"vs": "vert", "ps": "frag"}


def flat_text(glsl):
    """(the shader's text with its raw helpers flat, how many), or (None, 0) when it has none or
    flat_raw does not take them all."""
    helpers = sum(1 for l in glsl.split("\n") if om._FR_HEAD.match(l))
    if not helpers:
        return None, 0
    text, n = om.flat_raw(om.compact_raw(glsl))
    return (text, n) if n == helpers else (None, 0)


def read_glsl(work, key):
    p = os.path.join(work, "glsl", key + ".glsl")
    if os.path.exists(p + ".gz"):
        with gzip.open(p + ".gz", "rt") as f:
            return f.read()
    if os.path.exists(p):
        with open(p) as f:
            return f.read()
    return None


def keys_of(opts):
    if opts.keys:
        return sorted({l.split()[0] for f in opts.keys for l in open(f) if l.split() and not l.startswith("#")})
    return sorted(n[:-5] for n in os.listdir(os.path.join(opts.work, "glsl")) if n.endswith(".json"))


def one(opts, out, key):
    """(key, stage, entry or None, why)."""
    mp = os.path.join(opts.work, "glsl", key + ".json")
    if not os.path.exists(mp):
        return key, None, None, "no translation"
    meta = json.load(open(mp))
    st = meta.get("stage")
    if st not in UAM_STAGE:
        return key, st, None, "not a vertex or pixel shader"
    glsl = read_glsl(opts.work, key)
    text, n = flat_text(glsl) if glsl else (None, 0)
    if text is None:
        return key, st, None, "no raw helpers flat_raw takes"
    src, dst = os.path.join(out, "glsl", key + ".glsl"), os.path.join(out, "dksh", key + ".dksh")
    with open(src, "w") as f:
        f.write(text)
    r = subprocess.run([opts.uam, "-s", UAM_STAGE[st], "-o", dst, src], capture_output=True, text=True)
    if r.returncode != 0:
        return key, st, None, "uam: " + (r.stdout + r.stderr).strip().replace("\n", " | ")[:300]
    with open(dst, "rb") as f:
        return key, st, sp.entry(meta, f.read())[0], "%d helpers" % n


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--work", required=True)
    ap.add_argument("--base", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--keys", action="append")
    ap.add_argument("--uam", default=os.path.join(HERE, "..", "..", "external", "bin", "o2n-uam"))
    ap.add_argument("--gfx-scratch-max", type=lambda s: int(s, 0))
    ap.add_argument("-j", type=int, default=max(1, (os.cpu_count() or 3) - 2))
    opts = ap.parse_args()
    sp.GFX_SCRATCH_MAX = opts.gfx_scratch_max
    base, _ = sp.read_pack(opts.base)
    out = os.path.join(os.path.dirname(os.path.abspath(opts.out)), "rawflat")
    for d in ("glsl", "dksh"):
        os.makedirs(os.path.join(out, d), exist_ok=True)
    with cf.ThreadPoolExecutor(opts.j) as ex:
        res = list(ex.map(lambda k: one(opts, out, k), keys_of(opts)))
    entries, count, before, after = dict(base), {}, 0, 0
    with open(os.path.join(out, "results.tsv"), "w") as f:
        for key, st, e, why in res:
            f.write("%s\t%s\t%s\n" % (key, st, why))
            if e is None:
                if why.startswith("uam"):
                    print("%s (%s) kept: %s" % (key, st, why))
                continue
            count[st] = count.get(st, 0) + 1
            before += len(base.get(key, b""))
            after += len(e)
            entries[key] = e
    keys = sorted(entries, key=lambda k: int(k, 16))
    sp.write_part(opts.out, keys, [entries[k] for k in keys])
    print("rebuilt %s; their entries %.1f MB -> %.1f MB; %s: %d entries" % (
        ", ".join("%d %s" % (n, s) for s, n in sorted(count.items())) or "none",
        before / 1e6, after / 1e6, opts.out, len(keys)))


if __name__ == "__main__":
    main()
