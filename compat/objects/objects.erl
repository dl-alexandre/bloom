%% I7, I10, I13. Run with run.py. All modules use the same working directory.
-module(objects).
-export([start/0, twins/0, worker/0, make/0, check/1]).
twins() -> stub.
worker() -> stub.
make() -> stub.
check(_) -> stub.

%% Return only bytes so neither term survives the collection in start/0.
first() ->
    {1, 1, X, Y} = twins(),
    true = X =:= Y,
    1 = check(X),
    1 = check(Y),
    term_to_binary(X).

transfer(Heir, Early) ->
    {P, M} = spawn_monitor(fun() -> receive die -> ok end end),
    T = ets:new(t, case Heir of true -> [{heir, self(), gift}]; false -> [] end),
    Stop = fun() -> P ! die, receive {'DOWN', M, _, _, _} -> ok end end,
    if Early -> Stop(); true -> ok end,
    Sent = try ets:give_away(T, P, data) catch error:badarg -> badarg end,
    if Early -> ok; true -> Stop() end,
    Notice = receive {'ETS-TRANSFER', T, P, gift} -> yes after 0 -> no end,
    Who = case ets:info(T, owner) of
        undefined -> gone;
        I when I =:= self() -> ets:delete(T), mine;
        _ -> other
    end,
    {Sent, Who, Notice}.

race() ->
    Parent = self(),
    F = fun() ->
        Parent ! ready,
        receive go -> ok end,
        R = case probe_load:good() of ok -> ok; {error, {W, _}} -> W end,
        Parent ! {done, R}
    end,
    A = spawn(F), B = spawn(F),
    receive ready -> ok end, receive ready -> ok end,
    A ! go, B ! go,
    X = receive {done, V} -> V end, Y = receive {done, Z} -> Z end,
    if X < Y -> {X, Y, probe_load:ping()}; true -> {Y, X, probe_load:ping()} end.

churn(0) -> ok;
churn(N) ->
    erlang:garbage_collect(),
    make(),
    churn(N - 1).

start() ->
    ok = erlang:load_nif("./objects", 0),
    Bytes = first(),
    churn(20),
    erlang:garbage_collect(),
    Term = make(), Decoded = binary_to_term(Bytes),
    true = Term =:= Decoded,
    1 = check(Term), 1 = check(Decoded),
    1 = worker(),
    {error, {load_failed, _}} = probe_load:missing(),
    {error, {bad_lib, _}} = probe_load:bad(),
    {error, {load, _}} = probe_load:reject(),
    {ok, reload, 42} = race(),
    {badarg, mine, no} = transfer(false, true),
    {badarg, mine, no} = transfer(true, true),
    {true, gone, no} = transfer(false, false),
    {true, mine, yes} = transfer(true, false),
    ok.
