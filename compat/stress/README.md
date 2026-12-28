# Many processes at once

Programs whose answers no order of events may change, run on OTP and on this VM with any number of schedulers. Each of the 34 also checks for itself what must hold: that a row is
seen whole, that a monitor says so once, that messages of one sender stay in order.

```sh
VM=./vm compat/stress/run.py --seeds 1-20 --schedulers 1,2,4,8,56 --jit off,on        # against the erl on PATH
VM=./vm-tsan compat/stress/run.py --schedulers 4 --size 20                            # built with --tsan
compat/stress/dirty.sh ./vm                                                           # functions of libraries that take long
```

| File | What |
| --- | --- |
| `stress.erl` | The programs: rings, spawning, tables, links and exits, selective receive, timers, names, binaries, code that is replaced, ports |
| `run.py` | Runs them and compares. The VM is not asked twice |
| `dirty.erl`, `dirty.c`, `dirty.sh` | A library with functions that compute or wait for long: others go on, and code is loaded meanwhile |
| `scale.erl` | The same work for any number of schedulers, to be timed |
