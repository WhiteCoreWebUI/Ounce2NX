"""Fewer registers for translated task and mesh shaders: values worked out as soon as their operands are
known (o2n_meshbuild.py --hoist).

The translator writes a shader's code in the order of its Switch 2 program, whose compiler scheduled it
for a GPU of 255 registers a thread: some shaders load all they need first and only then combine it.
Ocarina of Time's ground grass (3fa631a86435d3e8) loads eight light probes, some 240 numbers, and then
forms a weighted sum of each coefficient over the eight in one long expression, so 288 values are alive at
once in its GLSL. uam keeps that order: 255 registers and 176 bytes of spills a thread, or 752 bytes under
the profile's cap of 128 registers.

In each straight run of code (no control flow in it), this pass takes parts of expressions out into
temporaries of their own and works them out right after the last of their operands is known, and moves a
whole statement up in the same way, when that ends an operand's life there (its last read, or a part
taken out below it). The sum of eight probes then grows one probe at a time as they arrive and the
loaded numbers die at once: 136 values alive at most in the grass, 152 registers without a cap, 128 and
112 bytes of spills with it. Only functions with more than LEAST_ALIVE values alive at once are taken
apart: below that uam's order is as good as this one.

The results are the same bit for bit:

- only statements that assign a `precise float` temporary are taken apart or moved, and their parts go
  to `precise float` temporaries: uam (Mesa's GLSL compiler) marks every operation of an assignment to a
  precise variable precise, so no operation is fused or reordered that was not before, and it does not
  graft precise temporaries back into their uses;
- what moves holds only operators, the translator's temporaries, literals, constant buffer reads
  (cp_cN.data[<number>], read only) and built-in functions without side effects;
- nothing moves past a write of its operands, nor past a read or write of what it assigns; a line that
  is not such an assignment counts as writing every temporary it names;
- verify() checks the outcome by working out each run of the old and the new code symbolically: the same
  lines with effects in the same order reading the same values, and every temporary with the same value
  at the end of the run. A function that fails the check is left as it was.
"""
import bisect
import re

# The shader functions taken apart: the translator's body in the mesh and task wrappers
# (o2n_mesh.py), and the light step's second dispatch (o2n_hidden.py light_step).
FUNCTIONS = ("o2n_mesh_body", "o2n_task_body", "o2n_light")

PREFIX = "o2n_hs"  # the temporaries this pass makes

# Only functions whose temporaries alive at once in their text pass this many are taken apart: below it
# uam's own order needs fewer registers than the order this pass makes, as often as not.
LEAST_ALIVE = 96
ROOT_DYING = 1

_TOKEN = re.compile(r"\s*(?:(?P<num>0[xX][0-9a-fA-F]+u?|(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?[uUfF]?)"
                    r"|(?P<id>[A-Za-z_]\w*)"
                    r"|(?P<op><<|>>|<=|>=|==|!=|&&|\|\||\^\^|[-+*/%<>&|^!~?:(),.\[\]]))")
_BIN = [("||",), ("^^",), ("&&",), ("|",), ("^",), ("&",), ("==", "!="), ("<", ">", "<=", ">="),
        ("<<", ">>"), ("+", "-"), ("*", "/", "%")]
_ASSIGN = re.compile(r"^(\s*)(\w+) = (.*);$")
_DECL = re.compile(r"^\s*(precise float|float|int|uint|bool) (\w+);$")

# Built-in functions without side effects, and what they give: "float", "int", "uint", "bool", or
# None when it is the type of their first argument.
_PURE = {
    "fma": "float", "inversesqrt": "float", "sqrt": "float", "exp2": "float", "log2": "float",
    "sin": "float", "cos": "float", "roundEven": "float", "trunc": "float", "floor": "float",
    "ceil": "float", "fract": "float", "uintBitsToFloat": "float", "intBitsToFloat": "float",
    "float": "float", "floatBitsToInt": "int", "floatBitsToUint": "uint", "int": "int", "uint": "uint",
    "bool": "bool", "abs": None, "min": None, "max": None, "clamp": None, "mix": None, "sign": None,
    "bitfieldExtract": None, "bitCount": "int", "findMSB": "int", "findLSB": "int",
    "bitfieldReverse": None,
}


