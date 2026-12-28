%% Whoever still holds a value that persistent_term has given up keeps reading it. Each case takes the value of the key h,
%% has somebody hold it in one way, erases or replaces it, fills the room with other values of the same shape and then
%% looks. run.py compares what this prints on OTP and on this VM.
-module(holders).
-export([start/1, woke/3]).

-define(CHURN, 24).

start(Dir) ->
    ok = persistent_term:put(churn, value(0)),
    %% The first two look at when OTP takes a value over. It does that for one value after the other, so they run while
    %% nothing else is waiting.
    Cases = [memory, heap_limit, sleeping, suspended, mailbox, on_its_way, dictionary, interior, table_set, table_bag, table_ordered,
             table_parts, table_update, heir, timer, started_timer, binary_part, bit_part, match_context, inside_another,
             funs, maps, ending, exit_signal, match_spec, select_on, port_data, hibernated, tagged_monitor, alias_reply,
             born_meanwhile, resources, native_call, native_send, yielding_native, replaced_often,
             writers, erase_all, killed_with_it],
    nif(Dir),
    lists:foreach(fun(Name) ->
        Result = try run(Name) catch C:E:S -> {C, E, hd(S)} end,
        io:format("~0p~n", [{Name, Result}])
    end, Cases),
    io:format("done~n").

%% ---- the value and what goes around it

value(I) ->
    N = 1000000 + I,
    {N, lists:seq(N, N + 20), #{a => N, {k, N} => <<N:32, 0:256>>, c => {nested, [N]}},
     <<N:32, (binary:copy(<<(N rem 251)>>, 200))/binary>>, <<N:32, "short">>, N * 1.5, (1 bsl 80) + N,
     fun() -> N end, fun lists:reverse/1, {deep, {deeper, [N, {deepest, N}]}}}.

put_value(I) -> ok = persistent_term:put(h, value(I)), persistent_term:get(h).

%% Gives the value up and fills its room, giving the rounds the turns they need.
give_up(I) ->
    true = persistent_term:erase(h),
    churn(I).
churn(I) ->
    lists:foreach(fun(K) ->
        ok = persistent_term:put(churn, value(100000 + 100 * I + K)),
        ok = persistent_term:put({churn, K rem 3}, value(200000 + 100 * I + K)),
        timer:sleep(1)
    end, lists:seq(1, ?CHURN)),
    true = persistent_term:erase({churn, 0}),
    timer:sleep(5).

same(A, A) -> ok;
same(_, _) -> wrong.

reply(From, What) -> From ! {self(), What}.
answer(P) -> receive {P, What} -> What after 10000 -> no_answer end.

%% A process that reads the value, keeps what Take makes of it and checks it when it is asked to.
holder(Take, Check) ->
    Parent = self(),
    P = spawn(fun() ->
        Kept = Take(persistent_term:get(h)),
        reply(Parent, ready),
        receive check -> ok end,
        reply(Parent, Check(Kept))
    end),
    ready = answer(P),
    P.
ask(P) -> P ! check, answer(P).

%% ---- the cases

run(sleeping) ->
    put_value(1),
    Ps = [holder(fun(V) -> V end, fun(V) -> same(V, value(1)) end) || _ <- lists:seq(1, 5)],
    give_up(1),
    [ask(P) || P <- Ps];
run(suspended) ->
    put_value(2),
    P = holder(fun(V) -> V end, fun(V) -> same(V, value(2)) end),
    true = erlang:suspend_process(P),
    give_up(2),
    true = erlang:resume_process(P),
    ask(P);
run(mailbox) ->
    V = put_value(3),
    Parent = self(),
    P = spawn(fun() -> receive go -> receive {kept, X} -> reply(Parent, same(X, value(3))) end end end),
    P ! {kept, V},
    true = persistent_term:erase(h),
    churn(3),
    P ! go,
    answer(P);
run(on_its_way) ->
    %% Sent right behind the erasure by one that has not had a turn since, to one that has.
    Results = [on_its_way(I) || I <- lists:seq(1, 20)],
    lists:usort(Results);
run(dictionary) ->
    put_value(5),
    P = holder(fun(V) -> put(one, V), put(V, two), ok end,
               fun(ok) -> {same(get(one), value(5)), same(get(value(5)), two)} end),
    give_up(5),
    ask(P);
