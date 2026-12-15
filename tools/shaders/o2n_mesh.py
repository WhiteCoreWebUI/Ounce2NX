"""NVN2 mesh shaders on the Switch 1: a compute shader and a pass-through vertex shader.

The Switch 1's Maxwell has no mesh shaders. A mesh shader (NVN2 control section +0x56 = 7) is
translated as a compute shader with its stage memory in shared memory (the translator's
QueryAmpereStageMemory, as nxnative's dmsh_meshstage.py lays it out), and wrapped here: after
its body, the workgroup copies its vertices to a vertex buffer and its primitives' indices to an
index buffer. The runtime (src/runtime/nvn_dk.c, mesh draws) dispatches it, then draws the
indices with the pass-through vertex shader written here, which reads each index and then that
vertex's attributes, with the game's pixel shader.

Layout and control section fields are those of nxnative's dm/gfx/tools/dmsh_meshstage.py
(MIT, Copyright (c) 2026 seedds; see LICENSE-nxnative.txt here):
  control +0x56 stage (6 task, 7 mesh), +0x58 u16 threads, +0x5a u16 payload bytes, +0x5c u16
  non-skew (0xb8) ISBE bytes, +0x5e has a task, +0x5f vertices per primitive (0: 3), +0x60 u16
  most vertices, +0x62 u16 most primitives, +0x64 u32 the per-primitive SPH's offset in the code
  area when +0x68 bit 7.
  stage memory (all zero at the start): word 0 the workgroup's number; 0x10 the input (a task's
  payload); then the attributes, in blocks of 32 vertices (a component 0x80 bytes, a word per
  vertex), then blocks of 32 primitives; the primitive count in the top byte of the word at
  prim, index bytes from prim + 4.

Per-primitive outputs (generic attributes only; Ocarina of Time has four such shaders) reach the
pixel shader with no change to the runtime: a vertex in the vertex buffer gets spare words after
its own (prim_spare, counted in words_of, so in the pack's mesh_words), and primitive p's word c is
word p * words + c of those spare words, taken vertex after vertex (prim_word). Their draws are
never indexed: the vertex shader takes the primitive from gl_VertexID / verts, so each of its
vertices carries the primitive's values, whatever vertices it shares with others and whichever of
them provokes a flat attribute. No vsi_key entry is built for them, which leaves their draws
unindexed with gpu_mesh_indexed on.

Shaders with per-primitive system values (layer, viewport) or shared memory of their own are not
taken (mesh_info says why).

The runtime's side, mirrored in src/runtime/nvn_dk.c (MESH_*):
  compute bindings: storage buffer MESH_SB_PARAM {first workgroup, groups, index base}, then
  MESH_SB_VTX the vertex words, MESH_SB_IDX the index words; the dispatch's workgroup g writes
  vertex (g * max_v + v) at (g * max_v + v) * words, and its max_p * verts indices at
  g * max_p * verts, each g * max_v + the vertex's number (0xffffffff for a primitive the
  workgroup did not output: the vertex shader puts it outside the clip volume).
  vertex shader: the same two buffers at the same bindings; vertex i reads index i.

Task shaders (+0x56 = 6; NVN2 BNSH programs hold them at stage pointer 7, the mesh shader at 8)
run first, as compute shaders of their own (wrap_task). A task's output area is its payload
(+0x5a bytes, the mesh shader's +0x5a too): a 16-byte header whose word at +4 is the number of
mesh workgroups it launches, then the data the mesh shader reads (it reads the same bytes as its
input, at INPUT; the header's word at +0 is its own number among the task's mesh workgroups). Each task workgroup t copies its payload to SB_PARAM's neighbour MESH_SB_VTX
(payload words a task apart: parameter 15), reserves its mesh workgroups with an atomic add to
parameter 12 and writes {t, k} for each, k its number among them, to MESH_SB_IDX. A mesh shader
with a task (+0x5e) reads them back (bindings SB_TPAY, SB_TMAP): its workgroup's {t, k}, then
t's payload into its input, k as its workgroup number. Task parameters: 0 first task workgroup,
2 most tasks, 3 the tasks of the draw (past the first), 12 mesh workgroups reserved (from 0),
13 zero, 14 most mesh workgroups, 15 payload words a task; words 12 and 13 are the mesh dispatch's
{count, first} (src/runtime/shaders/meshfix_csh.glsl). Mesh parameters, besides those above:
13 payload words a task, 14 tasks.

gpu_mesh_task_args (src/runtime/nvn_dk.c): with task parameter 1 set, the task wrapper also counts
its finished workgroups in task parameter 7 (from 0) against task parameter 4 (the workgroups
dispatched), and the last one writes what meshfix_csh.glsl would into the mesh parameter block,
bound at SB_TARGS: the runtime then runs no meshfix between the task and mesh dispatches.

A dispatch of no mesh workgroups runs one (meshfix_csh.glsl; the draw takes none of its outputs):
in a task-fed mesh shader that one only writes its primitives' indices as unused ones. Up to EVT163
it ran the whole body on task 0's payload: 58 to 440 us for each draw the game's condition rejected
(gpu_mesh_cond), 16 to 25 of them a frame.

gpu_mesh_thin (EVT192): mesh parameter 7's bits 8-15 hold t, 256 / n for a shader listed with n
(0: every workgroup). A mesh workgroup runs its body when the low byte of THIN_KEEP's hash of what
it is, (its task, its number among the task's mesh workgroups) for a task-fed shader and its number
in the draw for the others, is below t; the others write unused primitives only, as a workgroup no
task launched does. The hash takes shifts and xors only, no multiply or division. A shader and its depth
twin, given the same n, launch the same workgroups and so keep the same ones.

gpu_mesh_indexed: with mesh parameter 7 bit 0 set, a mesh shader of 3 vertices a primitive writes
an unused primitive's indices as its workgroup's vertex 0 (a triangle of no area) instead of
0xffffffff, so the index words can be drawn as an index buffer with vertex_shader(i, indexed=True)
(o2n_meshbuild.py --indexed-vs; pack key vsi_key).

Direct output (wrap_compute(direct=True), o2n_meshbuild.py --direct-out): the body's stores of vertex
components and index bytes go straight to the vertex and index buffers, at the places the copies at
the end of the older wrapper give them, instead of through shared memory. Same buffers, same layout,
same pass-through vertex shaders: the runtime does not know the difference. What goes: zeroing and
reading back the whole stage memory, a compare-and-swap loop for each index byte (12 a thread in the
game's meshlet shaders), and 1 to 17 KiB of shared memory a workgroup, which leaves only the task's
payload there. What the zeroed stage memory gave what a body leaves out stays: an index byte is
vertex 0's, a vertex's position zero (its other words are then whatever the buffer held, where they
were zero). The unused primitives are written last, as before. With so little shared memory left, a
payload read by a workgroup number past the payload (a task's count gone wrong) would leave it,
which the GPU stops on, where the older wrapper's had room for it: such reads are kept inside, and
take a zeroed word. The same bodies get their 64-bit
shifts without branches (short_shifts). All 496 of Ocarina of Time's mesh shaders write their stage
memory in the two forms direct_out takes; another shader keeps the older wrapper.
The order of the stores to one address (cleared, then the body's, then an unused primitive's) is the
program's: a workgroup of 32 threads is one warp, and a barrier stands between the steps.

Direct payload (wrap_task(direct=True), o2n_meshbuild.py --direct-task): the same for a task shader of
at most 32 threads. Its payload's words are zeroed in the payload buffer, 16 bytes a store, and the
body's stores go there; shared memory keeps two words, the mesh workgroups the task launches and where
they begin. No barrier stands between the zeroing and the body's stores (one warp issues its stores in
the program's order), and a task that launches nothing also writes its payload, which no one reads. With
gpu_mesh_task_args one atomic does what three did one after the other: task parameter 7 then holds the
finished workgroups in its low TASK_DONE_BITS and the mesh workgroups reserved above them, so the
workgroup that finds itself the last knows the sum; parameter 12 gets the sum too. The buffers hold
what the older wrapper gives: the runtime does not know the difference.

pure_flush (fast=True, o2n_meshbuild.py --fast): the translator's denormal flushes written as mix(), for
uam --o2n-fast.
"""
import re
import struct

BLOCK = 32
INPUT = 0x10
C0_SSBO = {"ts": 0x670, "ms": 0x770}
STAGE_BANK = {"ts": 26, "ms": 26}  # c[25 + 1]: NVN2's second graphics stage (hull or mesh)
# Storage buffer bindings of the wrapper's own buffers (the translator numbers the game's from 0).
SB_PARAM, SB_VTX, SB_IDX = 13, 14, 15
# gpu_mesh_thin (module docstring): after the parameter block's declaration.
THIN_KEEP = """
// gpu_mesh_thin (tools/shaders/o2n_mesh.py): whether this workgroup runs its body.
bool o2n_thin_keep(uint a, uint b)
{
    uint t = (o2n_mp[7] >> 8) & 0xffu;
    uint h = a ^ (b << 16) ^ (b >> 16) ^ 0x9e3779b9u;
    h ^= h << 13;
    h ^= h >> 17;
    h ^= h << 5;
    h += 0x7f4a7c15u;
    h ^= h << 13;
    h ^= h >> 17;
    h ^= h << 5;
    return t == 0u || (h & 0xffu) < t;
}
"""
SB_TPAY, SB_TMAP = 11, 12  # a task-fed mesh shader's: the tasks' payloads, each workgroup's {task, number}
SB_TARGS = 12  # a task shader's: the mesh parameter block, for gpu_mesh_task_args
TASK_COUNT_AT = 4  # the payload header word that holds the mesh workgroups a task launches
TASK_MAX_LAUNCH = 1024  # more from one task are taken as this many
# Bits of task parameter 7 that count the finished workgroups in wrap_task_direct: for at most 1024 of them
# (the runtime's MESH_TASK_MAX is 256), whose launches (TASK_MAX_LAUNCH each) fit the other 21.
TASK_DONE_BITS = 11
SPH = 0x80


