"""Mesh shaders that skip what no pixel shows (o2n_mesh.py skip_hidden, o2n_meshbuild.py --skip-hidden).

A game that draws its depth first tests its colour pass for equal depth: a triangle whose depth is
nowhere in the depth buffer under it draws no pixel. Ocarina of Time's plants work out their light
in the colour pass's mesh shaders, eight probes a leaf and some 70 raw loads a thread, and most
leaves stand behind others: in the Sacred Forest Meadow six such shaders took about 44 ms of an
82 ms GPU frame at 922 MHz (EVT176), for a few thousand pixels.

The body is cut in two. The first part holds what the vertex positions, the indices and the primitive
count need (a backward slice), with everything that looks at other threads (ballots). Then the thread
finds its vertices' box on the screen and reads the depth buffer there (a linear copy the runtime made
at the pass's start). When no texel lies in the box's depth range, or no pixel's centre in the box, the
thread's vertices go to one point outside the clip volume and the rest of the body (the light, the other
attributes) is skipped. Otherwise it runs as before: the same values at the same places.

The box alone took far too many for seen (EVT178: about half of every plant's, 5,600 leaves for 52 pixels in
one shader). Since EVT179 a texel counts only when its depth is also that of the plane through the thread's
first three vertices at its centre (a fourth vertex off that plane widens the test by as much as it is off) and
its centre lies in one of the triangles its vertices can make. Slivers and more than four vertices keep the box.

Two forms. own: each thread outputs whole primitives of its own vertices, which the caller must know
(the translated index stores show it), and tests one box. Otherwise the workgroup's positions and
indices also go to shared memory, the threads test the triangles, and a vertex is hidden when all the
triangles it is in are: that holds for any shader.

Either holds only for draws that test equal depth, write none and have no depth bias, which the
runtime checks at each draw: it sets parameter word HIDDEN_AT only then (src/runtime/nvn_dk.c,
gpu_mesh_hidden). With the word 0 all runs as before.

The light in a step of its own (EVT178). The GPU runs 32 threads together, so one that is seen makes
the 31 others wait for its light: of six shaders only one got cheaper in EVT177. With word LIGHT_AT set
to LIGHT_1 a thread that is seen only notes what the second part needs of the first (its live values, 36
to 53 words) in a buffer, and the workgroup counts them and raises the arguments of a second dispatch of
the same shader. There, with the word at LIGHT_2, each thread takes one note and runs the second part
for it, so that every thread has a seen one. A note that finds no room runs its second part at once.

Parameter words from HIDDEN_AT: 0 HIDDEN_ON; 1, 2 the depth copy's GPU address; 3 its texels a row;
4, 5 width and height; 6 to 11 the viewport transform, {scale, offset} of x, y and z. From LIGHT_AT:
0 the step; 1 the words for the notes; 2 the word they start at. The buffer (binding SB_LIGHT): 0 to 2
the second dispatch's workgroups, 3 the threads seen, 4 the workgroups and 5 the notes it has room for
(both for the log); the notes have 32 threads' side by side: word k of note n is
(n / 32 * words + k) * 32 + n % 32 from their start.
"""
import re

HIDDEN_AT = 16
HIDDEN_ON = 0x4C454146
MAX_SIDE = 16  # a box of more pixels a side is taken as seen
LIGHT_AT = 28
LIGHT_1, LIGHT_2 = 0x4C475431, 0x4C475432
SB_LIGHT = 10

_STORE = re.compile(r"^o2n_mv\[(.+) \+ (\d+)u\] = (.+);$")
_ASSIGN = re.compile(r"^([A-Za-z_]\w*)((?:\[[^\]]*\]|\.\w+)*) = (.+);$")
_DECL = re.compile(r"^(?:precise )?(?:u?int|float|bool|double|[biu]?vec[234]|uint64_t|int64_t) ([A-Za-z_]\w*)((?:\[[^\]]*\])?)(?: = (.+))?;$")
_NAME = re.compile(r"[A-Za-z_]\w*")
_CROSS = re.compile(r"\b(?:ballot|anyInvocation|allInvocation|readInvocation|readFirstInvocation|subgroup)\w*")
_ATOMIC = re.compile(r"\batomic\w+\((\w+)\.data\[")
_BAD = re.compile(r"\b(?:umulExtended|imulExtended|uaddCarry|usubBorrow|frexp|modf|image\w*|barrier|memoryBarrier\w*|discard|while|for|do|switch)\b")


class Refused(ValueError):
    pass


