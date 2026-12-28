%% I7, I9. Each entry runs in its own VM.
-module(part).
-export([first/0, flush/0, timeout/0, dump/0, driver/0, emergency/0, late/0, during/0, gone/0, reload/0]).
-export([keep/0, wait_halt/1, delay/1, outside/1]).
keep() -> erlang:nif_error(missing).
wait_halt(_) -> erlang:nif_error(missing).
delay(_) -> erlang:nif_error(missing).
outside(_) -> erlang:nif_error(missing).

loading() ->
    apart(),
    Parent = self(),
    Loader = spawn_opt(fun() -> ok = erlang:load_nif("./part", Parent) end, [{scheduler, 2}, monitor]),
    await(loading),
    Loader.

%% Never on the scheduler of the load or call to come, which is held up, and awake: a message from a library wakes nobody.
apart() -> process_flag(scheduler, 1).
await(What) -> receive What -> ok after 0 -> await(What) end.

%% No halt while the first library of the system asks.
first() ->
    {P, M} = loading(),
    receive {'DOWN', M, process, P, normal} -> halt(7) end.
flush() -> loading(), halt(7).
timeout() -> loading(), halt(7, [{flush_timeout, 50}]).
dump() -> loading(), halt("dump").

%% A turn that has begun before the halt loads a library after everybody was told.
late() ->
    ok = erlang:load_nif("./part", late),
    _ = late:module_info(),
    apart(),
    Parent = self(),
    spawn(fun() -> delay(Parent) end),
    await(delaying),
    spawn_opt(fun() -> ok = wait_halt(Parent), ok = late:load() end, [{scheduler, 2}]),
    await(waiting),
    halt(7).

%% The halt finds a library half loaded.
during() ->
    ok = erlang:load_nif("./part", late),
    _ = slow:module_info(),
    apart(),
    Parent = self(),
    spawn_opt(fun() -> ok = slow:load(Parent) end, [{scheduler, 2}]),
    await(opening),
    halt(7).

%% A new monitor says that a process is gone. A thread that then sends to it must be told the same.
gone() ->
    ok = erlang:load_nif("./part", 0),
    process_flag(scheduler, 1),
    Others = [spawn(fun churn/0) || _ <- [1, 2]],
    case rounds(20000, 0) of
        0 -> ok;
        N -> erlang:display({stale, N})
    end,
    [exit(O, kill) || O <- Others],
    halt(7).

%% Keeps what all share busy, which makes the end of a process take its time.
churn() ->
    true = register(part_churn_name(), self()),
    true = unregister(part_churn_name()),
    churn().
part_churn_name() -> list_to_atom("churn" ++ pid_to_list(self())).

rounds(0, Stale) -> Stale;
rounds(N, Stale) ->
    P = spawn_opt(fun() -> receive stop -> ok end end, [{scheduler, 2}]),
    1 = outside(P),
    P ! stop,
    rounds(N - 1, Stale + until_gone(P)).

until_gone(P) ->
    M = monitor(process, P),
    receive {'DOWN', M, process, P, noproc} -> outside(P);
            {'DOWN', M, process, P, _} -> outside(P)
    after 0 ->
        true = demonitor(M, [flush]),
        case is_process_alive(P) of
            true -> until_gone(P);
            false -> outside(P)
        end
    end.

%% Loading anew runs the start function again, and whoever wants a port meanwhile gets one of the new driver.
reload() ->
    ok = erlang:load_nif("./part", 0),
    {ok, loaded} = erl_ddll:try_load(".", "part", []),
    {ok, pending_driver, M} = erl_ddll:try_load(".", "part", [{reload, pending_driver}, {monitor, pending_driver}]),
    receive after 50 -> ok end,
    Port = open_port({spawn_driver, "part"}, []),
    receive {'UP', M, driver, _, loaded} -> ok end,
    true = port_close(Port),
    halt(7).

driver() ->
    ok = erlang:load_nif("./part", 0),
    {ok, loaded} = erl_ddll:try_load(".", "part", []),
    ok.

emergency() ->
    ok = erlang:load_nif("./part", 0),
    ok = keep(),
    {ok, loaded} = erl_ddll:try_load(".", "part", []),
    P = open_port({spawn_driver, "part"}, []),
    true = is_port(P),
    halt("dump").
