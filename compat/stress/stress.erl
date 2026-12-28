%% Programs in which many processes do things at once. What they print depends on the seed alone, not on who runs when:
%% each test checks for itself what no order of events may break, and answers a sum that both systems must agree on.
%%
%% main/0 runs all tests with the seeds and the size that the environment gives.
-module(stress).
-export([main/0, one/3, tests/0]).
-export([child/0, ring_node/2]).

tests() ->
    [rings, storm, tree, counters, table_counters, table_rows, table_pairs, table_owners, table_names, table_crowds, table_names_quick, table_moves, ordered, links, monitors, exits, traps,
     selective, senders, timers, names, atomics_sum, constants, binaries, appends, suspends, questions, servers, aliases, requests, spread, code, ports, looks, mixed].

main() ->
    Seeds = numbers("SEEDS", "1"), Size = hd(numbers("SIZE", "100")),
    Tests = case os:getenv("TESTS") of false -> tests(); T -> [list_to_atom(X) || X <- string:lexemes(T, ",")] end,
    [[begin
          {Us, R} = timer_of(fun() -> one(Test, Seed, Size) end),
          put(us, Us),
          erlang:display({Test, Seed, R})
      end || Test <- Tests] || Seed <- Seeds],
    done.

timer_of(F) -> A = erlang:monotonic_time(microsecond), R = F(), {erlang:monotonic_time(microsecond) - A, R}.
numbers(Name, Default) ->
    Text = case os:getenv(Name) of false -> Default; X -> X end,
    case string:lexemes(Text, "-") of
        [A, B] -> lists:seq(list_to_integer(A), list_to_integer(B));
        [A] -> [list_to_integer(A)]
    end.

%% Runs a test in a process of its own, so that nothing is left from the last one.
one(Test, Seed, Size) ->
    {P, R} = spawn_monitor(fun() ->
        rand:seed(exsss, {Seed, erlang:phash2(Test), 7}),
        exit({result, test(Test, Size)})
    end),
    receive
        {'DOWN', R, process, P, {result, X}} -> X;
        {'DOWN', R, process, P, Why} -> {failed, Why}
    after 120000 -> {no_end, process_info(P, [current_function, message_queue_len, status])}
    end.

%% ---- helpers

%% Runs functions at the same time and answers what they return, in their order.
all(Fs) ->
    Me = self(),
    Ps = [spawn_monitor(fun() -> rand:seed(exsss, S), Me ! {self(), F()} end) || {F, S} <- [{F, rand:uniform(1 bsl 40)} || F <- Fs]],
    [receive
         {P, X} -> receive {'DOWN', R, process, P, normal} -> X end;
         {'DOWN', R, process, P, Why} when Why =/= normal -> exit({child, Why})
     end || {P, R} <- Ps].