class Leaf:
    def __init__(self, text):
        self.text, self.at = text, 0
        self.defs, self.uses, self.first = set(), set(), False
        self.kind = "set"  # set, store, first (index, count), cross


class If:
    def __init__(self, cond, then, other):
        self.cond, self.then, self.other, self.at = cond, then, other, 0
        self.uses = set()


def parse(lines):
    """The statements of a body (its lines between the braces), one a line as the translator writes."""
    pos = 0

    def whole_if():
        nonlocal pos
        m = re.match(r"^(?:else )?if \((.*)\)$", lines[pos].strip())
        pos += 1
        then, other = braces(), []
        if pos < len(lines) and lines[pos].strip() == "else":
            pos += 1
            other = braces()
        elif pos < len(lines) and lines[pos].strip().startswith("else if ("):
            other = [whole_if()]
        return If(m[1], then, other)

    def block():
        nonlocal pos
        out = []
        while pos < len(lines):
            l = lines[pos].strip()
            if not l or l.startswith("//"):
                pos += 1
                continue
            if l == "}":
                return out
            if re.match(r"^if \((.*)\)$", l):
                out.append(whole_if())
                continue
            if not l.endswith(";"):
                raise Refused("a line it does not know: %s" % l[:80])
            out.append(Leaf(l))
            pos += 1
        return out

    def braces():
        nonlocal pos
        if lines[pos].strip() != "{":
            raise Refused("no brace after an if")
        pos += 1
        out = block()
        if pos >= len(lines):
            raise Refused("an open brace")
        pos += 1
        return out

    out = block()
    if pos != len(lines):
        raise Refused("a brace too many")
    return out


def leaves(block):
    for s in block:
        if isinstance(s, If):
            yield from leaves(s.then)
            yield from leaves(s.other)
        else:
            yield s


def no_returns(block):
    """The block with its returns as else branches."""
    out = []
    for n, s in enumerate(block):
        if isinstance(s, Leaf):
            if s.text == "return;":
                if n + 1 != len(block):
                    raise Refused("code after a return")
                return out, True
            out.append(s)
            continue
        then, r1 = no_returns(s.then)
        other, r2 = no_returns(s.other)
        if not r1 and not r2:
            out.append(If(s.cond, then, other))
            continue
        rest, r3 = no_returns(block[n + 1:])
        if r1 and r2:
            if rest:
                raise Refused("code after returns on both sides")
            out.append(If(s.cond, then, other))
            return out, True
        if r1:
            out.append(If(s.cond, then, other + rest))
        else:
            out.append(If(s.cond, then + rest, other))
        return out, r3
    return out, False


_TYPE = re.compile(r"^((?:precise )?)(\w+) ([A-Za-z_]\w*)((?:\[[^\]]*\])?)(?: = (.+))?;$")
_PACK = {"float": ("floatBitsToUint(%s)", "uintBitsToFloat(%s)"), "int": ("uint(%s)", "int(%s)"),
         "uint": ("%s", "%s"), "bool": ("(%s ? 1u : 0u)", "%s != 0u")}