class Node:
    __slots__ = ("kind", "val", "kids", "a", "b", "_key")

    def __init__(self, kind, val, kids, a, b):
        self.kind, self.val, self.kids, self.a, self.b = kind, val, kids, a, b
        self._key = None

    def key(self):
        """The node as a tuple, kept: equal parts have equal keys."""
        if self._key is None:
            self._key = (self.kind, self.val, tuple(k.key() for k in self.kids))
        return self._key


class _Parser:
    def __init__(self, text):
        self.text = text
        self.toks = []
        pos = 0
        while pos < len(text):
            m = _TOKEN.match(text, pos)
            if not m or m.end() == pos:
                if text[pos:].strip() == "":
                    break
                raise ValueError("cannot read %r" % text[pos:pos + 20])
            kind = m.lastgroup
            self.toks.append((kind, m.group(kind), m.start(kind), m.end()))
            pos = m.end()
        self.i = 0

    def peek(self, v=None):
        if self.i >= len(self.toks):
            return None
        t = self.toks[self.i]
        return t if v is None or (t[0] == "op" and t[1] == v) else None

    def take(self, v=None):
        t = self.peek(v)
        if t is None:
            raise ValueError("expected %r in %r" % (v, self.text[:60]))
        self.i += 1
        return t

    def parse(self):
        n = self.ternary()
        if self.i != len(self.toks):
            raise ValueError("left over in %r" % self.text[:60])
        return n

    def ternary(self):
        c = self.binary(0)
        if self.peek("?"):
            self.take("?")
            a = self.ternary()
            self.take(":")
            b = self.ternary()
            return Node("?", None, [c, a, b], c.a, b.b)
        return c

    def binary(self, lvl):
        if lvl == len(_BIN):
            return self.unary()
        n = self.binary(lvl + 1)
        while True:
            t = self.peek()
            if t is None or t[0] != "op" or t[1] not in _BIN[lvl]:
                return n
            self.i += 1
            r = self.binary(lvl + 1)
            n = Node("bin", t[1], [n, r], n.a, r.b)

    def unary(self):
        t = self.peek()
        if t and t[0] == "op" and t[1] in ("-", "!", "~", "+"):
            self.i += 1
            x = self.unary()
            return Node("un", t[1], [x], t[2], x.b)
        return self.postfix()

    def postfix(self):
        n = self.primary()
        while True:
            if self.peek("["):
                self.take("[")
                x = self.ternary()
                e = self.take("]")
                n = Node("[]", None, [n, x], n.a, e[3])
            elif self.peek("."):
                self.take(".")
                f = self.take()
                n = Node(".", f[1], [n], n.a, f[3])
            else:
                return n

    def primary(self):
        t = self.take()
        if t[0] == "num":
            return Node("num", t[1], [], t[2], t[3])
        if t[0] == "id":
            if self.peek("("):
                self.take("(")
                args = []
                if not self.peek(")"):
                    args.append(self.ternary())
                    while self.peek(","):
                        self.take(",")
                        args.append(self.ternary())
                e = self.take(")")
                return Node("call", t[1], args, t[2], e[3])
            return Node("id", t[1], [], t[2], t[3])
        if t[1] == "(":
            n = self.ternary()
            e = self.take(")")
            # The parentheses belong to the node: its text is still a whole expression.
            return Node(n.kind, n.val, n.kids, t[2], e[3])
        raise ValueError("unexpected %r" % t[1])


def parse(text):
    return _Parser(text).parse()


def _uniform(n):
    """cp_cN.data[<literal>].<x|y|z|w>: a constant buffer read."""
    return (n.kind == "." and n.val in "xyzw" and len(n.val) == 1 and n.kids[0].kind == "[]" and
            n.kids[0].kids[0].kind == "." and n.kids[0].kids[0].val == "data" and
            n.kids[0].kids[0].kids[0].kind == "id" and re.fullmatch(r"cp_c\d+", n.kids[0].kids[0].kids[0].val) and
            n.kids[0].kids[1].kind == "num")


