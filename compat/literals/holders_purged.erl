%% Whoever still holds a constant of a module that has been purged keeps reading it. Each case loads a version of
%% purged_constants, has somebody hold its constants, purges it, fills the room with other versions and then looks.
%% run.py compares what this prints on OTP and on this VM.
-module(holders_purged).
-export([start/1]).

start(Dir) ->
    Versions = [begin
        {ok, Binary} = file:read_file(filename:join([Dir, "v" ++ integer_to_list(V), "purged_constants.beam"])),
        {V, Binary}
    end || V <- lists:seq(1, 6)],
    persistent_term:put(versions, maps:from_list(Versions)),
    ok = holders_nif:load(Dir),
    Cases = [sleeping, suspended, mailbox, dictionary, table, timer, binary_part, inside_persistent, funs, ending,
             match_spec, port_data, born_meanwhile, native_call, memory, many_versions],
    lists:foreach(fun(Name) ->
        Result = try run(Name) catch C:E:S -> {C, E, hd(S)} end,
        io:format("~0p~n", [{Name, Result}])
    end, Cases),
    io:format("done~n").

%% What make/0 of version V answers, built here.
expected(V) ->
    N = V * 1000000,
    {N, [N + K || K <- lists:seq(1, 12)], #{a => N, {k, N} => <<N:32, 0:256>>},
     list_to_binary([<<N:32>>, "a binary that is longer than sixty four bytes, so that it is not copied into the term itself"]),
     <<N:32, "short">>, N * 1.5, fun lists:reverse/1, {deep, {deeper, [N, {deepest, N}]}}}.

load(V) ->
    _ = code:purge(purged_constants),
    {module, purged_constants} = code:load_binary(purged_constants, "purged_constants.erl", maps:get(V, persistent_term:get(versions))).
purge() ->
    _ = code:purge(purged_constants),
    true = code:delete(purged_constants),
    _ = code:purge(purged_constants),
    ok.
%% Purges the module and lets other versions of it take its room, one after the other.
give_up(V) ->
    purge(),
    churn(V).
churn(V) ->
    lists:foreach(fun(K) ->
        Other = 1 + (V + K) rem 6,
        load(Other),
        true = purged_constants:make() =:= expected(Other),
        timer:sleep(1)
    end, lists:seq(0, 11)),
    purge(),
    timer:sleep(5).

same(A, A) -> ok;
same(_, _) -> wrong.

reply(From, What) -> From ! {self(), What}.
answer(P) -> receive {P, What} -> What after 10000 -> no_answer end.

holder(Take, Check) ->
    Parent = self(),
    P = spawn(fun() ->
        Kept = Take(purged_constants:make()),
        reply(Parent, ready),
        receive check -> ok end,
        reply(Parent, Check(Kept))
    end),
    ready = answer(P),
    P.
ask(P) -> P ! check, answer(P).

simple(V, Take, Check) ->
    load(V),
    P = holder(Take, Check),
    give_up(V),
    ask(P).

run(sleeping) -> simple(1, fun(C) -> C end, fun(C) -> same(C, expected(1)) end);
run(suspended) ->
    load(2),
    P = holder(fun(C) -> C end, fun(C) -> same(C, expected(2)) end),
    true = erlang:suspend_process(P),
    give_up(2),
    true = erlang:resume_process(P),
    ask(P);
run(mailbox) ->
    load(3),
    Parent = self(),
    P = spawn(fun() -> receive go -> receive {kept, X} -> reply(Parent, same(X, expected(3))) end end end),
    P ! {kept, purged_constants:make()},
    purge(),
    churn(3),
    P ! go,
    answer(P);
run(dictionary) ->
    simple(4, fun(C) -> put(one, C), put(C, two) end, fun(_) -> {same(get(one), expected(4)), same(get(expected(4)), two)} end);
run(table) ->
    load(5),
    C = purged_constants:make(),
    Set = ets:new(set, [set]),
    Ordered = ets:new(ordered, [ordered_set, {write_concurrency, true}, public]),
    true = ets:insert(Set, C),
    true = ets:insert(Ordered, [{element(8, C), K, element(4, C)} || K <- [1]]),
    true = ets:insert(Ordered, [{K, element(2, C)} || K <- lists:seq(1, 2000)]),
    give_up(5),
    E = expected(5),
    R = {same(ets:lookup(Set, element(1, E)), [E]),
         same(ets:lookup(Ordered, element(8, E)), [{element(8, E), 1, element(4, E)}]),
         lists:usort([same(ets:lookup(Ordered, K), [{K, element(2, E)}]) || K <- lists:seq(1, 2000, 89)])},
    ets:delete(Set), ets:delete(Ordered),
    R;
