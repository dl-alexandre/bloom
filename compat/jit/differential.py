#!/usr/bin/env python3
"""Random programs for the compiler of machine code: the same modules on OTP, on this project's VM as it is and with compiled code, compared line by line.

    VM=path compat/jit/differential.py [--modules 20] [--seed 1] [--calls 20] [--checks | --eager]

Each module has 48 functions made at random, of integers around the edge between one word and many, lists, tuples, maps, binaries, floats,
funs, atoms, and exceptions. Each is called with random arguments. A line is what one call answers, or its exception with the whole stack trace.
What the VM prints has to be what OTP prints, and compiled code has to spend as many non-collection reductions as the interpreter. Turns and heaps have
different sizes, so that compiled code is left and entered at different places. With --checks the VM also finds out after each stretch of
compiled code whether that has changed the heap. With that and with --eager compiled code runs wherever it can. Exits 1 if compiled code differs from OTP or from the
interpreter. Where the interpreter alone already answers something else than OTP, and compiled code the same, that is counted apart.
"""
from reductions import reductions
import argparse, concurrent.futures, glob, os, random, re, shutil, subprocess, sys, tempfile

EDGES = [0, 1, -1, 2, 3, 7, 10, 255, 256, 65535, 1 << 31, (1 << 59) - 1, -(1 << 59), 1 << 59, -(1 << 59) - 1, (1 << 58), (1 << 60) - 1, 1 << 63, (1 << 64) - 1, 1 << 64, -(1 << 63), 1 << 90]
ATOMS = ["a", "b", "ok", "error", "tier_one", "tier_two", "tier_three", "tier_four", "tier_five", "tier_six", "tier_seven", "true", "false", "undefined"]


