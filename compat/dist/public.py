"""Compare public calls against the installed kernel in an isolated IPv4 namespace."""
from pathlib import Path
import argparse
import os
import secrets
import socket
import subprocess as sp
import tempfile

HERE = Path(__file__).resolve().parent
LOOP = "127.0.0.1"


def probes(host, port):
    yield "hostname", ["-name", "test@" + host], "is_alive()"
    yield "short", ["-sname", "test"], "net_kernel:longnames()"
    yield "dynamic", ["-name", "undefined@" + host], "maps:get(name_type,net_kernel:get_state())"
    named = ["-name", "test@" + host]
    yield "range", [*named, "-kernel", "inet_dist_listen_min", port,
                    "inet_dist_listen_max", port], (
        "lists:any(fun(P) -> erlang:port_info(P,name) =:= {name,\"tcp_inet\"} "
        "andalso inet:sockname(P) =:= {ok,{{127,0,0,1}," + port + "}} end,erlang:ports())")
    yield "options", named, "net_kernel:setopts(new,[{nodelay,true}])"
    yield "legacy", [], (
        "begin A=binary_to_term(<<131,101,119,1,120,4711:32,2>>),"
        "B=binary_to_term(<<131,90,3:16,119,1,120,2:32,4711:32,0:64>>),"
        "{A=:=B,maps:get(B,#{A=>ok})} end")
    yield "pid_range", [], (
        "begin B=atom_to_binary(node()),C=erlang:system_info(creation),"
        "try binary_to_term(<<131,88,119,(byte_size(B)),B/binary,(1 bsl 28):32,17:32,C:32>>) "
        "of _ -> accepted catch error:badarg -> rejected end end")
    yield "clock", ["+C", "single_time_warp"], (
        "begin R=monitor(time_offset,clock_service,[{alias,demonitor}]),"
        "T=erlang:system_flag(time_offset,finalize),"
        "receive {'CHANGE',R,time_offset,clock_service,V} -> "
        "{T,is_integer(V),erlang:system_info(time_offset),demonitor(R)} "
        "after 1000 -> timeout end end")
    yield "busy", [], (
        "begin Old=erlang:system_monitor(self(),[busy_dist_port]),"
        "{Old,erlang:system_monitor()=:={self(),[busy_dist_port]},"
        "erlang:system_monitor(undefined)=:={self(),[busy_dist_port]}} end")
    yield "async", ["+pad", "false", "+pad", "true"], (
        "{erlang:system_info(async_dist),process_info(self(),async_dist),"
        "process_flag(async_dist,false)}")
    yield "old_range", [], (
        "try binary_to_term(<<131,114,1:16,119,1,120,1,(1 bsl 18):32>>) "
        "of _ -> accepted catch error:badarg -> rejected end")
    for level in ("i", "w", "e"):
        yield "warning_" + level, ["+W", level], "error_logger:warning_map()"
    yield "embedded", [*named, "-mode", "embedded"], "is_alive()"
    yield "first_mode", [*named, "-mode", "embedded", "-mode", "interactive"], "code:get_mode()"
    yield "allocations", [], (
        "case instrument:allocations() of {ok,{128,N,M}} -> "
        "{is_integer(N),N >= 0,is_map(M)}; Other -> Other end")
    yield "count", ["+P", "1024"], (
        "begin {ok,S}=gen_tcp:listen(0,[{ip,{127,0,0,1}}]),"
        "Equal=erlang:system_info(process_count)=:=length(processes()),"
        "gen_tcp:close(S),Equal end")
    yield "priority", [*named, "-kernel", "inet_dist_listen_options", "[{priority,1}]"], (
        "lists:any(fun(P) -> erlang:port_info(P,name) =:= {name,\"tcp_inet\"} "
        "andalso inet:getopts(P,[priority]) =:= {ok,[{priority,1}]} end,erlang:ports())")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("otp", type=Path)
    parser.add_argument("vm", type=Path)
    parser.add_argument("--jit", choices=["off", "on"], default="off")
    parser.add_argument("--schedulers", default="2")
    args = parser.parse_args()
    otp = args.otp.resolve()
    erts = next(otp.glob("erts-*/bin"))
    with tempfile.TemporaryDirectory() as td:
        work = Path(td)
        for name in ("inet_gethost", "erl_child_setup"):
            (work / name).symlink_to(erts / name)
        (work / "beam.smp").symlink_to(args.vm.resolve())
        key = work / ".erlang.cookie"
        key.write_text(secrets.token_hex(24))
        key.chmod(0o400)
        host = secrets.token_hex(6) + ".test"
        rc = work / "inetrc"
        rc.write_text('{lookup,[file]}.\n{host,{127,0,0,1},["' + host + '"]}.\n')
        env = dict(HOME=td, TMPDIR=td, ROOTDIR=str(otp), EMU="beam", PROGNAME="erl",
                   PATH=f"{otp}/bin:/usr/bin:/bin", ERL_CRASH_DUMP="/dev/null",
                   ERL_INETRC=str(rc), BLOOM_JIT=args.jit, ERL_FLAGS="+S " + args.schedulers)
        sp.run([otp / "bin/erlc", "+deterministic", "-o", work,
                HERE.parents[1] / "vm/dist/bloom_dist.erl"], env=env, check=True)
        with socket.socket() as sock:
            sock.bind((LOOP, 0))
            port = str(sock.getsockname()[1])
        env["ERL_EPMD_PORT"] = port
        epmd = sp.Popen([otp / "bin/epmd", "-address", LOOP, "-port", port], env=env)
        failed = 0
        try:
            with socket.socket() as sock:
                sock.bind((LOOP, 0))
                listen = str(sock.getsockname()[1])
            for label, flags, expr in probes(host, listen):
                results = []
                for bloom in (False, True):
                    carrier = ["-proto_dist", "bloom"] if bloom else []
                    cmd = [erts / "erlexec", "-noshell", "-noinput", "-pa", work,
                           "-kernel", "inet_dist_use_interface", "{127,0,0,1}",
                           *carrier, *flags, "-eval", 'io:format("RESULT ~w~n",[' + expr + ']),halt().']
                    p = sp.run(cmd, cwd=work, env=dict(env, BINDIR=str(work if bloom else erts)),
                               capture_output=True, timeout=20)
                    lines = [x for x in p.stdout.splitlines() if x.startswith(b"RESULT ")]
                    results.append(lines[0] if p.returncode == 0 and len(lines) == 1 else None)
                ok = results[0] is not None and results[0] == results[1]
                print("PASS" if ok else "FAIL", label)
                failed += not ok
        finally:
            epmd.terminate()
            epmd.wait()
        return int(bool(failed))


if __name__ == "__main__":
    raise SystemExit(main())
