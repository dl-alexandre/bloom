#!/usr/bin/env python3
"""Runs the actor benchmarks and writes raw samples and a summary to bench/out/.

Standard library only. macOS only for now, because the memory footprint is read with
proc_pid_rusage. README.md says what each workload compares and what it does not.

To add a subject, give it an entry in SUBJECTS and in the `variants` of the points it can run.
"""
import argparse
import ctypes
import datetime
import json
import os
import pathlib
import platform
import re
import statistics
import subprocess
import sys
import threading
import time

BENCH = pathlib.Path(__file__).resolve().parent
ROOT = BENCH.parent
OUT = BENCH / "out"
MINSTD, PRIME = 48271, 2147483647

OTP_VERSION = "28.5"
# One scheduler of each kind and no busy waiting: one core on both sides. `+IOs false` matters: with a
# single scheduler online the emulator otherwise polls for I/O with a system call between turns. The
# subject `beam-polling` runs workload 4 without it, to show the difference (README.md, "Flags").
BEAM_ONE_CORE = ["+S", "1:1", "+SDcpu", "1:1", "+SDio", "1", "+IOs", "false",
                 "+sbwt", "none", "+sbwtdcpu", "none", "+sbwtdio", "none"]


def find_otp():
    """The directory with erl and erlc: $BENCH_OTP_BIN, else the pinned version from mise or asdf.

    Never whatever is first in PATH: results from two versions of OTP must not be mixed unseen."""
    given = os.environ.get("BENCH_OTP_BIN")
    if given:
        return pathlib.Path(given)
    for installs in (".local/share/mise/installs", ".asdf/installs"):
        found = pathlib.Path.home() / installs / "erlang" / OTP_VERSION / "bin"
        if (found / "erl").exists():
            return found
    sys.exit(f"bench: OTP {OTP_VERSION} not found; set BENCH_OTP_BIN to the directory that holds erl and erlc")


sys.path.insert(0, str(ROOT / "scripts"))
from gate import gate
OTP = None


def blood(engine):
    return lambda workload, params: [str(OUT / "bench"), engine, workload] + params


def beam(flags):
    return lambda workload, params: (
        [str(OTP / "erl")] + flags + ["-noshell", "-pa", str(OUT / "ebin"), "-run", "bench", "main", workload] + params)


# `context` subjects run once per point, are listed apart and are never compared.
SUBJECTS = {
    "blood-native": {"argv": blood("native"), "context": False},
    "blood-guest": {"argv": blood("guest"), "context": False},
    "beam": {"argv": beam(BEAM_ONE_CORE), "context": False},
    "beam-default": {"argv": beam([]), "context": True},
    "beam-polling": {"argv": beam([f for f in BEAM_ONE_CORE if f not in ("+IOs", "false")]), "context": True},
}
PING = {name: {"": {}} for name in SUBJECTS}
ALL = {name: v for name, v in PING.items() if name != "beam-polling"}
# The guest interpreter has no clock and no supervisor.
NO_GUEST = {name: v for name, v in ALL.items() if name != "blood-guest"}


def variants(**kinds):
    """Variants of a point per subject. beam-default always runs what beam runs."""
    out = {name.replace("_", "-"): v for name, v in kinds.items()}
    if "beam" in out:
        out["beam-default"] = out["beam"]
    return out


class Point:
    """One size of one workload. `scale` is the number of actors, for the memory estimate."""

    def __init__(self, workload, label, params, runs=None, scale=1):
        self.workload, self.label, self.params, self.scale = workload, label, params, scale
        self.variants = runs or ALL


def human(n):
    return f"{n // 1000000}M" if n % 1000000 == 0 else f"{n // 1000}k" if n % 1000 == 0 else str(n)