def _type(n, types):
    """The node's type ("float", "int", "uint", "bool"), or None when not known or not pure."""
    k = n.kind
    if k == "num":
        v = n.val
        if v.endswith(("u", "U")):
            return "uint"
        if v.lower().startswith("0x"):
            return "int"
        return "float" if re.search(r"[.eE]", v) else "int"
    if k == "id":
        return types.get(n.val)
    if k == ".":
        return "float" if _uniform(n) else None
    if k == "call":
        if n.val not in _PURE:
            return None
        ts = [_type(a, types) for a in n.kids]
        if None in ts:
            return None
        r = _PURE[n.val]
        return r if r else ts[0]
    if k == "un":
        t = _type(n.kids[0], types)
        return "bool" if n.val == "!" and t else t
    if k == "bin":
        a, b = (_type(x, types) for x in n.kids)
        if a is None or b is None:
            return None
        if n.val in ("==", "!=", "<", ">", "<=", ">=", "&&", "||", "^^"):
            return "bool"
        if n.val in ("<<", ">>"):
            return a
        return a if a == b else None
    if k == "?":
        ts = [_type(x, types) for x in n.kids]
        return ts[1] if None not in ts and ts[1] == ts[2] else None
    return None


def _temps(n, out):
    if n.kind == "id":
        out.append(n.val)
    for k in n.kids:
        _temps(k, out)
    return out


def _functions(lines):
    """(name, index of its '{' line, index of its closing '}') of each function of FUNCTIONS."""
    res = []
    for i, l in enumerate(lines):
        m = re.match(r"^void (\w+)\(\)$", l)
        if m and m[1] in FUNCTIONS and i + 1 < len(lines) and lines[i + 1] == "{":
            e = lines.index("}", i + 2)
            res.append((m[1], i + 1, e))
    return res


def _runs(lines, a, e):
    """The straight runs of [a, e): lists of line indexes with no control flow between them."""
    runs, cur = [], []
    for i in range(a, e):
        s = lines[i].strip()
        if (s in ("{", "}") or s.startswith(("if ", "if(", "else", "for ", "for(", "while", "do", "switch",
                                              "case ", "default", "return", "break", "continue", "#"))
                or s.endswith(":")):
            if cur:
                runs.append(cur)
            cur = []
        else:
            cur.append(i)
    if cur:
        runs.append(cur)
    return runs


