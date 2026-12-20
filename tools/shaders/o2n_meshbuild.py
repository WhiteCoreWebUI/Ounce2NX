"""Builds the Switch 1 form of NVN2 mesh shaders (tools/shaders/o2n_mesh.py) from their translation.

usage: o2n_meshbuild.py <uam> <jobs.json> <glsl dir> <out dir> [--indexed-vs] [--direct-out]
                        [--direct-task] [--fast] [--flat-raw] [--skip-hidden=<list>]
                        [--light-step] [--one-probe=<list>] [--maxregs=<list>] [--hoist]

jobs.json: the translator jobs of the mesh and task shaders (o2n_mesh.job and task_job, with
"ctl" and "area": the control section and code area files). <glsl dir>: the translator's
<key>.glsl and <key>.json. Writes into <out dir>: dksh/<key>.dksh (the wrapped compute shader)
and, for a mesh shader, dksh/<vs key>.dksh (its pass-through vertex shader), meta/<key>.json and
meta/<vs key>.json for tools/host/o2n_shpack.py, glsl/ the sources compiled, and failed.txt. The
pack entry of the compute shader is marked as a mesh or task shader's (o2n_shpack.py: "mesh",
"task").

--indexed-vs: a mesh shader of 3 vertices a primitive also gets its indexed pass-through vertex
shader, dksh/<vsi key>.dksh and meta/<vsi key>.json (o2n_mesh.vertex_shader(i, indexed=True)), which
the runtime's gpu_mesh_indexed draws with. Without it the pack is as before. A mesh shader with
per-primitive outputs gets none: its draws stay unindexed (o2n_mesh.py).

--direct-out: the mesh shaders' bodies store their vertices and indices in the buffers themselves
(o2n_mesh.py, direct output). Only the compute shaders change: no other shader, nor the runtime.

--direct-task: the same for the task shaders' payloads (o2n_mesh.py, direct payload).

--fast: the mesh and task compute shaders are compiled for latency (uam --o2n-fast, and
o2n_mesh.pure_flush in their text): the same results sooner. Some take more registers (Ocarina of Time's
most used task shader 72 for 60, so 7 warps a partition for 8), which the shorter code more than pays for.

--flat-raw: their loads through the raw-address table with one rare branch (o2n_mesh.flat_raw), which
lets several be on their way at once. These need a runtime whose table has the chunk index
(include/o2n/gmem.h, o2n_gmem_index; Zelda, EVT172): with an older one their raw loads fault.

--skip-hidden=<list>: the mesh shaders of the list ("<key> own" or "<key> tri" a line, # comments) leave
out the attributes of vertices no pixel of the depth buffer shows, where the runtime's gpu_mesh_hidden
asks for it (o2n_hidden.py, which tells the two forms apart). Needs --direct-out.
--light-step: the shaders of --skip-hidden can also leave those attributes to a second dispatch, with only
the vertices that are seen in it (o2n_hidden.py light_step), where the runtime's gpu_mesh_light asks for it.

--one-probe=<list>: the mesh shaders of the list ("<key> <seed>; <seed>..." a line, # comments) take their
light from one probe of the eight around a leaf (o2n_probe.py); the seeds are expressions of the shader's.

--hoist: the task and mesh shaders whose code, as the translator orders it, keeps more than 96 values
alive at once are compiled a second time with values worked out as soon as their operands are known
(o2n_hoist.py: the same results bit for bit), and that module is kept when it spills fewer bytes a
thread, or as many with fewer registers. Ocarina of Time's ground grass (3fa631a86435d3e8) loads eight
light probes before it sums them: 255 registers and 176 bytes of spills a thread without, 152 and none
with; 128 and 112 bytes instead of 752 under its --maxregs of 128.

--maxregs=<list>: the compute shaders of the list ("<key> <n>" a line) get at most n registers; what does
not fit goes to the GPU's local memory. A partition of the Maxwell GPU holds 512 registers a thread's lane: a
shader of 255 has two warps there, one of 64 eight, and while one waits for memory another can run.

A shader the lists or --hoist cannot build (a refusal of o2n_probe.py or o2n_hidden.py, a failed compile) is
built again without them, as the game wrote it, and then also without --fast; each such shader gets a
FALLBACK line and a line in fallback.txt. Only what no form builds goes to failed.txt and stays out of the
pack. A missing colour shader is worse than a slower one: its draws are left out, and where its depth
pre-pass still draws (the plants' twins write depth and a white colour) the scene shows white shapes that
the bloom makes glow (Ocarina of Time's moss, stones and flowers in a tester's pack, fork issue #11).
"""
import concurrent.futures as cf
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import o2n_hidden as oh  # noqa: E402
import o2n_hoist as ohs  # noqa: E402
import o2n_mesh as om  # noqa: E402
import o2n_probe as op  # noqa: E402