run(interior) ->
    put_value(6),
    P = holder(fun(V) -> {lists:nthtail(7, element(2, V)), element(2, element(10, V))} end,
               fun(Kept) -> E = value(6), same(Kept, {lists:nthtail(7, element(2, E)), element(2, element(10, E))}) end),
    give_up(6),
    ask(P);
run(table_set) -> table(7, [set, public]);
run(table_bag) -> table(8, [bag, public]);
run(table_ordered) -> table(9, [ordered_set, public]);
run(table_parts) -> table(10, [ordered_set, public, {write_concurrency, true}]);
run(table_update) ->
    V = put_value(11),
    T = ets:new(t, [set]),
    true = ets:insert(T, {element(10, V), element(2, V), 0}),
    true = ets:insert(T, V),
    3 = ets:update_counter(T, element(10, V), {3, 3}),
    true = ets:update_element(T, element(1, V), {3, element(4, V)}),
    give_up(11),
    E = value(11),
    R = {same(ets:lookup(T, element(10, E)), [{element(10, E), element(2, E), 3}]),
         same(ets:lookup(T, element(1, E)), [setelement(3, E, element(4, E))])},
    ets:delete(T),
    R;
run(heir) ->
    put_value(12),
    Parent = self(),
    Owner = spawn(fun() ->
        _ = ets:new(t, [{heir, Parent, persistent_term:get(h)}]),
        reply(Parent, ready),
        receive check -> ok end
    end),
    ready = answer(Owner),
    give_up(12),
    Owner ! check,
    receive {'ETS-TRANSFER', T, Owner, Data} -> ets:delete(T), same(Data, value(12)) after 10000 -> none end;
run(timer) ->
    V = put_value(13),
    _ = erlang:send_after(400, self(), {timed, V}),
    _ = erlang:send_after(400, self(), V),
    give_up(13),
    E = value(13),
    receive {timed, A} -> receive B when is_tuple(B), element(1, B) =:= element(1, E) -> {same(A, E), same(B, E)} after 10000 -> none end
    after 10000 -> none end;
run(started_timer) ->
    V = put_value(14),
    Ref = erlang:start_timer(400, self(), V),
    give_up(14),
    receive {timeout, Ref, X} -> same(X, value(14)) after 10000 -> none end;
run(binary_part) ->
    put_value(15),
    P = holder(fun(V) -> {binary:part(element(4, V), 10, 100), binary:part(element(4, V), 2, 8), element(5, V),
                          element(4, V)} end,
               fun(Kept) -> B = element(4, value(15)),
                   same(Kept, {binary:part(B, 10, 100), binary:part(B, 2, 8), element(5, value(15)), B}) end),
    give_up(15),
    ask(P);
run(bit_part) ->
    put_value(16),
    P = holder(fun(V) -> <<_:3, Bits:301/bits, _/bits>> = element(4, V), Bits end,
               fun(Bits) -> <<_:3, E:301/bits, _/bits>> = element(4, value(16)), same(Bits, E) end),
    give_up(16),
    ask(P);
run(match_context) ->
    put_value(17),
    Parent = self(),
    P = spawn(fun() -> walk(element(4, persistent_term:get(h)), 0, Parent) end),
    ready = answer(P),
    give_up(17),
    P ! check,
    same(answer(P), lists:sum(binary_to_list(element(4, value(17)))));
run(inside_another) ->
    V = put_value(18),
    ok = persistent_term:put(other, {wrap, element(2, V), element(3, V), binary:part(element(4, V), 4, 150)}),
    ok = persistent_term:put({element(10, V)}, V),
    give_up(18),
    E = value(18),
    R = {same(persistent_term:get(other), {wrap, element(2, E), element(3, E), binary:part(element(4, E), 4, 150)}),
         same(persistent_term:get({element(10, E)}), E)},
    true = persistent_term:erase(other),
    true = persistent_term:erase({element(10, E)}),
    R;
run(funs) ->
    put_value(19),
    P = holder(fun(V) -> {element(8, V), element(9, V), fun() -> V end} end,
               fun({F, G, H}) -> {same(F(), element(1, value(19))), same(G([1, 2]), [2, 1]), same(H(), value(19))} end),
    give_up(19),
    ask(P);
