%% Native functions that take long must hold up nobody else: neither other processes nor the loading of code.
-module(dirty).
-export([start/0, spin/2, nap/2, raises/1, hops/2, tells/2, type/0, dirty_type/0]).
-nifs([spin/2, nap/2, raises/1, hops/2, tells/2, type/0, dirty_type/0]).
-on_load(load/0).
load() -> erlang:load_nif(os:getenv("DIRTY"), 0).
spin(_, _) -> x. nap(_, _) -> x. raises(_) -> x. hops(_, _) -> x. tells(_, _) -> x. type() -> x. dirty_type() -> x.
start() ->
    Me = self(),
    say(types, {type(), dirty_type(), erlang:system_info(dirty_io_schedulers), erlang:system_info(dirty_cpu_schedulers) =:= erlang:system_info(schedulers)}),
    say(results, {spin(5, a), nap(5, <<0:4000>>), catch raises(x), hops(7, [])}),
    %% Ten wait at the same time, and somebody else counts.
    {Us, N} = timer:tc(fun() -> Ps = [spawn_monitor(fun() -> {300, I} = nap(300, I) end) || I <- lists:seq(1, 10)], K = count(200), [receive {'DOWN', R, _, _, normal} -> ok end || {_, R} <- Ps], K end),
    say(waits_together, Us < 900000), say(others_run, N > 20),
    %% Code is loaded while one waits.
    _ = spawn_monitor(fun() -> nap(700, x) end), timer:sleep(50),
    {Load, _} = timer:tc(fun() -> [begin {ok, m, B} = compile:forms([{attribute, 1, module, m}, {attribute, 1, export, [{f, 0}]}, {function, 1, f, 0, [{clause, 1, [], [], [{integer, 1, I}]}]}]), code:purge(m), {module, m} = code:load_binary(m, "m", B), I = m:f() end || I <- lists:seq(1, 10)] end),
    say(loads_meanwhile, Load < 500000), receive {'DOWN', _, _, _, normal} -> ok end,
    %% Messages come in order, also from there.
    [spawn(fun() -> ok = tells(Me, K) end) || K <- [a, b, c, d]],
    say(tells, [[receive {K, _} = M -> M end || _ <- lists:seq(1, 10)] || K <- [a, b, c, d]]),
    %% Whoever is killed meanwhile ends, and others see that.
    {Q, R} = spawn_monitor(fun() -> nap(100, y) end), timer:sleep(20), exit(Q, kill), say(killed, receive {'DOWN', R, _, _, Why} -> Why after 2000 -> alive end),
    say(many, lists:sum([begin {A, S} = spawn_monitor(fun() -> exit(hops(I rem 9, [])) end), receive {'DOWN', S, process, A, L} -> length(L) end end || I <- lists:seq(1, 500)])),
    ok.
count(Ms) -> T = erlang:start_timer(Ms, self(), x), count(T, 0).
count(T, N) -> receive {timeout, T, x} -> N after 0 -> lists:sum(lists:seq(1, 1000)), count(T, N + 1) end.
say(What, X) -> io:format("~p: ~p~n", [What, X]).
