%% The same amount of work on any number of schedulers: how long it takes. main/0 prints a line for each program, in microseconds, the best of RUNS.
-module(scale).
-export([main/0]).
main() ->
    Runs = list_to_integer(os:getenv("RUNS", "3")),
    [io:format("~s ~b~n", [Name, lists:min([time(F) || _ <- lists:seq(1, Runs)])]) || {Name, F} <- programs(), wanted(Name)], ok.
wanted(N) -> case os:getenv("PROGRAMS") of false -> true; L -> lists:member(atom_to_list(N), string:lexemes(L, ",")) end.
time(F) -> garbage_collect(), A = erlang:monotonic_time(microsecond), F(), erlang:monotonic_time(microsecond) - A.
all(N, F) -> Ps = [spawn_opt(fun() -> F(I) end, [monitor]) || I <- lists:seq(1, N)], [receive {'DOWN', R, _, _, normal} -> ok end || {_, R} <- Ps], ok.
programs() -> [
    %% Computing: nothing in common.
    {compute, fun() -> all(224, fun(_) -> fib(24) end) end},
    %% Lists and maps that are made and dropped: the memory allocator and collections.
    {allocate, fun() -> all(224, fun(I) -> lists:foldl(fun(J, M) -> maps:put(J band 255, lists:seq(1, 20), M) end, #{}, lists:seq(1, 4000 + I)) end) end},
    %% Pairs of processes that talk.
    {pairs, fun() -> all(224, fun(_) -> P = spawn_link(fun echo/0), talk(P, 3000), P ! stop end) end},
    %% Rings of 50 with one message each.
    {rings, fun() -> all(56, fun(_) -> ring(50, 300) end) end},
    %% Many short processes.
    {spawns, fun() -> all(224, fun(_) -> all(400, fun(_) -> ok end) end) end},
    %% Clients of 8 servers.
    {servers, fun() -> Ss = list_to_tuple([spawn_link(fun() -> serve(0) end) || _ <- lists:seq(1, 8)]), all(224, fun(I) -> [call(element(1 + (I + J) rem 8, Ss), J) || J <- lists:seq(1, 1000)] end), [S ! stop || S <- tuple_to_list(Ss)] end},
    %% A table that all read, one that all write to in places of their own, and tables of their own.
    {ets_read, fun() -> T = ets:new(t, [public, {read_concurrency, true}]), ets:insert(T, [{I, I} || I <- lists:seq(1, 1000)]), all(224, fun(_) -> [ets:lookup(T, I rem 1000 + 1) || I <- lists:seq(1, 10000)] end), ets:delete(T) end},
    {ets_write, fun() -> T = ets:new(t, [public, {write_concurrency, true}]), all(224, fun(P) -> [ets:insert(T, {{P, I band 63}, I}) || I <- lists:seq(1, 5000)] end), ets:delete(T) end},
    %% The same with many keys, with both reading and writing, in order, and tables that are found by name.
    {ets_many, fun() -> T = ets:new(t, [public, {write_concurrency, true}, {decentralized_counters, true}]), all(224, fun(P) -> [ets:insert(T, {{P, I}, I}) || I <- lists:seq(1, 3000)] end), ets:delete(T) end},
    {ets_mixed, fun() -> T = ets:new(t, [public, {write_concurrency, auto}, {read_concurrency, true}]), ets:insert(T, [{I, I} || I <- lists:seq(0, 1023)]),
        all(224, fun(P) -> [case (I * 7 + P) rem 10 of 0 -> ets:insert(T, {(I * 37 + P) band 1023, I}); _ -> ets:lookup(T, (I * 31 + P) band 1023) end || I <- lists:seq(1, 8000)] end), ets:delete(T) end},
    {ets_count, fun() -> T = ets:new(t, [public, {write_concurrency, true}]), all(224, fun(P) -> [ets:update_counter(T, (I * 31 + P) band 4095, 1, {0, 0}) || I <- lists:seq(1, 5000)] end), ets:delete(T) end},
    {ets_order, fun() -> T = ets:new(t, [public, ordered_set, {write_concurrency, true}]), all(224, fun(P) -> [ets:insert(T, {{P, I band 63}, I}) || I <- lists:seq(1, 5000)] end), ets:delete(T) end},
    {ets_named, fun() -> Ts = {named_a, named_b, named_c}, [ets:new(N, [public, named_table, {read_concurrency, true}]) || N <- tuple_to_list(Ts)], [ets:insert(N, [{I, I} || I <- lists:seq(1, 1000)]) || N <- tuple_to_list(Ts)],
        all(224, fun(_) -> [ets:lookup(element(1 + I rem 3, Ts), I rem 1000 + 1) || I <- lists:seq(1, 10000)] end), [ets:delete(N) || N <- tuple_to_list(Ts)] end},
    {ets_plain, fun() -> T = ets:new(t, [public]), all(224, fun(P) -> [ets:insert(T, {{P, I band 63}, I}) || I <- lists:seq(1, 5000)] end), ets:delete(T) end},
    {ets_own, fun() -> all(224, fun(_) -> T = ets:new(t, []), [ets:insert(T, {I band 255, I}) || I <- lists:seq(1, 5000)] end) end},
    %% Long binaries that go from process to process.
    {binaries, fun() -> all(224, fun(_) -> P = spawn_link(fun echo/0), B = binary:copy(<<7>>, 20000), [begin P ! {self(), [I | B]}, receive [I | B2] -> byte_size(B2) end end || I <- lists:seq(1, 1000)], P ! stop end) end},
    %% Timeouts that never come.
    {timeouts, fun() -> all(224, fun(_) -> P = spawn_link(fun echo/0), [begin P ! {self(), I}, receive I -> ok after 5000 -> exit(late) end end || I <- lists:seq(1, 2000)], P ! stop end) end}
].
fib(N) when N < 2 -> N; fib(N) -> fib(N - 1) + fib(N - 2).
echo() -> receive {P, X} -> P ! X, echo(); stop -> ok end.
talk(_, 0) -> ok; talk(P, N) -> P ! {self(), N}, receive N -> talk(P, N - 1) end.
serve(S) -> receive {P, R, X} -> P ! {R, X}, serve(S + X); stop -> S end.
call(S, X) -> R = make_ref(), S ! {self(), R, X}, receive {R, Y} -> Y end.
ring(N, K) -> Me = self(), F = lists:foldl(fun(_, Next) -> spawn_link(fun() -> pass(Next) end) end, Me, lists:seq(1, N)), F ! K, home(F).
pass(N) -> receive stop -> N ! stop; X -> N ! X, pass(N) end.
home(F) -> receive 0 -> F ! stop, receive stop -> ok end; X -> F ! X - 1, home(F) end.