def compile_one(uam, out, name, text, stage, fast=False, regs=0):
    g = os.path.join(out, "glsl", name + ".glsl")
    open(g, "w").write(text)
    r = subprocess.run([uam] + (["--o2n-fast"] if fast else []) +
                       ["-s", stage, "-o", os.path.join(out, "dksh", name + ".dksh"), g],
                       capture_output=True, text=True,
                       env=dict(os.environ, O2N_UAM_MAXREG=str(regs)) if regs else None)
    if r.returncode != 0:
        raise ValueError("uam (%s): %s" % (stage, (r.stdout + r.stderr).strip().replace("\n", " | ")[:400]))


def vs_meta(key):
    """The pack metadata of a pass-through vertex shader: no bindings of the game's."""
    return {"key": key, "stage": "vs", "cbufs": [], "sbufs": [], "textures": [], "images": []}


def build(uam, gdir, out, j, indexed=False, direct=False, direct_task=False, fast=False, flat=False, hidden=None,
          light=False, probe=None, regs=None, hoist=False):
    """One job's shaders, written and compiled; a ValueError or OSError says why not."""
    k = j["key"]
    ctl = open(j["ctl"], "rb").read()
    area = open(j["area"], "rb").read()
    task = j.get("stage") == "ts"
    i, why = (om.task_info if task else om.mesh_info)(ctl, area)
    if why:
        raise ValueError(why)
    src = open(os.path.join(gdir, k + ".glsl")).read()
    meta = json.load(open(os.path.join(gdir, k + ".json")))
    own = om.SB_TPAY if task or i["task"] else om.SB_PARAM
    if any(b.get("binding", 0) >= own for b in meta.get("sbufs", [])):
        raise ValueError("a storage buffer of the game's at binding %d or above" % own)
    if task:
        text = om.wrap_task(src, i, direct_task, fast, flat)
        compile_mesh(uam, out, k, text, fast, (regs or {}).get(k, 0), hoist)
        meta["stage"] = "cs"
        meta["task"] = True
        json.dump(meta, open(os.path.join(out, "meta", k + ".json"), "w"))
        return
    vk = om.vs_key(k)
    text = om.wrap_compute(src, i, direct, fast, flat)
    if probe and k in probe:
        try:
            text, facts = op.one_probe(text, probe[k])
        except op.Refused as e:
            raise ValueError("--one-probe: %s" % e)
        print("%s: %d probe blocks, %d reads left out" % (k, facts["probe blocks"], facts["reads left out"]))
    if hidden and k in hidden:
        pos = [n for n, (a, _c) in enumerate(i["vertex"]) if a is None]
        if len(pos) != 4 or i["threads"] != om.BLOCK or i["verts"] != 3:
            raise ValueError("--skip-hidden: not triangles of whole positions from %d threads" % om.BLOCK)
        text, facts = oh.skip_hidden(text, hidden[k] == "own", tuple(pos), light)
        print("%s: %d of %d loads only for vertices that may be seen" % (
            k, facts["loads skipped"], facts["loads skipped"] + facts["loads before"]))
    compile_mesh(uam, out, k, text, fast, (regs or {}).get(k, 0), hoist)
    compile_one(uam, out, vk, om.vertex_shader(i), "vert")
    if indexed and i["verts"] == 3 and not i["primitive"]:
        ik = om.vsi_key(k)
        compile_one(uam, out, ik, om.vertex_shader(i, indexed=True), "vert")
        json.dump(vs_meta(ik), open(os.path.join(out, "meta", ik + ".json"), "w"))
    meta["stage"] = "cs"  # its storage buffer table is compute's (the translator's c0_ssbo)
    meta["mesh"] = True
    meta["mesh_words"] = om.words_of(i)
    json.dump(meta, open(os.path.join(out, "meta", k + ".json"), "w"))
    json.dump(vs_meta(vk), open(os.path.join(out, "meta", vk + ".json"), "w"))


def module_regs(path):
    """(local memory bytes a thread, registers) of a compiled module (its first program's header)."""
    d = open(path, "rb").read()
    po = struct.unpack_from("<I", d, 16)[0]
    w = struct.unpack_from("<12I", d, po)
    return w[10] + w[11], w[2]


