%% I7, I11. Run each case in a fresh VM. The destructor writes its own result.
-module(ending).
-export([destructor/0, failed_load/0, make/0]).
-nifs([make/0]).

make() -> erlang:nif_error(not_loaded).

destructor() ->
    ok = erlang:load_nif("./ending", 0),
    ok = make(),
    pause().

failed_load() ->
    {Pid, M} = spawn_monitor(fun() ->
        {error, {load, _}} = erlang:load_nif("./ending", 1)
    end),
    receive {'DOWN', M, process, Pid, Why} -> normal = Why end,
    pause().

pause() -> erlang:garbage_collect(), receive after 100 -> ok end.