def _hoist_function(lines, a, e, counter):
    """Hoists in lines[a+1:e] (the function's body); returns (new body lines, parts made)."""
    types, precise = {}, set()
    for i in range(a + 1, e):
        m = _DECL.match(lines[i])
        if m:
            types[m[2]] = m[1].split()[-1]
            if m[1] == "precise float":
                precise.add(m[2])
    # The temporaries each line names (declarations name none), and how many lines name each.
    named, total = {}, {}
    for i in range(a + 1, e):
        named[i] = set() if _DECL.match(lines[i]) else {w for w in re.findall(r"\b\w+\b", lines[i]) if w in types}
        for w in named[i]:
            total[w] = total.get(w, 0) + 1
    after = {}   # line index -> [statements to put right after it]
    before = {}  # line index -> [statements to put right before it] (a run's start)
    new_decls = []
    replaced = {}
    made = moved = 0
    for run in _runs(lines, a + 1, e):
        parsed = {}
        writes = {}  # line index -> temporaries it may write
        for i in run:
            m = _ASSIGN.match(lines[i])
            tree = None
            if m and m[2] in types:
                try:
                    tree = parse(m[3])
                except ValueError:
                    tree = None
            if tree is not None:
                ws = {m[2]}
                # A call of the shader's own functions may write its arguments (out parameters).
                if _calls_own(tree):
                    ws |= set(_temps(tree, []))
                parsed[i] = (m, tree)
            else:
                ws = set(re.findall(r"\b\w+\b", lines[i]))
            writes[i] = ws
        # Each temporary's reads in the run: line indexes, with repeats.
        reads = {}
        for i in run:
            if i in parsed:
                for t in _temps(parsed[i][1], []):
                    reads.setdefault(t, []).append(i)
            else:
                for t in re.findall(r"\b\w+\b", lines[i]):
                    if t in types:
                        reads.setdefault(t, []).append(i)
        # A read outside the run (or a later run reaching it through a loop) keeps a value alive:
        # only temporaries read in this run alone can die in it.
        here = {}
        for i in run:
            for t in named[i]:
                here[t] = here.get(t, 0) + 1
        outside = {t for t, n in here.items() if total.get(t, 0) > n}
        pos = {i: n for n, i in enumerate(run)}
        wpos = {}  # temporary -> run positions that may write it, in order
        for i in run:
            for t in writes[i]:
                wpos.setdefault(t, []).append(pos[i])
        for i in run:
            if i not in parsed:
                continue
            m, tree = parsed[i]
            # A statement that calls a function of the shader's (or a built-in one with effects or
            # that reads other threads) stays whole: verify() takes it as a line with effects.
            if m[2] not in precise or tree.kind in ("id", "num") or _calls_own(tree):
                continue
            text = m[3]
            # The statement as a graph: equal parts (the translator repeats some, as in x * x) are one,
            # and a temporary dies in its part only if no other part of the statement reads it.
            parents = {}
            keys = {}

            def link(n):
                k = keys[id(n)] = n.key()
                for c in n.kids:
                    parents.setdefault(link(c), set()).add(k)
                return k

            link(tree)

            def ready(n):
                """The run position after which n's operands are all known, or None if n cannot move."""
                if n.kind == "num" or (n.kind == "." and _uniform(n)):
                    return -1.0
                if n.kind == "id":
                    if n.val not in types:
                        return None
                    w = wpos.get(n.val, [])
                    k = bisect.bisect_left(w, pos[i])
                    return w[k - 1] if k else -1.0
                if n.kind == "." or n.kind == "[]":
                    return None
                if n.kind == "call" and n.val not in _PURE:
                    return None
                r = -1.0
                for k in n.kids:
                    x = ready(k)
                    if x is None:
                        return None
                    r = max(r, x)
                return r

            def dies(n):
                return (n.kind == "id" and n.val not in outside and len(parents[keys[id(n)]]) == 1 and
                        max(reads.get(n.val, [i]), key=lambda j: pos[j]) == i)

            parts = []  # (node, run position), children first
            memo = {}

            def visit(n):
                """Visits n's children, then n; returns whether n (and every part equal to it) is
                taken out."""
                k = keys[id(n)]
                if k in memo:
                    return memo[k]
                taken = {}
                for c in n.kids:
                    taken[keys[id(c)]] = visit(c) or dies(c)
                res = False
                if n.kind not in ("id", "num", ".", "[]") and n is not tree and k != keys[id(tree)]:
                    r = ready(n)
                    if (r is not None and r < pos[i] - 1 and _type(n, types) == "float" and
                            any(taken.values())):
                        parts.append((n, r))
                        res = True
                memo[k] = res
                return res

            root_dies = {}
            for c in tree.kids:
                root_dies[keys[id(c)]] = visit(c) or dies(c)
            root_dies = sum(root_dies.values()) >= ROOT_DYING
            # The whole statement moves up too when that ends an operand's life and nothing in
            # between reads or writes what it assigns.
            r = ready(tree)
            lhs = m[2]
            move = (root_dies and r is not None and r < pos[i] - 1 and
                    not any(r < pos[j] < pos[i] for j in reads.get(lhs, ())) and
                    not any(r < w < pos[i] for w in wpos.get(lhs, ())))
            if not parts and not move:
                continue
            names = {}
            for n, _at in parts:
                counter[0] += 1
                names[keys[id(n)]] = "%s%d" % (PREFIX, counter[0])

            def put(stmt, at):
                if at < 0:
                    before.setdefault(run[0], []).append(stmt)
                else:
                    after.setdefault(run[int(at)], []).append(stmt)

            for n, at in parts:
                put("%s%s = %s;" % (m[1], names[keys[id(n)]], _render(text, n, names, top=True)), at)
                new_decls.append("    precise float %s;" % names[keys[id(n)]])
                made += 1
            stmt = "%s%s = %s;" % (m[1], lhs, _render(text, tree, names, top=True))
            if move:
                put(stmt, r)
                replaced[i] = None
                w = wpos[lhs]
                w.remove(pos[i])
                bisect.insort(w, r + 0.5)
                moved += 1
            else:
                replaced[i] = stmt
    # The new temporaries are declared first: the function's scope reaches every statement.
    body = list(new_decls)
    for i in range(a + 1, e):
        if i in before:
            body += before[i]
        line = replaced.get(i, lines[i])
        if line is not None:
            body.append(line)
        if i in after:
            body += after[i]
    return body, made + moved


