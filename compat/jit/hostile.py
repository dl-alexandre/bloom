#!/usr/bin/env python3
"""Files that no compiler writes, and what becomes of them: nothing in them may bring compiled code to touch memory that is not its own.

    VM=path compat/jit/hostile.py [--copies 400] [--seed 1] [--jobs 4]

First the modules of hostile.erl, each of which does one thing that must not be. OTP is asked whether it loads them, and never to run them. This
project's VM runs them without compiled code, with it wherever it can, and with a look at the heap after each stretch of it. Then modules that OTP's
compiler has written and somebody has changed a few bytes of, the same way. What counts as wrong:

- The VM ends by a signal, or compiled code has changed the heap.
- A file is refused that OTP loads, or the other way round. For the copies OTP is not asked.
- A module that the check has something against was compiled.
- Compiled code answers otherwise than the interpreter.
"""
import argparse, concurrent.futures, importlib.util, os, random, re, shutil, struct, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
# These do nothing that has to be found: OTP takes them for what they are, too.
FINE = {"good"}


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--copies", type=int, default=400)
    a.add_argument("--seed", type=int, default=1)
    a.add_argument("--jobs", type=int, default=4)
    a.add_argument("--keep")
    a = a.parse_args()
    vm = os.path.abspath(os.environ["VM"])
    work = tempfile.mkdtemp(prefix="jit-hostile-")
    env = {**{k: v for k, v in os.environ.items() if not k.startswith(("BLEAM_", "BLOOM_"))}, "ERL_CRASH_DUMP": "/dev/null"}
    try:
        subprocess.run(["erlc", "-o", work, os.path.join(HERE, "hostile.erl")], check=True)
        os.mkdir(f"{work}/files")
        about = subprocess.run(["erl", "-noshell", "-pa", work, "-eval", f'hostile:write("{work}/files"), io:format("~s ~s ~s", [code:lib_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().'], check=True, stdout=subprocess.PIPE, env=env).stdout.decode()
        library, release, version = about.rsplit(" ", 2)
        paths = [x for n in ("erts", "stdlib", "kernel") for d in sorted(os.listdir(library)) if d.startswith(n + "-") for x in ("-pa", f"{library}/{d}/ebin")]

        def run(directory, name, how):
            try: done = subprocess.run([vm, "-pa", directory, *paths, "--otp", release, version, name], cwd=work, env={**env, "BLEAM_JIT": how, "BLEAM_JIT_STATS": "1"}, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=int(os.environ.get("LIMIT", 10)))
            except subprocess.TimeoutExpired as e: return "timeout", (e.stdout or b"").decode("utf8", "replace"), ""
            return done.returncode, done.stdout.decode("utf8", "replace"), done.stderr.decode("utf8", "replace")

        def killed(code): return code != "timeout" and (code < 0 or code > 128)

        def judged(directory, name):
            """What is wrong with how one file goes, and whether it was loaded, checked and compiled."""
            wrong, kinds = [], set()
            plain = run(directory, name, "off")
            loaded = not re.search(r"^bleam: .*\.beam: ", plain[2], re.M)
            # Without running it: how much machine code there is for this file.
            made = subprocess.run([vm, "--damage", "1", "0", f"{directory}/{name}.beam"], env={**env, "BLEAM_JIT": "on", "BLEAM_JIT_STATS": "1"}, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if killed(made.returncode): wrong.append(f"{name}: compiling it ends by a signal, {made.returncode}")
            size = re.search(r"(\d+) bytes of machine code", made.stderr.decode())
            none = size is not None and int(size[1]) == 0
            if killed(plain[0]): wrong.append(f"{name}: without compiled code it ends by signal: {plain[0]} {plain[2][-300:]}")
            for how in (("on", "eager", "check") if os.getenv("HOT_MATRIX") else ("eager", "check")):
                own = run(directory, name, how)
                if killed(own[0]): wrong.append(f"{name} {how}: ends by a signal, {own[0]}: {own[2][-300:]}")
                if "changed the heap" in own[2]: wrong.append(f"{name} {how}: {own[2][-300:]}")
                if "timeout" in (own[0], plain[0]): kinds.add("timeout")
                elif own[:2] != plain[:2]: wrong.append(f"{name} {how}: ends with {own[0]} {own[1][-300:]!r}, and without compiled code with {plain[0]} {plain[1][-300:]!r}")
                said = re.search(r"jit: (\d+) modules compiled, \d+ unloaded, (\d+) refused by the check( \(so compiled code has ended\))?", own[2])
                kinds.add("refused" if not loaded else "checked" if none else "stopped" if said and said[3] or own[0] == 101 else "compiled")
                if said and bool(int(said[2])) != (none and loaded): wrong.append(f"{name} {how}: the check says {said[2]}, and there are {size and size[1]} bytes of machine code")
                if said and int(said[2]) and not said[3]: wrong.append(f"{name} {how}: compiled code goes on beside a module that the check has refused")
            return wrong, loaded, kinds, plain

        names = [line.split("\t")[0] for line in open(f"{work}/files/list")]
        told = dict(line.rstrip("\n").split("\t") for line in open(f"{work}/files/list"))

        def handmade(name):
            wrong, loaded, kinds, plain = judged(f"{work}/files", name)
            otp = subprocess.run(["erl", "-noshell", "-eval", f'{{ok, B}} = file:read_file("{work}/files/{name}.beam"), io:format("~nsays ~w~n", [element(1, code:load_binary({name}, "{name}", B))]), halt().'], env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60).stdout.decode()
            takes = "says module" in otp
            if takes != loaded: wrong.append(f"{name}: OTP {'loads' if takes else 'refuses'} it, and here it is {'loaded' if loaded else 'refused'}: {(plain[1] + plain[2])[-200:]}")
            if (kinds == {"compiled"}) != (name in FINE): wrong.append(f"{name}: {', '.join(kinds)}")
            return name, wrong, takes, kinds, plain[0]

        with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool: done = list(pool.map(handmade, names))
        wrong = [w for d in done for w in d[1]]
        words = {"refused": "not loaded", "checked": "never compiled", "stopped": "stopped while it ran", "compiled": "compiled", "timeout": "does not end"}
        for name, _, takes, kinds, code in done: print(f"{name:18}{told[name]:75}OTP {'loads it  ' if takes else 'refuses it'} here: {', '.join(sorted(words[k] for k in kinds))}{'' if code in (0, 1) else f', status {code}'}")

        # Damage, in modules of the random programs: they use most instructions, and end soon.
        spec = importlib.util.spec_from_file_location("differential", os.path.join(HERE, "differential.py"))
        differential = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(differential)
        good = []
        for i in range(6):
            name = f"rnd_{a.seed + i}"
            with open(f"{work}/{name}.erl", "w") as f: f.write(differential.Maker(random.Random(a.seed + i), name).module(24, 4))
            if subprocess.run(["erlc", "-W0", "-o", work, f"{work}/{name}.erl"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env).returncode == 0: good.append(name)

        def code_of(file):
            at = 12
            while at < len(file):
                tag, size = file[at:at + 4], struct.unpack(">I", file[at + 4:at + 8])[0]
                if tag == b"Code": return at + 8 + 20, at + 8 + size
                at += 8 + (size + 3) // 4 * 4

        def copy(i):
            r = random.Random(a.seed * 1000003 + i)
            name = r.choice(good)
            file = bytearray(open(f"{work}/{name}.beam", "rb").read())
            start, end = code_of(file)
            for _ in range(r.choice([1, 1, 1, 2, 4])):
                at = r.randrange(start, end)
                # Another number of the same kind makes more files that load than another byte does.
                file[at] = (file[at] & 0x0f | r.randrange(16) << 4) if r.random() < 0.7 else r.randrange(256)
            directory = f"{work}/copy{i}"
            os.mkdir(directory)
            with open(f"{directory}/{name}.beam", "wb") as f: f.write(file)
            found, loaded, kinds, plain = judged(directory, name)
            if found and a.keep: shutil.copytree(directory, f"{a.keep}/copy{i}", dirs_exist_ok=True)
            shutil.rmtree(directory)
            return [f"copy {i} of {w}" for w in found], loaded, kinds, plain[0]

        with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool: copies = list(pool.map(copy, range(a.copies)))
        wrong += [w for d in copies for w in d[0]]
        for w in wrong[:25]: print("WRONG", w[:900])
        count = lambda kind: sum(kind in d[2] for d in copies)
        print(f"{len(done)} modules made by hand, compared with OTP {release}, erts {version}")
        print(f"{len(copies)} damaged copies: {count('refused')} not loaded, {count('checked')} never compiled, {count('stopped')} stopped while they ran, {count('compiled')} compiled, {count('timeout')} do not end")
        print(f"{len(wrong)} wrong")
        sys.exit(1 if wrong else 0)
    finally: shutil.rmtree(work)


if __name__ == "__main__": main()