run(maps) ->
    put_value(20),
    P = holder(fun(V) -> M = element(3, V), {M, M#{a := other}, maps:remove(c, M)} end,
               fun({M, N, O}) ->
                   E = element(3, value(20)),
                   {same(M, E), same(N, E#{a := other}), same(O, maps:remove(c, E))}
               end),
    give_up(20),
    ask(P);
run(ending) ->
    %% Processes that end while the value is given up, with it as their reason.
    Results = [ending(I) || I <- lists:seq(1, 10)],
    lists:usort(Results);
run(exit_signal) ->
    V = put_value(22),
    Parent = self(),
    P = spawn(fun() ->
        process_flag(trap_exit, true),
        reply(Parent, ready),
        receive check -> ok end,
        receive {'EXIT', Parent, Why} -> reply(Parent, same(Why, value(22))) end
    end),
    ready = answer(P),
    exit(P, V),
    give_up(22),
    ask(P);
run(match_spec) ->
    V = put_value(23),
    Spec = [{{'$1', element(10, V)}, [], [{{'$1', {const, element(2, V)}}}]}],
    Compiled = ets:match_spec_compile(Spec),
    give_up(23),
    E = value(23),
    same(ets:match_spec_run([{one, element(10, E)}, {two, other}], Compiled), [{one, element(2, E)}]);
run(select_on) ->
    V = put_value(24),
    T = ets:new(t, [ordered_set]),
    true = ets:insert(T, [{K, element(10, V)} || K <- lists:seq(1, 6)]),
    {First, C1} = ets:select(T, [{{'$1', element(10, V)}, [], [{{'$1', {const, element(2, V)}}}]}], 2),
    give_up(24),
    L = element(2, value(24)),
    {Second, C2} = ets:select(C1),
    {Third, _} = ets:select(C2),
    ets:delete(T),
    same(First ++ Second ++ Third, [{K, L} || K <- lists:seq(1, 6)]);
run(port_data) ->
    V = put_value(25),
    Port = open_port({spawn, "cat"}, []),
    true = erlang:port_set_data(Port, V),
    give_up(25),
    R = same(erlang:port_get_data(Port), value(25)),
    true = port_close(Port),
    R;
run(hibernated) ->
    put_value(26),
    Parent = self(),
    P = spawn(fun() ->
        V = persistent_term:get(h),
        reply(Parent, ready),
        erlang:hibernate(?MODULE, woke, [V, element(4, V), Parent])
    end),
    ready = answer(P),
    timer:sleep(20),
    give_up(26),
    ask(P);
run(tagged_monitor) ->
    V = put_value(27),
    P = spawn(fun() -> receive stop -> ok end end),
    Ref = erlang:monitor(process, P, [{tag, V}]),
    give_up(27),
    P ! stop,
    receive {Tag, Ref, process, P, normal} -> same(Tag, value(27)) after 10000 -> none end;
run(alias_reply) ->
    V = put_value(28),
    Alias = alias([reply]),
    spawn(fun() -> Alias ! {aliased, V} end),
    true = persistent_term:erase(h),
    churn(28),
    receive {aliased, X} -> same(X, value(28)) after 10000 -> none end;
run(born_meanwhile) ->
    Results = [born_meanwhile(I) || I <- lists:seq(1, 20)],
    lists:usort(Results);
run(resources) ->
    ok = persistent_term:put(h, {atomics:new(2, []), counters:new(1, []), value(30)}),
    P = holder(fun(V) -> V end, fun({A, C, V}) ->
        ok = atomics:put(A, 1, 7), ok = counters:add(C, 1, 2),
        {atomics:get(A, 1), counters:get(C, 1), same(V, value(30))}
    end),
    give_up(30),
    R = ask(P),
    %% And some that nobody holds.
    lists:foreach(fun(K) -> ok = persistent_term:put(h, {atomics:new(64, []), K}) end, lists:seq(1, 50)),
    true = persistent_term:erase(h),
    churn(30),
    R;
run(memory) ->
    ok = persistent_term:put(h, {head, list_to_tuple(lists:seq(1, 32768))}),
    Parent = self(),
    P = spawn(fun() ->
        X = element(2, persistent_term:get(h)),
        true = garbage_collect(),
        reply(Parent, ready),
        receive check -> reply(Parent, {tuple_size(X), element(21709, X)}) end
    end),
    ready = answer(P),
    {memory, Before} = process_info(P, memory),
    true = persistent_term:erase(h),
    After = grown(P, Before + 262144, 1000),
    %% As many bytes as the tuple has, and not much more.
    {After - Before >= 262144, After - Before < 600000, ask(P)};
run(heap_limit) ->
    ok = persistent_term:put(h, list_to_tuple(lists:seq(1, 20000))),
    Small = fun() ->
        Parent = self(),
        {P, Ref} = spawn_opt(fun() ->
            X = persistent_term:get(h),
            reply(Parent, ready),
            receive check -> exit({kept, tuple_size(X)}) end
        end, [monitor, {max_heap_size, #{size => 10000, kill => true, error_logger => false}}]),
        ready = answer(P),
        {P, Ref}
    end,
    {P, Ref} = Small(),
    true = persistent_term:erase(h),
    receive {'DOWN', Ref, _, _, Why} -> Why
    after 20000 -> P ! check, receive {'DOWN', Ref, _, _, Why} -> Why end end;
run(native_call) -> native(31, fun(V, Parent) -> holders_nif:hold(V, Parent, 300) end);
run(native_send) ->
    %% The function sends its argument on after the value has been given up.
    put_value(32),
    Parent = self(),
    Receiver = spawn(fun() -> receive {late, X} -> reply(Parent, same(X, value(32))) end end),
    P = spawn(fun() ->
        V = persistent_term:get(h),
        reply(Parent, ready),
        reply(Parent, holders_nif:pass_on(V, Receiver, 300))
    end),
    ready = answer(P),
    timer:sleep(50),
    give_up(32),
    {answer(P), answer(Receiver)};
run(yielding_native) -> native(33, fun(V, Parent) -> holders_nif:often(V, Parent, 2000) end);
run(replaced_often) ->
    Parent = self(),
    put_value(0),
    Ps = [spawn(fun() -> reader(Parent, []) end) || _ <- lists:seq(1, 8)],
    lists:foreach(fun(I) ->
        put_value(I),
        [P ! read || I rem 7 =:= 0, P <- Ps],
        I rem 50 =:= 0 andalso timer:sleep(1)
    end, lists:seq(1, 600)),
    true = persistent_term:erase(h),
    churn(34),
    [P ! check || P <- Ps],
    lists:usort([answer(P) || P <- Ps]);
run(writers) ->
    Parent = self(),
    Ws = [spawn(fun() -> writer(Parent, W) end) || W <- lists:seq(1, 6)],
    Results = lists:usort([answer(W) || W <- Ws]),
    lists:foreach(fun(K) -> persistent_term:erase({w, K}) end, lists:seq(0, 3)),
    Results;
run(killed_with_it) ->
    lists:usort([killed(I) || I <- lists:seq(1, 20)]);
run(erase_all) ->
    Others = persistent_term:get(),
    put_value(36),
    P = holder(fun(V) -> V end, fun(V) -> same(V, value(36)) end),
    lists:foreach(fun(K) ->
        true = erts_internal:erase_persistent_terms(),
        [ok = persistent_term:put(Key, V) || {Key, V} <- Others, Key =/= h],
        ok = persistent_term:put(h, value(360 + K))
    end, lists:seq(1, 20)),
    give_up(36),
    ask(P).

%% The memory of the process once it is that large: OTP takes a while when it has much to do.
grown(P, Least, Tries) ->
    case process_info(P, memory) of
        {memory, Now} when Now < Least, Tries > 0 -> timer:sleep(10), grown(P, Least, Tries - 1);
        {memory, Now} -> Now
    end.

%% Ends by a signal that carries the value, and looks only once everybody else has: its priority is low.
killed(I) ->
    V = put_value(4000 + I),
    {P, Ref} = spawn_opt(fun() -> receive never -> ok end end, [monitor, {priority, low}]),
    timer:sleep(5),
    exit(P, V),
    true = persistent_term:erase(h),
    churn(4000 + I),
    receive {'DOWN', Ref, _, _, Why} -> same(Why, value(4000 + I)) after 10000 -> none end.

on_its_way(I) ->
    put_value(1000 + I),
    Parent = self(),
    B = spawn(fun() -> reply(Parent, ready), receive {kept, X} -> receive check -> reply(Parent, same(X, value(1000 + I))) end end end),
    A = holder(fun(V) -> V end, fun(V) -> B ! {kept, V}, same(V, value(1000 + I)) end),
    ready = answer(B),
    true = persistent_term:erase(h),
    First = ask(A),
    churn(1000 + I),
    {First, ask(B)}.

ending(I) ->
    put_value(2000 + I),
    Parent = self(),
    Ps = [spawn_monitor(fun() -> V = persistent_term:get(h), reply(Parent, ready), receive check -> exit(V) end end)
          || _ <- lists:seq(1, 4)],
    [ready = answer(P) || {P, _} <- Ps],
    [P ! check || {P, _} <- Ps],
    true = persistent_term:erase(h),
    churn(2000 + I),
    lists:usort([receive {'DOWN', R, _, _, Why} -> same(Why, value(2000 + I)) after 10000 -> none end || {_, R} <- Ps]).

born_meanwhile(I) ->
    put_value(3000 + I),
    Parent = self(),
    P = holder(fun(V) -> V end, fun(V) ->
        Child = spawn(fun() -> receive check -> reply(Parent, same(V, value(3000 + I))) end end),
        Parent ! {child, Child},
        ok
    end),
    true = persistent_term:erase(h),
    ok = ask(P),
    Child = receive {child, C} -> C end,
    churn(3000 + I),
    ask(Child).

walk(<<>>, Sum, Parent) -> reply(Parent, Sum);
walk(<<C, Rest/binary>> = All, Sum, Parent) when byte_size(All) =:= 100 ->
    reply(Parent, ready),
    receive check -> ok end,
    walk(Rest, Sum + C, Parent);
walk(<<C, Rest/binary>>, Sum, Parent) -> walk(Rest, Sum + C, Parent).

woke(V, Part, Parent) ->
    receive check -> reply(Parent, {same(V, value(26)), same(Part, element(4, value(26)))}) end.

table(I, Options) ->
    V = put_value(I),
    T = ets:new(t, Options),
    Keys = [{key, K, element(1, V), element(2, V)} || K <- lists:seq(1, 3)],
    true = ets:insert(T, [{Key, V} || Key <- Keys]),
    true = ets:insert(T, {element(10, V), element(4, V)}),
    true = ets:insert(T, [{K, element(3, V)} || K <- lists:seq(1, 3000)]),
    give_up(I),
    E = value(I),
    Es = [{key, K, element(1, E), element(2, E)} || K <- lists:seq(1, 3)],
    R = {lists:usort([same(ets:lookup(T, Key), [{Key, E}]) || Key <- Es]),
         same(ets:lookup(T, element(10, E)), [{element(10, E), element(4, E)}]),
         lists:usort([same(ets:lookup(T, K), [{K, element(3, E)}]) || K <- lists:seq(1, 3000, 97)]),
         ets:info(T, size)},
    ets:delete(T),
    R.

native(I, Call) ->
    put_value(I),
    Parent = self(),
    P = spawn(fun() ->
        V = persistent_term:get(h),
        Got = Call(V, Parent),
        reply(Parent, {same(Got, value(I)), same(V, value(I))})
    end),
    receive inside -> ok after 10000 -> error(not_inside) end,
    give_up(I),
    answer(P).

reader(Parent, Kept) ->
    receive
        read ->
            case persistent_term:get(h, none) of
                none -> reader(Parent, Kept);
                V -> reader(Parent, lists:sublist([V | Kept], 5))
            end;
        check ->
            reply(Parent, lists:usort([same(V, value(element(1, V) - 1000000)) || V <- Kept]))
    end.

writer(Parent, W) ->
    Kept = lists:foldl(fun(N, Kept) ->
        Key = {w, (N + W) rem 4},
        case N rem 9 of
            0 -> _ = persistent_term:erase(Key);
            _ -> ok = persistent_term:put(Key, value(W * 10000 + N))
        end,
        case persistent_term:get({w, N rem 4}, none) of
            none -> Kept;
            V when N rem 5 =:= 0 -> lists:sublist([V | Kept], 6);
            _ -> Kept
        end
    end, [], lists:seq(1, 300)),
    timer:sleep(10),
    reply(Parent, lists:usort([same(V, value(element(1, V) - 1000000)) || V <- Kept])).

nif(Dir) -> ok = holders_nif:load(Dir).
