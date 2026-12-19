"""Rebuilds vertex, pixel, and compute shaders with the mesh shaders' raw helpers
(o2n_mesh.flat_raw after compact_raw) and/or --o2n-fast (+ o2n_mesh.pure_flush), into a fix pack.

usage: o2n_rawflat.py --work DIR --base PACK --out PACK [--keys FILE ...] [--uam PATH]
                      [--fast] [--one-probe] [--maxregs FILE] [--gfx-scratch-max N] [-j N]

--work DIR   an o2n_shbuild.py work dir: the translation, glsl/<key>.glsl(.gz) and <key>.json
--base PACK  the pack the card runs now (its shaders.fix.pack, or shaders.pack when it has none)
--out PACK   the new pack: every entry of --base, with the rebuilt shaders' entries in place of
             theirs (and added when --base has none: the runtime reads a fix pack first). Write
             it outside the source tree; it holds game data. The sources compiled and the modules
             go to <out dir>/rawflat/.
--keys FILE  only these keys (the first word of each line: the game's logs/shaders-loaded.txt);
             may be given more than once. Default: every shader of the work dir
--uam PATH   default external/bin/o2n-uam
--fast       compile with uam --o2n-fast and o2n_mesh.pure_flush (rebuilds VS/PS/CS even without
             raw helpers; falls back to plain uam if --o2n-fast fails on a shader)
--one-probe  vertex shaders with the light grid's eight-probe lookup read the probe of the largest
             weight only (o2n_probe.one_probe with no seeds, fork PR #20); one it refuses is left
--maxregs FILE  '<key> <n>' register caps (e.g. ps-maxregs.txt), passed via O2N_UAM_MAXREG
--gfx-scratch-max N   as o2n_shpack.py's (Ocarina of Time: 0xe000, see there)
-j N         uam processes at once (default: every CPU thread but two)

Without --fast, a shader is rebuilt when it is a vertex, pixel, or compute shader, its translation
has raw helpers (LoadMultiRaw*) and flat_raw takes every one of them. With --fast, every VS/PS/CS
shader is also rebuilt with --o2n-fast + pure_flush (in addition to flat_raw where applicable).
With --one-probe, a vertex shader one_probe takes is rebuilt too. One that does not compile keeps
its entry.
"""
import argparse
import concurrent.futures as cf
import gzip
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "host"))
import o2n_mesh as om  # noqa: E402
import o2n_probe as op  # noqa: E402
import o2n_shpack as sp  # noqa: E402

UAM_STAGE = {"vs": "vert", "ps": "frag", "cs": "comp"}


def flat_text(glsl):
    """(the shader's text with its raw helpers flat, how many), or (None, 0) when it has none or
    flat_raw does not take them all."""
    helpers = sum(1 for l in glsl.split("\n") if om._FR_HEAD.match(l))
    if not helpers:
        return None, 0
    text, n = om.flat_raw(om.compact_raw(glsl))
    return (text, n) if n == helpers else (None, 0)


def transform_glsl(glsl, fast=False):
    """(rebuilt GLSL text or None, raw helper count, pure_flush count).
    Without fast: rebuilds only when flat_raw takes all raw helpers.
    With fast: applies flat_raw where it takes all raw helpers, then pure_flush, and always
    returns text so uam --o2n-fast runs on the shader."""
    ft, n_raw = flat_text(glsl)
    if ft is None and not fast:
        return None, 0, 0
    text = ft if ft is not None else glsl
    n_flush = 0
    if fast:
        text, n_flush = om.pure_flush(text)
    return text, n_raw, n_flush


def probe_text(glsl):
    """(the vertex shader with its eight-probe blocks cut to the probe of the largest weight, how
    many blocks), or (None, 0) when it has none or one_probe refuses it."""
    if glsl.count("LoadMultiRawV4(") < 24:  # one_probe wants eight probes of three rows or more
        return None, 0
    try:
        text, facts = op.one_probe(glsl, None, body="main")
    except op.Refused:
        return None, 0
    return text, facts["probe blocks"]


def read_maxregs(path):
    caps = {}
    if not path:
        return caps
    with open(path) as f:
        for line in f:
            w = line.split("#", 1)[0].split()
            if len(w) == 2 and re.fullmatch(r"[0-9a-f]{16}", w[0]) and w[1].isdigit():
                caps[w[0]] = int(w[1])
    return caps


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
        return key, st, None, "not a vertex, pixel, or compute shader"
    glsl = read_glsl(opts.work, key)
    fast = getattr(opts, "fast", False)
    text, n_raw, n_flush = transform_glsl(glsl, fast=fast) if glsl else (None, 0, 0)
    n_probe = 0
    if glsl and st == "vs" and getattr(opts, "one_probe", False):
        pt, n_probe = probe_text(text if text is not None else glsl)
        text = pt or text
    if text is None:
        return key, st, None, "no raw helpers flat_raw takes"
    src, dst = os.path.join(out, "glsl", key + ".glsl"), os.path.join(out, "dksh", key + ".dksh")
    with open(src, "w") as f:
        f.write(text)
    env = dict(os.environ)
    env.setdefault("UAM_RA_RETRIES", "16")
    cap = getattr(opts, "maxregs_map", {}).get(key, 0)
    if cap:
        env["O2N_UAM_MAXREG"] = str(cap)
    cmd = [opts.uam, "-s", UAM_STAGE[st]] + (["--o2n-fast"] if fast else []) + ["-o", dst, src]
    r = subprocess.run(cmd, capture_output=True, text=True, env=env)
    used_fast = fast
    if r.returncode != 0 and fast:
        r = subprocess.run([opts.uam, "-s", UAM_STAGE[st], "-o", dst, src],
                           capture_output=True, text=True, env=env)
        used_fast = False
    if r.returncode != 0:
        return key, st, None, "uam: " + (r.stdout + r.stderr).strip().replace("\n", " | ")[:300]
    parts = []
    if n_raw:
        parts.append("%d helpers" % n_raw)
    if used_fast:
        parts.append("fast")
    if n_flush:
        parts.append("%d flush" % n_flush)
    if n_probe:
        parts.append("%d probe blocks" % n_probe)
    with open(dst, "rb") as f:
        return key, st, sp.entry(meta, f.read())[0], ", ".join(parts) or "rebuilt"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--work", required=True)
    ap.add_argument("--base", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--keys", action="append")
    ap.add_argument("--uam", default=os.path.join(HERE, "..", "..", "external", "bin", "o2n-uam"))
    ap.add_argument("--fast", action="store_true")
    ap.add_argument("--one-probe", action="store_true")
    ap.add_argument("--maxregs")
    ap.add_argument("--gfx-scratch-max", type=lambda s: int(s, 0))
    ap.add_argument("-j", type=int, default=max(1, (os.cpu_count() or 3) - 2))
    opts = ap.parse_args()
    opts.maxregs_map = read_maxregs(opts.maxregs)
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