times(N, F) -> [F(I) || I <- lists:seq(1, N)].
sum(L) -> lists:sum(L).
hash(X) -> erlang:phash2(X, 1 bsl 27).
pick(L) -> lists:nth(rand:uniform(length(L)), L).
shuffle(L) -> [X || {_, X} <- lists:sort([{rand:uniform(), X} || X <- L])].
busy(0) -> 0;
busy(N) -> busy(N - 1) + (N band 1).
true(true, _) -> ok;
true(X, Why) -> exit({wrong, Why, X}).
wait_for([]) -> ok;
wait_for([P | Ps]) -> R = monitor(process, P), receive {'DOWN', R, _, _, _} -> wait_for(Ps) end.
term(0) -> rand:uniform(1000);
term(D) ->
    case rand:uniform(8) of
        1 -> [term(D - 1) || _ <- lists:seq(1, rand:uniform(4))];
        2 -> list_to_tuple([term(D - 1) || _ <- lists:seq(1, rand:uniform(4))]);
        3 -> maps:from_list([{I, term(D - 1)} || I <- lists:seq(1, rand:uniform(5))]);
        4 -> rand:bytes(rand:uniform(40));
        5 -> rand:bytes(250 + rand:uniform(600));
        6 -> rand:uniform(1 bsl 80);
        7 -> rand:uniform();
        8 -> pick([a, b, {c, []}, <<>>, [], #{}])
    end.

%% ---- messages

%% Several rings, each with tokens that go around and grow a sum.
test(rings, S) ->
    sum(all([fun() -> ring(rand:uniform(20) + 1, rand:uniform(S) + 1, [term(3) || _ <- lists:seq(1, 1 + rand:uniform(3))]) end || _ <- lists:seq(1, 12)])) band 16#ffffff;

%% Processes that only start and end.
test(storm, S) ->
    Me = self(),
    R = all([fun() ->
        Ps = [spawn(fun() -> Me ! {hello, I} end) || I <- lists:seq(1, S)],
        wait_for(Ps), length(lists:usort(Ps))
    end || _ <- lists:seq(1, 10)]),
    [receive {hello, I} -> ok after 0 -> exit(lost) end || _ <- lists:seq(1, 10), I <- lists:seq(1, S)],
    true(process_info(self(), message_queue_len) =:= {message_queue_len, 0}, left),
    sum(R);

%% A tree of processes, whose sums come back as reasons to end.
test(tree, S) -> element(1, grow(7, max(2, S div 40)));

test(counters, S) ->
    C = counters:new(3, [atomics]), D = counters:new(3, [write_concurrency]),
    all([fun() -> times(S * 5, fun(I) -> counters:add(C, 1 + I rem 3, I), counters:sub(D, 1 + I rem 3, 1) end), ok end || _ <- lists:seq(1, 16)]),
    {[counters:get(C, I) || I <- [1, 2, 3]], [counters:get(D, I) || I <- [1, 2, 3]]};

%% ---- tables

test(table_counters, S) ->
    [begin
         T = ets:new(t, [Type, public | Options]),
         ets:insert(T, [{K, 0, 0} || K <- lists:seq(1, 5)]),
         R = all([fun() -> times(S * 2, fun(I) -> ets:update_counter(T, 1 + I rem 5, [{2, 1}, {3, -2}]), ets:update_counter(T, {new, I rem 7}, 1, {x, 0}) end), ets:info(T, size) >= 5 end || _ <- lists:seq(1, 12)]),
         X = lists:sort(ets:tab2list(T)), ets:delete(T),
         {lists:usort(R), X}
     end || Type <- [set, ordered_set], Options <- [[], [{write_concurrency, true}], [{read_concurrency, true}]]];

%% Everybody has rows of its own in a table for all.
test(table_rows, S) ->
    hash([begin
         T = ets:new(t, [Type, public, {write_concurrency, auto}]),
         R = all([fun() ->
             Mine = [{{P, I}, term(2)} || I <- lists:seq(1, S)],
             lists:foreach(fun(Row) -> ets:insert(T, Row) end, shuffle(Mine)),
             Gone = [K || {K, _} <- Mine, rand:uniform(3) =:= 1],
             [true(ets:lookup(T, K) =:= [Row], lookup) || {K, _} = Row <- Mine],
             [ets:delete(T, K) || K <- Gone],
             Left = [Row || {K, _} = Row <- Mine, not lists:member(K, Gone)],
             true(lists:sort(ets:match_object(T, {{P, '_'}, '_'})) =:= lists:sort(Left), match),
             true(ets:select_count(T, [{{{P, '_'}, '_'}, [], [true]}]) =:= length(Left), select_count),
             hash(lists:sort(Left))
         end || P <- lists:seq(1, 8)]),
         X = {R, ets:info(T, size)},
         true(length(ets:tab2list(T)) =:= ets:info(T, size), size),
         ets:delete(T), X
     end || Type <- [set, ordered_set, bag, duplicate_bag]]);

%% Two rows that are inserted at once are seen both or not at all, and each version whole.
test(table_pairs, S) ->
    [begin
         T = ets:new(t, [Type, public]),
         ets:insert(T, [{a, 0, <<0:3000>>}, {b, 0, <<0:3000>>}]),
         Writers = [fun() -> times(S * 2, fun(I) -> N = P * 100000 + I, ets:insert(T, [{a, N, <<N:3000>>}, {b, N, <<N:3000>>}]) end), 0 end || P <- [1, 2, 3]],
         Readers = [fun() -> times(S * 2, fun(_) ->
             L = ets:select(T, [{{'_', '$1', '$2'}, [], [{{'$1', '$2'}}]}]),
             [{N, B}, {M, _}] = L, true(N =:= M, torn), true(B =:= <<N:3000>>, wrong_binary),
             [{a, K, <<K:3000>>}] = ets:lookup(T, a)
         end), 0 end || _ <- [1, 2, 3, 4]],
         0 = sum(all(Writers ++ Readers)), ets:delete(T), ok
     end || Type <- [set, ordered_set]];

%% Tables that change hands while others use them, and end with their owners.
test(table_owners, S) ->
    Me = self(),
    R = all([fun() ->
        Heir = spawn(fun() -> receive {'ETS-TRANSFER', T, From, Data} -> Me ! {inherited, I, From =/= self(), Data, lists:sort(ets:tab2list(T))} end end),
        Owner = spawn(fun() ->
            T = ets:new(t, [public, {heir, Heir, {data, I}}]), ets:insert(T, [{X, I} || X <- lists:seq(1, 10)]),
            Private = ets:new(p, [private]), ets:insert(Private, {x, I}),
            busy(rand:uniform(2000))
        end),
        wait_for([Owner, Heir]), I
    end || I <- lists:seq(1, S)]),
    L = [receive {inherited, I, true, {data, I}, Rows} -> length(Rows) end || I <- lists:seq(1, S)],
    G = all([fun() ->
        T = ets:new(g, [public]), true = ets:insert(T, {n, 0}),
        Last = lists:foldl(fun(N, From) ->
            P = spawn_link(fun() -> receive {'ETS-TRANSFER', T, _, N} -> ets:update_counter(T, n, N), receive {on, To} -> ets:give_away(T, To, N + 1), To ! go, ok end end end),
            case From of self -> ets:give_away(T, P, N); _ -> From ! {on, P} end, P
        end, self, [1, 2, 3, 4, 5]),
        Last ! {on, self()},
        receive {'ETS-TRANSFER', T, Last, 6} -> [{n, 15}] = ets:lookup(T, n), 1 end
    end || _ <- lists:seq(1, S div 4 + 1)]),
    {sum(R), sum(L), sum(G)};

%% Many want a table of the same name. One gets it.
test(table_names, S) ->
    sum(times(S div 4 + 1, fun(I) ->
        W = all([fun() -> busy(rand:uniform(300)), try ets:new(the_table, [named_table, public]) of the_table -> ets:insert(the_table, {who, I}), receive after 1 -> 1 end catch error:badarg -> 0 end end || _ <- lists:seq(1, 6)]),
        true(sum(W) >= 1, nobody), true(ets:whereis(the_table) =:= undefined, still_there), 1
    end));

%% A crowd at one table: each has rows of its own there, changes them in all ways there are, and knows what must be there. Others go through the table meanwhile,
%% also from behind and some rows at a time, and must meet each of the rows that nobody touches exactly once, in order if the table is ordered.
test(table_crowds, S) ->
    [begin
         T = ets:new(t, [Type, public | Options]), Still = [{{I * 7, still}, I, <<I:900>>} || I <- lists:seq(1, 60)],
         ets:insert(T, Still),
         Keys = lists:sort([K || {K, _, _} <- Still]), Ordered = Type =:= ordered_set,
         Writers = [fun() -> crowd(T, Type, P, S * 3, #{}) end || P <- lists:seq(1, 14)],
         Walkers = [fun() -> times(S div 4 + 2, fun(I) ->
             ets:safe_fixtable(T, true),
             L = case (I + W) rem 5 of
                 0 -> walk(T, ets:first(T), []);
                 1 -> back(T, ets:last(T), []);
                 2 -> lists:reverse(portions(ets:select(T, [{{'$1', '_', '_'}, [], ['$1']}], 7), []));
                 3 -> portions(ets:select_reverse(T, [{{'$1', '_', '_'}, [], ['$1']}], 5), []);
                 4 -> lists:reverse(ets:select(T, [{{'$1', '_', '_'}, [], ['$1']}]))
             end,
             ets:safe_fixtable(T, false),
             Met = [K || {_, still} = K <- L],
             true(lists:sort(Met) =:= Keys, {not_once, (I + W) rem 5}),
             true(not Ordered orelse lists:reverse(lists:usort(L)) =:= L, {order, (I + W) rem 5}),
             [{K, _, B}] = ets:match_object(T, {K = lists:nth(1 + I rem 60, Keys), '_', '_'}), true(B =:= <<(element(1, K) div 7):900>>, bytes)
         end), [] end || W <- [1, 2, 3]],
         Rows = lists:append(all(Writers ++ Walkers)),
         true(lists:sort(ets:tab2list(T)) =:= lists:sort(Still ++ Rows), rows),
         %% OTP itself is wrong by one or two for a bag with `write_concurrency`.
         true(Type =:= bag orelse Type =:= duplicate_bag orelse ets:info(T, size) =:= length(Rows) + 60, size),
         ets:delete_all_objects(T), [] = ets:tab2list(T), true(ets:insert_new(T, Still), not_empty), 60 = length(ets:tab2list(T)),
         ets:delete(T), {Type, hash(lists:sort(Rows))}
     end || Type <- [set, ordered_set, bag, duplicate_bag], Options <- [[], [{write_concurrency, true}], [{write_concurrency, auto}, {read_concurrency, true}]]];

%% Tables are found by name while names go from one to another. Whoever finds one finds the right one.
test(table_names_quick, S) ->
    [ets:new(N, [named_table, public, O]) || {N, O} <- [{name_a, {write_concurrency, true}}, {name_b, {read_concurrency, true}}]],
    [ets:insert(N, [{I, N} || I <- lists:seq(1, 50)]) || N <- [name_a, name_b]],
    R = all([fun() -> times(S * 20, fun(I) -> N = element(1 + I rem 2, {name_a, name_b}), [{_, N}] = ets:lookup(N, 1 + I rem 50) end), 1 end || _ <- lists:seq(1, 8)]
         ++ [fun() -> times(S * 2, fun(I) ->
             A = ets:new(name_c, [named_table, public]), ets:insert(name_c, {x, I}), [{x, I}] = ets:lookup(name_c, x),
             name_d = ets:rename(name_c, name_d), [{x, I}] = ets:lookup(name_d, x), true(catch_lookup(name_c) =:= gone, old_name), A = name_c,
             ets:delete(name_d), true(catch_lookup(name_d) =:= gone, deleted) end), 2 end]
         ++ [fun() -> times(S * 20, fun(_) -> case catch_lookup(name_d) of gone -> ok; [{x, _}] -> ok; [] -> ok end end), 3 end || _ <- [1, 2]]),
    ets:delete(name_a), ets:delete(name_b), sum(R);

%% Compiled reads go back to the table that their scheduler used last. Between two of them it can get parts, another name, owner or access, end,
%% and be followed by another one in the same place or under the same name. One reader is told of each change and then has to see it, another reads all
%% the time and never sees a row of another table.
test(table_moves, S) ->
    Noise = [spawn_monitor(fun() -> noise(0) end) || _ <- [1, 2]],
    R = sum(all([fun() -> moves(Name, Other, F, max(6, S div 5)) end || {Name, Other, F} <- [{moving1, moved1, 1}, {moving2, moved2, 2}, {moving3, moved3, 3}, {moving4, moved4, 4}]])),
    [begin P ! stop, receive {'DOWN', M, process, P, normal} -> ok end end || {P, M} <- Noise],
    R;

%% Walking through an ordered table that others change behind and in front.
test(ordered, S) ->
    T = ets:new(t, [ordered_set, public]),
    ets:insert(T, [{I * 2, even} || I <- lists:seq(1, S)]),
    R = all([fun() -> times(20, fun(_) -> L = walk(T, ets:first(T), []), true(lists:usort(L) =:= lists:reverse(L), order), true(length([X || X <- L, X rem 2 =:= 0]) =:= S, even) end), 0 end || _ <- [1, 2, 3]]
         ++ [fun() -> times(S * 3, fun(_) -> K = rand:uniform(S) * 2 + 1, ets:insert(T, {K, odd}), ets:delete(T, K) end), 1 end || _ <- [1, 2, 3]]),
    {sum(R), ets:info(T, size) , hash(ets:tab2list(T))};

%% ---- ending

%% Links in a random graph: whatever is connected ends together, and nothing else. A link that comes when the other has just ended says `noproc`.
test(links, S) ->
    sum(times(S div 10 + 1, fun(_) ->
        N = 30, Me = self(),
        Ps = [spawn(fun() -> receive {link, L} -> [catch link(P) || P <- L], Me ! {linked, self()}, receive stop -> exit(stopped); never -> ok end end end) || _ <- lists:seq(1, N)],
        T = list_to_tuple(Ps),
        Edges = [{rand:uniform(N), rand:uniform(N)} || _ <- lists:seq(1, 20)],
        [P ! {link, [element(B, T) || {A, B} <- Edges, element(A, T) =:= P]} || P <- shuffle(Ps)],
        [receive {linked, P} -> ok end || P <- Ps],
        Refs = [{monitor(process, element(I, T)), I} || I <- lists:seq(1, N)],
        First = rand:uniform(N),
        element(First, T) ! stop,
        Group = lists:usort(reach([First], Edges, [])),
        [receive {'DOWN', R, _, _, Why} -> true(Why =:= stopped orelse Why =:= noproc, {I, Why}) end || {R, I} <- Refs, lists:member(I, Group)],
        [true(is_process_alive(element(I, T)), {ended, I}) || {_, I} <- Refs, not lists:member(I, Group)],
        [begin unlink(P), exit(P, kill) end || P <- Ps], wait_for(Ps),
        [receive {'DOWN', R, _, _, _} -> ok end || {R, I} <- Refs, not lists:member(I, Group)],
        length(Group)
    end));

%% Everybody monitors everybody, while they end. Each monitor says so once.
test(monitors, S) ->
    N = 25, Me = self(),
    sum(times(S div 20 + 1, fun(_) ->
        Ps = [spawn(fun() -> receive {all, L} ->
            Rs = [monitor(process, P) || P <- L],
            busy(rand:uniform(500)),
            Me ! {me, self(), length(Rs), ended(Rs, 0)}
        end end) || _ <- lists:seq(1, N)],
        Victims = [spawn(fun() -> receive go -> busy(rand:uniform(900)), exit(pick([normal, a, {b, [1]}])) end end) || _ <- lists:seq(1, N)],
        [P ! {all, Victims} || P <- Ps], [V ! go || V <- shuffle(Victims)],
        sum([receive {me, P, N, K} -> K end || P <- Ps])
    end));

%% exit/2 against processes that end by themselves, trap exits or not.
test(exits, S) ->
    sum(all([fun() -> sum(times(S, fun(I) ->
        Trap = I rem 2 =:= 0,
        {P, R} = spawn_monitor(fun() -> process_flag(trap_exit, Trap), busy(rand:uniform(50)), receive {'EXIT', _, X} when Trap -> exit({trapped, X}) end end),
        Q = spawn(fun() -> exit(P, stop) end),
        How = receive {'DOWN', R, _, _, Why} -> Why end,
        wait_for([Q]),
        % It may not have come to the flag yet.
        case How of stop -> 1; {trapped, stop} when Trap -> 1; _ -> exit({wrong, How, Trap}) end
    end)) end || _ <- lists:seq(1, 8)]));

%% A supervisor of sorts: every child's end is heard of once, whatever else goes on.
test(traps, S) ->
    sum(all([fun() ->
        process_flag(trap_exit, true),
        Ps = [spawn_link(fun() -> busy(rand:uniform(300)), exit(I) end) || I <- lists:seq(1, S)],
        L = [receive {'EXIT', P, X} -> X end || P <- shuffle(Ps)],
        true(lists:sort(L) =:= lists:seq(1, S), children),
        receive {'EXIT', _, _} = M -> exit({twice, M}) after 0 -> length(L) end
    end || _ <- lists:seq(1, 6)]));

%% ---- receiving

%% Messages are taken out in another order than they come.
test(selective, S) ->
    sum(all([fun() ->
        Me = self(), N = S * 2,
        [spawn(fun() -> [Me ! {K, I} || I <- shuffle(lists:seq(1, N))] end) || K <- [a, b, c]],
        sum([begin receive {K, I} -> I end end || I <- lists:seq(1, N), K <- shuffle([a, b, c])])
    end || _ <- lists:seq(1, 6)]));

%% What one process sends to another arrives in that order, also through names, aliases and binaries of all sizes.
test(senders, S) ->
    Me = self(),
    register(receiver, self()), A = alias(),
    Ps = [spawn(fun() -> [begin
        M = {P, I, binary:copy(<<I:16>>, pick([1, 100, 500]))},
        case rand:uniform(4) of 1 -> receiver ! M; 2 -> A ! M; 3 -> erlang:send(Me, M, [noconnect]); 4 -> Me ! M end
    end || I <- lists:seq(1, S * 3)] end) || P <- lists:seq(1, 10)],
    R = in_order(maps:from_list([{P, 0} || P <- lists:seq(1, 10)]), S * 30, 0),
    wait_for(Ps), unregister(receiver), unalias(A), R;

%% ---- time

%% A timer that was cancelled in time does not go off, whoever does it. The others go off once.
test(timers, S) ->
    Me = self(),
    sum(all([fun() ->
        My = self(),
        Ts = [{I, erlang:start_timer(rand:uniform(5), My, I)} || I <- lists:seq(1, S)],
        Cancel = spawn_link(fun() -> receive {cancel, L} -> My ! {cancelled, [{I, erlang:cancel_timer(T)} || {I, T} <- L]} end end),
        Cancel ! {cancel, [X || X <- Ts, rand:uniform(2) =:= 1]},
        Stopped = receive {cancelled, C} -> [I || {I, Left} <- C, is_integer(Left)] end,
        Expected = lists:seq(1, S) -- Stopped,
        Got = [receive {timeout, _, I} -> I end || _ <- Expected],
        true(lists:sort(Got) =:= Expected, timers),
        receive {timeout, _, X} -> exit({too_many, X}) after 8 -> Me ! ok, S end
    end || _ <- lists:seq(1, 6)]));

%% ---- names

test(names, S) ->
    sum(times(S div 5 + 1, fun(_) ->
        L = all([fun() -> busy(rand:uniform(100)), try register(the_name, self()) of true -> true(whereis(the_name) =:= self(), whereis), receive after 1 -> 1 end catch error:badarg -> 0 end end || _ <- lists:seq(1, 8)]),
        true(sum(L) >= 1, nobody), true(whereis(the_name) =:= undefined, still_there), 1
    end));

test(atomics_sum, S) ->
    A = atomics:new(2, []),
    Tickets = lists:append(all([fun() -> times(S * 3, fun(_) -> X = atomics:add_get(A, 1, 1), swap(A, 2, 3), X end) end || _ <- lists:seq(1, 12)])),
    true(lists:sort(Tickets) =:= lists:seq(1, S * 36), tickets),
    {atomics:get(A, 1), atomics:get(A, 2)};

test(constants, S) ->
    persistent_term:put({stress, 1}, {0, <<0:4000>>}),
    R = all([fun() -> times(S div 4, fun(I) -> persistent_term:put({stress, 1}, {I, <<I:4000>>}), persistent_term:put({stress, P, I}, lists:seq(1, I rem 50)) end), 0 end || P <- [1, 2]]
         ++ [fun() -> times(S * 10, fun(_) -> {I, B} = persistent_term:get({stress, 1}), true(B =:= <<I:4000>>, torn) end), 1 end || _ <- [1, 2, 3, 4]]),
    X = [persistent_term:get({stress, P, I}) || P <- [1, 2], I <- lists:seq(1, S div 4)],
    [persistent_term:erase({stress, P, I}) || P <- [1, 2], I <- lists:seq(1, S div 4)], persistent_term:erase({stress, 1}),
    {sum(R), hash(X)};

%% ---- binaries

%% Long binaries and parts of them go around and are dropped.
test(binaries, S) ->
    B = rand:bytes(100000),
    sum(all([fun() -> Me = self(),
        sum(times(S div 2, fun(_) ->
            At = rand:uniform(90000), N = rand:uniform(9000), Part = binary:part(B, At, N),
            P = spawn(fun() -> receive X -> Me ! {self(), erlang:crc32(X), byte_size(X)} end end),
            P ! Part, receive {P, C, N} -> true(C =:= erlang:crc32(Part), crc), N end
        end))
    end || _ <- lists:seq(1, 8)]));

%% One that grows while others hold what it was before.
test(appends, S) ->
    sum(all([fun() ->
        Me = self(),
        Check = spawn_link(fun() -> check_parts(0) end),
        Last = lists:foldl(fun(I, Acc) ->
            New = <<Acc/binary, (binary:copy(<<I:8>>, 60))/binary>>,
            case rand:uniform(3) of 1 -> Check ! {part, New, erlang:adler32(New)}; _ -> ok end, New
        end, <<>>, lists:seq(1, S * 2)),
        Check ! {stop, Me}, receive {Check, ok} -> byte_size(Last) + erlang:adler32(Last) band 16#ffff end
    end || _ <- lists:seq(1, 8)]));

%% ---- asking and stopping others

test(suspends, S) ->
    sum(all([fun() ->
        A = atomics:new(1, []),
        P = spawn_link(fun() -> count_up(A) end),
        times(S div 5 + 1, fun(_) ->
            true = erlang:suspend_process(P), X = atomics:get(A, 1), busy(300), true(atomics:get(A, 1) =:= X, runs), true = erlang:resume_process(P)
        end),
        wait_until(fun() -> atomics:get(A, 1) > 0 end), unlink(P), exit(P, kill), wait_for([P]), 1
    end || _ <- lists:seq(1, 6)]));

test(questions, S) ->
    Ps = [spawn(fun() -> put(me, I), question_loop(I) end) || I <- lists:seq(1, 10)],
    [begin P ! {tick, self()}, receive {tock, _} -> ok end end || P <- Ps],
    R = all([fun() -> times(S, fun(_) ->
        I = rand:uniform(10), P = lists:nth(I, Ps),
        {dictionary, D} = process_info(P, dictionary), true(proplists:get_value(me, D) =:= I, dictionary),
        true(is_process_alive(P), alive), garbage_collect(P), P ! {tick, self()}, receive {tock, I} -> ok end
    end), 1 end || _ <- lists:seq(1, 8)]),
    [exit(P, kill) || P <- Ps], wait_for(Ps),
    [true(process_info(P, status) =:= undefined, info) || P <- Ps], sum(R);

test(servers, S) ->
    Ss = [begin {ok, P} = gen_server:start_link(stress_server, I, []), P end || I <- lists:seq(1, 4)],
    R = all([fun() -> sum(times(S * 2, fun(I) -> gen_server:call(pick(Ss), {add, I}, infinity) end)) end || _ <- lists:seq(1, 16)]),
    T = sum([gen_server:call(P, total) || P <- Ss]), [gen_server:stop(P) || P <- Ss],
    {sum(R), T};

test(aliases, S) ->
    sum(all([fun() ->
        sum(times(S, fun(I) ->
            {P, _} = spawn_monitor(fun() -> receive {A, X} -> A ! {A, X}, A ! {A, X}, exit(done) end end),
            A = monitor(process, P, [{alias, reply_demonitor}]),
            P ! {A, I}, X = receive {A, Y} -> Y end,
            % The second answer goes nowhere.
            receive {'DOWN', _, process, P, done} -> ok end,
            receive {A, _} -> exit(twice); {'DOWN', A, _, _, _} -> exit(still_monitored) after 0 -> X end
        end))
    end || _ <- lists:seq(1, 8)]));

test(requests, S) ->
    sum(all([fun() ->
        Rs = [{spawn_request(fun() -> exit({r, I}) end, [monitor, {priority, pick([low, normal, high])}]), I} || I <- lists:seq(1, S)],
        sum([receive {spawn_reply, R, ok, P} -> receive {'DOWN', R, process, P, {r, I}} -> I end end || {R, I} <- Rs])
    end || _ <- lists:seq(1, 6)]));

%% All get a turn, whatever their priority, once there is nothing else to do.
test(spread, S) ->
    sum(all([fun() -> process_flag(priority, pick([low, normal, normal, high])), busy(S * 100), 1 end || _ <- lists:seq(1, 60)]));

%% ---- code

%% A module is replaced while others call it. Nobody ever sees half of one.
test(code, S) ->
    Load = fun(N) -> {ok, stress_code, B} = compile:forms([{attribute, 1, module, stress_code}, {attribute, 1, export, [{a, 0}, {b, 0}]},
        {function, 1, a, 0, [{clause, 1, [], [], [{tuple, 1, [{integer, 1, N}, {call, 1, {atom, 1, c}, []}]}]}]},
        {function, 1, b, 0, [{clause, 1, [], [], [{string, 1, lists:duplicate(20, $a + N rem 20)}]}]},
        {function, 1, c, 0, [{clause, 1, [], [], [{integer, 1, N}]}]}], []), B end,
    Bs = [Load(N) || N <- lists:seq(1, 6)],
    code:purge(stress_code), {module, _} = code:load_binary(stress_code, "none", hd(Bs)),
    R = all([fun() -> times(S div 10 + 2, fun(I) -> {module, _} = code:load_binary(stress_code, "none", lists:nth(1 + I rem 6, Bs)), code:soft_purge(stress_code) end), 0 end]
         ++ [fun() -> times(S * 10, fun(_) -> {N, N} = stress_code:a(), [C, C | _] = stress_code:b() end), 1 end || _ <- lists:seq(1, 6)]),
    code:purge(stress_code), code:delete(stress_code), code:purge(stress_code), sum(R);

%% ---- ports

test(ports, S) ->
    sum(all([fun() ->
        P = open_port({spawn_executable, "/bin/cat"}, [binary, stream, use_stdio]),
        Data = [rand:bytes(rand:uniform(3000)) || _ <- lists:seq(1, S div 10 + 1)],
        [port_command(P, D) || D <- Data], All = iolist_to_binary(Data),
        true(collect(P, byte_size(All), []) =:= All, echo), port_close(P), erlang:crc32(All) band 16#ffff
    end || _ <- lists:seq(1, 6)]));

%% ---- what the VM says about itself

%% Everybody asks for what all schedulers know together, while processes and tables come and go. Nothing gets lost, runs backwards or never comes.
test(looks, S) ->
    Kept = [ets:new(kept, []) || _ <- lists:seq(1, 10)], Ps = [spawn_link(fun() -> receive never -> ok end end) || _ <- lists:seq(1, 20)],
    R = all([fun() -> times(S, fun(_) -> wait_for([spawn(?MODULE, child, []) || _ <- lists:seq(1, 5)]), ets:delete(ets:new(gone, [])) end), 0 end || _ <- lists:seq(1, 4)]
         ++ [fun() ->
                 lists:foldl(fun(_, Before) ->
                     true(Kept -- ets:all() =:= [], tables), N = erlang:system_info(process_count), true(N > 20 andalso N < 100000, {processes, N}),
                     true(Ps -- processes() =:= [], processes),
                     Now = [begin {All, Since} = statistics(W), true(Since >= 0 andalso Since =< All, {W, All, Since}), All end || W <- [wall_clock, runtime, reductions]]
                         ++ [element(1, statistics(context_switches)), element(1, statistics(garbage_collection)), erlang:monotonic_time(), element(2, element(1, statistics(io)))],
                     true(lists:all(fun({A, B}) -> A =< B end, lists:zip(Before, Now)), {Before, Now}), Now
                 end, [0, 0, 0, 0, 0, erlang:system_info(start_time), 0], lists:seq(1, S)), 1
             end || _ <- lists:seq(1, 6)]),
    [begin unlink(P), exit(P, kill) end || P <- Ps], true(length(ets:all()) >= 10, tables), sum(R);

%% Several of the others at the same time.
test(mixed, S) ->
    hash(all([fun() -> rand:seed(exsss, {erlang:phash2(T), S, I}), {I, test(T, S div 4 + 4)} end || {I, T} <- lists:enumerate([rings, storm, traps, selective, table_counters, exits, atomics_sum, binaries, appends, aliases, requests, tree, table_rows, monitors])])).

%% ---- parts of the tests

ring(N, Rounds, Tokens) ->
    Me = self(),
    First = lists:foldl(fun(_, Next) -> spawn_link(?MODULE, ring_node, [Next, 0]) end, Me, lists:seq(1, N)),
    [First ! {token, Rounds, T, 0} || T <- Tokens],
    R = ring_home(First, length(Tokens), 0), First ! stop, receive stop -> ok end, unlink_all(), R.
unlink_all() -> ok.
ring_home(_, 0, Sum) -> Sum;
ring_home(First, N, Sum) ->
    receive
        {token, 0, T, X} -> ring_home(First, N - 1, Sum + X + hash(T));
        {token, K, T, X} -> First ! {token, K - 1, T, X + 1}, ring_home(First, N, Sum)
    end.
ring_node(Next, N) ->
    receive
        {token, K, T, X} -> Next ! {token, K, T, X + 1}, ring_node(Next, N + 1);
        stop -> Next ! stop
    end.
child() -> ok.
grow(D, _) when D =< 0 -> {1, 0};
grow(D, W) ->
    Rs = [spawn_monitor(fun() -> exit(grow(D - 1 - I rem 3, W)) end) || I <- lists:seq(1, W)],
    {1 + sum([receive {'DOWN', R, process, P, {N, _}} -> N end || {P, R} <- Rs]), D}.
catch_lookup(T) -> try ets:lookup(T, x) catch error:badarg -> gone end.
back(_, '$end_of_table', L) -> lists:reverse(L);
back(T, K, L) -> back(T, ets:prev(T, K), [K | L]).
portions('$end_of_table', L) -> L;
portions({Some, Next}, L) -> portions(ets:select(Next), L ++ Some).
%% N changes of rows that only this process has. Answers what is there at the end.
crowd(T, _, P, 0, Mine) ->
    L = lists:sort([{K, V, B} || {K, {V, B}} <- maps:to_list(Mine)]),
    true(lists:sort(ets:match_object(T, {{'_', P}, '_', '_'})) =:= L, {mine, P}), L;
crowd(T, Type, P, N, Mine) ->
    K = {rand:uniform(400), P}, V = rand:uniform(1000), B = <<V:700>>, Row = {K, V, B}, There = maps:find(K, Mine),
    New = case rand:uniform(12) of
        X when X < 5 -> [ets:delete(T, K) || Type =/= set, Type =/= ordered_set], true = ets:insert(T, Row), Mine#{K => {V, B}};
        5 -> true(ets:insert_new(T, Row) =:= (There =:= error), insert_new), case There of error -> Mine#{K => {V, B}}; _ -> Mine end;
        6 -> true(ets:take(T, K) =:= case There of {ok, {V1, B1}} -> [{K, V1, B1}]; error -> [] end, take), maps:remove(K, Mine);
        7 -> true = ets:delete(T, K), maps:remove(K, Mine);
        8 when (Type =:= set orelse Type =:= ordered_set), There =/= error -> {ok, {V1, B1}} = There, true(ets:update_counter(T, K, {2, 5}) =:= V1 + 5, counter), Mine#{K => {V1 + 5, B1}};
        9 when (Type =:= set orelse Type =:= ordered_set), There =/= error -> true = ets:update_element(T, K, {2, V}), {ok, {_, B1}} = There, Mine#{K => {V, B1}};
        10 ->
            K2 = {500 + N, P}, [ets:delete(T, X) || X <- [K, K2], Type =/= set, Type =/= ordered_set],
            true = ets:insert(T, [Row, {K2, N, B}]), true(ets:member(T, K) andalso ets:member(T, K2), both), Mine#{K => {V, B}, K2 => {N, B}};
        11 -> true(ets:select_delete(T, [{{K, '_', '_'}, [], [true]}]) =:= case There of error -> 0; _ -> 1 end, select_delete), maps:remove(K, Mine);
        _ -> true(ets:lookup(T, K) =:= case There of {ok, {V1, B1}} -> [{K, V1, B1}]; error -> [] end, lookup), Mine
    end,
    crowd(T, Type, P, N - 1, New).
walk(_, '$end_of_table', L) -> L;
walk(T, K, L) -> walk(T, ets:next(T, K), [K | L]).
reach([], _, Seen) -> Seen;
reach([X | Xs], Edges, Seen) ->
    case lists:member(X, Seen) of
        true -> reach(Xs, Edges, Seen);
        false -> reach([B || {A, B} <- Edges, A =:= X] ++ [A || {A, B} <- Edges, B =:= X] ++ Xs, Edges, [X | Seen])
    end.
ended([], N) -> receive {'DOWN', _, _, _, _} -> exit(twice) after 0 -> N end;
ended([R | Rs], N) ->
    receive {'DOWN', R, process, _, Why} -> true(lists:member(Why, [normal, a, {b, [1]}, noproc]), Why), ended(Rs, N + 1) end.
in_order(_, 0, Sum) -> Sum;
in_order(Seen, N, Sum) ->
    receive {P, I, B} ->
        true(map_get(P, Seen) =:= I - 1, order), <<I:16, _/binary>> = B,
        in_order(Seen#{P := I}, N - 1, (Sum * 1 + P * I) band 16#fffffff)
    end.
swap(A, I, N) -> X = atomics:get(A, I), case atomics:compare_exchange(A, I, X, X + N) of ok -> ok; _ -> swap(A, I, N) end.
check_parts(N) ->
    receive
        {part, B, Sum} -> true(erlang:adler32(B) =:= Sum, part), check_parts(N + 1);
        {stop, From} -> From ! {self(), ok}
    end.
count_up(A) -> atomics:add(A, 1, 1), count_up(A).
wait_until(F) -> case F() of true -> ok; false -> erlang:yield(), wait_until(F) end.
question_loop(I) -> receive {tick, From} -> From ! {tock, I}, question_loop(I) end.
collect(_, 0, L) -> iolist_to_binary(lists:reverse(L));
collect(P, N, L) -> receive {P, {data, D}} -> collect(P, N - byte_size(D), [D | L]) end.

%% ---- tables that move while they are read

moves(Name, Other, F, Rounds) ->
    Reader = spawn_link(fun() -> told_reader() end),
    R = sum([move_round(Name, Other, F, G, Reader) || G <- lists:seq(1, Rounds)]),
    Reader ! stop,
    R.

move_round(Name, Other, F, G, Reader) ->
    Tag = F * 100000 + G,
    Options = [named_table, public, {write_concurrency, G rem 3 =:= 0}],
    Name = ets:new(Name, Options),
    T = ets:whereis(Name),
    true = ets:insert(Name, rows(Tag)),
    Me = self(),
    Loose = spawn_opt(fun() -> loose_reader(Me, Name, Other, T, F) end, [link, monitor]),
    seen(Reader, T, Tag),
    seen(Reader, Name, Tag),
    %% Many writers at one table without parts give it some.
    all([fun() -> times(400, fun(I) -> ets:update_counter(T, 1 + (I + W) rem 32, 1) end), 0 end || W <- lists:seq(1, 8)]),
    seen(Reader, Name, Tag),
    seen(Reader, T, Tag),
    Other = ets:rename(Name, Other),
    no_table(Reader, Name),
    seen(Reader, Other, Tag),
    seen(Reader, T, Tag),
    Name = ets:new(Name, Options),
    U = ets:whereis(Name),
    true = ets:insert(Name, rows(Tag + 50000)),
    seen(Reader, Name, Tag + 50000),
    seen(Reader, Other, Tag),
    true = ets:setopts(T, {protection, protected}),
    told(Reader, fun() -> only_read(T, Tag) end),
    true = ets:setopts(T, {protection, private}),
    no_table(Reader, T),
    seen(Reader, U, Tag + 50000),
    true = ets:setopts(T, {protection, public}),
    seen(Reader, T, Tag),
    %% The owner alone reads a private table, whoever that is.
    true = ets:give_away(T, Reader, take),
    told(Reader, fun() -> receive {'ETS-TRANSFER', _, _, take} -> ets:setopts(T, {protection, private}) end, read_all(T, Tag), ok end),
    gone(T),
    told(Reader, fun() -> read_all(T, Tag), ets:setopts(T, {protection, public}), ets:give_away(T, Me, back), ok end),
    receive {'ETS-TRANSFER', _, Reader, back} -> ok end,
    seen(Reader, T, Tag),
    true = ets:delete(T),
    %% New tables take the places that are free now, with and without parts.
    Again = [ets:new(again, [public, {write_concurrency, W}]) || W <- [false, true]],
    [true = ets:insert(A, rows(Tag + 70000)) || A <- Again],
    no_table(Reader, T),
    no_table(Reader, Other),
    [true = ets:delete(A) || A <- Again],
    seen(Reader, Name, Tag + 50000),
    true = ets:delete(U),
    no_table(Reader, Name),
    no_table(Reader, U),
    {P, M} = Loose,
    P ! stop,
    receive {'DOWN', M, process, P, normal} -> ok end,
    1.

rows(Tag) -> [{K, 0, Tag} || K <- lists:seq(1, 32)].

told_reader() ->
    receive
        {do, From, Do} -> From ! {done, self(), Do()}, told_reader();
        stop -> ok
    end.
told(Reader, Do) -> Reader ! {do, self(), Do}, receive {done, Reader, ok} -> ok end.
seen(Reader, T, Tag) -> told(Reader, fun() -> [read_all(T, Tag) || _ <- [1, 2, 3, 4, 5, 6, 7, 8]], ok end).
no_table(Reader, T) -> told(Reader, fun() -> gone(T) end).

%% Each call is one that compiled code can answer without leaving.
read_all(T, Tag) ->
    K = 1 + erlang:phash2(Tag, 32),
    true = ets:member(T, K),
    [{K, N, Tag}] = ets:lookup(T, K),
    Tag = ets:lookup_element(T, K, 3),
    M = ets:update_counter(T, K, 1),
    true(M > N, {count, N, M}),
    ok.
only_read(T, Tag) ->
    true = ets:member(T, 5),
    [{5, _, Tag}] = ets:lookup(T, 5),
    Tag = ets:lookup_element(T, 5, 3),
    no_table = counted(T),
    ok.
gone(T) ->
    [no_table, no_table, no_table, no_table] = [has(T), found(T), element_of(T), counted(T)],
    ok.
%% Each is a function of its own that answers what it got, so that compiled code asks in the short way.
has(T) -> try ets:member(T, 5) of X -> X catch error:badarg -> no_table end.
found(T) -> try ets:lookup(T, 5) of X -> X catch error:badarg -> no_table end.
element_of(T) -> try ets:lookup_element(T, 5, 3) of X -> X catch error:badarg -> no_table end.
counted(T) -> try ets:update_counter(T, 5, 1) of X -> X catch error:badarg -> no_table end.

%% A name stands for a table of this family or for none. A reference stands for one table only, and for none once that has ended.
loose_reader(Parent, Name, Other, T, F) ->
    receive stop -> ok
    after 0 ->
        K = 1 + erlang:unique_integer([positive]) rem 32,
        [loose(X, K, F) || X <- [Name, Other, Name, T]],
        loose_reader(Parent, Name, Other, T, F)
    end.
loose(X, K, F) ->
    try ets:lookup(X, K) of
        [] -> ok;
        [{K, _, Tag}] -> true(Tag div 100000 =:= F, {other_table, X, Tag})
    catch error:badarg -> ok end,
    try ets:lookup_element(X, K, 3) of V -> true(V div 100000 =:= F, {other_element, X, V}) catch error:badarg -> ok end,
    try ets:member(X, K) of B -> true(is_boolean(B), B) catch error:badarg -> ok end.

%% Other tables come and go, with and without parts, so that places are used again.
noise(N) ->
    receive stop -> ok
    after 0 ->
        T = ets:new(noise, [public, {write_concurrency, N rem 2 =:= 0}]),
        true = ets:insert(T, [{K, 0, -1} || K <- lists:seq(1, 32)]),
        [ets:update_counter(T, K, 1) || K <- lists:seq(1, 32)],
        true = ets:delete(T),
        erlang:yield(),
        noise(N + 1)
    end.