def compile_mesh(uam, out, k, text, fast, regs, hoist):
    """A task or mesh shader's compute module; with hoist (--hoist, o2n_hoist.py) also with values worked
    out early, kept when it spills less, or as much with fewer registers."""
    compile_one(uam, out, k, text, "comp", fast, regs)
    if not hoist:
        return
    h, facts = ohs.hoist(text)
    if facts["refused"]:
        print("%s: --hoist: %d functions left as they were (o2n_hoist.verify)" % (k, facts["refused"]))
    if h == text:
        return
    with tempfile.TemporaryDirectory() as d:
        for s in ("dksh", "glsl"):
            os.makedirs(os.path.join(d, s))
        compile_one(uam, d, k, h, "comp", fast, regs)
        old = module_regs(os.path.join(out, "dksh", k + ".dksh"))
        new = module_regs(os.path.join(d, "dksh", k + ".dksh"))
        kept = new < old
        print("%s: --hoist: %d values alive at once at most where there were %d: %d registers and %d bytes of "
              "spills a thread where there were %d and %d, %s" % (
                  k, facts["alive"][1], facts["alive"][0], new[1], new[0], old[1], old[0],
                  "kept" if kept else "left out"))
        if kept:
            for s, ext in (("dksh", ".dksh"), ("glsl", ".glsl")):
                shutil.copyfile(os.path.join(d, s, k + ext), os.path.join(out, s, k + ext))


def hidden_list(path):
    """{key: "own" or "tri"} of a --skip-hidden list."""
    res = {}
    with open(path) as f:
        lines = f.readlines()
    for n, l in enumerate(lines, 1):
        w = l.split("#")[0].split()
        if not w:
            continue
        if len(w) != 2 or len(w[0]) != 16 or w[1] not in ("own", "tri"):
            raise SystemExit("%s line %d: a shader key and own or tri" % (path, n))
        res[w[0].lower()] = w[1]
    return res


def key_list(path, value):
    """{key: value(the rest of the line)} of a list of shaders."""
    res = {}
    with open(path) as f:
        lines = f.readlines()
    for n, l in enumerate(lines, 1):
        w = l.split("#")[0].split(None, 1)
        if not w:
            continue
        if len(w) != 2 or len(w[0]) != 16:
            raise SystemExit("%s line %d: a shader key and its value" % (path, n))
        res[w[0].lower()] = value(w[1].strip())
    return res


def main():
    names = ("--indexed-vs", "--direct-out", "--direct-task", "--fast", "--flat-raw", "--light-step", "--hoist")
    args = [a for a in sys.argv[1:] if a not in names and
            not a.startswith(("--skip-hidden=", "--one-probe=", "--maxregs="))]
    hidden, probe, regs = {}, {}, {}
    for a in sys.argv[1:]:
        if a.startswith("--skip-hidden="):
            hidden.update(hidden_list(a.split("=", 1)[1]))
        elif a.startswith("--one-probe="):
            probe.update(key_list(a.split("=", 1)[1], lambda v: [x.strip() for x in v.split(";")]))
        elif a.startswith("--maxregs="):
            regs.update(key_list(a.split("=", 1)[1], int))
    indexed, direct, direct_task, fast, flat, light, hoist = (a in sys.argv[1:] for a in names)
    uam, jobs_path, gdir, out = args[:4]
    for d in ("dksh", "meta", "glsl"):
        os.makedirs(os.path.join(out, d), exist_ok=True)
    jobs = json.load(open(jobs_path))

    def one(j):
        """None when the whole recipe built j, else why it did not (j then built in a plainer form)."""
        tries = [(fast, hidden, light, probe, regs, hoist), (fast, None, False, None, None, False)]
        if fast:
            tries.append((False, None, False, None, None, False))
        why = None
        for f, hd, lt, pb, rg, ho in tries:
            try:
                build(uam, gdir, out, j, indexed, direct, direct_task, f, flat, hd, lt, pb, rg, ho)
                return why
            except (OSError, ValueError) as e:
                why = why or str(e)
        raise ValueError(why)

    ok, failed, plain = 0, [], []
    # uam runs as its own process: one a CPU at a time.
    with cf.ThreadPoolExecutor(os.cpu_count() or 4) as ex:
        futs = [(j["key"], ex.submit(one, j)) for j in jobs]
        for k, f in futs:
            try:
                why = f.result()
                ok += 1
                if why:
                    plain.append("%s\t%s" % (k, why))
            except (OSError, ValueError) as e:
                failed.append("%s\t%s" % (k, e))
    open(os.path.join(out, "failed.txt"), "w").write("".join(f + "\n" for f in failed))
    open(os.path.join(out, "fallback.txt"), "w").write("".join(f + "\n" for f in plain))
    print("mesh and task shaders built: %d ok (%d without the lists, --hoist or --fast), %d failed%s" % (
        ok, len(plain), len(failed), " (with indexed vertex shaders)" if indexed else ""))
    for f in plain[:20]:
        print("FALLBACK", f)
    for f in failed[:20]:
        print("FAIL", f)
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main())