def light_step(text, body_at, body_end, decls, a, b, names):
    """The shader with its second part in o2n_light(), which main calls for this step's threads: those
    seen that found no room for a note, or the notes' (module docstring). a, b: the two parts' lines."""
    if re.search(r"\bbinding = %d, std430" % SB_LIGHT, text):
        raise Refused("storage buffer %d is the shader's own" % SB_LIGHT)
    word = lambda ls: set(_NAME.findall("\n".join(ls))) & names
    sets = set()
    for l in a:
        m = re.match(r"^\s*([A-Za-z_]\w*)((?:\[[^\]]*\]|\.\w+)*) = ", l)
        if m:
            sets.add(m[1])
    inb, ina = word(b), word(a)
    for x in ("shared_memory", "o2n_np", "o2n_vb", "o2n_ib", "gl_", "o2n_index("):
        if any(x in l for l in b):
            raise Refused("the second part uses %s" % x)
    live, local, light = [], [], []
    for d in decls:
        m = _TYPE.match(d)
        if not m:
            raise Refused("a declaration it does not know: %s" % d)
        if m[3] in inb and m[3] in sets:
            if m[2] not in _PACK or m[4]:
                raise Refused("the second part takes a %s%s" % (m[2], m[4]))
            live.append((m[3], m[2], d))
        else:
            if m[3] in inb:
                light.append("    " + d)
            if m[3] in ina or m[3] not in inb:
                local.append("    " + d)
    if any("o2n_vertex(" in l for l in b):
        live.append(("o2n_vb", "uint", None))  # where its workgroup's vertices are
    head = text[:body_at]
    glob = ["// Ounce2NX (tools/shaders/o2n_hidden.py, light_step): what the second part takes from the first."]
    glob += [d for _, _, d in live if d]
    glob += ["bool o2n_lit = false;",
             "layout (binding = %d, std430) buffer _o2n_lr { uint o2n_lr[]; };" % SB_LIGHT, "shared uint o2n_ln;", ""]
    n = len(live)
    at = "o2n_i / 32u * %du + o2n_mp[%du]" % (32 * n, LIGHT_AT + 2)
    note = ["    uint o2n_r = %s + (o2n_i & 31u);" % at]
    note += ["    o2n_lr[o2n_r + %du] = %s;" % (32 * k, _PACK[t][0] % v) for k, (v, t, _) in enumerate(live)]
    take = ["    uint o2n_r = %s + (o2n_i & 31u);" % at]
    take += ["    %s = %s;" % (v, _PACK[t][1] % ("o2n_lr[o2n_r + %du]" % (32 * k))) for k, (v, t, _) in enumerate(live)]
    fns = ["void o2n_note(uint o2n_i)", "{"] + note + ["}", "", "void o2n_take(uint o2n_i)", "{"] + take + ["}", "",
           "void o2n_light()", "{"] + light + b + ["}", "", "void o2n_mesh_body()", "{"] + local + a + ["}", ""]
    tail = text[body_end:]
    m = re.match(r"(.*?\nvoid main\(\)\n\{\n)(.*)(\n\}\n?)$", tail, re.S)
    if not m or re.search(r"\breturn\b", m[2]):
        raise Refused("a main it does not know")
    words = {"on1": LIGHT_1, "on2": LIGHT_2, "at": LIGHT_AT, "size": LIGHT_AT + 1, "n": 32 * n}
    main = ["    uint o2n_step = o2n_mp[%(at)du];" % words, "    if (o2n_step == 0x%(on2)Xu)" % words, "    {",
            "        uint o2n_i = gl_WorkGroupID.x * 32u + gl_LocalInvocationID.x;",
            "        uint o2n_room = o2n_mp[%(size)du] / %(n)du * 32u;" % words,
            "        o2n_lit = o2n_i < min(o2n_lr[3], o2n_room);",
            "        if (o2n_lit)", "        {", "            o2n_take(o2n_i);", "        }", "    }", "    else", "    {",
            m[2],
            "    if (o2n_step == 0x%(on1)Xu)" % words, "    {",
            "        uint o2n_m = unpackUint2x32(ballotARB(o2n_lit)).x;",
            "        uint o2n_c = uint(bitCount(o2n_m));",
            "        uint o2n_room = o2n_mp[%(size)du] / %(n)du * 32u;" % words,
            "        if (gl_LocalInvocationID.x == 0u)", "        {",
            "            uint o2n_b = 0u;", "            if (o2n_c != 0u)", "            {",
            "                o2n_b = atomicAdd(o2n_lr[3], o2n_c);",
            "                atomicMax(o2n_lr[0], (min(o2n_b + o2n_c, o2n_room) + 31u) / 32u);",
            "            }", "            atomicAdd(o2n_lr[4], 1u);", "            o2n_lr[5] = o2n_room;", "            o2n_ln = o2n_b;", "        }",
            "        memoryBarrierShared();", "        barrier();",
            "        uint o2n_i = o2n_ln + uint(bitCount(o2n_m & ((1u << gl_LocalInvocationID.x) - 1u)));",
            "        if (o2n_lit && o2n_i < o2n_room)", "        {", "            o2n_note(o2n_i);", "            o2n_lit = false;",
            "        }", "    }", "    }", "    if (o2n_lit)", "    {", "        o2n_light();", "    }"]
    return head + "\n".join(glob + fns) + m[1] + "\n".join(main) + m[3], {"live words": n}