def stage_of(ctl):
    return {6: "ts", 7: "ms"}.get(ctl[0x56]) if len(ctl) > 0x56 else None


def sph_outputs(sph):
    """The components an SPH's OMAP enables, in the attribute area's order: ('psiz', 0) for the
    point size (byte 0x35 bit 3), (None, c) for the position's (byte 0x35 bits 4..7), then
    (n, c) for generic attribute n's (bytes 0x36 on, a nibble an attribute)."""
    out = ([("psiz", 0)] if sph[0x35] >> 3 & 1 else []) + [(None, c) for c in range(4) if sph[0x35] >> (4 + c) & 1]
    for n in range(32):
        out += [(n, c) for c in range(4) if sph[0x36 + n // 2] >> (4 * (n % 2) + c) & 1]
    return out


def prim_spare(i):
    """The spare words a vertex carries for the workgroup's per-primitive outputs (module docstring)."""
    n = len(i["primitive"]) * i["max_p"]
    return (n + i["max_v"] - 1) // i["max_v"] if n else 0


def prim_word(i, g, k):
    """GLSL: where word k of workgroup g's per-primitive outputs is in the vertex buffer."""
    s = prim_spare(i)
    return "(%s * %du + (%s) / %du) * %du + %du + (%s) %% %du" % (
        g, i["max_v"], k, s, words_of(i), len(i["vertex"]), k, s)


def blocks_of(n):
    return (max(n, 1) + BLOCK - 1) // BLOCK


def sph_lmem(sph):
    """Local memory per thread in bytes from an SPH (words 1 and 2, 24 bits each). The translator
    takes a compute shader's from the job ("lmem"), not from the SPH, and gives 16 bytes without it:
    13 of Ocarina of Time's mesh shaders use 64 to 9264."""
    w1, w2 = struct.unpack_from("<II", sph, 4)
    return (w1 & 0xffffff) | (w2 & 0xffffff) << 24


def own_shared(code):
    """Whether the instructions use shared memory of their own (LDS, STS, ATOMS)."""
    return any(struct.unpack_from("<H", code, o)[0] & 0xfff in (0x984, 0x388, 0x988, 0x38c, 0x98c, 0xf8c)
               for o in range(SPH, len(code) - 15, 16))


def mesh_info(ctl, area):
    """The mesh shader's facts, or (None, why) when it is not taken."""
    if stage_of(ctl) != "ms":
        return None, "not a mesh shader"
    threads, payload, isbe = struct.unpack_from("<3H", ctl, 0x58)
    max_v, max_p = struct.unpack_from("<2H", ctl, 0x60)
    verts = ctl[0x5f] or 3
    ilen = struct.unpack_from("<I", ctl, 0x38)[0]
    at = struct.unpack_from("<I", ctl, 0x64)[0] if ctl[0x68] & 0x80 else 0
    i = {"threads": threads, "payload": payload, "isbe": isbe, "task": bool(ctl[0x5e]), "verts": verts,
         "max_v": max_v, "max_p": max_p, "vertex": sph_outputs(area[:SPH]),
         "primitive": sph_outputs(area[at:at + SPH]) if at else [],
         "primitive_system": (area[at + 0x34] | (area[at + 0x35] & 0xf) << 8) if at else 0,
         "ilen": ilen, "lmem": sph_lmem(area[:SPH])}
    if i["task"] and i["payload"] < 16:
        return i, "a task's payload of %d bytes" % i["payload"]
    if i["primitive_system"] or any(not isinstance(n, int) for n, _ in i["primitive"]):
        return i, "it has per-primitive system values"
    if i["primitive"]:
        if isbe:
            return i, "it has per-primitive outputs and %d bytes of records" % isbe
        both = set(n for n, _ in i["primitive"]) & set(n for n, _ in i["vertex"])
        if both:
            return i, "attribute %d is both a vertex's and a primitive's" % min(both)
    if verts not in (1, 2, 3):
        return i, "%d vertices a primitive" % verts
    if threads == 0 or threads > 1024:
        return i, "%d threads" % threads
    if own_shared(area[:ilen]):
        return i, "it uses shared memory of its own"
    if not any(n is None for n, _ in i["vertex"]):
        return i, "its SPH enables no position"
    return i, None


def task_info(ctl, area):
    """A task shader's facts, or (None, why) when it is not taken. Its stage memory: the workgroup's
    number at 0, no input, then its output area from INPUT: the payload (+0x5a bytes, its header's
    word at +4 the mesh workgroups it launches), then 16 bytes for the 0x88 store (a mesh shader's
    primitive count; none seen in a task) and the wrapper's own word."""
    if stage_of(ctl) != "ts":
        return None, "not a task shader"
    threads, payload = struct.unpack_from("<2H", ctl, 0x58)
    ilen = struct.unpack_from("<I", ctl, 0x38)[0]
    i = {"threads": threads, "payload": payload, "ilen": ilen, "lmem": sph_lmem(area[:SPH])}
    if threads == 0 or threads > 1024:
        return i, "%d threads" % threads
    if payload < 16 or payload & 3:
        return i, "a payload of %d bytes" % payload
    if own_shared(area[:ilen]):
        return i, "it uses shared memory of its own"
    return i, None


def task_memory(i):
    """([workgroup, input, outputs, count word], shared memory bytes) of a task shader."""
    out = INPUT
    count = out + (i["payload"] + 15 & ~15)
    return [0, INPUT, out, count], count + 16


def wrap_task(glsl, i, direct=False, fast=False, flat=False):
    """The translated task shader with the wrapper's main (module docstring): its workgroup's number
    set, the body, then its payload and launched mesh workgroups written out. direct: the body stores
    its payload itself, when it has the form for it. fast: pure_flush. flat: flat_raw."""
    lay, size = task_memory(i)
    m = _SHARED.search(glsl)
    if not m:
        raise ValueError("no shared_memory array in the translated body")
    words = int(m[1])
    if words * 4 < size:
        raise ValueError("shared_memory holds %d words, the stage memory needs %d bytes" % (words, size))
    if len(_MAIN.findall(glsl)) != 1:
        raise ValueError("not one main() in the translated body")
    body = bound_loops(raw_body(_MAIN.sub("void o2n_task_body()", glsl), flat))
    if fast:
        body = pure_flush(body)[0]
    if direct:
        changed, _why = task_direct(short_shifts(body)[0], i)
        if changed is not None:
            return wrap_task_direct(changed, i)
    threads, pw = i["threads"], i["payload"] // 4
    out, base_at = lay[2] >> 2, (lay[3] >> 2) + 2
    return body + f"""
// Ounce2NX task wrapper (tools/shaders/o2n_mesh.py): a payload of {pw} words.
layout (binding = {SB_PARAM}, std430) buffer _o2n_tp {{ uint o2n_tp[]; }};
layout (binding = {SB_VTX}, std430) writeonly buffer _o2n_tpay {{ uint o2n_tpay[]; }};
layout (binding = {SB_IDX}, std430) writeonly buffer _o2n_tmap {{ uint o2n_tmap[]; }};
layout (binding = {SB_TARGS}, std430) buffer _o2n_ta {{ uint o2n_ta[]; }};

void main()
{{
    uint lid = gl_LocalInvocationID.x;
    uint t = gl_WorkGroupID.x;
    // A dispatch of no tasks runs one workgroup (meshfix_csh.glsl): it launches nothing.
    bool live = t < min(o2n_tp[3], o2n_tp[2]);
    for (uint i = lid; i < {words}u; i += {threads}u)
    {{
        shared_memory[i] = 0u;
    }}
    memoryBarrierShared();
    barrier();
    if (lid == 0u)
    {{
        shared_memory[0] = o2n_tp[0] + t;
    }}
    memoryBarrierShared();
    barrier();
    if (live)
    {{
        o2n_task_body();
    }}
    memoryBarrierShared();
    barrier();
    uint n = live ? min(shared_memory[{out + TASK_COUNT_AT // 4}], {TASK_MAX_LAUNCH}u) : 0u;
    if (lid == 0u)
    {{
        shared_memory[{base_at}] = n != 0u ? atomicAdd(o2n_tp[12], n) : 0u;
    }}
    memoryBarrierShared();
    barrier();
    if (n != 0u)
    {{
        uint base = shared_memory[{base_at}];
        uint stride = o2n_tp[15];
        for (uint w = lid; w < {pw}u; w += {threads}u)
        {{
            o2n_tpay[t * stride + w] = shared_memory[{out}u + w];
        }}
        uint cap = o2n_tp[14];
        for (uint k = lid; k < n; k += {threads}u)
        {{
            if (base + k < cap)
            {{
                o2n_tmap[2u * (base + k)] = t;
                o2n_tmap[2u * (base + k) + 1u] = k;
            }}
        }}
    }}
    // gpu_mesh_task_args: the last workgroup to finish writes the mesh dispatch's and draw's
    // arguments (meshfix_csh.glsl's). Its reservation came before its count (the barrier).
    if (o2n_tp[1] != 0u && lid == 0u)
    {{
        memoryBarrierBuffer();
        if (atomicAdd(o2n_tp[7], 1u) + 1u == max(o2n_tp[4], 1u))
        {{
            uint count = atomicAdd(o2n_tp[12], 0u);
            uint m = min(count, o2n_ta[2]);
            o2n_ta[0] = o2n_tp[13];
            o2n_ta[3] = count;
            o2n_ta[4] = max(m, 1u);
            o2n_ta[5] = 1u;
            o2n_ta[6] = 1u;
            o2n_ta[8] = m * o2n_ta[1];
            o2n_ta[9] = 1u;
            o2n_ta[10] = 0u;
            o2n_ta[11] = 0u;
            o2n_ta[12] = 0u;
            memoryBarrierBuffer();
        }}
    }}
}}
"""


# The denormal flush the translator writes around a compare's inputs, (abs(X) < 1.17549435E-38 ? 0.0 : X),
# as a select the compiler (uam --o2n-fast) sees through: it becomes the compare's own flush bit, where
# the conditional expression becomes a branch. Same value for every X, NaN included.
_PF_HEAD = "(abs("
_PF_TAIL = " < 1.17549435E-38 ? 0.0 : "


def pure_flush(glsl):
    """(the text with its denormal flushes written as mix(), how many)."""
    out, at, count = [], 0, 0
    while True:
        s = glsl.find(_PF_HEAD, at)
        if s < 0:
            return "".join(out) + glsl[at:], count
        e, depth = s + len(_PF_HEAD), 1
        while depth and e < len(glsl):
            depth += (glsl[e] == "(") - (glsl[e] == ")")
            e += 1
        x = glsl[s + len(_PF_HEAD):e - 1]
        whole = _PF_HEAD + x + ")" + _PF_TAIL + x + ")"
        if glsl.startswith(whole, s):
            out.append(glsl[at:s] + "mix(%s, 0.0, abs(%s) < 1.17549435E-38)" % (pure_flush(x)[0], pure_flush(x)[0]))
            at = s + len(whole)
            count += 1
        else:
            out.append(glsl[at:s + len(_PF_HEAD)])
            at = s + len(_PF_HEAD)


# A task shader's stores to its output area: the header's count, words at constant places, and one of a
# list at <temporary> + <constant>.
_TD_STORE = re.compile(r"^(\s*)shared_memory\[(.+?)\] = (.*);$")
_TD_AT = re.compile(r"^int\(uint\((.+) \+ (0x[0-9A-Fa-f]+|\d+)\) >> 2\)$")


def task_direct(body, i):
    """(the translated task body with its payload stores going to the payload buffer, None), or
    (None, why not): module docstring, direct payload."""
    lay, _size = task_memory(i)
    out, pw = lay[2] >> 2, i["payload"] // 4
    if i["threads"] > BLOCK:
        return None, "%d threads a workgroup" % i["threads"]
    res = []
    for l in body.split("\n"):
        if "shared_memory[" not in l or l.startswith("shared "):
            res.append(l)
            continue
        m = _TD_STORE.match(l)
        head, at, text = (m[1], m[2], m[3]) if m else ("", "", l)
        text = re.sub(r"\bshared_memory\[0\]", "o2n_group", text)
        if "shared_memory[" in text or "shared_memory[" in at:
            return None, "shared memory read as %s" % l.strip()[:80]
        if not m:
            res.append(text)
            continue
        if _DO_CONST.fullmatch(at):
            w = int(at, 0) - out
            if not 0 <= w < pw:
                return None, "a word stored at %s" % at
            res.append("%s%s(%du, %s);" % (head, "o2n_count" if w == TASK_COUNT_AT // 4 else "o2n_word", w, text))
            continue
        a = _TD_AT.match(at)
        if not a or int(a[2], 0) < (out + 4) * 4:
            return None, "a word stored at %s" % at
        res.append("%so2n_item((uint(%s + %s) >> 2) - %du, %s);" % (head, a[1], a[2], out, text))
    return "\n".join(res), None


def wrap_task_direct(body, i):
    """The wrapper of a body task_direct changed."""
    pw, threads = i["payload"] // 4, i["threads"]
    wide = 4 if pw % 4 == 0 else 1  # words a zeroing store writes: the payloads are pw words apart
    clear = []
    for a in range(0, pw // wide, threads):
        left = pw // wide - a
        clear.append("%so2n_tpay%s[z + lid + %du] = %s;\n" % (
            "if (lid < %du) " % left if left < threads else "", "4" if wide == 4 else "", a,
            "uvec4(0u)" if wide == 4 else "0u"))
    decl = f"""// Ounce2NX direct payload (tools/shaders/o2n_mesh.py): where the body's payload words go.
shared uint o2n_launch;
shared uint o2n_before;
uint o2n_group = 0u, o2n_pb = 0u;
layout (binding = {SB_PARAM}, std430) buffer _o2n_tp {{ uint o2n_tp[]; }};
layout (binding = {SB_VTX}, std430) writeonly buffer _o2n_tpay {{ uint o2n_tpay[]; }};
{f"layout (binding = {SB_VTX}, std430) writeonly buffer _o2n_tpay4 {{ uvec4 o2n_tpay4[]; }};" if wide == 4 else ""}
layout (binding = {SB_IDX}, std430) writeonly buffer _o2n_tmap {{ uvec2 o2n_tmap[]; }};
layout (binding = {SB_TARGS}, std430) buffer _o2n_ta {{ uint o2n_ta[]; }};

{SHORT_SHIFTS.strip()}

void o2n_word(uint w, uint v)
{{
    o2n_tpay[o2n_pb + w] = v;
}}

void o2n_count(uint w, uint v)
{{
    o2n_tpay[o2n_pb + w] = v;
    o2n_launch = v;
}}

void o2n_item(uint w, uint v)
{{
    if (w < {pw}u)
    {{
        o2n_tpay[o2n_pb + w] = v;
    }}
}}"""
    body = _SHARED.sub(lambda m: decl, body)
    step = f"""            for (uint k = lid + {threads}u; k < n; k += {threads}u)
            {{
                if (base + k < p14)
                {{
                    o2n_tmap[base + k] = uvec2(t, k);
                }}
            }}
"""
    return body + f"""
// Ounce2NX task wrapper (tools/shaders/o2n_mesh.py): a payload of {pw} words, direct payload.
void main()
{{
    uint lid = gl_LocalInvocationID.x;
    uint t = gl_WorkGroupID.x;
    // All the parameters in one trip to memory.
    uint p0 = o2n_tp[0], p1 = o2n_tp[1], p2 = o2n_tp[2], p3 = o2n_tp[3], p4 = o2n_tp[4];
    uint p13 = o2n_tp[13], p14 = o2n_tp[14], p15 = o2n_tp[15];
    // A dispatch of no tasks runs one workgroup (meshfix_csh.glsl): it launches nothing.
    bool live = t < min(p3, p2);
    uint n = 0u;
    o2n_launch = 0u;
    if (live)
    {{
        o2n_group = p0 + t;
        o2n_pb = t * p15;
        uint z = o2n_pb{" >> 2" if wide == 4 else ""};
        {"        ".join(clear)}        o2n_task_body();
    }}
    memoryBarrierShared();
    barrier();
    n = live ? min(o2n_launch, {TASK_MAX_LAUNCH}u) : 0u;
    // gpu_mesh_task_args: one atomic both reserves the mesh workgroups (bits {TASK_DONE_BITS} up) and counts
    // the finished workgroup (the bits under), so the one that finds itself the last also knows the
    // sum. Without it, the reservation is word 12's, as meshfix_csh.glsl reads it.
    bool args = p1 != 0u;
    uint room = 0u, each = 0u;
    if (lid == 0u)
    {{
        if (args)
        {{
            room = o2n_ta[2];
            each = o2n_ta[1];
            atomicAdd(o2n_tp[12], n);
        }}
        o2n_before = atomicAdd(o2n_tp[args ? 7u : 12u], args ? (n << {TASK_DONE_BITS}) | 1u : n);
    }}
    memoryBarrierShared();
    barrier();
    uint before = o2n_before, base = args ? before >> {TASK_DONE_BITS} : before;
    if (lid < n)
    {{
        if (base + lid < p14)
        {{
            o2n_tmap[base + lid] = uvec2(t, lid);
        }}
        if (n > {threads}u)
        {{
{step}        }}
    }}
    // The last workgroup to finish writes the mesh dispatch's and draw's arguments (meshfix_csh.glsl's).
    if (args && lid == 0u && (before & {(1 << TASK_DONE_BITS) - 1}u) + 1u == max(p4, 1u))
    {{
        uint count = base + n;
        uint m = min(count, room);
        o2n_ta[0] = p13;
        o2n_ta[3] = count;
        o2n_ta[4] = max(m, 1u);
        o2n_ta[5] = 1u;
        o2n_ta[6] = 1u;
        o2n_ta[8] = m * each;
        o2n_ta[9] = 1u;
        o2n_ta[10] = 0u;
        o2n_ta[11] = 0u;
        o2n_ta[12] = 0u;
        memoryBarrierBuffer();
    }}
}}
"""


def task_job(key, i, code_path, c1_path=None):
    """The translator job for a task shader's compute body."""
    lay, size = task_memory(i)
    j = {"key": key, "stage": "ts", "code": code_path, "local": [i["threads"], 1, 1], "shared": size,
         "lmem": i["lmem"], "stage_memory": lay, "c0_ssbo": C0_SSBO["ts"], "stage_bank": STAGE_BANK["ts"]}
    if c1_path:
        j["c1"] = c1_path
    return j


def memory(i):
    """([workgroup, input, outputs, primitive bytes, AoS start, components, AoS bytes], shared memory bytes)."""
    out = INPUT + (i["payload"] + 15 & ~15)
    nv = len(i["vertex"])
    vb, pb = blocks_of(i["max_v"]), blocks_of(i["max_p"])
    soa = max(vb * nv + pb * len(i["primitive"]), 1) * BLOCK * 4
    prim = out + soa + (i["isbe"] + 3 & ~3)
    size = prim + (4 + i["verts"] * pb * BLOCK + 3 & ~3)
    return [0, INPUT, out, prim, out + soa, nv, i["max_v"] * 4 * nv], size + 15 & ~15


def job(key, i, code_path, c1_path=None):
    """The translator job for the mesh shader's compute body (code_path: the code area's instructions after the SPH)."""
    lay, size = memory(i)
    j = {"key": key, "stage": "ms", "code": code_path, "local": [i["threads"], 1, 1], "shared": size,
         "lmem": i["lmem"], "stage_memory": lay, "c0_ssbo": C0_SSBO["ms"], "stage_bank": STAGE_BANK["ms"]}
    if c1_path:
        j["c1"] = c1_path
    return j


def words_of(i):
    """Words of one vertex in the vertex buffer: the SPH's components, in its order, then the spare
    ones that hold the per-primitive outputs (prim_word)."""
    return len(i["vertex"]) + prim_spare(i)


_MAIN = re.compile(r"^void main\(\)\s*$", re.M)
_SHARED = re.compile(r"^shared uint shared_memory\[(\d+)\];\s*$", re.M)
_LOCAL_SIZE = re.compile(r"^layout \(local_size_x = .*\) in;\s*$", re.M)
_DO_WHILE_END = re.compile(r"^(\s*)while \((.*)\);\s*$", re.M)
# The most loop iterations one invocation of a wrapped body runs, all its loops together. The
# translator writes every loop as do { } while (cond); the task shaders' longest walk a grid of at
# most 4096 cells (a 64 KiB uniform buffer of vec4s), the mesh shaders' are the 8-bit shared store's
# compare-and-swap retries. A loop bound read from memory that holds something else (a wrong
# binding, data not written yet) then ends there instead of running on and stopping the GPU (EVT97:
# the first task-fed mesh draw stopped it, no channel error, the command ring full behind it).
LOOP_MAX = 1 << 16


# The translator's raw global memory helpers (GlobalToStorage.TryGenerateRawStorageOp) end their
# search of the raw table with 13 unrolled steps of 8 statements, 0x1000 down to 1. The GLSL
# compiler inlines a helper at each of its calls: Ocarina of Time's mesh shader 3439aaa0 calls them
# 118 times and compiled to 542 KB (the largest, 267 calls, near 1 MB), against 13 to 30 KB for
# mesh shaders without them. EVT156 timed its mesh dispatches at about 3 ms each, three draws a
# frame. compact_raw_search writes each such search as a loop from the largest power of two at or
# below the table's last entry: the same entry (the last whose start is at or below the address),
# a trip count the compiler cannot know, so the loop is not unrolled again.
_RS_HEAD = re.compile(r"^(\s*)(temp_\d+) = 0 \+ 0x1000;$")
_RS_STEP = re.compile(
    r"^\s*(?P<c>temp_\d+) = (?P<prev>temp_\d+|0) \+ (?P<step>0x[0-9A-Fa-f]+|\d+);\n"
    r"\s*(?P<v>temp_\d+) = uint\((?P=c)\) <= (?P<tl>temp_\d+);\n"
    r"\s*(?P<e>temp_\d+) = \((?P=v) \? (?P=c) : 0\) \* 8;\n"
    r"\s*(?P<d>temp_\d+) = uintBitsToFloat\((?P<buf>\w+)\.data\[(?P=e) \+ 1\]\);\n"
    r"\s*(?P<lt>temp_\d+) = floatBitsToUint\((?P=d)\) < uint\((?P<ah>\w+)\);\n"
    r"\s*(?P<eq>temp_\d+) = floatBitsToInt\((?P=d)\) == (?P=ah);\n"
    r"\s*(?P<le>temp_\d+) = (?P=buf)\.data\[(?P=e) \+ 0\] <= uint\((?P<al>\w+)\);\n"
    r"\s*(?P<r>temp_\d+) = (?P=v) && \((?P=lt) \|\| (?P=eq) && (?P=le)\) \? (?P=c) : (?P=prev);$")
RS_STEPS = 13


def compact_raw_search(glsl):
    """(glsl, searches rewritten, searches seen): each unrolled raw table search (_RS_*) as a loop."""
    lines = glsl.split("\n")
    out, done, seen, i = [], 0, 0, 0
    while i < len(lines):
        h = _RS_HEAD.match(lines[i])
        if not h:
            out.append(lines[i])
            i += 1
            continue
        seen += 1
        prev, tl, buf, ah, al, ok = "0", None, None, None, None, True
        for s in range(RS_STEPS):
            m = _RS_STEP.match("\n".join(lines[i + 8 * s:i + 8 * s + 8]))
            if (not m or m["prev"] != prev or int(m["step"], 0) != 1 << (RS_STEPS - 1 - s) or
                    (tl and (m["tl"], m["buf"], m["ah"], m["al"]) != (tl, buf, ah, al))):
                ok = False
                break
            tl, buf, ah, al, prev = m["tl"], m["buf"], m["ah"], m["al"], m["r"]
        if not ok:
            out.append(lines[i])
            i += 1
            continue
        ind = h[1]
        out += [ind + "{",
                ind + "    // Ounce2NX (o2n_mesh.py compact_raw_search): the raw table search as a loop",
                ind + "    int o2n_rs_i = 0;",
                ind + "    uint o2n_rs_s = %s != 0u ? (1u << uint(findMSB(%s))) : 0u;" % (tl, tl),
                ind + "    for (; o2n_rs_s != 0u; o2n_rs_s >>= 1u)",
                ind + "    {",
                ind + "        int o2n_rs_c = o2n_rs_i + int(o2n_rs_s);",
                ind + "        bool o2n_rs_v = uint(o2n_rs_c) <= %s;" % tl,
                ind + "        int o2n_rs_e = (o2n_rs_v ? o2n_rs_c : 0) * 8;",
                ind + "        uint o2n_rs_h = %s.data[o2n_rs_e + 1];" % buf,
                ind + "        bool o2n_rs_b = o2n_rs_h < uint(%s) || o2n_rs_h == uint(%s) && %s.data[o2n_rs_e + 0] <= uint(%s);"
                % (ah, ah, buf, al),
                ind + "        o2n_rs_i = o2n_rs_v && o2n_rs_b ? o2n_rs_c : o2n_rs_i;",
                ind + "    }",
                ind + "    %s = o2n_rs_i;" % prev,
                ind + "}"]
        done += 1
        i += 8 * RS_STEPS
    return "\n".join(out), done, seen


# The same helpers first check the entry they chose last (gmem_last_N), whose 4 bounds words they
# read back from the table, then read its 2 delta words: two table reads in a row, each a trip to
# memory, before the load itself. cache_raw_entry keeps the chosen entry's 6 words in variables of
# the invocation, filled where the helper stores gmem_last_N, so the common case reads no table
# word. The table does not change during a draw or dispatch (the host binds one), so the words are
# the table's. The count word moves into the branch that searches, the only part that reads it.
_RC_LAST = re.compile(r"^    (temp_\d+) = uintBitsToFloat\((gmem_last_(\d+))\);$")
_RC_GLOBAL = re.compile(r"^uint gmem_last_(\d+) = uint\(0\);$")
_RC_WORDS = ("s0", "s1", "e0", "e1", "d0", "d1")


def _rc_helper(body):
    """The lines of one raw helper (between its braces) with the entry kept in variables, or None."""
    li = [i for i, l in enumerate(body) if _RC_LAST.match(l)]
    if len(li) != 1:
        return None
    a = li[0]
    t_last, n = _RC_LAST.match(body[a])[1], _RC_LAST.match(body[a])[3]
    m = re.match(r"^    (temp_\d+) = floatBitsToInt\(%s\) \* 8;$" % t_last, body[a + 1])
    if not m:
        return None
    t_ent = m[1]
    m = re.search(r"(\w+)\.data\[%s \+ 1\]" % t_ent, body[a + 2])
    if not m:
        return None
    tab = m[1]
    var = {k: "o2n_rl%s_%s" % (n, w) for k, w in enumerate(_RC_WORDS)}
    # the slow branch: the first "if (!((" after the prologue, to its closing brace
    s = next((i for i in range(a, len(body)) if body[i].startswith("    if (!((")), None)
    if s is None or body[s + 1] != "    {":
        return None
    e = next((i for i in range(s + 2, len(body)) if body[i] == "    }"), None)
    if e is None:
        return None
    out = list(body)
    # the prologue's 4 bounds words
    used = 0
    for i in range(a + 2, s + 1):
        for k in range(4):
            x = "%s.data[%s + %d]" % (tab, t_ent, k)
            used += out[i].count(x)
            out[i] = out[i].replace(x, var[k])
    if used != 4 or any(re.search(r"\b%s\b" % t_ent, out[i]) for i in range(a + 2, len(out))):
        return None
    # the store of the chosen entry: refill the variables
    st = [i for i in range(s, e) if re.match(r"^        gmem_last_%s = uint\((temp_\d+)\);$" % n, out[i])]
    if len(st) != 1:
        return None
    t_sel = re.match(r"^        gmem_last_%s = uint\((temp_\d+)\);$" % n, out[st[0]])[1]
    refill = ["        %s = %s.data[%s * 8 + %d];" % (var[k], tab, t_sel, k) for k in range(6)]
    # the later reads of the chosen entry: from the variables
    for i in range(st[0] + 1, len(out)):
        m = re.match(r"^\s*(temp_\d+) = %s \* 8;$" % t_sel, out[i])
        if not m:
            continue
        for j in range(i + 1, len(out)):
            for k in range(6):
                out[j] = out[j].replace("%s.data[%s + %d]" % (tab, m[1], k), var[k])
    if any(re.search(r"%s\.data\[temp_\d+ \+ [45]\]" % tab, l) for l in out):
        return None
    out[st[0] + 1:st[0] + 1] = refill
    # the count word and its two clamps, read only by the hint and the search: into the slow branch
    c = [i for i in range(a) if re.match(r"^    temp_\d+ = uintBitsToFloat\(%s\.data\[0 \+ 7\]\);$" % tab, out[i])]
    if len(c) == 1 and c[0] + 3 == a:
        names = [re.match(r"^    (temp_\d+) = ", out[c[0] + k])[1] for k in range(3)]
        tail = out[e + 7:]  # e moved down by the 6 refill lines; after the slow branch
        if not any(re.search(r"\b%s\b" % t, l) for t in names for l in tail):
            moved = ["    " + l for l in out[c[0]:c[0] + 3]]
            del out[c[0]:c[0] + 3]
            s -= 3
            out[s + 2:s + 2] = moved
    return out, n


def cache_raw_entry(glsl):
    """(glsl, helpers rewritten, helpers seen): each raw helper (LoadMultiRaw*) with its last entry
    kept in variables (_RC_*); the shader unchanged if any helper does not have the expected form."""
    lines = glsl.split("\n")
    out, ns, done, seen, i = [], set(), 0, 0, 0
    while i < len(lines):
        if re.match(r"^int LoadMultiRaw\w*\(int a0, int a1\)$", lines[i]) and i + 1 < len(lines) and lines[i + 1] == "{":
            j = lines.index("}", i + 2)
            seen += 1
            r = _rc_helper(lines[i + 2:j])
            if r is None:
                return glsl, 0, seen
            out += lines[i:i + 2] + r[0] + ["}"]
            ns.add(r[1])
            done += 1
            i = j + 1
            continue
        out.append(lines[i])
        i += 1
    if not done:
        return glsl, 0, seen
    res = []
    for l in out:
        res.append(l)
        m = _RC_GLOBAL.match(l)
        if m and m[1] in ns:
            res.append("uint " + ", ".join("o2n_rl%s_%s = 0u" % (m[1], w) for w in _RC_WORDS) + ";")
            ns.discard(m[1])
    if ns:
        return glsl, 0, seen
    return "\n".join(res), done, seen


def compact_raw(glsl):
    """The translated body with its raw helpers compacted (compact_raw_search, cache_raw_entry)."""
    return cache_raw_entry(compact_raw_search(glsl)[0])[0]


# A raw helper still ends every basic block twice: at the test of the entry it keeps and at the test
# that the address lies in an entry at all, whose two ways meet in the returned value. A Maxwell
# shader waits at such a place for the loads before it, so a shader's raw loads went out one by one,
# each after the data of the one before. flat_raw writes the helper with one rare branch, the search;
# the load itself is always made: an address in no entry gets a delta that leads to 16 zero bytes
# (the empty row 0 of the table, whose words 4 and 5 hold the table's own GPU address), so it reads
# 0 as before. The search starts from the index of the address's 2 MiB chunk (include/o2n/gmem.h,
# o2n_gmem_index: word 7 of row chunk & 0x1fff), which also serves a chunk with several ranges or
# holes: mostly no step, at most the chunk's few. Without an index entry it takes all 13. Rows past
# the last start at the highest address, so a step needs no bound. Needs a runtime with that index.
_FR_HEAD = re.compile(r"^int (LoadMultiRaw(?:V4)?)\(int a0, int a1\)$")
_FR_VARS = re.compile(r"\bo2n_rl(\d+)_d0\b")
_FR_TAB = re.compile(r"\b(\w+)\.data\[temp_\d+ \* 8 \+ 5\];$")
_FR_LOAD = {
    "LoadMultiRaw": re.compile(r"^        return int\(o2nGlobalLoad\(uvec2\(uint\(temp_\d+\), uint\(temp_\d+ \+ \(temp_\d+ \? 1 : 0\)\)\)\)\);$"),
    "LoadMultiRawV4": re.compile(r"^        temp_\d+ = uintBitsToFloat\(o2nGlobalVector4\(uvec2\(uint\(temp_\d+\), uint\(temp_\d+ \+ \(temp_\d+ \? 1 : 0\)\)\), "
                                 r"gmem_vec\[0\], gmem_vec\[1\], gmem_vec\[2\]\)\);$"),
}
_FR_BODY = """    uint o2n_a0 = uint(a0), o2n_a1 = uint(a1);
    if (!((RL_s1 < o2n_a1 || RL_s1 == o2n_a1 && RL_s0 <= o2n_a0) && (o2n_a1 < RL_e1 || o2n_a1 == RL_e1 && o2n_a0 < RL_e0)))
    {
        // Ounce2NX (o2n_mesh.py flat_raw)
        uint o2n_c = o2n_a1 << 11 | o2n_a0 >> 21;
        uint o2n_h = TAB.data[(o2n_c & 0x1FFFu) * 8u + 7u];
        bool o2n_k = o2n_h >> 17 == (o2n_c >> 13) + 1u && o2n_a1 < 0x20000u;
        uint o2n_i = o2n_k ? o2n_h & 0x1FFFu : 0u;
        uint o2n_s = o2n_k ? (1u << (o2n_h >> 13 & 15u)) >> 1 : 4096u;
        for (; o2n_s != 0u; o2n_s >>= 1)
        {
            uint o2n_n = o2n_i + o2n_s;
            uint o2n_t = TAB.data[o2n_n * 8u + 1u];
            uint o2n_u = TAB.data[o2n_n * 8u];
            o2n_i = o2n_t < o2n_a1 || o2n_t == o2n_a1 && o2n_u <= o2n_a0 ? o2n_n : o2n_i;
        }
        RL_s0 = TAB.data[o2n_i * 8u];
        RL_s1 = TAB.data[o2n_i * 8u + 1u];
        RL_e0 = TAB.data[o2n_i * 8u + 2u];
        RL_e1 = TAB.data[o2n_i * 8u + 3u];
        RL_d0 = TAB.data[o2n_i * 8u + 4u];
        RL_d1 = TAB.data[o2n_i * 8u + 5u];
        if (!((RL_s1 < o2n_a1 || RL_s1 == o2n_a1 && RL_s0 <= o2n_a0) && (o2n_a1 < RL_e1 || o2n_a1 == RL_e1 && o2n_a0 < RL_e0)))
        {
            uint o2n_z = TAB.data[4];
            RL_d1 = TAB.data[5] - o2n_a1 - (o2n_z < o2n_a0 ? 1u : 0u);
            RL_d0 = o2n_z - o2n_a0;
            RL_s1 = 0xFFFFFFFFu;
            RL_e0 = 0u;
            RL_e1 = 0u;
        }
    }
    uint o2n_l = o2n_a0 + RL_d0;
    uvec2 o2n_p = uvec2(o2n_l, o2n_a1 + RL_d1 + (o2n_l < o2n_a0 ? 1u : 0u));"""
_FR_RET = {
    "LoadMultiRaw": "    return int(o2nGlobalLoad(o2n_p));",
    "LoadMultiRawV4": "    return int(o2nGlobalVector4(o2n_p, gmem_vec[0], gmem_vec[1], gmem_vec[2]));",
}


def flat_raw(glsl):
    """(a compact_raw body, its raw helpers rewritten with one rare branch, how many); the body
    unchanged and 0 if a helper does not have the expected form."""
    lines = glsl.split("\n")
    out, done, i = [], 0, 0
    while i < len(lines):
        m = _FR_HEAD.match(lines[i])
        if not m or lines[i + 1] != "{":
            if re.match(r"^\w+ \w*MultiRaw\w*\(.*\)$", lines[i]):
                return glsl, 0
            out.append(lines[i])
            i += 1
            continue
        j = lines.index("}", i + 2)
        body = lines[i + 2:j]
        rl = {x for l in body for x in _FR_VARS.findall(l)}
        tab = {x[1] for x in map(_FR_TAB.search, body) if x}
        loads = [l for l in body if "o2nGlobal" in l]
        if len(rl) != 1 or len(tab) != 1 or len(loads) != 1 or not _FR_LOAD[m[1]].match(loads[0]) or body[-1] != "    return 0;":
            return glsl, 0
        out += lines[i:i + 2]
        out += _FR_BODY.replace("RL_", "o2n_rl%s_" % rl.pop()).replace("TAB", tab.pop()).split("\n")
        out += [_FR_RET[m[1]], "}"]
        done += 1
        i = j + 1
    return "\n".join(out), done


def raw_body(glsl, flat):
    """compact_raw, and flat_raw if asked for."""
    glsl = compact_raw(glsl)
    return flat_raw(glsl)[0] if flat else glsl


def bound_loops(glsl):
    """The translated body with every do-while loop bounded by LOOP_MAX iterations in all."""
    if len(_LOCAL_SIZE.findall(glsl)) != 1:
        raise ValueError("not one local_size layout in the translated body")
    glsl = _LOCAL_SIZE.sub(lambda m: m[0].rstrip() + "\n\nuint o2n_iters = 0u;", glsl)
    return _DO_WHILE_END.sub(lambda m: "%swhile ((%s) && ++o2n_iters < %du);" % (m[1], m[2], LOOP_MAX), glsl)


# The translator writes a 64-bit shift (the game's bit field reads: SHF) as nested conditions on the
# amount, which uam compiles to 2 or 3 branches of some 13 clocks a step each; a meshlet shader has 20
# to 120 of them. short_shifts writes the same values without branches:
#   t < 32u ? (int(t) == 0 ? lo : int(lo >> int(t)) | hi << 32 - int(t)) : (uint(u) < 32u ? int(hi >> u) : 0)
#     the low word of hi:lo >> t, with u = t - 32                         -> o2n_shr64(lo, hi, t)
#   t < 32u ? (int(t) == 0 ? C : C << int(t) | int(0u >> 32 - int(t))) : (uint(u) < 32u ? 0 << u : 0)
#     the low word of C << t, C 1 or -1                                   -> o2n_shl(C, t)
#   t < 32u ? int(uint(a) >> int(t)) : 0, and a << t                      -> o2n_shr, o2n_shl
# and, for an amount known to be under 32 (x & 31), the same without the last choice (o2n_*w).
_SS_T = r"temp_\d+"
_SS_A = r"(?:floatBitsToInt\(%s\)|int\(%s\)|%s)" % (_SS_T, _SS_T, _SS_T)
_SS_U = r"(?:floatBitsToUint\(%s\)|uint\(%s\)|%s)" % (_SS_T, _SS_T, _SS_T)
_SS_N = r"(?P<c>(?P<t>%s)|uint\((?P<s>%s)\)) < 32u" % (_SS_T, _SS_T)  # a uint amount, or an int one
_SS_I = r"(?:int\((?P=t)\)|(?P=s))"
_SS_SHR64 = re.compile(
    _SS_N + r" \? \(%s == 0 \? (?P<lo>%s) : int\((?P<ul>%s) >> %s\) \| (?P<hi>%s) << 32 - %s\)"
    r" : \(uint\((?P<u>%s)\) < 32u \? int\((?P<uh>%s) >> (?P=u)\) : 0\)" % (_SS_I, _SS_A, _SS_U, _SS_I, _SS_A, _SS_I, _SS_T, _SS_U))
_SS_SHLC = re.compile(
    _SS_N + r" \? \(%s == 0 \? (?P<k>-?1) : (?P=k) << %s \| int\(0u >> 32 - %s\)\)"
    r" : \(uint\((?P<u>%s)\) < 32u \? 0 << (?P=u) : 0\)" % (_SS_I, _SS_I, _SS_I, _SS_T))
_SS_SHR = re.compile(_SS_N + r" \? int\((?P<a>%s) >> %s\) : 0(?![\w.])" % (_SS_U, _SS_I))
_SS_SHL = re.compile(_SS_N + r" \? (?P<a>%s) << %s : 0(?![\w.])" % (_SS_A, _SS_I))
_SS_MASK = re.compile(r"!\(uint\((%s)\) > 31u\) \? ~\((o2n_shlw?\(-?1, uint\(%s\)\))\) : -1(?![\w.])" % (_SS_T, _SS_T))
_SS_DEF = re.compile(r"^\s*(temp_\d+) = (.*);$", re.M)
SHORT_SHIFTS = """
int o2n_shr64w(int lo, int hi, uint t) { return int(uint(lo) >> t) | (hi << 1) << (t ^ 31u); }
int o2n_shr64(int lo, int hi, uint t)
{
    uint s = t & 31u;
    int high = mix(0, int(uint(hi) >> s), t < 64u);
    return mix(high, int(uint(lo) >> s) | (hi << 1) << (s ^ 31u), t < 32u);
}
int o2n_shlw(int a, uint t) { return a << t; }
int o2n_shl(int a, uint t) { return mix(0, a << (t & 31u), t < 32u); }
int o2n_shrw(int a, uint t) { return int(uint(a) >> t); }
int o2n_shr(int a, uint t) { return mix(0, int(uint(a) >> (t & 31u)), t < 32u); }
"""


def short_shifts(body):
    """(the body with those shifts written shorter, how many): for an amount whose definition is not
    the one above, the text stays."""
    defs = {}
    for m in _SS_DEF.finditer(body):
        defs.setdefault(m[1], []).append(m[2])

    def one(t):
        d = defs.get(t)
        return d[0] if d and len(d) == 1 else ""

    def under32(t, deep=0):
        """Whether t's only definition keeps it under 32."""
        d = one(t)
        m = re.match(r"^min\(uint\((.*)\), (?:32|64)u\)$", d)
        if m:
            d = m[1]
            if _DO_TEMP.match(d):
                return deep < 4 and under32(d, deep + 1)
        return bool(re.match(r"^(?:temp_\d+|int\(uint\(temp_\d+\) >> \d+\)|int\(temp_\d+ >> \d+\)) & 31$", d))

    def high_of(m):
        t = m["t"] or m["s"]
        return one(m["u"]) in ("int(%s) - 32" % t, "%s - 32" % t)

    count = [0]

    def call(m, name, args):
        count[0] += 1
        t = m["t"] or m["s"]
        return "o2n_%s%s(%s, uint(%s))" % (name, "w" if under32(t) else "", args, t)

    uints = set(re.findall(r"^    uint (temp_\d+);$", body, re.M))

    def logical(u):
        """Whether u >> n is the unsigned shift: a bare temporary is one only when declared uint."""
        return not _DO_TEMP.match(u) or u in uints

    def same(a, b):
        """a (an int form) and b (a uint form) are one temporary's bits."""
        return re.search(_SS_T, a)[0] == re.search(_SS_T, b)[0] and logical(b)

    def as_int(u):
        m = re.match(r"^(floatBitsToUint|uint)\((temp_\d+)\)$", u)
        return ("floatBitsToInt(%s)" if m[1] == "floatBitsToUint" else "int(%s)") % m[2] if m else "int(%s)" % u

    body = _SS_SHR64.sub(lambda m: call(m, "shr64", "%s, %s" % (m["lo"], m["hi"]))
                         if high_of(m) and same(m["lo"], m["ul"]) and same(m["hi"], m["uh"]) else m[0], body)
    body = _SS_SHLC.sub(lambda m: call(m, "shl", m["k"]) if high_of(m) else m[0], body)
    body = _SS_SHR.sub(lambda m: call(m, "shr", as_int(m["a"])) if logical(m["a"]) else m[0], body)
    body = _SS_SHL.sub(lambda m: call(m, "shl", m["a"]), body)
    body = _SS_MASK.sub(lambda m: "mix(-1, ~%s, uint(%s) <= 31u)" % (m[2], m[1]), body)
    return body, count[0]


# The translator's stores to a mesh shader's output area: a vertex component's word at
# <vertex base> + <constant>, the base (v >> 5) * <bytes of 32 vertices> + (v & 31) * 4, and an
# index byte or the primitive count's through its 8-bit store helper.
_DO_WORD = re.compile(r"^(\s*)shared_memory\[int\(uint\((.+) \+ (0x[0-9A-Fa-f]+|\d+)\) >> 2\)\] = (.*);$")
_DO_BYTE = re.compile(r"^(\s*)dmsh_shared_store8_\d+\((.*)\);$")
_DO_HELPER = re.compile(r"^void dmsh_shared_store8_\d+\(int a0, int a1\)(?:;\n|\n\{\n.*?^\}\n)", re.M | re.S)
_DO_TEMP = re.compile(r"^temp_\d+$")
_DO_CONST = re.compile(r"(?<![\w.])(0x[0-9A-Fa-f]+|\d+)(?![\w.])")
# the vertex's number in a base: (int(v >> 5)) * S + (124 & int(v) * 4), and with int(uint(v) >> 5), << 2, << n for * S
_DO_BASE = re.compile(
    r"^\((?:\()?int\((?:uint\((?P<a>temp_\d+)\)|(?P<b>temp_\d+)) >> 5\)(?:\) \* (?P<s>0x[0-9A-Fa-f]+|\d+)| << (?P<n>\d+)\))"
    r" \+ \(124 & (?:int\((?P<c>temp_\d+)\)|(?P<d>temp_\d+)) (?:\* 4|<< 2)\)$")


def _first_arg(a):
    """The text of a call's first argument and of the rest."""
    depth = 0
    for n, c in enumerate(a):
        depth += (c in "([") - (c in ")]")
        if c == "," and depth == 0:
            return a[:n], a[n + 1:].strip()
    return a, ""


def _base_vertex(expr, span):
    """The vertex's number (a uint expression) of a base whose definition is expr, or None."""
    m = _DO_BASE.match(expr)
    if not m:
        return None
    v, w = m["a"] or m["b"], m["c"] or m["d"]
    if v != w or (int(m["s"], 0) if m["s"] else 1 << int(m["n"])) != span:
        return None
    return "uint(%s)" % v


def _payload_reads(line, low):
    """(line, why not): its shared memory reads by an index that is not a constant kept at or under
    word low, the zeroed word after the payload."""
    at = 0
    while True:
        s = line.find("shared_memory[", at)
        if s < 0:
            return line, None
        a = e = s + len("shared_memory[")
        depth = 1
        while depth and e < len(line):
            depth += (line[e] == "[") - (line[e] == "]")
            e += 1
        x = line[a:e - 1]
        if depth or line[e:].startswith(" = "):
            return line, "shared memory used as %s" % line.strip()[:80]
        if _DO_CONST.fullmatch(x):
            if int(x, 0) >= low:
                return line, "a word read at %s" % x
            at = e
            continue
        new = "min(uint(%s), %du)" % (x, low)
        line = line[:a] + new + line[e - 1:]
        at = a + len("min(uint(")  # the reads inside its index


def direct_out(body, i):
    """(the translated body with its output stores going to the buffers, the vertex words it never
    stores), or (None, why not): module docstring. body: after the main's name is changed."""
    lay, _size = memory(i)
    out, prim, nw = lay[2], lay[3], words_of(i)
    span = nw * BLOCK * 4
    if i["threads"] != BLOCK:
        return None, "%d threads a workgroup" % i["threads"]
    if i["primitive"] or i["primitive_system"]:
        return None, "per-primitive outputs"  # stored after the vertices, in places not told apart here
    body = _DO_HELPER.sub("", body)
    lines, res, bases, seen = body.split("\n"), [], set(), set()
    for l in lines:
        m = _DO_WORD.match(l)
        if m and int(m[3], 0) >= out:
            k, off = divmod(int(m[3], 0) - out, BLOCK * 4)
            if off or k >= nw:
                return None, "a word stored at %s" % m[3]
            seen.add(k)
            if _DO_TEMP.match(m[2]):
                bases.add(m[2])
                at = "o2n_at_" + m[2][5:]
            else:
                v = _base_vertex(m[2], span)
                if v is None:
                    return None, "a vertex base %s" % m[2]
                at = "o2n_vertex(%s)" % v
            res.append("%so2n_mv[%s + %du] = %s;" % (m[1], at, k, m[4]))
            continue
        m = _DO_BYTE.match(l)
        if m:
            a, v = _first_arg(m[2])
            if _DO_CONST.fullmatch(a):
                if int(a, 0) != prim + 3:
                    return None, "a byte stored at %s" % a
                res.append("%so2n_np = uint(%s) & 0xffu;" % (m[1], v))
                continue
            n = re.match(r"^(.+) \+ (0x[0-9A-Fa-f]+|\d+)$", a)
            if not n or int(n[2], 0) < prim + 4:
                return None, "a byte stored at %s" % a
            res.append("%so2n_index(uint(%s) + %du, uint(%s));" % (m[1], n[1], int(n[2], 0) - prim - 4, v))
            continue
        res.append(l)
    # What is left in shared memory: the workgroup's number and the task's payload, only read.
    for at, l in enumerate(res):
        if "shared_memory[" not in l or l.startswith("shared "):
            continue
        if any(int(c, 0) >= out for x in re.findall(r"\bshared_memory\[(.*)\]", l) for c in _DO_CONST.findall(x)):
            return None, "shared memory used as %s" % l.strip()[:80]
        res[at], why = _payload_reads(l, out >> 2)
        if why:
            return None, why
    # A base's place in the vertex buffer, worked out once, where the base is.
    done, got = [], set()
    for l in res:
        done.append(l)
        m = re.match(r"^(\s+)(temp_\d+) = (.*);$", l)
        if m and m[2] in bases:
            v = _base_vertex(m[3], span)
            if v is None:
                v = "o2n_base(uint(%s))" % m[2]
            done.append("%so2n_at_%s = o2n_vertex(%s);" % (m[1], m[2][5:], v))
            got.add(m[2])
    if got != bases:
        return None, "a vertex base without a definition"
    text = "\n".join(done)
    head = re.compile(r"^void o2n_mesh_body\(\)\s*\{\n", re.M)
    if len(head.findall(text)) != 1:
        return None, "not one body"
    decl = "".join("    uint o2n_at_%s = 0u;\n" % b[5:] for b in sorted(bases))
    return head.sub(lambda m: m[0] + decl, text), sorted(set(range(nw)) - seen)


def wrap_direct(body, i, missing):
    """The wrapper of a body direct_out changed."""
    lay, _size = memory(i)
    nw, max_v, max_p, verts, threads = words_of(i), i["max_v"], i["max_p"], i["verts"], i["threads"]
    low = lay[2] >> 2
    n_idx = max_p * verts
    task = i["task"]
    zero = sorted(set(k for k, (n, _c) in enumerate(i["vertex"]) if n is None) | set(missing))
    decl = f"""shared uint shared_memory[{low + 1}];  // the last word stays 0: _payload_reads
// Ounce2NX direct output (tools/shaders/o2n_mesh.py): where the body's vertices and indices go.
shared uint o2n_np;
uint o2n_vb = 0u, o2n_ib = 0u;
layout (binding = {SB_PARAM}, std430) readonly buffer _o2n_mp {{ uint o2n_mp[]; }};
layout (binding = {SB_VTX}, std430) writeonly buffer _o2n_mv {{ uint o2n_mv[]; }};
layout (binding = {SB_IDX}, std430) writeonly buffer _o2n_mi {{ uint o2n_mi[]; }};
{THIN_KEEP}
{SHORT_SHIFTS.strip()}

uint o2n_vertex(uint v)
{{
    return (o2n_vb + min(v, {max_v - 1}u)) * {nw}u;
}}

uint o2n_base(uint b)
{{
    uint q = {" + ".join("(b >= %du ? 1u : 0u)" % (k * nw * BLOCK * 4) for k in range(1, blocks_of(max_v))) or "0u"};
    return q * {BLOCK}u + ((b - q * {nw * BLOCK * 4}u) >> 2);
}}

void o2n_index(uint n, uint v)
{{
    if (n < {n_idx}u)
    {{
        o2n_mi[o2n_ib + n] = o2n_vb + min(v & 0xffu, {max_v - 1}u);
    }}
}}"""
    body = _SHARED.sub(lambda m: decl, body)
    unused = "%s0xffffffffu" % ("(p7 & 1u) != 0u ? o2n_vb : " if verts == 3 else "")
    clear = f"""        for (uint v = lid; v < {max_v}u; v += {threads}u)
        {{
            uint o = o2n_vertex(v);
""" + "".join("            o2n_mv[o + %du] = 0u;\n" % k for k in zero) + "        }\n"
    if task:
        pw = i["payload"] // 4
        tdecl = (f"layout (binding = {SB_TPAY}, std430) readonly buffer _o2n_tpay {{ uint o2n_tpay[]; }};\n"
                 f"layout (binding = {SB_TMAP}, std430) readonly buffer _o2n_tmap {{ uint o2n_tmap[]; }};\n")
        params = "    uint p0 = o2n_mp[0], p2 = o2n_mp[2], p3 = o2n_mp[3], p7 = o2n_mp[7], stride = o2n_mp[13], p14 = o2n_mp[14];\n"
        live = "gi < min(p3, p2)"
        keep = "tt, kk"
        start = f"""        uint tt = o2n_tmap[2u * gi], kk = o2n_tmap[2u * gi + 1u];
        uint from = min(tt, max(p14, 1u) - 1u) * stride;
        if (lid < {(INPUT >> 2) + 1}u)
        {{
            shared_memory[lid < {INPUT >> 2}u ? lid : {low}u] = lid == 0u ? kk : 0u;
        }}
        for (uint w = lid; w < {low - (INPUT >> 2)}u; w += {threads}u)
        {{
            // The header's word at +0 is the workgroup's number among its task's (wrap_compute).
            uint d = 0u;
            if (w < min({pw}u, stride))
            {{
                d = o2n_tpay[from + w];
            }}
            shared_memory[{INPUT >> 2}u + w] = w == 0u ? kk : d;
        }}
"""
    else:
        tdecl = ""
        params = "    uint p0 = o2n_mp[0], p7 = o2n_mp[7];\n"
        live = "true"
        keep = "gi, 0u"
        start = f"""        for (uint w = lid; w < {low + 1}u; w += {threads}u)
        {{
            shared_memory[w] = w == 0u ? gi : 0u;
        }}
"""
    return body + f"""
// Ounce2NX mesh wrapper (tools/shaders/o2n_mesh.py): {max_v} vertices of {nw} words, {max_p} primitives of {verts}{", fed by a task" if task else ""}, direct output.
{tdecl}
void main()
{{
    uint lid = gl_LocalInvocationID.x;
    uint g = gl_WorkGroupID.x;
{params}    uint gi = p0 + g;
    o2n_vb = g * {max_v}u;
    o2n_ib = g * {n_idx}u;
    // gpu_mesh_indexed (module docstring): an unused triangle as one of no area.
    uint unused = {unused};
    uint np = 0u;
    // A workgroup no task launched (module docstring) writes unused primitives only. The whole
    // workgroup takes the same way, so that its barriers stay matched.
    if ({live})
    {{
{start}        if (lid == 0u)
        {{
            o2n_np = 0u;
        }}
{clear}        for (uint n = lid; n < {n_idx}u; n += {threads}u)
        {{
            o2n_mi[o2n_ib + n] = o2n_vb;
        }}
        memoryBarrierShared();
        barrier();
        if (o2n_thin_keep({keep}))
        {{
            o2n_mesh_body();
        }}
        memoryBarrierShared();
        barrier();
        np = min(o2n_np, {max_p}u) * {verts}u;
    }}
    // From this thread's first index at or past the body's primitives.
    for (uint n = lid + (np > lid ? (np - lid + {threads - 1}u) / {threads}u * {threads}u : 0u); n < {n_idx}u; n += {threads}u)
    {{
        o2n_mi[o2n_ib + n] = unused;
    }}
}}
"""


def wrap_compute(glsl, i, direct=False, fast=False, flat=False):
    """The translated body (a compute shader whose main is the mesh shader's) with the wrapper's main:
    the stage memory zeroed and the workgroup's number set, the body, then the vertices and indices
    copied out (module docstring). direct: the body stores them itself, when it has the form for it.
    fast: pure_flush. flat: flat_raw."""
    lay, size = memory(i)
    m = _SHARED.search(glsl)
    if not m:
        raise ValueError("no shared_memory array in the translated body")
    words = int(m[1])
    if words * 4 < size:
        raise ValueError("shared_memory holds %d words, the stage memory needs %d bytes" % (words, size))
    if len(_MAIN.findall(glsl)) != 1:
        raise ValueError("not one main() in the translated body")
    body = bound_loops(raw_body(_MAIN.sub("void o2n_mesh_body()", glsl), flat))
    if fast:
        body = pure_flush(body)[0]
    if direct:
        changed, missing = direct_out(short_shifts(body)[0], i)
        if changed is not None:
            return wrap_direct(changed, i, missing)
    nw, max_v, max_p, verts, threads = words_of(i), i["max_v"], i["max_p"], i["verts"], i["threads"]
    out, prim, sv, pw = lay[2] >> 2, lay[3], len(i["vertex"]), len(i["primitive"])
    unused = "%s0xffffffffu" % ("(o2n_mp[7] & 1u) != 0u ? g * %du : " % max_v if verts == 3 else "")
    live_start = live_end = ""
    copies = "".join("            o2n_mv[o + %du] = shared_memory[b + %du];\n" % (k, k * BLOCK) for k in range(sv))
    prims = ""
    if pw:
        sets = "".join("        o2n_mv[%s] = shared_memory[b + %du];\n" % (prim_word(i, "g", "k + %du" % c), c * BLOCK)
                       for c in range(pw))
        prims = f"""    // The per-primitive outputs, in the vertices' spare words (module docstring).
    for (uint p = lid; p < np; p += {threads}u)
    {{
        uint b = {out + blocks_of(max_v) * sv * BLOCK}u + (p >> 5) * {pw * BLOCK}u + (p & 31u);
        uint k = p * {pw}u;
{sets}    }}
"""
    keep = "o2n_mp[0] + gl_WorkGroupID.x, 0u"
    if i["task"]:
        keep = "tt, kk"
        # Its task's payload into the input, its number among the task's mesh workgroups as its own.
        tw = i["payload"] // 4
        decl = (f"layout (binding = {SB_TPAY}, std430) readonly buffer _o2n_tpay {{ uint o2n_tpay[]; }};\n"
                f"layout (binding = {SB_TMAP}, std430) readonly buffer _o2n_tmap {{ uint o2n_tmap[]; }};\n")
        # The whole workgroup takes the same way, so that its barriers stay matched.
        live_start = f"""    uint gi = o2n_mp[0] + gl_WorkGroupID.x;
    if (gi >= min(o2n_mp[3], o2n_mp[2]))
    {{
        // No task launched this workgroup (module docstring): unused primitives only.
        uint g = gl_WorkGroupID.x;
        uint unused = {unused};
        for (uint n = lid; n < {max_p * verts}u; n += {threads}u)
        {{
            o2n_mi[g * {max_p * verts}u + n] = unused;
        }}
    }}
    else
    {{
"""
        live_end = "    }\n"
        start = f"""    uint tt = min(o2n_tmap[2u * gi], max(o2n_mp[14], 1u) - 1u);
    uint kk = o2n_tmap[2u * gi + 1u];
    uint stride = o2n_mp[13];
    uint pw = min({tw}u, stride);
    for (uint w = lid; w < pw; w += {threads}u)
    {{
        // The header's word at +0 is the workgroup's number among its task's (a task writes +4,
        // the count, and its data from +0x10; all 360 of Ocarina of Time's task-fed mesh shaders
        // read +0, none their stage memory's word 0).
        shared_memory[{INPUT >> 2}u + w] = w == 0u ? kk : o2n_tpay[tt * stride + w];
    }}
    if (lid == 0u)
    {{
        shared_memory[0] = kk;
    }}
"""
    else:
        decl = ""
        start = """    if (lid == 0u)
    {
        shared_memory[0] = o2n_mp[0] + gl_WorkGroupID.x;
    }
"""
    return body + f"""
// Ounce2NX mesh wrapper (tools/shaders/o2n_mesh.py): {max_v} vertices of {nw} words, {max_p} primitives of {verts}{", fed by a task" if i["task"] else ""}{", with %d words a primitive" % pw if pw else ""}.
layout (binding = {SB_PARAM}, std430) readonly buffer _o2n_mp {{ uint o2n_mp[]; }};
layout (binding = {SB_VTX}, std430) writeonly buffer _o2n_mv {{ uint o2n_mv[]; }};
layout (binding = {SB_IDX}, std430) writeonly buffer _o2n_mi {{ uint o2n_mi[]; }};
{decl}{THIN_KEEP}
void main()
{{
    uint lid = gl_LocalInvocationID.x;
{live_start}    for (uint i = lid; i < {words}u; i += {threads}u)
    {{
        shared_memory[i] = 0u;
    }}
    memoryBarrierShared();
    barrier();
{start}    memoryBarrierShared();
    barrier();
    if (o2n_thin_keep({keep}))
    {{
        o2n_mesh_body();
    }}
    memoryBarrierShared();
    barrier();
    uint g = gl_WorkGroupID.x;
    for (uint v = lid; v < {max_v}u; v += {threads}u)
    {{
        uint o = (g * {max_v}u + v) * {nw}u;
        uint b = {out}u + (v >> 5) * {sv * BLOCK}u + (v & 31u);
{copies}    }}
    uint np = min(shared_memory[{prim >> 2}] >> 24, {max_p}u);
    // gpu_mesh_indexed (module docstring): an unused triangle as one of no area.
    uint unused = {unused};
    for (uint n = lid; n < {max_p * verts}u; n += {threads}u)
    {{
        uint idx = unused;
        if (n < np * {verts}u)
        {{
            uint at = {prim + 4}u + n;
            idx = g * {max_v}u + min((shared_memory[at >> 2] >> ((at & 3u) * 8u)) & 0xffu, {max_v - 1}u);
        }}
        o2n_mi[g * {max_p * verts}u + n] = idx;
    }}
{prims}{live_end}}}
"""


def vertex_shader(i, indexed=False):
    """The pass-through vertex shader: vertex gl_VertexID's index, then that vertex's words. Indexed
    (gpu_mesh_indexed, 3 vertices a primitive only): the draw's index buffer is the index words, so
    vertex gl_VertexID's words directly; the GPU's vertex cache then runs it once a vertex, not once
    an index."""
    if indexed and i["verts"] != 3:
        raise ValueError("an indexed pass-through vertex shader takes 3 vertices a primitive")
    if indexed and i["primitive"]:
        raise ValueError("a primitive with outputs of its own has vertices of its own: no indexed vertex shader")
    nw = words_of(i)
    comps = i["vertex"]
    pos = ["uintBitsToFloat(o2n_mv[b + %du])" % comps.index((None, c)) if (None, c) in comps else ("1.0" if c == 3 else "0.0")
           for c in range(4)]
    prims = i["primitive"]
    attrs = sorted(set(n for n, _ in comps + prims if isinstance(n, int)))
    decl = "".join("layout (location = %d) out vec4 o2n_a%d;\n" % (n, n) for n in attrs)
    sets = ""
    for n in attrs:
        v = ["uintBitsToFloat(o2n_mv[b + %du])" % comps.index((n, c)) if (n, c) in comps else
             "uintBitsToFloat(o2n_mv[%s])" % prim_word(i, "pg", "pk + %du" % prims.index((n, c))) if (n, c) in prims else
             ("1.0" if c == 3 else "0.0") for c in range(4)]
        sets += "    o2n_a%d = vec4(%s);\n" % (n, ", ".join(v))
    psiz = ("    gl_PointSize = uintBitsToFloat(o2n_mv[b + %du]);\n" % comps.index(("psiz", 0))) if ("psiz", 0) in comps else ""
    prim = f"""    // Its primitive, and where the workgroup's words hold that primitive's outputs.
    uint p = uint(gl_VertexID) / {i["verts"]}u;
    uint pg = p / {i["max_p"]}u;
    uint pk = (p % {i["max_p"]}u) * {len(prims)}u;
""" if prims else ""
    if indexed:
        return f"""#version 450 core
// Ounce2NX mesh pass-through vertex shader, indexed (tools/shaders/o2n_mesh.py): {nw} words a vertex.
layout (binding = {SB_VTX}, std430) readonly buffer _o2n_mv {{ uint o2n_mv[]; }};
{decl}
void main()
{{
    uint b = uint(gl_VertexID) * {nw}u;
    gl_Position = vec4({", ".join(pos)});
{psiz}{sets}}}
"""
    return f"""#version 450 core
// Ounce2NX mesh pass-through vertex shader (tools/shaders/o2n_mesh.py): {nw} words a vertex.
layout (binding = {SB_VTX}, std430) readonly buffer _o2n_mv {{ uint o2n_mv[]; }};
layout (binding = {SB_IDX}, std430) readonly buffer _o2n_mi {{ uint o2n_mi[]; }};
{decl}
void main()
{{
    uint i = o2n_mi[gl_VertexID];
    if (i == 0xffffffffu)
    {{
        // a primitive the workgroup did not output: outside the clip volume (a triangle of it has no area)
        gl_Position = vec4(2.0, 2.0, 0.0, 1.0);
        return;
    }}
    uint b = i * {nw}u;
{prim}    gl_Position = vec4({", ".join(pos)});
{psiz}{sets}}}
"""


def vs_key(key):
    """The pack key of a mesh shader's pass-through vertex shader (src/runtime/nvn_dk.c MESH_VS_KEY)."""
    return "%016x" % (int(key, 16) ^ MESH_VS_XOR)


MESH_VS_XOR = 0x6f326e6d65736876  # "o2nmeshv"


def vsi_key(key):
    """The pack key of a mesh shader's indexed pass-through vertex shader (include/o2n/nvn_pack.h
    O2N_PACK_MESH_VSI_XOR)."""
    return "%016x" % (int(key, 16) ^ MESH_VSI_XOR)


MESH_VSI_XOR = 0x6f326e6d65736869  # "o2nmeshi"
