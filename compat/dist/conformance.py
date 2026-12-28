"""I3, I6, I7, I10, I11. Compare isolated local distribution transitions."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import subprocess as sp
import sys
import tempfile

HERE = Path(__file__).resolve().parent
SLOW = int(os.environ.get("SLOW", "1"))
CASES = ("busy_loss sized backpressure channel a1 a2 a3 killed abandon a4 a5 b1 cross b2 b3 owners b4 alias_pid "
         "link_arity unlink_zero unlink_large unlink_max monitor_target "
         "spawn_flags foreign_local compressed kernel_owner old_leader "
         "late_unlink late_dead queued_link monitor_pid spawn_loss link_third "
         "link_old exit_third exit_old exit2_third exit2_old monitor_third "
         "demonitor_third monitor_old unlink_third ack_third monitor_local "
         "monitor_old_watcher spawn_old spawn_module spawn_function spawn_large "
         "old_sender old_exit2 old_unlink unlink_old ack_old ack_zero "
         "old_monitor down_remote_ref spawn_old_ref spawn_max spawn_local "
         "local_events "
         "down_info "
         "passive "
         "node_options "
         "kernel_shutdown "
         "spawn_unsupported "
         "creation_held "
         "creation_wrap "
         "creation_min "
         "unnamed previous_pid watch_ref stale_ref_flags stale_parent spawn_other").split()


def main(root, vm, cases):
    erts = next(root.glob("erts-*/bin"))
    with tempfile.TemporaryDirectory() as td:
        build = Path(td)
        env = dict(PATH=f"{root}/bin:/usr/bin:/bin", ERL_CRASH_DUMP="/dev/null",
                   LANG="C.UTF-8", HOME=td, TMPDIR=td, ROOTDIR=str(root),
                   EMU="beam", PROGNAME="erl")
        for name in ("inet_gethost", "erl_child_setup"):
            (build / name).symlink_to(erts / name)
        (build / "beam.smp").symlink_to(vm)
        sp.run([root / "bin/erlc", "+deterministic", "+export_all", "-o", build,
                HERE / "conformance.erl", HERE.parents[1] / "vm/dist/bloom_dist.erl"],
               env=dict(env, ERL_FLAGS="+S 2:2"), check=True)

        def test(engine, case):
            bindir = build if engine == "bloom" else erts
            try:
                proc = sp.run([erts / "erlexec", "+S", "2:2", "-noshell", "-noinput",
                               "-nocookie", "-pa", build, "-s", "conformance", "main",
                               engine, case], cwd=td, env=dict(env, BINDIR=str(bindir)),
                              stdout=sp.PIPE, stderr=sp.STDOUT, timeout=12 * SLOW)
            except sp.TimeoutExpired:
                return "timeout"
            lines = [s[7:] for s in proc.stdout.decode(errors="replace").splitlines()
                     if s.startswith("RESULT ")]
            if proc.returncode or len(lines) != 1 or not lines[0].startswith(case + " "):
                return f"failed {proc.returncode} {lines}"
            return lines[0]

        if "foreign_local" in cases:
            for engine in ("stock", "bloom"):
                # The local form belongs to a different emulator instance.
                assert test(engine, "produce") == "produce ok"
        failed = 0
        with ThreadPoolExecutor(4) as pool:
            pairs = [(case, pool.submit(test, "stock", case), pool.submit(test, "bloom", case))
                     for case in cases]
            for case, expected, actual in pairs:
                want, got = expected.result(), actual.result()
                ok = want.startswith(case + " ") and got == want
                print("PASS" if ok else "FAIL", "stock", want, "bloom", got, flush=True)
                failed += not ok
        return int(failed != 0)


if __name__ == "__main__":
    raise SystemExit(main(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(),
                          sys.argv[3:] or CASES))
