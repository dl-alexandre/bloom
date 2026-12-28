%% I3, I9. Call an already reachable export while load_nif installs it.
-module(active_rows).
-export([start/0, probe/0]).
-nifs([probe/0]).

probe() -> fallback.

start() ->
    Parent = self(),
    P = spawn_opt(fun() ->
        fallback = ?MODULE:probe(),
        Parent ! ready,
        Parent ! {self(),watch()}
    end,[{scheduler,2}]),
    receive ready -> ok after 5000 -> error(no_worker) end,
    ok = erlang:load_nif("./active_rows",0),
    receive
        {P,installed} -> erlang:display(installed);
        {P,Other} -> error(Other)
    after 5000 -> error(no_answer)
    end.

watch() ->
    case ?MODULE:probe() of
        fallback -> watch();
        Status -> Status
    end.