def plan(quick):
    """Every point, smallest size first, so that a size can be judged by the one before it."""
    points = []
    sizes = [1000, 10000] if quick else [1000, 10000, 100000, 1000000]
    for n in sizes:
        points.append(Point("lifecycle", f"{human(n)} actors", {"n": n}, scale=n))
    for n in sizes:
        points.append(Point("memory", f"{human(n)} actors", {"n": n}, variants(
            blood_native={"": {}}, blood_guest={"": {}}, beam={"": {"mode": "plain"}, "hibernated": {"mode": "hibernate"}}), scale=n))
    for idle in [0] if quick else [0, 100000]:
        points.append(Point("ping", f"{human(idle)} idle beside" if idle else "alone",
                            {"idle": idle, "sends": 2000, "batches": 100 if quick else 1000}, PING, scale=idle))
    total = 200000 if quick else 4000000
    for shuffled in [1] if quick else [0, 1]:
        for n in sizes:
            points.append(Point("ring", f"{human(n)} actors, {'shuffled' if shuffled else 'in order'}",
                                {"n": n, "hops": max(2, total // n), "rounds": 1, "shuffled": shuffled}, scale=n))
    for rows in [1000] if quick else [1000, 10000]:
        slow = {"sends": 200, "batches": 20 if quick else 100}
        fast = {"sends": 2000, "batches": 50 if quick else 500}
        points.append(Point("large", f"{human(rows)} rows", {"rows": rows, "idle": 0}, variants(
            blood_native={"move": {"kind": "move", **fast}, "deep copy": {"kind": "deep-copy", **slow}},
            blood_guest={"list": {"kind": "list", **slow}},
            beam={"list": {"kind": "list", **slow}, "binary": {"kind": "binary", **fast},
                  "literal": {"kind": "literal", **fast}})))
    crowd = {"work": 64, "warm": 10000, "slice": 100000}
    plain = variants(blood_native={"": {}}, beam={"": {"priority": "normal"}})
    for small, greedy in [(1000, 10)] if quick else [(1000, 1), (1000, 10), (1000, 100), (100000, 10)]:
        points.append(Point("fairness", f"{greedy} greedy, {human(small)} small",
                            {**crowd, "small": small, "greedy": greedy, "burst": 10, "measure": "delay",
                             "samples": 500 if quick else 200000 // max(greedy, 10)}, plain, scale=small))
    # A step that does 100 000 iterations and does not say so with `charge`. Only the BEAM can cut it.
    points.append(Point("fairness", "1 greedy with long steps, 1k small",
                        {"work": 100000, "warm": 64, "slice": 64, "small": 1000, "greedy": 1, "burst": 10,
                         "measure": "delay", "samples": 50 if quick else 200}, plain, scale=1000))
    both = variants(blood_native={"": {}}, beam={"": {"priority": "normal"}, "high priority": {"priority": "high"}})
    for greedy in [8] if quick else [1, 8, 64]:
        points.append(Point("saturation", f"{greedy} greedy",
                            {**crowd, "small": 1, "greedy": greedy, "burst": 1, "measure": "round_trip",
                             "samples": 300 if quick else max(1500, 40000 // max(greedy, 4))}, both))
    for children, restarts in [(10, 1000)] if quick else [(1, 1000), (1, 10000), (1000, 1000)]:
        points.append(Point("recovery", f"{human(children) if children >= 1000 else children} children, {human(restarts)} restarts",
                            {"children": children, "restarts": restarts}, NO_GUEST))
    for live in [1000] if quick else [1000, 10000, 100000]:
        points.append(Point("churn", f"{human(live)} live",
                            {"live": live, "generations": (100000 if quick else 1000000) // live, "segments": 4 if quick else 10},
                            scale=live))
    return points


# fairness and saturation are one program with different parameters.
PROGRAM = {"fairness": "crowd", "saturation": "crowd"}


def expected(point, params):
    """What the checks must say if every message, start and end that was asked for happened."""
    p = {k: int(v) for k, v in params.items() if str(v).isdigit()}
    w = point.workload
    if w == "lifecycle":
        return {"live_cold": p["n"], "live_warm": p["n"], "live_after": 0}
    if w == "memory":
        return {"live": p["n"]}
    if w in ("ping", "large"):
        return {"seen": p["sends"] * (p["batches"] + p["batches"] // 10 + 1)}
    if w == "ring":
        return {"token_sum": p["n"] * (p["n"] - 1) // 2 * (3 + p["rounds"] * (p["hops"] + 1))}
    if w in ("fairness", "saturation"):
        return {"samples": -(-p["samples"] // p["burst"]) * p["burst"]}
    if w == "recovery":
        return {"restarts": p["restarts"]}
    if w == "churn":
        return {"born": p["live"] * p["generations"] * (p["segments"] + 1), "live": p["live"]}
    return {}


# ---- the process and its memory, seen from outside

class RusageInfoV4(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
        "user_time system_time pkg_idle_wkups interrupt_wkups pageins wired_size resident_size phys_footprint "
        "proc_start_abstime proc_exit_abstime child_user_time child_system_time child_pkg_idle_wkups "
        "child_interrupt_wkups child_pageins child_elapsed_abstime diskio_bytesread diskio_byteswritten "
        "cpu_time_qos_default cpu_time_qos_maintenance cpu_time_qos_background cpu_time_qos_utility "
        "cpu_time_qos_legacy cpu_time_qos_user_initiated cpu_time_qos_user_interactive billed_system_time "
        "serviced_system_time logical_writes lifetime_max_phys_footprint instructions cycles billed_energy "
        "serviced_energy interval_max_phys_footprint runnable_time").split()]


class Timebase(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


def libc():
    if sys.platform != "darwin":
        sys.exit("bench: only macOS is supported: the memory footprint is read with proc_pid_rusage")
    return ctypes.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)


TIMEBASE = Timebase()


def usage(pid):
    """Footprint in bytes: dirty and compressed memory, what Activity Monitor calls Memory. None if gone."""
    info = RusageInfoV4()
    if LIBC.proc_pid_rusage(pid, 4, ctypes.byref(info)) != 0:
        return None
    cpu_ns = (info.user_time + info.system_time) * TIMEBASE.numer / TIMEBASE.denom
    return {"footprint": info.phys_footprint, "peak": info.lifetime_max_phys_footprint,
            "instructions": info.instructions, "cycles": info.cycles, "cpu_ns": round(cpu_ns)}


def output(*argv):
    try:
        return subprocess.run(argv, capture_output=True, text=True, timeout=20, cwd=ROOT).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def vm_stat():
    text = output("vm_stat")
    page = int(re.search(r"page size of (\d+)", text).group(1))
    return page, {k: int(v) for k, v in re.findall(r'"?([\w -]+)"?:\s+(\d+)\.', text)}


def available_memory():
    page, s = vm_stat()
    return page * sum(s.get(k, 0) for k in ("Pages free", "Pages inactive", "Pages speculative", "Pages purgeable"))


def run_once(argv, limit, timeout):
    """Runs one program to its end. Answers its lines as a record, or an `error`."""
    record = {"values": [], "dists": [], "marks": [], "checks": {}, "lcg": [], "infos": {}}
    child = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=ROOT)
    stopped = threading.Event()
    killed = []

    def guard():
        deadline = time.monotonic() + timeout
        while not stopped.wait(0.1):
            now = usage(child.pid)
            if now and now["footprint"] > limit:
                killed.append(f"used {now['footprint'] >> 20} MB, more than the limit of {limit >> 20} MB")
            elif time.monotonic() > deadline:
                killed.append(f"ran longer than {timeout} s")
            else:
                continue
            child.kill()
            return

    watcher = threading.Thread(target=guard)
    watcher.start()
    finished = False
    try:
        for raw in child.stdout:
            word, *rest = raw.decode().split()
            if word == "mark":
                record["marks"].append({"label": rest[0], **(usage(child.pid) or {})})
                child.stdin.write(b"\n")
                child.stdin.flush()
            elif word == "value":
                record["values"].append({"name": rest[0], "unit": rest[1], "per": int(rest[2]), "total": int(rest[3])})
            elif word == "dist":
                record["dists"].append({"name": rest[0], "unit": rest[1], "per": int(rest[2]), "samples": [int(x) for x in rest[3:]]})
            elif word == "check":
                record["checks"][rest[0]] = int(rest[1])
            elif word == "lcg":
                record["lcg"].append([int(x) for x in rest])
            elif word == "info":
                record["infos"][rest[0]] = int(rest[1])
            elif word == "done":
                finished = True
    except (BrokenPipeError, ValueError, IndexError) as e:
        killed.append(f"protocol: {e!r}")
        child.kill()
    finally:
        stopped.set()
        watcher.join()
    errors = child.stderr.read().decode()
    code = child.wait()
    if killed:
        record["error"] = killed[0]
    elif code != 0 or not finished:
        record["error"] = f"exit code {code}: {errors.strip()[-500:]}"
    return record


def verify(point, params, record):
    want = expected(point, params)
    for name, value in want.items():
        if record["checks"].get(name) != value:
            return f"check {name}: expected {value}, got {record['checks'].get(name)}"
    for seed, count, x in record["lcg"]:
        if seed * pow(MINSTD, count, PRIME) % PRIME != x:
            return f"the greedy actor with seed {seed} did not do the {count} iterations it claims"
    if point.workload in ("fairness", "saturation") and len(record["lcg"]) != int(params["greedy"]):
        return "a greedy actor did not report its work"
    return None


# ---- building and describing the host

def build():
    OUT.mkdir(exist_ok=True)
    (OUT / "ebin").mkdir(exist_ok=True)
    commands = [[str(ROOT / "scripts/blood"), "build", "bench.main", "-o", str(OUT / "bench")],
                [str(OTP / "erlc"), "-Wall", "-Werror", "-o", str(OUT / "ebin")] + sorted(str(p) for p in (BENCH / "erlang").glob("*.erl"))]
    for argv in commands:
        done = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True)
        if done.returncode != 0:
            sys.exit(f"bench: {shorten(argv)} failed\n{done.stdout}{done.stderr}")
    return [shorten(c) for c in commands]


def shorten(argv):
    """A command line without the paths that say whose machine this is."""
    line = " ".join(argv)
    if OTP is not None:
        line = line.replace(str(OTP) + "/", "")
    return line.replace(str(ROOT) + "/", "").replace(str(pathlib.Path.home()), "~")


def describe_host():
    sysctl = lambda key: output("sysctl", "-n", key)
    otp = OTP.parent
    release = next(iter(sorted((otp / "releases").glob("*/OTP_VERSION"))), None)
    flavor = output(str(OTP / "erl"), "-noshell", "-eval",
                    'io:format("~s ~p", [string:trim(erlang:system_info(system_version)), erlang:system_info(emu_flavor)]), halt().')
    return {
        "os": f"macOS {platform.mac_ver()[0]} {platform.machine()}, Darwin {platform.release()}",
        "cpu": sysctl("machdep.cpu.brand_string"),
        "cores": f"{sysctl('hw.ncpu')} ({sysctl('hw.perflevel0.logicalcpu')} performance, {sysctl('hw.perflevel1.logicalcpu')} efficiency)",
        "ram_bytes": int(sysctl("hw.memsize")),
        "power": (output("pmset", "-g", "batt").splitlines() or ["unknown"])[0],
        "blood": output(str(ROOT / "scripts/blood"), "--version"),
        "clang": (output("clang", "--version").splitlines() or ["unknown"])[0],
        "otp": release.read_text().strip() if release else "unknown",
        "beam": flavor,
        "python": platform.python_version(),
        "commit": output("git", "rev-parse", "HEAD") or "not a git checkout",
        "uncommitted_changes": bool(output("git", "status", "--porcelain")) if output("git", "rev-parse", "HEAD") else "unknown",
    }


# ---- statistics

def percentile(ordered, q):
    """The smallest sample with at least q of all samples at or below it. Never interpolated."""
    return ordered[max(0, -(-len(ordered) * q // 100).__int__() - 1)]


POINTS = [("P50", 50), ("P95", 95), ("P99", 99), ("P99.9", 99.9), ("max", 100)]


def spread(values):
    middle = statistics.median(values)
    return {"median": middle, "min": min(values), "max": max(values), "reps": len(values),
            "spread_percent": round(100 * (max(values) - min(values)) / middle, 1) if middle else 0.0}


def summarise(records):
    """One entry per point, subject, variant and metric. Repetitions become median, min and max."""
    cells = {}

    def put(r, metric, unit, value):
        key = (r["workload"], r["label"], r["subject"], r["variant"], metric)
        cells.setdefault(key, {"unit": unit, "values": []})["values"].append(value)

    pooled = {}
    for r in records:
        if "error" in r or "skipped" in r:
            continue
        for v in r["values"]:
            put(r, v["name"], v["unit"], v["total"] / v["per"])
        for d in r["dists"]:
            ordered = sorted(d["samples"])
            for name, q in POINTS:
                put(r, f"{d['name']} {name}", d["unit"], percentile(ordered, q) / d["per"])
            pool = pooled.setdefault((r["workload"], r["label"], r["subject"], r["variant"], d["name"]), {"per": d["per"], "samples": []})
            pool["samples"] += d["samples"]
        for name, v in r["infos"].items():
            if not name.startswith("clock_"):
                put(r, name, "B", v)
        marks = {m["label"]: m for m in r["marks"]}
        if r["workload"] == "memory":
            n = r["params"]["n"]
            put(r, "footprint", "B", (marks["full"]["footprint"] - marks["base"]["footprint"]) / n)
            put(r, "peak_footprint", "B", (marks["end"]["peak"] - marks["base"]["footprint"]) / n)
            put(r, "runtime_at_rest", "MB", marks["base"]["footprint"] / 1e6)
        for m in r["marks"]:
            if m["label"].startswith("segment-"):
                put(r, f"footprint after {m['label']}", "MB", m["footprint"] / 1e6)
        if r["workload"] == "recovery":
            cycle = next(v for v in r["values"] if v["name"] == "restart_cycle")
            put(r, "restarts_per_second", "1/s", 1e9 * cycle["per"] / cycle["total"])
    rows = []
    for (workload, label, subject, variant, metric), cell in cells.items():
        row = {"workload": workload, "point": label, "subject": subject, "variant": variant, "metric": metric, "unit": cell["unit"], **spread(cell["values"])}
        name, _, q = metric.rpartition(" ")
        pool = pooled.get((workload, label, subject, variant, name))
        if pool and q in dict(POINTS):
            # A percentile needs at least ten samples beyond it, or it is the maximum under another name.
            if q != "max" and len(pool["samples"]) * (100 - dict(POINTS)[q]) < 1000:
                continue
            row["pooled"] = percentile(sorted(pool["samples"]), dict(POINTS)[q]) / pool["per"]
            row["pooled_samples"] = len(pool["samples"])
        rows.append(row)
    return rows


TITLES = [
    ("lifecycle", "1 and 3. Creation and termination, per actor"),
    ("memory", "2. Memory per idle actor"),
    ("ping", "4. Two actors, one small message: time per one-way message (each sample is the mean of a batch)"),
    ("ring", "5. Throughput: every actor of a ring holds a token"),
    ("large", "6. Large messages between two actors: time per one-way message (each sample is the mean of a batch)"),
    ("fairness", "7. Fairness: delay between sending and handling, among greedy actors"),
    ("saturation", "8. Round trip of a request while other actors compute"),
    ("recovery", "9. From a child's failure to its replacement handling a message"),
    ("churn", "10. Churn at a constant population: time per actor started and ended"),
]


def number(x):
    if x == 0:
        return "0"
    if abs(x) >= 1000:
        return f"{x:,.0f}".replace(",", " ")
    return f"{x:.1f}" if abs(x) >= 100 else f"{x:.3g}"


def markdown(meta, rows, problems):
    out = ["# Benchmark results", ""]
    for w in meta["warnings"]:
        out += [f"> **{w}**", ""]
    out += [f"{meta['mode']} mode, {meta['started']}, {meta['seconds']} s. Every cell is the median over the repetitions, "
            "then (min to max). `n` is the number of repetitions, each in its own process.",
            "Percentiles are over the samples of all repetitions together, then (lowest to highest of any one repetition). "
            "A percentile with fewer than ten samples beyond it is left out.", "",
            "Read `bench/README.md` before comparing columns.", "", "| | |", "| --- | --- |"]
    for k, v in meta["host"].items():
        out.append(f"| {k} | {v} |")
    for k in ("load_before", "load_after", "swapouts", "clock_step_ns", "clock_read_ns"):
        out.append(f"| {k} | {meta[k]} |")
    out += ["", "Commands:", "", "```"] + meta["commands"] + ["```", ""]
    if problems:
        out += ["## Skipped and failed", ""] + [f"- {p}" for p in problems] + [""]
    for workload, title in TITLES:
        mine = [r for r in rows if r["workload"] == workload]
        if not mine:
            continue
        for context in (False, True):
            part = [r for r in mine if SUBJECTS[r["subject"]]["context"] == context]
            if not part:
                continue
            out += ["### For context only: one repetition, not comparable" if context else f"## {title}", ""]
            columns = list(dict.fromkeys((r["subject"], r["variant"]) for r in part))
            out.append("| point | metric | unit | " + " | ".join(s + (f" ({v})" if v else "") for s, v in columns) + " |")
            out.append("| --- | --- | --- |" + " ---: |" * len(columns))
            cells = {(r["point"], r["metric"], r["subject"], r["variant"]): r for r in part}
            for point, metric, unit in dict.fromkeys((r["point"], r["metric"], r["unit"]) for r in part):
                line = []
                for s, v in columns:
                    r = cells.get((point, metric, s, v))
                    if r is None:
                        line.append("")
                    elif r["reps"] == 1:
                        line.append(number(r.get("pooled", r["median"])))
                    else:
                        line.append(f"{number(r.get('pooled', r['median']))} ({number(r['min'])} to {number(r['max'])}) n={r['reps']}")
                out.append(f"| {point} | {metric} | {unit} | " + " | ".join(line) + " |")
            out.append("")
    return "\n".join(out)


# ---- the run

def main():
    global OTP, LIBC
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--quick", action="store_true", help="small sizes and 2 repetitions, under a minute, to check that everything works")
    parser.add_argument("--only", help="comma-separated workloads: " + ", ".join(w for w, _ in TITLES))
    parser.add_argument("--subjects", help="comma-separated subjects: " + ", ".join(SUBJECTS))
    parser.add_argument("--reps", type=int, help="repetitions, each in its own process (default 7, or 2 with --quick)")
    parser.add_argument("--max-memory", type=int, metavar="MB", help="skip or stop what needs more (default: 60%% of the memory available before each run)")
    parser.add_argument("--no-build", action="store_true", help="use what is already in bench/out")
    parser.add_argument("--results", metavar="DIR", help="where to write raw.jsonl and the summaries (default bench/out)")
    parser.add_argument("--list", action="store_true", help="print the points and stop")
    parser.add_argument("--resummarise", action="store_true", help="write the summary again from the last raw.jsonl")
    args = parser.parse_args()
    results = pathlib.Path(args.results).resolve() if args.results else OUT
    if args.resummarise:
        # A saved run owns its label. Rebuilding the report runs no VM.
        lines = [json.loads(line) for line in (results / "raw.jsonl").read_text().splitlines()]
        meta = lines[0]["meta"]
        if os.environ.get("BLOOM_JIT", "off") != "off" and not meta.get("experiment"):
            sys.exit("Cannot label an old run with BLOOM_EXPERIMENT. Regenerate its report with BLOOM_JIT off.")
        finish(meta, lines[1:], results)
        return 0
    header = gate()
    OTP = find_otp()
    LIBC = libc()
    LIBC.mach_timebase_info(ctypes.byref(TIMEBASE))
    results.mkdir(parents=True, exist_ok=True)
    points = plan(args.quick)
    known = {w for w, _ in TITLES}
    only = set(args.only.split(",")) if args.only else known
    subjects = args.subjects.split(",") if args.subjects else list(SUBJECTS)
    if not only <= known or not set(subjects) <= set(SUBJECTS):
        parser.error(f"unknown workload or subject; workloads: {', '.join(sorted(known))}; subjects: {', '.join(SUBJECTS)}")
    points = [p for p in points if p.workload in only]
    if args.list:
        for p in points:
            for s, vs in p.variants.items():
                for v, extra in vs.items():
                    print(p.workload, "|", p.label, "|", s, v, "|", {**p.params, **extra})
        return 0
    reps = args.reps or (2 if args.quick else 7)
    built = [] if args.no_build else build()
    before = os.getloadavg()
    swapped = vm_stat()[1].get("Swapouts", 0)
    meta = {"mode": "quick" if args.quick else "full", "started": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
            "reps": reps, "host": describe_host(), "load_before": [round(x, 2) for x in before], "commands": built, "warnings": []}
    if header: meta["experiment"] = header.strip()
    raw = open(results / "raw.jsonl", "w")
    raw.write(json.dumps({"meta": meta}) + "\n")
    records, peaks, floor = [], {}, {}
    start = time.monotonic()

    def keep(record):
        records.append(record)
        raw.write(json.dumps(record) + "\n")
        raw.flush()

    for index, point in enumerate(points):
        runs = [(s, v, extra) for s in subjects for v, extra in point.variants.get(s, {}).items()]
        given_up = set()
        for rep in range(reps):
            # The order turns with each repetition, so that no subject always runs on the warmer machine.
            for subject, variant, extra in runs[rep % len(runs):] + runs[:rep % len(runs)]:
                if (subject, variant) in given_up or (SUBJECTS[subject]["context"] and rep > 0):
                    continue
                params = {**point.params, **extra}
                record = {"workload": point.workload, "label": point.label, "subject": subject, "variant": variant, "rep": rep, "params": params}
                limit = args.max_memory << 20 if args.max_memory else int(available_memory() * 0.6)
                known_peak = peaks.get((point.workload, subject, variant))
                # A run with a scale of 0 has no population to judge a larger one by.
                if known_peak and known_peak[0] > 0:
                    size, peak = known_peak
                    base = floor[subject]
                    need = base + (peak - base) * max(1, point.scale / max(size, 1))
                    if need > limit:
                        given_up.add((subject, variant))
                        keep({**record, "skipped": f"needs about {need / 1e6:.0f} MB going by {human(size)} actors, and {limit / 1e6:.0f} MB may be used"})
                        print(f"  skip {point.workload} {point.label} {subject} {variant}: {records[-1]['skipped']}", flush=True)
                        continue
                argv = SUBJECTS[subject]["argv"](PROGRAM.get(point.workload, point.workload), [f"{k}={v}" for k, v in params.items()])
                began = time.monotonic()
                got = run_once(argv, limit, 120)
                record.update(got, argv=shorten(argv), wall_s=round(time.monotonic() - began, 3), load=round(os.getloadavg()[0], 2))
                if "error" not in record:
                    wrong = verify(point, params, record)
                    if wrong:
                        record["error"] = wrong
                if "error" in record:
                    given_up.add((subject, variant))
                    print(f"  FAILED {point.workload} {point.label} {subject} {variant}: {record['error']}", flush=True)
                else:
                    peak = max(m["peak"] for m in record["marks"])
                    floor[subject] = min(floor.get(subject, peak), peak)
                    if point.scale >= peaks.get((point.workload, subject, variant), (0, 0))[0]:
                        peaks[(point.workload, subject, variant)] = (point.scale, peak)
                keep(record)
        print(f"[{index + 1}/{len(points)}] {time.monotonic() - start:5.0f} s  {point.workload}: {point.label}", flush=True)
    raw.close()

    meta["seconds"] = round(time.monotonic() - start)
    meta["load_after"] = [round(x, 2) for x in os.getloadavg()]
    meta["swapouts"] = vm_stat()[1].get("Swapouts", 0) - swapped
    steps = sorted({r["infos"]["clock_step_ns"] for r in records if "clock_step_ns" in r.get("infos", {})})
    meta["clock_step_ns"] = steps
    reads = {}
    for r in records:
        if "clock_read_ps" in r.get("infos", {}):
            reads.setdefault(r["subject"], []).append(r["infos"]["clock_read_ps"])
    meta["clock_read_ns"] = {s: round(statistics.median(v) / 1000, 1) for s, v in reads.items()}
    lines = (results / "raw.jsonl").read_text().splitlines()
    lines[0] = json.dumps({"meta": meta})
    (results / "raw.jsonl").write_text("\n".join(lines) + "\n")
    finish(meta, records, results)
    return 1 if any("error" in r for r in records) else 0


def finish(meta, records, results):
    """Decides what must be said above the numbers, then writes the summaries."""
    warnings = [meta["experiment"]] if "experiment" in meta else []
    if meta["mode"] == "quick":
        warnings.append("Quick mode checks that the harness works. These numbers are for calibration, not results.")
    if max(meta["load_before"][0], meta["load_after"][0] - 1) > 1.0:
        warnings.append(f"The host was busy (load {meta['load_before'][0]} before, {meta['load_after'][0]} after). These numbers are for calibration, not results.")
    if meta["swapouts"]:
        warnings.append(f"The host wrote {meta['swapouts']} pages to swap during the run. Times and footprints of large sizes are suspect.")
    # An efficiency core runs below 3 GHz on every chip this was written for.
    clocks = [m["cycles"] / m["cpu_ns"] for r in records for m in r.get("marks", [])[-1:] if m.get("cpu_ns")]
    if clocks:
        meta["ghz"] = {"median": round(statistics.median(clocks), 2), "min": round(min(clocks), 2), "max": round(max(clocks), 2)}
        slow = sum(c < 0.85 * max(clocks) for c in clocks)
        if slow:
            warnings.append(f"{slow} of {len(clocks)} runs had a mean clock more than 15% below the fastest ({meta['ghz']['min']} to {meta['ghz']['max']} GHz): they ran partly on efficiency cores or a throttled core.")
    meta["warnings"] = warnings
    problems = [f"{r['workload']}, {r['label']}, {r['subject']} {r['variant']}: {'skipped, ' + r['skipped'] if 'skipped' in r else 'FAILED, ' + r['error']}"
                for r in records if "skipped" in r or "error" in r]
    rows = summarise(records)
    (results / "summary.json").write_text(json.dumps({"meta": meta, "problems": problems, "rows": rows}, indent=1) + "\n")
    (results / "summary.md").write_text(markdown(meta, rows, problems) + "\n")
    print(f"{meta['seconds']} s, {len(records)} runs, {len(problems)} skipped or failed")
    for w in warnings:
        print("warning:", w)
    print(f"wrote raw.jsonl, summary.md and summary.json to {shorten([str(results)])}")


if __name__ == "__main__":
    sys.exit(main())