run(timer) ->
    load(6),
    _ = erlang:send_after(400, self(), {timed, purged_constants:make()}),
    give_up(6),
    receive {timed, X} -> same(X, expected(6)) after 10000 -> none end;
run(binary_part) ->
    simple(1, fun(C) -> {binary:part(element(4, C), 6, 70), element(5, C)} end,
           fun(K) -> E = expected(1), same(K, {binary:part(element(4, E), 6, 70), element(5, E)}) end);
run(inside_persistent) ->
    load(2),
    C = purged_constants:make(),
    ok = persistent_term:put(kept, {wrap, element(2, C), element(3, C)}),
    give_up(2),
    E = expected(2),
    R = same(persistent_term:get(kept), {wrap, element(2, E), element(3, E)}),
    true = persistent_term:erase(kept),
    R;
run(funs) ->
    simple(3, fun(C) -> {element(7, C), fun() -> C end} end,
           fun({Reverse, F}) -> {same(Reverse([1, 2]), [2, 1]), same(F(), expected(3))} end);
run(ending) ->
    load(4),
    Parent = self(),
    Ps = [spawn_monitor(fun() -> C = purged_constants:make(), reply(Parent, ready), receive check -> exit(C) end end)
          || _ <- lists:seq(1, 4)],
    [ready = answer(P) || {P, _} <- Ps],
    [P ! check || {P, _} <- Ps],
    give_up(4),
    lists:usort([receive {'DOWN', R, _, _, Why} -> same(Why, expected(4)) after 10000 -> none end || {_, R} <- Ps]);
run(match_spec) ->
    load(5),
    C = purged_constants:make(),
    Compiled = ets:match_spec_compile([{{'$1', element(1, C)}, [], [{{'$1', {const, element(2, C)}}}]}]),
    give_up(5),
    E = expected(5),
    same(ets:match_spec_run([{one, element(1, E)}], Compiled), [{one, element(2, E)}]);
run(port_data) ->
    load(6),
    Port = open_port({spawn, "cat"}, []),
    true = erlang:port_set_data(Port, purged_constants:make()),
    give_up(6),
    R = same(erlang:port_get_data(Port), expected(6)),
    true = port_close(Port),
    R;
run(born_meanwhile) ->
    load(1),
    Parent = self(),
    P = holder(fun(C) -> C end, fun(C) ->
        Child = spawn(fun() -> receive check -> reply(Parent, same(C, expected(1))) end end),
        Parent ! {child, Child},
        ok
    end),
    purge(),
    ok = ask(P),
    Child = receive {child, Born} -> Born end,
    churn(1),
    ask(Child);
run(native_call) ->
    load(2),
    Parent = self(),
    P = spawn(fun() ->
        C = purged_constants:make(),
        Got = holders_nif:hold(C, Parent, 300),
        reply(Parent, {same(Got, expected(2)), same(C, expected(2))})
    end),
    receive inside -> ok after 10000 -> error(not_inside) end,
    give_up(2),
    answer(P);
run(memory) ->
    load(3),
    Parent = self(),
    P = spawn(fun() ->
        C = purged_constants:fill(),
        true = garbage_collect(),
        reply(Parent, ready),
        receive check -> reply(Parent, {tuple_size(C), element(1, C)}) end
    end),
    ready = answer(P),
    {memory, Before} = process_info(P, memory),
    purge(),
    After = grown(P, Before + 32000, 1000),
    {After - Before >= 32000, After - Before < 100000, ask(P)};
run(many_versions) ->
    %% Some hold on to the constants of many versions at once.
    Parent = self(),
    Ps = [spawn(fun() -> collector(Parent, []) end) || _ <- lists:seq(1, 6)],
    lists:foreach(fun(I) ->
        V = 1 + I rem 6,
        load(V),
        [P ! {read, V} || I rem 5 =:= 0, P <- Ps],
        I rem 20 =:= 0 andalso timer:sleep(2)
    end, lists:seq(1, 120)),
    purge(),
    churn(1),
    [P ! check || P <- Ps],
    lists:usort([answer(P) || P <- Ps]).

grown(P, Least, Tries) ->
    case process_info(P, memory) of
        {memory, Now} when Now < Least, Tries > 0 -> timer:sleep(10), grown(P, Least, Tries - 1);
        {memory, Now} -> Now
    end.

collector(Parent, Kept) ->
    receive
        {read, _} ->
            try purged_constants:make() of
                C -> collector(Parent, lists:sublist([C | Kept], 8))
            catch error:undef -> collector(Parent, Kept)
            end;
        check ->
            reply(Parent, lists:usort([same(C, expected(element(1, C) div 1000000)) || C <- Kept]))
    end.
