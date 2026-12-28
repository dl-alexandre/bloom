"""I9. The writer waits for an Erlang timer while prim_file blocks on the FIFO."""
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile

program = """
io:format("ready~n"),
Parent = self(),
spawn(fun() ->
    Parent ! ready,
    {ok,F} = file:open("pipe",[read,raw,binary]),
    {ok,<<42>>} = file:read(F,1),
    ok = file:close(F),
    Parent ! done
end),
receive ready -> ok end,
receive after 20 -> io:format("tick~n") end,
receive done -> halt() after 5000 -> halt(1) end.
"""
root = Path(subprocess.check_output(["erl","-noshell","-eval","io:put_chars(code:root_dir()),halt()."], text=True))
with tempfile.TemporaryDirectory() as d:
    own = Path(d) / "own"
    script = Path(__file__).resolve().parents[3] / "scripts/otp.sh"
    subprocess.run([script,root,Path(sys.argv[1]).resolve(),own], check=True)
    os.mkfifo(Path(d) / "pipe")
    for runtime in [root,own]:
        p = subprocess.Popen([runtime/"bin/erl","+S","1:1","-noshell","-eval",program],
                             cwd=d, stdout=subprocess.PIPE, text=True)
        try:
            assert select.select([p.stdout],[],[],60)[0], "boot timed out"
            assert p.stdout.readline().strip() == "ready"
            assert select.select([p.stdout],[],[],5)[0], "timer blocked by file open"
            assert p.stdout.readline().strip() == "tick"
            with open(Path(d) / "pipe","r+b",buffering=0) as writer:
                writer.write(b"*")
                assert p.wait(timeout=8) == 0
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
print("Timer fired during a blocking prim_file open on both runtimes")