def skip_hidden(text, own, position=(0, 1, 2, 3), light=False):
    """(the shader with its body cut in two, {facts}), or a Refused. text: a whole direct-output shader
    (o2n_mesh.wrap_direct); own: module docstring; position: the words of a vertex its clip position is in."""
    m = re.search(r"^void o2n_mesh_body\(\)\n?\s*\{\n(.*?)^\}\n", text, re.M | re.S)
    if not m or "o2n_mp[]" not in text[:m.start()]:
        raise Refused("no direct-output body")
    lines = m[1].split("\n")
    names, decls = set(), []
    n = 0
    while n < len(lines):
        l = lines[n].strip()
        d = _DECL.match(l)
        if l and not d:
            break
        if d:
            names.add(d[1])
            decls.append(l)
        n += 1
    tree = parse(lines[n:] if lines[-1].strip() else lines[n:-1])
    head = text[:m.start()]
    # Functions that write gmem_vec, and those that write anything else shared.
    vec = set()
    for f in re.finditer(r"^\w+ (\w+)\([^;{]*\)\n\{\n(.*?)^\}", head, re.M | re.S):
        if "gmem_vec[" in f[2]:
            vec.add(f[1])
        elif re.search(r"\b(?:shared_memory|\w+\.data|o2n_np)(?:\[[^\]]*\])? = ", f[2]) and re.search(r"\b%s\(" % f[1], m[1]):
            raise Refused("%s writes memory" % f[1])
    seen_at = {}

    def vertex(at):
        return seen_at.setdefault(at, len(seen_at))

    # What stays in front as it is: all up to the last return before the first position.
    def has_pos(s):
        return any(x for l in (leaves([s])) for x in [_STORE.match(l.text)] if x and int(x[2]) in position)

    def has_return(s):
        return any(l.text == "return;" for l in leaves([s]))
    first = next((k for k, s in enumerate(tree) if has_pos(s)), None)
    if first is None:
        raise Refused("no position stored")
    # With barriers between the parts every thread has to get there: no return stays.
    cut = max([k + 1 for k in range(first) if has_return(tree[k])] or [0]) if own else 0
    front, rest = tree[:cut], tree[cut:]
    rest, _ = no_returns(rest)

    order, loads, atomics = [0], [0], set()

    def scan(block):
        last = None
        for s in block:
            order[0] += 1
            s.at = order[0]
            if isinstance(s, If):
                if _BAD.search(s.cond) or _CROSS.search(s.cond) or "gmem_vec" in s.cond or any(
                        re.search(r"\b%s\(" % v, s.cond) for v in vec):
                    raise Refused("a condition on %s" % s.cond[:60])
                s.uses = set(_NAME.findall(s.cond)) & names
                inner = any(re.search(r"\b%s\(" % v, l.text) for l in leaves([s]) for v in vec)
                scan(s.then)
                scan(s.other)
                if inner:
                    last = None
                continue
            t = s.text
            if _BAD.search(t):
                raise Refused("a statement it does not take: %s" % t[:80])
            st = _STORE.match(t)
            if st:
                s.kind = "pos" if int(st[2]) in position else "store"
                s.uses = set(_NAME.findall(st[1] + " " + st[3])) & names
                rhs = st[3]
            elif t.startswith("o2n_index("):
                s.kind, rhs = "first", t
                s.uses = set(_NAME.findall(t)) & names
            else:
                a = _ASSIGN.match(t)
                buf = re.match(r"^(\w+)\.data\[", t)
                if a and buf:  # the shader's own store to a storage buffer: in front, like an atomic
                    s.kind, rhs = "first", t
                    s.uses = set(_NAME.findall(t)) & names
                    atomics.add((buf[1], s.at))
                elif not a or (a[1] not in names and a[1] != "o2n_np"):
                    raise Refused("a store it does not know: %s" % t[:80])
                else:
                    rhs = a[3]
                    s.uses = set(_NAME.findall(a[2] + " " + rhs)) & names
                    if a[1] == "o2n_np":
                        s.kind = "first"
                    else:
                        s.defs.add(a[1])
            if _CROSS.search(t) or _ATOMIC.search(t):
                s.kind = "first"
                atomics.update((b, s.at) for b in _ATOMIC.findall(t))
            elif "atomic" in t:
                raise Refused("a statement it does not take: %s" % t[:80])
            if "gmem_vec" in rhs:
                if last is None:
                    raise Refused("gmem_vec read without its load: %s" % t[:80])
                s.uses.add(last)
            if any(re.search(r"\b%s\(" % v, rhs) for v in vec):
                loads[0] += 1
                last = "#%d" % loads[0]
                s.defs.add(last)
    scan(rest)

    # The slice: every definition of a name it needs, the conditions around its statements.
    need, inp, defpos = set(), set(), {}
    allow = list(leaves(rest))
    for s in allow:
        for d in s.defs:
            defpos.setdefault(d, []).append(s.at)
    force = set()

    def grow():
        while True:
            before = len(inp), len(need)

            def walk(block, conds):
                for s in block:
                    if isinstance(s, If):
                        walk(s.then, conds | s.uses)
                        walk(s.other, conds | s.uses)
                    elif s.kind in ("pos", "first") or s.defs & need or id(s) in force:
                        if id(s) not in inp:
                            inp.add(id(s))
                        need.update(s.uses | conds)
            walk(rest, set())
            if (len(inp), len(need)) == before:
                return
    while True:
        grow()
        late = []

        def check(block):
            """What the second part reads must have its last value when the first part ends."""
            some = False
            for s in block:
                if isinstance(s, If):
                    here = check(s.then)
                    here = check(s.other) or here
                    if here:
                        some = True
                        for u in s.uses & need:
                            if any(p > s.at for p in defpos.get(u, ())):
                                raise Refused("a condition on %s, set again later" % u)
                elif id(s) not in inp:
                    some = True
                    if any(p > s.at for u in s.uses & need for p in defpos.get(u, ())):
                        late.append(s)
                    if any(u.startswith("#") and u in need for u in s.uses):
                        late.append(s)
            return some
        check(rest)
        if not late:
            break
        for s in late:
            if s.kind == "store":
                raise Refused("an attribute of a value set again later: %s" % s.text[:80])
            force.add(id(s))

    # An atomic moves ahead of the second part's reads of its buffer that came before it.
    for s in allow:
        if id(s) not in inp:
            for b, at in atomics:
                if s.at < at and re.search(r"\b%s\.data\[" % b, s.text):
                    raise Refused("%s read before an atomic on it" % b)
    used = {}

    def emit(block, ind, part):
        out = []
        for s in block:
            if isinstance(s, If):
                a, b = emit(s.then, ind + "    ", part), emit(s.other, ind + "    ", part)
                if not a and not b:
                    continue
                if a:
                    out += ["%sif (%s)" % (ind, s.cond), ind + "{"] + a + [ind + "}"]
                    if b:
                        out += [ind + "else", ind + "{"] + b + [ind + "}"]
                else:
                    out += ["%sif (!(%s))" % (ind, s.cond), ind + "{"] + b + [ind + "}"]
                continue
            if part is not None and (id(s) in inp) != (part == 0):
                continue
            st = _STORE.match(s.text) if s.kind == "pos" else None
            if not st:
                out.append(ind + s.text)
                continue
            j, k = vertex(st[1]), position.index(int(st[2]))
            used.setdefault(j, []).append(k)
            out.append("%so2n_q%d[%d] = %s;" % (ind, j, k, st[3]))
            if k == 3:
                out += ["%so2n_o%d = %s;" % (ind, j, st[1]), "%so2n_w%d = true;" % (ind, j)]
        return out
    pre = emit(front, "    ", None)
    if any(s.kind == "pos" for s in leaves(front)):
        raise Refused("a position before the last return")
    a = emit(rest, "    ", 0)
    b = emit(rest, "        ", 1)
    for j, ks in used.items():
        if sorted(ks) != [0, 1, 2, 3]:
            raise Refused("a vertex with position words %s" % sorted(ks))
    nv = len(used)
    q = ["    uint o2n_q%d[4] = uint[4](0u, 0u, 0u, 0u), o2n_o%d = 0u;\n    bool o2n_w%d = false;" % (j, j, j) for j in range(nv)]
    on = "o2n_mp[%du] == 0x%Xu" % (HIDDEN_AT, HIDDEN_ON)
    mid, start, extra = [], [], ""
    if own:
        for j in range(nv):
            mid += ["    if (o2n_w%d)" % j, "    {", "        o2n_box(o2n_q%d[0], o2n_q%d[1], o2n_q%d[2], o2n_q%d[3]);" % (j, j, j, j), "    }"]
        mid.append("    bool o2n_see = !(%s) || o2n_seen();" % on)
    else:
        v = re.search(r"return \(o2n_vb \+ min\(v, (\d+)u\)\) \* (\d+)u;", head)
        x = re.search(r"if \(n < (\d+)u\)\n\s*\{\n(\s*)(o2n_mi\[o2n_ib \+ n\] = o2n_vb \+ (min\(v & 0xffu, \d+u\));)", head)
        if not v or not x or int(x[1]) % 3:
            raise Refused("no triangles of o2n_vertex and o2n_index")
        max_v, words, n_idx = int(v[1]) + 1, int(v[2]), int(x[1])
        extra = SHARED % {"pos": max_v * 4, "idx": n_idx, "verts": max_v}
        # The wrapper's own stores stay as they are.
        head = head.replace(x[3], "%s\n%so2n_si[n] = %s;" % (x[3], x[2], x[4]), 1)
        at = head.index("\nvoid o2n_index(") + 1
        shared, extra = extra.split("\n\n", 1)
        head = head[:at] + shared + "\n\n" + head[at:]
        start = ["    uint o2n_lid = gl_LocalInvocationID.x;",
                 "    for (uint n = o2n_lid; n < %du; n += 32u)" % (max_v * 4), "    {", "        o2n_sp[n] = 0u;", "    }",
                 "    for (uint n = o2n_lid; n < %du; n += 32u)" % n_idx, "    {", "        o2n_si[n] = 0u;", "    }",
                 "    for (uint n = o2n_lid; n < %du; n += 32u)" % max_v, "    {", "        o2n_sv[n] = 0u;", "    }",
                 "    memoryBarrierShared();", "    barrier();"]
        for j in range(nv):
            mid += ["    uint o2n_v%d = o2n_o%d / %du - o2n_vb;" % (j, j, words),
                    "    if (o2n_w%d)" % j, "    {"]
            mid += ["        o2n_sp[o2n_v%d * 4u + %du] = o2n_q%d[%d];" % (j, k, j, k) for k in range(4)]
            mid.append("    }")
        mid += ["    bool o2n_on = %s;" % on, "    memoryBarrierShared();", "    barrier();", "    if (o2n_on)", "    {",
                "        o2n_tris(o2n_lid, min(o2n_np, %du));" % (n_idx // 3), "    }",
                "    memoryBarrierShared();", "    barrier();", "    bool o2n_see = !o2n_on;"]
        mid += ["    o2n_see = o2n_see || o2n_w%d && o2n_sv[o2n_v%d] != 0u;" % (j, j) for j in range(nv)]
    for j in range(nv):
        mid += ["    if (o2n_w%d)" % j, "    {"]
        mid += ["        o2n_mv[o2n_o%d + %du] = o2n_see ? o2n_q%d[%d] : %s;" % (j, position[k], j, k, "0x3F800000u" if k == 3 else "0x40000000u")
                for k in range(4)]
        mid.append("    }")
    if light:
        one = q + start + pre + a + mid + ["    o2n_lit = o2n_see;"]
        for k, l in enumerate(one):
            if l.startswith("    bool o2n_see = "):
                break
        else:
            raise Refused("no line that says what is seen")
        new = head + TEST + extra
        out, more = light_step(new + text[m.end():], len(new), len(new), decls, one, b, names)
        load = re.compile(r"\bLoad\w*\(|\bo2nGlobal\w*\(")
        facts = {"vertices": nv, "loads before": len(load.findall("\n".join(pre + a))),
                 "loads skipped": len(load.findall("\n".join(b))), "lines before": len(pre) + len(a),
                 "lines skipped": len(b)}
        facts.update(more)
        return out, facts
    body = "\n".join(["    " + d for d in decls] + q + start + pre + a + mid + ["    if (o2n_see)", "    {"] + b + ["    }"])
    load = re.compile(r"\bLoad\w*\(|\bo2nGlobal\w*\(")
    facts = {"vertices": nv, "loads before": len(load.findall("\n".join(pre + a))), "loads skipped": len(load.findall("\n".join(b))),
             "lines before": len(pre) + len(a), "lines skipped": len(b)}
    return head + TEST + extra + "void o2n_mesh_body()\n{\n" + body + "\n}\n" + text[m.end():], facts


TEST = """// Ounce2NX (tools/shaders/o2n_hidden.py): whether a pixel of the depth buffer is this thread's.
vec3 o2n_lo = vec3(1e9), o2n_hi = vec3(-1e9);
bool o2n_bad = false;
// The last four vertices, the newest first, and how many there were.
vec3 o2n_s0 = vec3(0.0), o2n_s1 = vec3(0.0), o2n_s2 = vec3(0.0), o2n_s3 = vec3(0.0);
uint o2n_sn = 0u;

void o2n_box(uint x, uint y, uint z, uint w)
{
    float o2n_fw = uintBitsToFloat(w);
    vec3 o2n_s = vec3(uintBitsToFloat(x), uintBitsToFloat(y), uintBitsToFloat(z)) / o2n_fw;
    o2n_s = o2n_s * vec3(uintBitsToFloat(o2n_mp[%(sx)du]), uintBitsToFloat(o2n_mp[%(sy)du]), uintBitsToFloat(o2n_mp[%(sz)du]))
          + vec3(uintBitsToFloat(o2n_mp[%(ox)du]), uintBitsToFloat(o2n_mp[%(oy)du]), uintBitsToFloat(o2n_mp[%(oz)du]));
    // Behind or at the eye, or not finite: no box.
    if (!(o2n_fw > 1e-3) || !(abs(o2n_s.x) + abs(o2n_s.y) + abs(o2n_s.z) < 1e6))
    {
        o2n_bad = true;
    }
    o2n_lo = min(o2n_lo, o2n_s);
    o2n_hi = max(o2n_hi, o2n_s);
    o2n_s3 = o2n_s2;
    o2n_s2 = o2n_s1;
    o2n_s1 = o2n_s0;
    o2n_s0 = o2n_s;
    o2n_sn++;
}

// On which sides of a line a pixel's centre is, a tenth of a pixel wider: 1 and 2, or both.
uint o2n_side(vec2 c, vec2 a, vec2 b)
{
    vec2 e = b - a;
    float d = e.x * (c.y - a.y) - e.y * (c.x - a.x), m = 0.15 * (abs(e.x) + abs(e.y)) + 1e-6;
    return (d >= -m ? 1u : 0u) | (d <= m ? 2u : 0u);
}

bool o2n_inside(vec2 c)
{
    if (o2n_sn < 3u || o2n_sn > 4u)
    {
        return true;
    }
    uint s01 = o2n_side(c, o2n_s0.xy, o2n_s1.xy), s12 = o2n_side(c, o2n_s1.xy, o2n_s2.xy), s20 = o2n_side(c, o2n_s2.xy, o2n_s0.xy);
    if ((s01 & s12 & s20) != 0u)
    {
        return true;
    }
    if (o2n_sn == 3u)
    {
        return false;
    }
    uint s03 = o2n_side(c, o2n_s0.xy, o2n_s3.xy), s13 = o2n_side(c, o2n_s1.xy, o2n_s3.xy), s23 = o2n_side(c, o2n_s2.xy, o2n_s3.xy);
    // The same line the other way round: the sides change places.
    uint s30 = (s03 & 1u) << 1 | s03 >> 1, s32 = (s23 & 1u) << 1 | s23 >> 1, s31 = (s13 & 1u) << 1 | s13 >> 1;
    return (s01 & s13 & s30) != 0u || (s12 & s23 & s31) != 0u || (s20 & s03 & s32) != 0u;
}

bool o2n_seen()
{
    if (o2n_bad)
    {
        return true;
    }
    // The pixels whose centre is in the box, a tenth of a pixel wider.
    ivec2 o2n_p0 = ivec2(ceil(max(o2n_lo.xy - 0.6, vec2(0.0))));
    ivec2 o2n_p1 = ivec2(floor(min(o2n_hi.xy - 0.4, vec2(float(o2n_mp[%(w)du]) - 1.0, float(o2n_mp[%(h)du]) - 1.0))));
    if (o2n_p0.x > o2n_p1.x || o2n_p0.y > o2n_p1.y)
    {
        return false;
    }
    if (o2n_p1.x - o2n_p0.x >= %(side)d || o2n_p1.y - o2n_p0.y >= %(side)d)
    {
        return true;
    }
    float o2n_pad = 8e-6 + 0.5 * (o2n_hi.z - o2n_lo.z);
    float o2n_z0 = clamp(o2n_lo.z, 0.0, 1.0) - o2n_pad, o2n_z1 = clamp(o2n_hi.z, 0.0, 1.0) + o2n_pad;
    // The plane's depth at (0.5, 0.5), what it gains a pixel, and how far off it a texel may be.
    vec3 o2n_e1 = o2n_s1 - o2n_s0, o2n_e2 = o2n_s2 - o2n_s0;
    float o2n_det = o2n_e1.x * o2n_e2.y - o2n_e1.y * o2n_e2.x;
    float o2n_gx = (o2n_e1.z * o2n_e2.y - o2n_e2.z * o2n_e1.y) / o2n_det, o2n_gy = (o2n_e2.z * o2n_e1.x - o2n_e1.z * o2n_e2.x) / o2n_det;
    float o2n_c = o2n_s0.z + o2n_gx * (0.5 - o2n_s0.x) + o2n_gy * (0.5 - o2n_s0.y);
    float o2n_off = 8e-6 + 0.15 * (abs(o2n_gx) + abs(o2n_gy)) + 0.02 * (o2n_hi.z - o2n_lo.z);
    if (o2n_sn > 3u)
    {
        o2n_off += abs(o2n_s0.z + o2n_gx * (o2n_s3.x - o2n_s0.x) + o2n_gy * (o2n_s3.y - o2n_s0.y) - o2n_s3.z);
    }
    if (o2n_sn < 3u || o2n_sn > 4u || !(abs(o2n_det) > 1e-2) || !(abs(o2n_c) + o2n_off < 1e3))
    {
        o2n_gx = 0.0;
        o2n_gy = 0.0;
        o2n_c = 0.0;
        o2n_off = 2.0;
    }
    uint o2n_base0 = o2n_mp[%(lo)du], o2n_pitch = o2n_mp[%(pitch)du];
    for (int o2n_y = o2n_p0.y; o2n_y <= o2n_p1.y; o2n_y++)
    {
        for (int o2n_x = o2n_p0.x & ~3; o2n_x <= o2n_p1.x; o2n_x += 4)
        {
            uint o2n_a = o2n_base0 + (uint(o2n_y) * o2n_pitch + uint(o2n_x)) * 4u;
            uvec4 o2n_d = o2nGlobalLoad4(uvec2(o2n_a, o2n_mp[%(hi)du] + (o2n_a < o2n_base0 ? 1u : 0u)));
            vec4 o2n_f = uintBitsToFloat(o2n_d);
            float o2n_q = o2n_c + o2n_gy * float(o2n_y) + o2n_gx * float(o2n_x);
            vec4 o2n_v = abs(o2n_f - clamp(vec4(o2n_q, o2n_q + o2n_gx, o2n_q + 2.0 * o2n_gx, o2n_q + 3.0 * o2n_gx), 0.0, 1.0));
            vec2 o2n_m = vec2(float(o2n_x) + 0.5, float(o2n_y) + 0.5);
            bool o2n_h0 = o2n_f.x >= o2n_z0 && o2n_f.x <= o2n_z1 && o2n_x >= o2n_p0.x && o2n_v.x <= o2n_off;
            bool o2n_h1 = o2n_f.y >= o2n_z0 && o2n_f.y <= o2n_z1 && o2n_x + 1 >= o2n_p0.x && o2n_x + 1 <= o2n_p1.x && o2n_v.y <= o2n_off;
            bool o2n_h2 = o2n_f.z >= o2n_z0 && o2n_f.z <= o2n_z1 && o2n_x + 2 >= o2n_p0.x && o2n_x + 2 <= o2n_p1.x && o2n_v.z <= o2n_off;
            bool o2n_h3 = o2n_f.w >= o2n_z0 && o2n_f.w <= o2n_z1 && o2n_x + 3 <= o2n_p1.x && o2n_v.w <= o2n_off;
            if (o2n_h0 || o2n_h1 || o2n_h2 || o2n_h3)
            {
                if (o2n_h0 && o2n_inside(o2n_m) || o2n_h1 && o2n_inside(o2n_m + vec2(1.0, 0.0)) ||
                    o2n_h2 && o2n_inside(o2n_m + vec2(2.0, 0.0)) || o2n_h3 && o2n_inside(o2n_m + vec2(3.0, 0.0)))
                {
                    return true;
                }
            }
        }
    }
    return false;
}

""" % {"lo": HIDDEN_AT + 1, "hi": HIDDEN_AT + 2, "pitch": HIDDEN_AT + 3, "w": HIDDEN_AT + 4, "h": HIDDEN_AT + 5,
       "sx": HIDDEN_AT + 6, "ox": HIDDEN_AT + 7, "sy": HIDDEN_AT + 8, "oy": HIDDEN_AT + 9, "sz": HIDDEN_AT + 10,
       "oz": HIDDEN_AT + 11, "side": MAX_SIDE}
# The triangle form: a vertex's word is set when one of its triangles may show a pixel.
SHARED = """shared uint o2n_sp[%(pos)d];
shared uint o2n_si[%(idx)d];
shared uint o2n_sv[%(verts)d];

void o2n_tris(uint lid, uint np)
{
    for (uint t = lid; t < np; t += 32u)
    {
        uint a = o2n_si[t * 3u], b = o2n_si[t * 3u + 1u], c = o2n_si[t * 3u + 2u];
        o2n_lo = vec3(1e9);
        o2n_hi = vec3(-1e9);
        o2n_bad = false;
        o2n_sn = 0u;
        o2n_box(o2n_sp[a * 4u], o2n_sp[a * 4u + 1u], o2n_sp[a * 4u + 2u], o2n_sp[a * 4u + 3u]);
        o2n_box(o2n_sp[b * 4u], o2n_sp[b * 4u + 1u], o2n_sp[b * 4u + 2u], o2n_sp[b * 4u + 3u]);
        o2n_box(o2n_sp[c * 4u], o2n_sp[c * 4u + 1u], o2n_sp[c * 4u + 2u], o2n_sp[c * 4u + 3u]);
        if (o2n_seen())
        {
            o2n_sv[a] = 1u;
            o2n_sv[b] = 1u;
            o2n_sv[c] = 1u;
        }
    }
}

"""
