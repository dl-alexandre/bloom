#!/usr/bin/env python3
"""I7, I11. Compare the end of the first process, including a later halt in the same slice.

VM=path python3 compat/otp/init_exit.py
"""
import os, pathlib, subprocess, tempfile

CASES = {
    "signal": "exit(whereis(init), kill)",
    "error": "init ! {1, fetch_loaded}",
    "later": "exit(whereis(init), kill), erlang:yield(), halt(0)",
    "busy": "[spawn(fun Spin() -> Spin() end) || _ <- lists:seq(1, 8)], exit(whereis(init), kill)",
    # init:boot/1 never returns. Use a returning system process for the stock reason.
    "normal": "erts_internal:spawn_system_process(erlang, apply, [fun() -> erlang:display_string(stdout, pid_to_list(self())) end, []])",
}

def main():
    env = dict(os.environ, ERL_CRASH_DUMP_SECONDS="0", ERL_FLAGS="+S 1:1 +SDcpu 1 +SDio 1 +A 1")
    root = subprocess.check_output(["erl", "-noshell", "-eval", 'io:format("~s~n",[code:root_dir()]), halt().'], env=env).decode().splitlines()[-1]
    script = pathlib.Path(__file__).resolve().parents[2] / "scripts/otp.sh"
    bad = 0
    with tempfile.TemporaryDirectory() as d:
        subprocess.run([script, root, os.path.abspath(os.environ["VM"]), d + "/own"], check=True)
        for name, action in CASES.items():
            code = 'erlang:display_string(stderr, "before "), ' + action + ", receive after 3000 -> halt(55) end."
            attempts = []
            for exe in [root + "/bin/erl", d + "/own/bin/erl"]:
                p = subprocess.run([exe, "-noshell", "-kernel", "logger_level", "none", "-eval", code],
                                   cwd=d, env=env, capture_output=True, timeout=20)
                attempts.append((p.returncode, p.stdout, p.stderr))
            print(name, *attempts)
            if name == "normal":
                # The two schedulers assign different pids. Each must print the returning process's own.
                if not all(status == 1 and pid.startswith(b"<0.") and
                           err == b"before System process " + pid + b" terminated: normal\r\n"
                           for status, pid, err in attempts):
                    bad += 1
            elif attempts[0][0] != 1 or attempts[0] != attempts[1]:
                bad += 1
    raise SystemExit(bool(bad))

if __name__ == "__main__":
    main()
