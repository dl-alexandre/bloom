%% With room in the heap, these charges are for the walk itself.
%% Run native_work:run() in a VM with the default turn budget.
-module(native_work).
-export([run/0, edges/0]).
-compile({no_inline, [through/2]}).

run() ->
    P = self(),
    spawn_opt(fun() -> check(P) end, [link, {min_heap_size, 200000}]),
    receive {charges, Values} ->
        io:format("~p~n", [Values]),
        true = lists:all(fun({_, Expected, Actual}) ->
            abs(Expected - Actual) =< 4
        end, Values)
    end,
    edges().

check(P) ->
    L = lists:seq(1, 4096),
    F = fun erlang:length/1,
    erlang:garbage_collect(),
    P ! {charges, [
        sample(length, 256, fun() -> 4096 = length(L) end),
        sample(guard, 256, fun() -> if length(L) == 4096 -> ok end end),
        sample(indirect, 256, fun() -> 4096 = F(L) end),
        sample(reverse, 68, fun() -> [4096 | _] = lists:reverse(L, []) end),
        sample(hash, 124, fun() -> erlang:phash2(L) end)
    ]}.

sample(Name, Expected, F) ->
    erlang:yield(),
    {reductions, A} = process_info(self(), reductions),
    _ = F(),
    {reductions, B} = process_info(self(), reductions),
    {Name, Expected, B - A}.

%% Also run with --budget 1 and --budget 7. The call after a guard
%% must wait for a new turn if the guard spent the last reduction.
edges() ->
    F = fun erlang:length/1,
    [begin
         L = lists:seq(1, N),
         N = guarded(L, N, F),
         N = length(lists:reverse(L, [])),
         bad = guarded([x | y], N, F),
         try through(F, [x | y]) of
             _ -> error(expected_badarg)
         catch error:badarg -> ok end
     end || N <- [0, 1, 15, 16, 60, 120, 900, 4096, 64000, 240000, 300000]],
    ok.

guarded(L, N, F) when length(L) =:= N -> through(F, L);
guarded(_, _, _) -> bad.

through(F, L) -> F(L).
