%% The literal storage of a program that replaces what it has stored stays where it is. Prints, for each phase and at its
%% start, middle and end, the bytes that literals take; run.py holds them against what OTP takes.
-module(storage).
-export([start/1]).

-define(N, 10000).

start(_Dir) ->
    Put = fun(I) -> ok = persistent_term:put(k, value(I)) end,
    sample(replaced, Put, ?N),
    true = persistent_term:erase(k),
    sample(erased, fun(I) -> Put(I), true = persistent_term:erase(k) end, ?N),
    %% Only the rest of the system has other keys, and gets them back.
    Others = persistent_term:get(),
    sample(erased_all, fun(I) ->
        Put(I),
        true = erts_internal:erase_persistent_terms(),
        [ok = persistent_term:put(Key, V) || {Key, V} <- Others]
    end, ?N div 10),
    io:format("done~n").

value(I) -> {I, binary:copy(<<27>>, 4096), lists:seq(I, I + 100)}.

sample(Label, Fun, N) ->
    Fun(0),
    report(Label, 0),
    lists:foreach(Fun, lists:seq(1, N div 2)),
    report(Label, N div 2),
    lists:foreach(Fun, lists:seq(N div 2 + 1, N)),
    report(Label, N).

report(Label, I) ->
    timer:sleep(200),
    io:format("bytes ~p ~p ~p~n", [Label, I, literal_bytes()]).

literal_bytes() ->
    lists:sum([Size || {instance, _, Carriers} <- erlang:system_info({allocator_sizes, literal_alloc}),
                       {_, Carrier} <- Carriers, {blocks, Blocks} <- Carrier,
                       {_, Types} <- Blocks, {size, Size, _, _} <- Types]).