class Maker:
    """One module. A variable is in `self.vars`, by type."""
    def __init__(self, r, name): self.r, self.name, self.fresh = r, name, 0

    def new(self, prefix="V"):
        self.fresh += 1
        return f"{prefix}{self.fresh}"

    def pick(self, *choices): return self.r.choice(choices)

    def number(self):
        r = self.r
        k = r.random()
        if k < 0.5: return r.randint(-20, 20)
        if k < 0.8: return r.choice(EDGES) + r.randint(-1, 1)
        return r.randint(-(1 << 61), 1 << 61)

    def variable(self, kind, scope):
        have = [n for n, k in scope if k == kind]
        return self.r.choice(have) if have else None

    def any(self, d, s): return self.expr(self.pick("int", "int", "list", "tuple", "map", "bin", "float", "atom", "bool"), d, s)

    def expr(self, kind, d, s):
        r = self.r
        # Now and then something of another type, so that things fail.
        if r.random() < 0.012: kind = self.pick("int", "list", "tuple", "map", "bin", "float", "atom")
        v = self.variable(kind, s)
        if d <= 0: return v if v and r.random() < 0.8 else self.leaf(kind)
        if v and r.random() < 0.12: return v
        if r.random() < 0.10: return self.control(kind, d, s)
        if r.random() < 0.07 and self.lower: return self.call(kind, d, s)
        return getattr(self, "e_" + kind)(d - 1, s)

    def leaf(self, kind):
        r = self.r
        if kind == "int": return f"({self.number()})"
        if kind == "list": return self.pick("[]", "[1]", "[1, 2, 3]", f"[{self.number()}, {self.number()}]")
        if kind == "tuple": return self.pick("{1}", "{a, 2, 3}", "{tier_two, 5}", "{1, 2, 3, 4}")
        if kind == "map": return self.pick("#{}", "#{a => 1}", "#{a => 1, tier_one => 2, 5 => 3}")
        if kind == "bin": return self.pick("<<>>", "<<1, 2, 3>>", '<<"text of a binary">>', "<<255, 0, 7>>")
        if kind == "float": return self.pick("0.0", "1.5", "-2.25", "1.0e10", "-0.0")
        if kind == "bool": return self.pick("true", "false")
        return r.choice(ATOMS)

    def e_int(self, d, s):
        i, r = lambda: self.expr("int", d, s), self.r
        if r.random() < 0.25: return self.e_more(d, s)
        k = r.randrange(26)
        if k < 5: return f"({i()} {self.pick('+', '-')} {i()})"
        if k < 7: return f"({i()} * {i()})"
        if k == 7: return f"({i()} {self.pick('div', 'rem')} {i()})"
        if k == 8: return f"({i()} {self.pick('div', 'rem')} {self.pick(2, 3, 7, -5, 1000)})"
        if k == 9: return f"({i()} {self.pick('band', 'bor', 'bxor')} {i()})"
        if k == 10: return f"({i()} {self.pick('bsl', 'bsr')} ({i()} band {self.pick(3, 15, 63)}))"
        if k == 11: return self.pick(f"abs({i()})", f"(- {i()})", f"(bnot {i()})")
        if k == 12: return f"length({self.expr('list', d, s)})"
        if k == 13: return f"tuple_size({self.expr('tuple', d, s)})"
        if k == 14: return f"hd({self.expr('list', d, s)})"
        if k == 15: return f"element({self.pick(1, 2, 3, i())}, {self.expr('tuple', d, s)})"
        if k == 16: return f"map_size({self.expr('map', d, s)})"
        if k == 17: return f"byte_size({self.expr('bin', d, s)})"
        if k == 18: return f"{self.pick('max', 'min')}({i()}, {i()})"
        if k == 19:
            h, t = self.new(), self.new()
            return f"(case {self.expr('list', d, s)} of [{h} | {t}] -> {self.expr('int', d, s + [(h, 'int'), (t, 'list')])}; [] -> {i()} end)"
        if k == 20:
            a, b, t = self.new(), self.new(), self.new()
            n = self.pick("8", "16", "4", "8/signed", "16/little", "32", "13", "59/signed", "60", "64")
            return f"(case {self.expr('bin', d, s)} of <<{a}:{n}, {b}:{self.pick(8, 3)}, {t}/bits>> -> {self.expr('int', d, s + [(a, 'int'), (b, 'int')])}; _ -> {i()} end)"
        if k == 21:
            v = self.new()
            return f"(case {self.expr('map', d, s)} of #{{{self.key()} := {v}}} -> {self.expr('int', d, s + [(v, 'int')])}; _ -> {i()} end)"
        if k == 22:
            x, a = self.new(), self.new()
            return f"fold(fun({x}, {a}) -> {self.expr('int', d, s + [(x, 'int'), (a, 'int')])} end, {i()}, {self.expr('list', d, s)})"
        if k == 23: return f"bit_size({self.expr('bin', d, s)})"
        if k == 24: return f"trunc({self.expr('float', d, s)})"
        return self.pick(f"many_args({', '.join(i() for _ in range(3))}, 4, 5, {i()}, 7, 8, {i()}, 10, 11)", f"(fun(Q) -> Q + {i()} end)({i()})")

    def e_more(self, d, s):
        """Shapes that the others do not make: wide tuples, fields whose size is a variable, texts, deep recursion, tuples of tuples."""
        i, k = lambda: self.expr("int", d, s), self.r.randrange(8)
        a, b, c, t = (self.new() for _ in range(4))
        scope = s + [(a, "int"), (b, "int"), (c, "int")]
        if k == 0:
            n = self.r.randint(4, 9)
            at = self.r.sample(range(n), 3)
            names = {at[0]: a, at[1]: b, at[2]: c}
            return f"(case id({{{', '.join(i() for _ in range(n))}}}) of {{{', '.join(names.get(x, '_') for x in range(n))}}} -> {a} * 3 + {b} - ({c} bsl 1) + {self.expr('int', d, scope)} end)"
        if k == 1:
            return f"(case {self.expr('bin', d, s)} of <<{a}:4, {b}:{a}/binary, {c}:16, _/bits>> -> {a} + byte_size({b}) + {c}; <<{t}/utf8, _/bits>> -> {t}; <<{a}, {b}:({a} band 7), _/bits>> -> {b}; _ -> {i()} end)"
        if k == 2: return f"(case {self.expr('bin', d, s)} of <<\"text\", {a}, _/bits>> -> {a}; <<1, 2, {b}/binary>> -> byte_size({b}); _ -> {i()} end)"
        if k == 3: return f"depth({self.pick(5, 90, 700)}, {i()})"
        if k == 4:
            return f"(case {{{self.any(d, s)}, {self.any(d, s)}}} of {{{a}, {a}}} -> {i()}; {{{b}, {c}}} when {b} {self.compare()} {c} -> {i()}; _ -> {i()} end)"
        if k == 5: return f"length(text({i()}, {self.pick(0, 3, 200)}, []))"
        if k == 6: return f"byte_size(<<\"a text of some length, longer than three words\", ({i()}):24, ({self.expr('bin', d, s)})/binary, ({i()}):40/little>>)"
        return f"(case id({{{i()}, {{{i()}, {i()}, [{i()}, {i()}]}}, {i()}}}) of {{_, {{_, {a}, [_, {b}]}}, {c}}} when {self.guard(scope)} -> {a} - {b} * 5 + {c} + {self.expr('int', d, scope)}; {{{a}, {{{b}, _, _}}, {c}}} -> {self.expr('int', d, scope)} end)"

    def key(self): return self.pick("a", "tier_one", "5", "b", "tier_two", "ok")

    def e_list(self, d, s):
        i, l, k = lambda: self.expr("int", d, s), lambda: self.expr("list", d, s), self.r.randrange(9)
        if k < 3: return f"[{i()} | {l()}]"
        if k == 3: return f"[{i()}, {i()}]"
        if k == 4: return f"tl({l()})"
        if k == 5: return f"({l()} ++ {l()})"
        if k == 6: return f"rev({l()}, [])"
        x = self.new()
        if k == 7: return f"[{self.expr('int', d, s + [(x, 'int')])} || {x} <- {l()}]"
        return f"[{x} || {x} <- {l()}, {self.guard(s + [(x, 'int')]).replace(';', ',')}]"

    def e_tuple(self, d, s):
        k = self.r.randrange(5)
        if k < 3: return "{" + ", ".join(self.expr(self.pick("int", "int", "atom", "float"), d, s) for _ in range(self.r.randint(1, 5))) + "}"
        if k == 3: return f"setelement({self.pick(1, 2, 3)}, {self.expr('tuple', d, s)}, {self.expr('int', d, s)})"
        t = self.new()
        return f"(case {self.expr('tuple', d, s)} of {{{self.r.choice(ATOMS)}, {t}}} -> {{{t}, {self.expr('int', d, s)}}}; {{_, {t}, _}} -> {{{t}}}; {t} -> {t} end)"

    def e_map(self, d, s):
        i, k = lambda: self.expr("int", d, s), self.r.randrange(6)
        if k < 2: return f"#{{{self.key()} => {i()}, c => {i()}}}"
        if k == 5: return f"grow({self.expr('map', d, s)}, {i()} band 63)"
        return f"({self.expr('map', d, s)})#{{{self.key()} {self.pick('=>', '=>', '=>', ':=')} {i()}}}"

    def e_bin(self, d, s):
        i, b, k = lambda: self.expr("int", d, s), lambda: self.expr("bin", d, s), self.r.randrange(8)
        if k == 0: return f"<<({i()}):8, ({i()}):16/little, ({i()}):{self.pick(3, 5, 13)}, 0:{self.pick(3, 0, 1)}>>"
        if k < 4: return f"<<({b()})/{self.pick('binary', 'bits')}, ({i()}):{self.pick('8', '16', '32/little', '7', '64')}>>"
        if k == 4: return f"<<({b()})/binary, ({b()})/binary>>"
        if k == 5: return f"integer_to_binary({i()})"
        t = self.new()
        if k == 6: return f"(case {b()} of <<_, {t}/binary>> -> {t}; _ -> {b()} end)"
        return f"copies({b()}, {self.pick(1, 3, 40)})"

    def e_float(self, d, s):
        f, k = lambda: self.expr("float", d, s), self.r.randrange(6)
        if k < 3: return f"({f()} {self.pick('+', '-', '*')} {self.pick(f(), f(), self.expr('int', d, s))})"
        if k == 3: return f"({f()} / {self.pick('2.0', '4', f(), self.expr('int', d, s))})"
        if k == 4: return f"float({self.expr('int', d, s)} rem 100000)"
        return f"(- {f()})"

    def e_atom(self, d, s):
        if self.r.random() < 0.6:
            some = self.r.sample(ATOMS, self.r.randint(3, 11))
            return f"(case {self.expr('atom', d, s)} of " + "; ".join(f"{a} -> {self.r.choice(ATOMS)}" for a in some) + f"; _ -> {self.r.choice(ATOMS)} end)"
        return self.leaf("atom")

    def e_bool(self, d, s):
        a = self.any(d, s)
        return self.pick(f"({a} {self.compare()} {self.any(d, s)})", f"is_integer({a})", f"is_float({a})", f"is_list({a})", f"is_tuple({a})", f"is_atom({a})", f"is_map({a})", f"is_binary({a})", f"is_number({a})",
                         f"(not {self.expr('bool', d, s)})", f"({self.expr('bool', d, s)} {self.pick('and', 'or', 'andalso', 'orelse', 'xor')} {self.expr('bool', d, s)})", f"is_function({a}, 1)")

    def compare(self): return self.pick("<", ">", "=<", ">=", "==", "/=", "=:=", "=/=")

    def guard(self, s):
        """A test without side effects, which fails instead of raising."""
        v = lambda k: self.variable(k, s) or self.leaf(k)
        i = lambda: self.pick(v("int"), v("int"), f"({v('int')} + {v('int')})", f"({v('int')} rem {self.pick(2, 3, 5)})", f"length({v('list')})", f"element(1, {v('tuple')})", f"hd({v('list')})", f"byte_size({v('bin')})", str(self.r.randint(-9, 9)))
        one = lambda: self.pick(f"{i()} {self.compare()} {i()}", f"{i()} {self.compare()} {i()}", f"is_integer({v('int')})", f"{v('float')} {self.compare()} {i()}", f"{v('atom')} =:= {self.r.choice(ATOMS)}", f"is_map_key({self.key()}, {v('map')})", f"{v('list')} =:= {v('list')}", f"{v('tuple')} == {v('tuple')}")
        return self.pick(one(), one(), f"{one()}, {one()}", f"{one()}; {one()}", f"not ({one()})")

    def control(self, kind, d, s):
        e, k = lambda more=[]: self.expr(kind, d - 1, s + more), self.r.randrange(8)
        if k < 2: return f"(if {self.guard(s)} -> {e()}; {self.guard(s)} -> {e()}; true -> {e()} end)"
        if k == 2:
            v = self.new()
            return f"(case {self.expr('int', d - 1, s)} of " + "; ".join(f"{n} -> {e()}" for n in self.r.sample(range(-3, 9), self.r.randint(2, 5))) + f"; {v} when {self.guard(s + [(v, 'int')])} -> {e([(v, 'int')])}; _ -> {e()} end)"
        if k == 3:
            c, r = self.new(), self.new()
            return f"(try {e()} catch {self.pick('error', 'throw', c)}:{r} -> {e()} end)"
        if k == 4:
            v = self.new()
            return f"(try {self.any(d - 1, s)} of {v} -> {e()} catch _:_ -> {e()} {self.pick('', 'after id(3) ')}end)"
        if k == 5: return f"(case (catch {self.any(d - 1, s)}) of {{'EXIT', _}} -> {e()}; _ -> {e()} end)"
        if k == 6 and self.r.random() < 0.3: return self.pick(f"throw({self.any(d - 1, s)})", f"error({self.any(d - 1, s)})", f"exit({self.any(d - 1, s)})")
        v = self.new()
        return f"begin {v} = {self.expr('int', d - 1, s)}, {e([(v, 'int')])} end"

    def call(self, kind, d, s):
        f = self.r.choice(self.lower.get(kind) or [None])
        if not f: return self.leaf(kind)
        a = lambda k: self.expr(k, max(0, d - 2), s)
        return f"{f}(N, {a('int')}, {a('int')}, {a('list')}, {a('tuple')}, {a('map')}, {a('bin')}, {a('float')}, {a('atom')})"

    def module(self, functions, calls):
        self.lower, text, kinds = {}, [], ["int", "int", "int", "list", "tuple", "map", "bin", "float", "atom", "bool", "int", "list"]
        parameters = [("A", "int"), ("B", "int"), ("L", "list"), ("T", "tuple"), ("M", "map"), ("S", "bin"), ("F", "float"), ("C", "atom")]
        names = []
        for i in range(functions):
            kind, f = kinds[i % len(kinds)], f"f{i}"
            self.kind = kind
            head = f"{f}(N, A, B, L, T, M, S, F, C)"
            again = lambda: f"{f}(N - 1, {self.expr('int', 1, parameters)}, {self.expr('int', 1, parameters)}, {self.expr('list', 1, parameters)}, {self.expr('tuple', 1, parameters)}, {self.expr('map', 1, parameters)}, {self.expr('bin', 1, parameters)}, {self.expr('float', 1, parameters)}, C)"
            v = self.new()
            clauses = [f"{head} when N =< 0 -> {self.expr(kind, 3, parameters)}", f"{head} when {self.guard(parameters)} -> {self.expr(kind, 4, parameters)}",
                       f"{head} -> {v} = {again()}, {self.expr(kind, 3, parameters + [(v, kind)])}"]
            if self.r.random() < 0.3: clauses[2] = f"{head} -> {again()}"
            if self.r.random() < 0.15: clauses[2] = f"{head} when {self.guard(parameters)} -> {again()}"
            text.append(";\n".join(clauses) + ".")
            self.lower.setdefault(kind, []).append(f)
            names.append(f)
        tries = []
        value = {"int": lambda: str(self.number()), "float": lambda: self.r.choice(["0.0", "1.0", "-1.5", "3.25", "1.0e17", "-0.0", "1.0e300", f"{self.r.random() * 100:.6f}"]), "atom": lambda: self.r.choice(ATOMS)}
        value["list"] = lambda: "[" + ", ".join(value["int"]() for _ in range(self.r.randint(0, 6))) + "]"
        value["tuple"] = lambda: "{" + ", ".join(self.r.choice([value["int"], value["atom"]])() for _ in range(self.r.randint(1, 5))) + "}"
        value["map"] = lambda: "#{" + ", ".join(f"{k} => {value['int']()}" for k in self.r.sample(["a", "b", "tier_one", "tier_two", "5", "ok"], self.r.randint(0, 5))) + "}"
        value["bin"] = lambda: "<<" + ", ".join(str(self.r.randint(0, 255)) for _ in range(self.r.choice([0, 1, 3, 9, 300]))) + ">>"
        for i, f in enumerate(names):
            for _ in range(calls): tries.append(f"  say(fun() -> {f}({self.r.randint(0, 3)}, " + ", ".join(value[k]() for _, k in parameters) + ") end)")
        starts = "".join(f"part{i}() ->\n" + ",\n".join(tries[k:k + 50]) + ".\n" for i, k in enumerate(range(0, len(tries), 50)))
        parts = ", ".join(f"part{i}()" for i in range((len(tries) + 49) // 50))
        return f"""-module({self.name}).
-compile([nowarn_unused_vars, nowarn_unused_function, nowarn_shadow_vars, nowarn_export_all, export_all]).
start() -> {parts}, 0.
{starts}
say(F) -> erlang:display(plain(try {{ok, F()}} catch C:R:S -> {{C, R, S}} end)).
%% The order of a map's pairs is OTP's own affair (it follows the numbers of the atoms), so maps are shown as sorted pairs.
plain([H | T]) -> [plain(H) | plain(T)];
plain(T) when is_tuple(T) -> list_to_tuple(plain(tuple_to_list(T)));
plain(M) when is_map(M) -> {{map, plain(lists:sort(maps:to_list(M)))}};
plain(X) -> X.
id(X) -> X.
fold(_, A, []) -> A;
fold(F, A, [H | T]) -> fold(F, F(H, A), T).
rev([], A) -> A;
rev([H | T], A) -> rev(T, [H | A]).
many_args(A, B, C, _, _, D, _, _, E, X, Y) -> more_args(E, D, C, B, A, X, Y, A - B, 9).
more_args(A, B, C, D, E, X, Y, Z, U) -> A + B * 2 - C + D - E + X * Y - Z + U.
grow(M, 0) -> M;
grow(M, N) -> grow(M#{{N => N * 3}}, N - 1).
copies(B, N) -> copies(B, N, <<>>).
depth(0, A) -> A;
depth(N, A) -> X = {{N, A}}, Y = depth(N - 1, A) + N, element(1, X) + Y - N.
text(_, 0, L) -> L;
text(A, N, L) -> text(A, N - 1, [<<"n", N:16, (N band 3):2, A:14>>, {{N, L =:= [], N * 1.5}} | L]).
copies(_, 0, A) -> A;
copies(B, N, A) -> copies(B, N - 1, <<A/bits, B/bits>>).
""" + "\n".join(text) + "\n"


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--modules", type=int, default=20)
    a.add_argument("--seed", type=int, default=1)
    a.add_argument("--calls", type=int, default=20)
    a.add_argument("--functions", type=int, default=48)
    a.add_argument("--jobs", type=int, default=3)
    a.add_argument("--checks", action="store_true")
    a.add_argument("--eager", action="store_true")
    a.add_argument("--keep")
    a = a.parse_args()
    vm = os.environ["VM"]
    work = tempfile.mkdtemp(prefix="jit-random-")
    try:
        names = [f"rnd_{a.seed + i}" for i in range(a.modules)]
        for i, name in enumerate(names):
            with open(os.path.join(work, name + ".erl"), "w") as f: f.write(Maker(random.Random(a.seed + i), name).module(a.functions, a.calls))
        # The larger matrix keeps one compiler live at a time.
        compile_all = ("[Work(F) || F <- Files]" if os.getenv("HOT_MATRIX") else
                       "Ps = [spawn_monitor(fun() -> Work(F) end) || F <- Files], "
                       "[receive {'DOWN', R, _, _, _} -> ok end || {_, R} <- Ps]")
        code = """Work = fun(F) -> case compile:file(F, [return_errors]) of {ok, _} -> ok; E -> io:format("~s: ~p~n", [F, E]) end end,
            Files = string:lexemes("%s", " "), %s,
            io:format("~s ~s ~s~n", [code:lib_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().""" % (" ".join(names), compile_all)
        *refused, about = subprocess.run(["erl", "-noshell", "-eval", code], cwd=work, stdout=subprocess.PIPE).stdout.decode().strip().split("\n")
        for line in refused[:5]: print("not compiled:", line[:300])
        library, release, version = about.rsplit(" ", 2)
        paths = [x for n in ("erts", "stdlib", "kernel") for p in glob.glob(f"{library}/{n}-*/ebin") for x in ("-pa", p)]

        def ran(command, env=None, limit=100):
            try: done = subprocess.run(command, cwd=work, env={**os.environ, **(env or {})}, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=limit)
            except subprocess.TimeoutExpired: return ["timeout"], None
            spent = reductions(done.stderr.decode("utf8", "replace"))[0] if "--stats" in command else None
            native = re.search(rb"jit: .*", done.stderr)
            return done.stdout.decode("utf8", "replace").replace("\r", "").rstrip("\n").split("\n"), spent, native and native[0].decode()

        def one(i):
            name, r, found, before = names[i], random.Random(a.seed + i), [], []
            # OTP's own compiler refuses some of its own results. Then there is nothing to compare.
            if not os.path.exists(os.path.join(work, name + ".beam")): return 0, [], "", True, []
            # Some of these programs double what they have again and again. OTP ends such a process or takes long, and the module is left out.
            otp = ran(["erl", "+hmax", "8000000", "+hmaxib", "true", "+hmaxel", "false", "-noshell", "-eval", f"{{_, R}} = spawn_monitor({name}, start, []), receive {{'DOWN', R, _, _, killed}} -> io:format(\"too much~n\"), halt(); {{'DOWN', R, _, _, _}} -> halt() end."], limit=6)[0]
            if otp[-1] in ("too much", "timeout"): return 0, [], "", True, []
            how, lines = "", 0
            # At short budgets, align collection points so that native walks
            # see the same remaining budget in both engines.
            for flags in ([], ["--budget", str(r.choice([1, 3, 17, 200])), "--heap", "0"], ["--heap", str(r.choice([0, 0, 50, 700]))]):
                command = [vm, "-pa", work, *paths, "--otp", release, version, "--stats", *flags, name]
                plain = ran(command, {"BLOOM_JIT": "off"})
                for backend in (["on", "check"] if os.getenv("HOT_MATRIX") else ["check" if a.checks else "eager" if a.eager else "on"]):
                    own = ran(command, {"BLOOM_JIT": backend, "BLOOM_JIT_STATS": "1"})
                    if not flags: how += f" {backend}: {own[2]}"
                    if own[0][-1] != "result 0": found.append(f"{name} {flags} {backend}: ended with {own[0][-1][:300]}")
                    elif own[1] != plain[1]: found.append(f"{name} {flags} {backend}: {own[1]} non-collection reductions, the interpreter {plain[1]}")
                    lines += len(otp)
                    for n, (x, y, z) in enumerate(zip(otp, own[0], plain[0])):
                        if x != y: (before if y == z else found).append(f"{name} {flags} {backend} line {n}:\n  OTP  {x[:400]}\n  here {y[:400]}\n  interpreter {'the same' if y == z else z[:400]}")
                        elif y != z: found.append(f"{name} {flags} {backend} line {n}: as OTP, but the interpreter says {z[:400]}")
                    if len(own[0]) != len(otp) + 1: found.append(f"{name} {flags} {backend}: {len(own[0]) - 1} lines instead of {len(otp)}")
            return lines, found, how, False, before

        with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool: done = list(pool.map(one, range(len(names))))
        wrong, before = [w for d in done for w in d[1]], [w for d in done for w in d[4]]
        for w in wrong[:12] + before[:3]: print(w)
        entered = [int(n) for d in done for n in re.findall(r"entered (\d+) times", d[2])]
        print(f"compiled code was entered {min(entered, default=0)} to {max(entered, default=0)} times in a module")
        out = sum(d[3] for d in done)
        print(f"{sum(n for n, *_ in done)} calls of {len(done) - out} modules compared with OTP {release}, erts {version}: {len(wrong)} differences" + (f", and {len(before)} that the interpreter alone has too" if before else "") + (f". {out} modules left out, which OTP does not compile, or which need too much memory or time there" if out else ""))
        if a.keep and wrong: shutil.copytree(work, a.keep, dirs_exist_ok=True)
        sys.exit(1 if wrong or not any(n for n, *_ in done) else 0)
    finally: shutil.rmtree(work)


if __name__ == "__main__": main()