def _render(text, n, names, top):
    """n's text with its parts taken out replaced by their names (n itself too unless top); names
    is by Node.key()."""
    if not top and n.key() in names:
        return names[n.key()]
    out, at = [], n.a
    for k in _descendants_taken(n, names):
        out.append(text[at:k.a])
        out.append(names[k.key()])
        at = k.b
    out.append(text[at:n.b])
    return "".join(out)


def _descendants_taken(n, names):
    """The outermost parts taken out below n, in text order."""
    res = []
    for k in n.kids:
        if k.key() in names:
            res.append(k)
        else:
            res += _descendants_taken(k, names)
    return sorted(res, key=lambda k: k.a)


def alive(lines):
    """The most temporaries alive at once in a function's lines, as written (a value is alive from the
    line that assigns it to the last line that names it; loops are not followed)."""
    first, last = {}, {}
    for n, l in enumerate(lines):
        if _DECL.match(l):
            continue
        m = _ASSIGN.match(l)
        for w in re.findall(r"\b(?:temp_|%s)\d+\b" % PREFIX, l[m.end(2):] if m else l):
            last[w] = n
        if m and re.fullmatch(r"(?:temp_|%s)\d+" % PREFIX, m[2]):
            first.setdefault(m[2], n)
    count = [0] * (len(lines) + 1)
    for w, a in first.items():
        b = last.get(w, a)
        if b > a:
            count[a] += 1
            count[b] -= 1
    most = cur = 0
    for c in count:
        cur += c
        most = max(most, cur)
    return most


def hoist(glsl, least=LEAST_ALIVE):
    """(glsl with the parts taken out, facts: "parts" taken out or statements moved, "functions"
    changed, "refused" by verify() and left as they were, "alive" before and after of the most in a
    function). Only functions with more than least temporaries alive at once are taken apart."""
    lines = glsl.split("\n")
    counter = [0]
    facts = {"parts": 0, "functions": 0, "refused": 0, "alive": [0, 0]}
    for name, a, e in reversed(_functions(lines)):
        n = alive(lines[a + 1:e])
        facts["alive"][0] = max(facts["alive"][0], n)
        if n <= least:
            facts["alive"][1] = max(facts["alive"][1], n)
            continue
        body, made = _hoist_function(lines, a, e, counter)
        if not made:
            continue
        old = lines[a + 1:e]
        why = verify(old, body)
        if why:
            facts["refused"] += 1
            facts["alive"][1] = max(facts["alive"][1], n)
            continue
        facts["alive"][1] = max(facts["alive"][1], alive(body))
        lines[a + 1:e] = body
        facts["parts"] += made
        facts["functions"] += 1
    return "\n".join(lines), facts


def verify(old, new):
    """None if new does what old does, else why not: the body of a function before and after hoist().
    Each straight run is worked out symbolically in both: the same lines with effects (any line
    but an assignment to a temporary from operators, temporaries, literals, constant buffer reads and
    built-in functions without side effects) in the same order and reading the same values, and every
    temporary of old with the same value at the run's end. Operations carry whether their statement
    is precise. The temporaries made must be declared precise float at the top and be used in one run
    only."""
    made = set()
    body = list(new)
    while body and _DECL.match(body[0]) and _DECL.match(body[0])[2].startswith(PREFIX):
        m = _DECL.match(body[0])
        if m[1] != "precise float" or m[2] in made:
            return "declaration of %s" % m[2]
        made.add(m[2])
        body.pop(0)
    if any(re.search(r"\b%s\d" % PREFIX, l) for l in old):
        return "the code already has %s temporaries" % PREFIX
    types, precise = {}, set()
    for l in old:
        m = _DECL.match(l)
        if m:
            types[m[2]] = m[1].split()[-1]
            if m[1] == "precise float":
                precise.add(m[2])
    for k in made:
        types[k] = "float"
        precise.add(k)
    ro, rn = _runs(old, 0, len(old)), _runs(body, 0, len(body))
    in_o = {n for r in ro for n in r}
    in_n = {n for r in rn for n in r}
    ctl_o = [(n, old[n]) for n in range(len(old)) if n not in in_o]
    ctl_n = [(n, body[n]) for n in range(len(body)) if n not in in_n]
    if [l for _n, l in ctl_o] != [l for _n, l in ctl_n] or len(ro) != len(rn):
        return "the control flow changed"
    # Runs in the same places between the same control lines.
    at_o, at_n = [n for n, _l in ctl_o], [n for n, _l in ctl_n]
    if [bisect.bisect_left(at_o, r[0]) for r in ro] != [bisect.bisect_left(at_n, r[0]) for r in rn]:
        return "the control flow changed"
    where = {}
    for n, r in enumerate(rn):
        for i in r:
            for k in re.findall(r"\b%s\d+\b" % PREFIX, body[i]):
                where.setdefault(k, set()).add(n)
    if any(len(v) != 1 for v in where.values()) or set(where) != made:
        return "a temporary made is not in exactly one run"
    ids = {}
    for a, b in zip(ro, rn):
        ea, va = _symbolic([old[i] for i in a], types, precise, ids)
        eb, vb = _symbolic([body[i] for i in b], types, precise, ids)
        if ea != eb:
            return "the lines with effects differ near %r" % old[a[0]].strip()[:60]
        for k in set(va) | set(vb):
            if k in made:
                continue
            start = ids.setdefault(("start", k), len(ids))
            if va.get(k, start) != vb.get(k, start):
                return "%s differs at the end of the run near %r" % (k, old[a[0]].strip()[:60])
    return None


def _symbolic(lines, types, precise, ids):
    """(the lines with effects as (text, values read), {temporary: value at the end}); values are
    numbers of ids, which interns them."""
    env, events = {}, []

    def intern(x):
        return ids.setdefault(x, len(ids))

    def ev(n, prec):
        k = n.kind
        if k == "num":
            return intern(("num", n.val))
        if k == "id":
            if n.val in types:
                return env.get(n.val) if n.val in env else intern(("start", n.val))
            return intern(("state", n.val, len(events)))
        if k == "." and _uniform(n):
            return intern(("uniform", n.key()))
        kids = tuple(ev(c, prec) for c in n.kids)
        if k in (".", "[]"):
            return intern(("state", k, n.val, kids, len(events)))
        return intern((k, n.val, prec, kids))

    for l in lines:
        m = _ASSIGN.match(l)
        tree = None
        if m and m[2] in types:
            try:
                tree = parse(m[3])
            except ValueError:
                tree = None
        if tree is not None and not _calls_own(tree):
            env[m[2]] = ev(tree, m[2] in precise)
            continue
        names = [w for w in re.findall(r"\b\w+\b", l) if w in types]
        read = tuple(env.get(w, intern(("start", w))) for w in names)
        events.append((l.strip(), read))
        for w in names:
            env[w] = intern(("effect", len(events), w))
    return events, env


def _calls_own(n):
    if n.kind == "call" and n.val not in _PURE:
        return True
    return any(_calls_own(k) for k in n.kids)
