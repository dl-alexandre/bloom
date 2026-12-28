%% What once went differently in a system that has booted. run.py starts one for each of these functions, on OTP and on an installation
%% of OTP made by scripts/otp.sh that runs on this project's VM, and compares what it prints and the status it ends with.
-module(booted).
-export([binary_holders/0, invalid_wait/0, subtract_shared/0, priority_progress/0, priority_port/0, bound_priority/0, local_priority/0, first_priority/0, subtract_counts/0, bounded_sequences/0, bounded_rows/0, bounded_addresses/0, bag_chain/0, ordered_under_load/0, delete_while_writing/0, stopped_with_processes/0, stopped_with_stubborn_ones/0, stopped_with_sockets/0, first_killed/0, supervisor_killed/0, halted_with_words/0, echo/0, datagram/0, unread/0, too_long_for_its_head/0, put_nothing_back/0, memory_for_what/0, waits_for_whole_milliseconds/0, constant_funs/0, profilers/0, traced_files/0, traced_ends/0, traced_sessions/0, traced_flags_go_along/0, traced_rules/0, traced_versions/0, versions_come_back/0, rooms_are_used_again/0, allocators/0, later_is_greater/0, limited_bags/0, signals/0, asked_to_end/0, deep_traces/0, first_port/0, covered/0, widths/0, release/0, unique_integers/0, bare_socket/0, socket_that_reads_on/0, socket_of_the_dead/0, socket_backend/0, file_over_socket/0, names_of_hosts/0, asks_its_port/0, linux_socket_options/0, append_holders/0, handover/0, shared_views/0, input_while_polling/0, busy_handover/0, closed_at_transfer/0, polled_at_transfer/0, full_views/0, bounded_products/0]).
-export([fib/1, sum/2, told/1, works/1, init/1, handle_event/2, handle_call/2]).

say(X) -> io:format("~0p~n", [X]).

%% `init` kills whoever is left, and asks about some that have ended already.
stopped_with_processes() -> [spawn(fun() -> receive never -> ok end end) || _ <- lists:seq(1, 50)], say(stops), init:stop().
stopped_with_stubborn_ones() -> [spawn(fun() -> process_flag(trap_exit, true), stubborn() end) || _ <- lists:seq(1, 2000)], say(stops), init:stop(7).
stubborn() -> receive _ -> stubborn() end.
stopped_with_sockets() -> spawn(fun() -> _ = pair([]), receive never -> ok end end), timer:sleep(100), say(stops), init:stop(3).

%% The system ends with these, and says why.
first_killed() -> say([erts_internal:is_system_process(P) || P <- [whereis(init), whereis(erts_code_purger), whereis(kernel_sup), self()]]), exit(whereis(init), kill), receive after 10000 -> say(still_there) end.
supervisor_killed() -> logger:set_primary_config(level, none), exit(whereis(kernel_sup), kill), receive after 10000 -> say(still_there) end.
halted_with_words() -> halt("some words").

%% What is there takes other amounts in each system, but what a program adds is as much in both.
memory_for_what() ->
    All = erlang:memory(), M = maps:from_list(All),
    say([K || {K, _} <- All]),
    say([[N > 0 || {_, N} <- All], maps:get(total, M) =:= maps:get(processes, M) + maps:get(system, M),
        maps:get(system, M) >= lists:sum([maps:get(K, M) || K <- [atom, binary, code, ets]])]),
    What = [binary, ets, processes, atom, code], Before = erlang:memory(What),
    B = binary:copy(<<"abcd">>, 1000000), T = ets:new(t, []), [ets:insert(T, {I, lists:seq(1, 20)}) || I <- lists:seq(1, 10000)], L = lists:seq(1, 200000),
    say([{K, (N - O) div 1000000} || {{K, O}, {K, N}} <- lists:zip(Before, erlang:memory(What)), K =/= processes]),
    More = erlang:memory(processes) - proplists:get_value(processes, Before),
    say({More > 3000000, More < 20000000, byte_size(B), length(L)}),
    say([try erlang:memory(X) of [] -> []; N -> N > 0 catch E:R -> {E, R} end || X <- [ets, [], foo, [foo], "a", 1, low, maximum, [total, foo]]]),
    Names = erlang:system_info(alloc_util_allocators), say(Names),
    say([lists:sort([K || K <- Names, V <- [erlang:system_info({Q, K})], [{instance, _, I} | _] <- [V], lists:keymember(mbcs, 1, I)]) || Q <- [allocator, allocator_sizes]]),
    say([try erlang:system_info(X) of _ -> ok catch E:R -> {E, R} end || X <- [{allocator, foo}, {allocator, [foo]}, {allocator_sizes, 1}, {memory_internal, a, []}, {memory_internal, make_ref(), [foo]},
        {memory_internal, make_ref(), a}, {memory_internal, make_ref(), []}, {allocator_sizes, make_ref(), [ets_alloc]}]]).

%% ---- time and funs

%% A time begins with the next millisecond of the clock, so whoever waits for one again and again waits for more than that.
waits_for_whole_milliseconds() ->
    Now = fun() -> erlang:monotonic_time(microsecond) end,
    Took = fun(Do, N) -> B = Now(), Do(N), Now() - B >= N * 1000 end,
    say([lists:all(fun(_) -> Took(Do, N) end, lists:seq(1, 20)) || N <- [1, 3], Do <- [fun(X) -> receive after X -> ok end end, fun(X) -> erlang:send_after(X, self(), x), receive x -> ok end end, fun(X) -> erlang:start_timer(X, self(), x), receive {timeout, _, x} -> ok end end]]),
    B = Now(), [receive after 1 -> ok end || _ <- lists:seq(1, 50)], say(Now() - B >= 75000),
    erlang:send_after(5, self(), first), receive after 5 -> ok end, say([receive first -> first after 20 -> none end, receive after 0 -> ok end]),
    T = erlang:send_after(1000, self(), x), Left = erlang:read_timer(T), say([Left =< 1000, Left > 990]).

%% One that has caught nothing is the same each time, and nobody knows who made it.
constant_funs() ->
    [begin
         Text = integer_to_binary(N,Base),
         Text = list_to_binary(integer_to_list(N,Base))
     end || N <- [0,1,-1,1 bsl 59,-(1 bsl 59),(1 bsl 59)-1], Base <- lists:seq(2,36)],
    Make = fun() -> fun(X) -> {x, X} end end, F = Make(), Z = self(), G = fun(X) -> {Z, X} end,
    say([erts_debug:same(Make(), Make()), erts_debug:flat_size(F), erts_debug:flat_size(G), [erlang:fun_info(X, pid) =:= {pid, whereis(init)} || X <- [F, G]], erlang:fun_info(F, env)]),
    spawn(fun() -> receive {A, H} -> A ! {erts_debug:same(H, F), H(1)} end end) ! {Z, F}, receive M -> say(M) end,
    Load = fun(V) -> {ok, funs, B} = compile:forms([{attribute, 1, module, funs}, {attribute, 1, export, [{make, 0}]}, {function, 1, make, 0, [{clause, 1, [], [], [{'fun', 1, {clauses, [{clause, 1, [{var, 1, 'X'}], [], [{tuple, 1, [{integer, 1, V}, {var, 1, 'X'}]}]}]}}]}]}]), {module, funs} = code:load_binary(funs, "funs", B) end,
    Load(1), Old = funs:make(), Load(2), Try = fun() -> try Old(1) catch E:R -> {E, element(1, R)} end end,
    say([Try(), erlang:fun_info(Old, name), erlang:check_process_code(self(), funs), code:soft_purge(funs), Try(), erlang:fun_info(Old, name), erlang:fun_info(Old, arity), (funs:make())(1)]).

%% ---- tracing. Random steps are in compat/otp/traces.erl.

fib(N) when N < 2 -> N; fib(N) -> sum(fib(N - 1), fib(N - 2)).
sum(A, B) -> A + B.
works(N) -> apply(?MODULE, fib, [N]) + lists:sum(lists:map(fun(X) -> X * 2 end, lists:seq(1, N))).
told(L) -> receive {get, P} -> P ! {told, lists:reverse(L)}, told([]); M -> told([M | L]) end.

%% What a tracer has been told, without what differs from run to run.
heard(T, Names) ->
    R = erlang:trace_delivered(all), receive {trace_delivered, all, R} -> ok end, T ! {get, self()}, receive {told, L} -> [without(lists:nthtail(1, tuple_to_list(M)), Names) || M <- L] end.
without([H | T], N) -> [without(H, N) | without(T, N)];
without(T, N) when is_tuple(T) -> list_to_tuple(without(tuple_to_list(T), N));
without(P, N) when is_pid(P) -> proplists:get_value(P, N, other);
without(X, _) when is_reference(X) -> reference;
without(X, _) -> X.
%% A process that does what it is told to.
worker() -> spawn(fun W() -> receive {From, Do} -> From ! {did, catch Do()}, W(); _ -> W() end end).
do(P, Do) -> P ! {self(), Do}, receive {did, X} -> X end.

%% The tools of OTP that count and measure calls: the times differ, the counts do not.
profilers() ->
    cprof:start(?MODULE), works(8), cprof:pause(), say(cprof:analyse(?MODULE)), cprof:stop(),
    [begin
        {_, {Type, L}} = tprof:profile(?MODULE, works, [8], #{type => Type, report => return}),
        say({Type, lists:sort([{M, F, A, [case X of {_, N, W} when Type =:= call_memory -> {N, W}; {_, N, _} -> N end || X <- Q]} || {M, F, A, Q} <- L, M =:= ?MODULE orelse M =:= lists, F =/= fib])})
    end || Type <- [call_count, call_time, call_memory]].
%% `fprof` has a port write the trace to a file.
traced_files() ->
    File = "traced." ++ os:getpid(), Result = File ++ ".result", {group_leader, Was} = process_info(self(), group_leader), {ok, Null} = file:open("/dev/null", [write]), group_leader(Null, self()),
    fprof:apply(fun() -> P = self(), spawn_link(fun() -> P ! {x, works(5)} end), receive {x, X} -> X end end, [], [{file, File}, {procs, [self()]}]),
    ok = fprof:profile([{file, File}]), ok = fprof:analyse([{dest, Result}]), group_leader(Was, self()), {ok, [_ | L]} = file:consult(Result), [file:delete(X) || X <- [File, Result]],
    say(lists:sort([{F, N} || {_, {F, N, _, _}, _} <- lists:flatten(L), is_tuple(F), element(1, F) =:= ?MODULE])).

traced_ends() ->
    [begin
        T = spawn(?MODULE, told, [[]]), P = spawn(fun() -> receive go -> ok end, case How of returns -> ok; fails -> exit(boom); killed -> receive never -> ok end end end),
        erlang:trace(P, true, [{tracer, T} | Flags]), M = monitor(process, P), P ! go, timer:sleep(5), How =:= killed andalso exit(P, kill), receive {'DOWN', M, _, _, _} -> ok end,
        say({How, Flags, [case X of [p, W, {_, _, _}] -> W; [p, W, {_, _, _}, _] -> W; [p | R] -> R end || X <- heard(T, [{P, p}])]})
    end || How <- [returns, fails, killed], Flags <- [[running], [exiting], [running, exiting, procs]]].

%% Who comes last is told first, and named last.
traced_sessions() ->
    T = spawn(?MODULE, told, [[]]), P = worker(), Names = [one, two, three], S = [{N, trace:session_create(N, T, [])} || N <- Names],
    Rule = fun(N) -> [{'_', [], [{message, N}]}] end, Who = fun(About) -> L = trace:session_info(About), [case X of {N, _} -> N; _ -> X end || X <- L] end, Look = fun() -> do(P, fun() -> ?MODULE:fib(1) end), say({Who({?MODULE, fib, 1}), Who(P), heard(T, [{P, p}])}) end,
    [begin trace:process(X, P, true, [call]), trace:function(X, {?MODULE, fib, 1}, Rule(N), []), Look() end || {N, X} <- S],
    erlang:trace(P, true, [call, {tracer, T}]), erlang:trace_pattern({?MODULE, fib, 1}, Rule(old), [local]), Look(),
    trace:function(element(2, hd(S)), {?MODULE, fib, 1}, false, []), Look(), trace:function(element(2, hd(S)), {?MODULE, fib, 1}, Rule(again), [local]), Look(),
    [trace:process(X, new, true, [procs]) || {_, X} <- S], do(P, fun() -> {_, Ref} = spawn_monitor(fun() -> ok end), receive {'DOWN', Ref, _, _, _} -> ok end end), say([X || [_, spawned | _] = X <- heard(T, [{P, p}])]),
    [trace:session_destroy(X) || {_, X} <- S], Look().

traced_flags_go_along() ->
    [begin
        T = spawn(?MODULE, told, [[]]), O = spawn(?MODULE, told, [[]]), P = worker(), Q = worker(), Names = [{T, t}, {O, o}, {P, p}, {Q, q}],
        See = fun(X) -> [without(element(2, erlang:trace_info(X, I)), Names) || I <- [flags, tracer]] end,
        erlang:trace(P, true, [{tracer, T}, procs | Flags]), Other =/= none andalso erlang:trace(Q, true, [{tracer, O} | Other]),
        do(P, fun() -> link(Q) end), I1 = {See(P), See(Q)}, C = do(P, fun() -> spawn_link(fun() -> receive never -> ok end end) end),
        say({Flags, Other, I1, See(P), See(C), heard(T, [{C, c} | Names]), heard(O, Names)}), unlink(C), erlang:trace(P, false, [procs, {tracer, O}]), say(See(P))
    end || Flags <- [[set_on_link], [set_on_first_link], [set_on_spawn], [set_on_first_spawn, set_on_first_link]], Other <- [none, [procs, set_on_first_link]]].

%% A rule can change what is traced, and not every one is for messages.
traced_rules() ->
    [begin
        T = spawn(?MODULE, told, [[]]), P = worker(), F =/= none andalso erlang:trace(P, true, [{tracer, T} | F]),
        R = try erlang:trace_pattern(E, [{'_', [], [Do]}], O) catch C:X -> {C, X} end, do(P, fun() -> self() ! x, ?MODULE:fib(1) end),
        say({E, O, F, Do, R, erlang:trace_info(P, flags), [lists:sublist(X, 2) || X <- heard(T, [{P, p}]), O =:= []]}), erlang:trace_pattern(E, E =:= send orelse E =:= 'receive', O)
    end || {E, O} <- [{{?MODULE, fib, 1}, [local]}, {{?MODULE, fib, 1}, [meta]}, {send, []}, {'receive', []}], F <- [none, [call], [call, send, 'receive', silent]],
        Do <- [{trace, [], [send]}, {trace, [call], []}, {silent, false}, {silent, true}, {message, {caller}}, {message, 1}]],
    P = worker(), T = spawn(?MODULE, told, [[]]), do(P, fun() -> ok end), erlang:trace(P, true, [call, {tracer, T}]), erlang:trace_pattern({erlang, '_', '_'}, true, [local]),
    do(P, fun() -> erlang:yield(), F = fun ?MODULE:fib/1, {apply(?MODULE, fib, tl([2, 1])), apply(F, tl([2, 1])), erlang:crc32("a")} end), say(heard(T, [])),
    do(P, fun() -> {E, A} = binary_to_term(term_to_binary({erlang, apply})), F = fun ?MODULE:fib/1, {E:A(?MODULE, fib, [1]), E:A(F, [1]), apply(E, A, tl([1, E, A, [?MODULE, fib, [1]]])), (fun erlang:apply/3)(?MODULE, fib, tl([2, 1]))} end), say(heard(T, [])).

%% A new version of a module has no marks, but for those that were asked for before.
traced_versions() ->
    Load = fun() -> {ok, marked, B} = compile:forms([{attribute, 1, module, marked}, {attribute, 1, export, [{f, 0}, {g, 0}]} | [{function, 1, N, 0, [{clause, 1, [], [], [{atom, 1, N}]}]} || N <- [f, g]]]), {module, marked} = code:load_binary(marked, "marked", B) end,
    T = spawn(?MODULE, told, [[]]), P = worker(), erlang:trace(P, true, [call, {tracer, T}]),
    Look = fun() -> do(P, fun() -> {marked:f(), marked:g()} end), say({[element(2, erlang:trace_info({marked, N, 0}, I)) || N <- [f, g], I <- [traced, call_count]], heard(T, [])}) end,
    Load(), Look(), say(erlang:trace_pattern({marked, '_', '_'}, true, [local, call_count])), Look(), Load(), Look(),
    say(erlang:trace_pattern(on_load, true, [local, call_count])), say([erlang:trace_info(on_load, I) || I <- [traced, call_count, all]]), Load(), Look(), code:purge(marked), Look(),
    erlang:trace_pattern(on_load, false, [local, call_count]), say(erlang:trace_info(on_load, foo)), Load(), Look(), code:purge(marked), code:delete(marked), say(erlang:trace_info({marked, f, 0}, traced)).

%% ---- what a purged module leaves

purged_one(V, N) ->
    Fun = {'fun', 1, {clauses, [{clause, 1, [{var, 1, 'X'}], [], [{tuple, 1, [{integer, 1, V}, {var, 1, 'X'}]}]}]}},
    Constant = erl_parse:abstract({V, "text", <<"bytes of ", (integer_to_binary(V))/binary>>, 1.5, 1 bsl 80, #{a => [V]}, [lists:seq(1, V)]}),
    More = [{function, 1, list_to_atom("g" ++ integer_to_list(I)), 0, [{clause, 1, [], [], [erl_parse:abstract({I, float(V)})]}]} || I <- lists:seq(1, N)],
    {ok, purged, B} = compile:forms([{attribute, 1, module, purged}, {attribute, 1, compile, [export_all]}, {function, 1, make, 0, [{clause, 1, [], [], [Fun]}]}, {function, 1, constant, 0, [{clause, 1, [], [], [Constant]}]} | More], [nowarn_export_all]),
    B.
load_purged(B) -> {module, purged} = code:load_binary(purged, "purged", B).
tried(F) -> try F(a) catch E:{R, _} -> {E, R}; E:R -> {E, R} end.

%% A fun belongs to what its module said, not to how often that was loaded.
versions_come_back() ->
    [A, B] = [purged_one(V, N) || {V, N} <- [{1, 0}, {2, 30}]], load_purged(A), F = purged:make(), C = purged:constant(),
    Look = fun(What) -> say({What, tried(F), purged:make() =:= F, [X || {_, X} <- [erlang:fun_info(F, name)]]}) end,
    Look(first), load_purged(A), Look(twice), code:purge(purged), Look(purged), load_purged(B), G = purged:make(), Look(other), code:purge(purged), Look(purged),
    load_purged(A), Look(back), code:purge(purged), Look(purged), say(tried(G)), code:delete(purged), code:purge(purged), say([tried(F), tried(G)]), say(C).
%% The code of one goes where another one was, and nobody notices. Some modules are mostly instructions, and some mostly what these refer to.
rooms_are_used_again() ->
    rand:seed(exsss, {1, 2, 3}), Names = [list_to_atom("room" ++ [C]) || C <- "abcdefgh"], Number = fun(N) -> {integer, 1, N} end, X = {var, 1, 'X'}, Self = {call, 1, {atom, 1, self}, []},
    Clause = fun(P, B) -> {clause, 1, P, [], B} end, Is = fun(V, N, K) -> {V, float(V + 1000 * N), <<"bytes of ", (integer_to_binary(V))/binary>>, lists:seq(1, K rem 7)} end,
    Make = fun(Name, V, N, K) ->
        Calls = [{function, 1, list_to_atom("g" ++ integer_to_list(I)), 0, [Clause([], lists:duplicate(5, Self) ++ [Number(I + V)])]} || I <- lists:seq(1, N)],
        Of = {function, 1, 'of', 1, [Clause([Number(I * 3)], [Number(I * V)]) || I <- lists:seq(1, K)] ++ [Clause([X], [{tuple, 1, [X, erl_parse:abstract(Is(V, N, K))]}])]},
        {ok, Name, B} = compile:forms([{attribute, 1, module, Name}, {attribute, 1, compile, [export_all]}, Of | Calls], [nowarn_export_all, nowarn_unused_vars]), {B, V, N, K} end,
    Some = maps:from_list([{Name, list_to_tuple([Make(Name, V, A, B) || V <- lists:seq(1, 6), {A, B} <- [{rand:uniform(30), 3}, {2, rand:uniform(100)}]])} || Name <- Names]),
    Right = fun(Name, {_, V, N, K}) ->
        [begin R = list_to_atom("g" ++ integer_to_list(I)), true = Name:R() =:= I + V end || I <- [1, N]], [true = Name:'of'(I * 3) =:= I * V || I <- [1, K]], true = Name:'of'(x) =:= {x, Is(V, N, K)},
        try Name:'of'() catch error:undef:S -> [{Name, 'of', [], _}, {booted, _, _, _} | _] = S end end,
    Round = fun(_, There) ->
        Name = lists:nth(rand:uniform(8), Names), {B, _, _, _} = One = element(rand:uniform(12), maps:get(Name, Some)), {module, Name} = code:load_binary(Name, "room", B), rand:uniform(2) > 1 andalso code:purge(Name),
        Now = case rand:uniform(3) of 1 -> code:purge(Name), code:delete(Name), code:purge(Name), maps:remove(Name, There); _ -> There#{Name => One} end, maps:foreach(Right, Now), Now
    end,
    First = lists:foldl(Round, #{}, lists:seq(1, 300)), Before = erlang:memory(code), Then = lists:foldl(Round, First, lists:seq(1, 600)),
    say([{Name, V} || {Name, {_, V, _, _}} <- lists:sort(maps:to_list(Then))]), say(erlang:memory(code) - Before < 1000000).
%% A package asks how much room there is for literals before it keeps something for good.
allocators() ->
    Names = fun N([{K, V} | T]) when is_atom(K) -> [{K, N(V)} | N(T)]; N([X | T]) -> [N(X) | N(T)]; N(X) when is_integer(X) -> number; N(X) -> X end,
    All = erlang:system_info({allocator, erts_mmap}), [{default_mmap, _}, {literal_mmap, L}] = All, {_, [{sizes, S}, {free_segs, F}]} = lists:keyfind(supercarrier, 1, L),
    say([Names(S), Names(F), proplists:get_value(total, S) - proplists:get_value(used, S) > 1000000000, erlang:system_info({allocator_sizes, erts_mmap}), try erlang:system_info({allocator, erts_map}) catch error:R -> R end]),
    say([I || {instance, I, _} <- erlang:system_info({allocator, literal_alloc})]).
%% A program that keeps things by their processes shows them in the order in which they came, although places are used again.
later_is_greater() ->
    New = fun(N) -> [spawn(fun() -> receive stop -> ok end end) || _ <- lists:seq(1, N)] end,
    End = fun(P) -> M = monitor(process, P), exit(P, kill), receive {'DOWN', M, _, _, _} -> ok end end,
    say(lists:usort([begin
        Old = New(20), [End(P) || P <- Old, erlang:phash2(P, 2) =:= 0], Late = New(20),
        All = [self() | Old] ++ Late, [End(P) || P <- Old ++ Late], All =:= lists:sort(All)
    end || _ <- lists:seq(1, 50)])),
    Old = New(10), [End(P) || P <- Old, erlang:phash2(P, 2) =:= 0], Late = New(10), say(lists:suffix(Late, processes())),
    Open = fun(N) -> [open_port({spawn, "/bin/cat"}, []) || _ <- lists:seq(1, N)] end,
    A = Open(5), [port_close(P) || P <- [lists:nth(4, A), lists:nth(2, A)]], B = Open(5),
    say([A ++ B =:= lists:sort(A ++ B), erlang:ports() =:= lists:sort(erlang:ports()), lists:suffix(B, erlang:ports())]).
%% All objects of one key in a bag are found together, and a limit gives the newest ones first. Elixir asks for the last
%% value of an attribute that way.
limited_bags() ->
    All = fun All('$end_of_table') -> ['$end']; All({L, '$end_of_table'}) -> [L]; All({L, {_, At, Limit, _, More, N} = C}) -> [{L, At, Limit, More, N} | All(ets:select(C))] end,
    [begin
        T = ets:new(t, [Type]), [ets:insert(T, {{a, k}, N}) || N <- [1, 2, 3, 4, 5, 7, 6]], [ets:insert(T, {b, N}) || N <- [1, 2]],
        [say({Type, K, Limit, All(ets:select(T, [{{K, '$1'}, Guards, ['$1']}], Limit))}) || K <- [{a, k}, b, c], Guards <- [[], [{'>', '$1', 2}]], Limit <- [1, 2, 3, 6, 7, 8]],
        say([ets:match(T, {{a, k}, '$1'}, 7), ets:match_object(T, {b, '_'}, 2), element(1, ets:select_reverse(T, [{{{a, k}, '$1'}, [], ['$1']}], 2))]),
        {L, C} = ets:match(T, {{a, k}, '$1'}, 2), ets:delete(T, {a, k}), say([L, All(ets:match(C))]), ets:delete(T)
    end || Type <- [bag, duplicate_bag]].
%% Signals of the operating system: `erl_signal_server` is told of those that are handled, also while others are busy, and the program
%% that sent them is not concerned.
signals() ->
    Me = self(), ok = gen_event:add_handler(erl_signal_server, ?MODULE, Me),
    Send = fun(Name) -> os:cmd("kill -" ++ Name ++ " " ++ os:getpid()) end, Busy = spawn(fun Loop() -> Loop() end),
    [begin say([S, os:set_signal(S, handle), Send(Name), receive {came, X} -> X after 5000 -> nothing end]), say([os:set_signal(S, ignore), Send(Name), receive {came, Y} -> Y after 50 -> nothing end]) end
        || {S, Name} <- [{sighup, "HUP"}, {sigusr2, "USR2"}, {sigalrm, "ALRM"}, {sigabrt, "ABRT"}, {sigcont, "CONT"}, {sigwinch, "WINCH"}]],
    exit(Busy, kill), say(os:cmd("trap 'echo heard' HUP; kill -HUP $$; echo done")),
    %% Also when nothing else happens.
    ok = os:set_signal(sighup, handle), os:cmd("(sleep 0.3; kill -HUP " ++ os:getpid() ++ ") > /dev/null 2>&1 &"), {T, Z} = timer:tc(fun() -> receive {came, Z} -> Z after 5000 -> nothing end end), say([Z, T < 3000000]),
    say([catch os:set_signal(S, H) || {S, H} <- [{sigkill, handle}, {sighup, other}, {sigstop, handle}, {sigchld, ignore}]]), say(os:cmd("exit 3; echo no") ++ os:cmd("echo yes")).
%% Whoever ends a system from outside asks for it in this way, and everything is shut down in order.
asked_to_end() ->
    logger:set_primary_config(level, none), say(element(1, init:get_status())), os:cmd("kill -TERM " ++ os:getpid()), receive after 10000 -> say(late) end.
%% Tells a process which signals `erl_signal_server` hears of.
init(To) -> {ok, To}.
handle_event(E, To) -> To ! {came, E}, {ok, To}.
handle_call(_, To) -> {ok, ok, To}.
%% One port is there from the beginning, which programs find when they look for any port at all.
first_port() ->
    Try = fun(F) -> try F() catch C:E -> {C, E} end end, [P] = erlang:ports(),
    say([is_port(P), erlang:system_info(port_count), whereis(forker), [erlang:port_info(P, K) || K <- [name, links, connected, input, output, os_pid, registered_name, monitors, monitored_by, queue_size, locking, parallelism]] =:=
        [{name, "forker"}, {links, []}, {connected, whereis(init)}, {input, 0}, {output, 0}, {os_pid, undefined}, [], {monitors, []}, {monitored_by, []}, {queue_size, 0}, {locking, driver_level}, {parallelism, false}]]),
    say([Try(fun() -> port_command(P, "x") end), Try(fun() -> port_control(P, 1, "x") end), Try(fun() -> erlang:port_call(P, 1, x) end), Try(fun() -> port_connect(P, self()) end), erlang:port_info(P, connected) =:= {connected, self()}]),
    M = erlang:monitor(port, P), say([is_reference(M), Try(fun() -> link(P) end), erlang:port_info(P, links) =:= {links, [self()]}, unlink(P), erlang:demonitor(M)]),
    say(erl_ddll:loaded_drivers()), P ! {self(), {command, "x"}}, say(receive X -> X after 50 -> none end).
%% `cover` asks the runtime system whether it counts lines by itself. If not, it adds that to the module.
covered() ->
    ok = file:write_file("counted.erl", "-module(counted).\n-export([f/1, g/0]).\nf(0) ->\n  zero;\nf(N) when N > 0 ->\n  f(N - 1).\ng() ->\n  never.\n"),
    {ok, _} = cover:start(), say(cover:compile("counted.erl")), say([counted:f(3), counted:f(0), catch counted:f(-1)] =/= []),
    [say(cover:analyse(counted, What, Level)) || What <- [coverage, calls], Level <- [line, clause, function, module]], say(cover:which_nodes()), cover:stop(), say(code:which(counted)).
%% How many columns characters take, which the shell asks for, in ranges of the same width.
widths() ->
    {module, _} = code:ensure_loaded(prim_tty), Of = fun(C) -> try prim_tty:npwcwidth(C) catch E:R -> {E, R} end end,
    Ranges = lists:foldl(fun(C, [{From, To, X} | More]) -> case Of(C) of X -> [{From, C, X} | More]; Y -> [{C, C, Y}, {From, To, X} | More] end end, [{0, 0, Of(0)}], lists:seq(1, 16#3ffff)),
    say([length(Ranges), erlang:phash2(Ranges), lists:sublist(lists:reverse(Ranges), 12)]), say([{C, Of(C)} || C <- [16#110000, -1, 16#7fffffff, 16#80000000, 1 bsl 40, a, $\n, 16#4e00, 16#1f600, 16#301]]).
%% A release has a runtime system of its own, with the modules it begins with next to it, and runs from any directory.
release() ->
    Version = fun(A) -> _ = application:load(A), {ok, V} = application:get_key(A, vsn), V end, Erts = erlang:system_info(version),
    _ = file:del_dir_r("there"), [file:delete("small." ++ X) || X <- ["script", "boot", "tar.gz"]],
    ok = file:write_file("small.rel", io_lib:format("~p.~n", [{release, {"small", "1"}, {erts, Erts}, [{A, Version(A)} || A <- [kernel, stdlib]]}])),
    say(systools:make_script("small", [silent, {path, []}]) =:= error), say(systools:make_tar("small", [{erts, code:root_dir()}, silent]) =:= error),
    ok = erl_tar:extract("small.tar.gz", [compressed, {cwd, "there"}]), {ok, Here} = file:get_cwd(), Root = Here ++ "/there", Bin = Root ++ "/erts-" ++ Erts ++ "/bin",
    say(os:cmd("ROOTDIR=" ++ Root ++ " BINDIR=" ++ Bin ++ " EMU=beam PROGNAME=erl " ++ Bin ++ "/erlexec -boot " ++ Root ++ "/releases/1/start -noshell -eval 'spawn(fun() -> timer:sleep(20000), halt(9, [{flush, false}]) end), io:format(\"~p~n\", [[code:root_dir() =:= \"" ++ Root ++
        "\", [element(1, A) || A <- application:which_applications()], code:which(lists) =/= non_existing, length([P || P <- code:get_path(), lists:prefix(\"" ++ Root ++ "\", P)])]]), halt().' 2>&1")).
%% Integers that nobody else has are far below 0 unless one asks for others, and programs make names of them.
unique_integers() ->
    F = fun(O) -> [erlang:unique_integer(O) || _ <- lists:seq(1, 1000)] end, [A, B, C, D] = [F(O) || O <- [[], [positive], [monotonic], [monotonic, positive]]],
    say([[lists:all(fun(X) -> X < 0 end, L), lists:all(fun(X) -> X > 0 end, L), length(lists:usort(L)), abs(hd(L)) bsr 40] || L <- [A, B, C, D]]),
    say([lists:sort(C) =:= C, lists:sort(D) =:= D, lists:min(C) + (1 bsl 59) >= 0, length(lists:usort(A ++ C)) > 1000, erlang:unique_integer() < 0, erlang:unique_integer([monotonic]) > lists:last(C)]),
    say([catch erlang:unique_integer(O) || O <- [x, [x], [positive | x], [positive, x]]]).
%% ExUnit asks for longer stack traces than usual, and Elixir's evaluation counts on getting them.
deep_traces() ->
    Me = self(), logger:set_primary_config(level, none),
    [begin
        Old = erlang:system_flag(backtrace_depth, D),
        Caught = [try d0({4, F}) catch _:_:S -> length(S) end || F <- [fun() -> error(x) end, fun() -> 1 + Me end, fun() -> throw(x) end, fun() -> hd(Me) end, fun() -> nosuch:function() end, fun() -> error(x, [1, 2]) end, fun() -> lists:map(3, 4) end]],
        {_, M} = spawn_monitor(fun() -> d0({4, fun() -> error(x) end}) end), Down = receive {'DOWN', M, _, _, {x, S1}} -> length(S1) end,
        {'EXIT', {x, S2}} = (catch d0({4, fun() -> error(x) end})), {current_stacktrace, S3} = d0({4, fun() -> process_info(self(), current_stacktrace) end}),
        Raised = [try erlang:raise(error, x, [{m, f, 1, [{line, I}]} || I <- lists:seq(1, N)]) catch _:_:T -> length(T) end || N <- [0, 1, 8, 9, 21, 100]],
        say({D, Old, Caught, Down, length(S2), length(S3), Raised})
    end || D <- [0, 1, 2, 5, 8, 9, 20, 64, 65, 5000, 8]].
d0(X) -> element(1, {d1(X)}).
d1(X) -> element(1, {d2(X)}).
d2(X) -> element(1, {d3(X)}).
d3(X) -> element(1, {d4(X)}).
d4(X) -> element(1, {d5(X)}).
d5(X) -> element(1, {d6(X)}).
d6(X) -> element(1, {d7(X)}).
d7(X) -> element(1, {d8(X)}).
d8(X) -> element(1, {d9(X)}).
d9({0, F}) -> element(1, {F()});
d9({N, F}) -> element(1, {d0({N - 1, F})}).

%% ---- sockets

pair(Options) ->
    {ok, L} = gen_tcp:listen(0, [{ip, {127, 0, 0, 1}}, {active, false} | Options]),
    {ok, N} = inet:port(L),
    {ok, C} = gen_tcp:connect({127, 0, 0, 1}, N, [{active, false} | Options]),
    {ok, A} = gen_tcp:accept(L),
    {C, A}.

%% Compare setopts errors and the state left behind, including absent and empty values.
linux_socket_options() ->
    case os:type() of
        {unix, linux} ->
            [begin
                {ok, S} = prim_inet:open(P, F, T),
                say({F, P, prim_inet:getopts(S, [netns, pktoptions])}),
                [say({O, prim_inet:setopts(S, [{O, V}]), prim_inet:getopts(S, [O])})
                 || {O, V} <- [{priority, 5}, {priority, 300}, {netns, <<"test">>}, {netns, <<>>},
                               {bind_to_device, <<"no-such-link">>}, {bind_to_device, <<"lo">>},
                               {tos, 8}, {ttl, 7}, {recvtos, true}, {recvttl, true}]],
                prim_inet:close(S)
            end || {P, T} <- [{tcp, stream}, {udp, dgram}], F <- [inet, inet6, local]],
            [begin
                {ok, R} = prim_socket:open(Domain, Type, default, #{}),
                say({Domain, Type, maps:get(protocol, prim_socket:info(R)),
                     maps:with([num_pip, num_ptcp, num_pudp], maps:get(counters, prim_socket:info()))}),
                prim_socket:close(R), prim_socket:finalize_close(R)
            end || Domain <- [inet, inet6, local], Type <- [stream, dgram]],
            say(inet:ifget("no-such-link", [flags, hwaddr])),
            {C, A} = pair([{recvtos, true}, {recvttl, true}, {tos, 8}]),
            say(inet:getopts(A, [pktoptions])),
            gen_tcp:close(A), gen_tcp:close(C);
        _ -> ok
    end.

echo() ->
    [begin
        {C, A} = pair([binary, {packet, Packet}]),
        P = spawn_link(fun() -> receive go -> back(A) end end),
        ok = gen_tcp:controlling_process(A, P), P ! go,
        say({Packet, [begin ok = gen_tcp:send(C, D), {ok, X} = gen_tcp:recv(C, case Packet of raw -> byte_size(D); _ -> 0 end), {X =:= D, erlang:phash2(X)} end || N <- [1, 10, 1000, 100000], D <- [<<(binary:copy(<<"x">>, N))/binary, "\n">>]]}),
        say([gen_tcp:recv(C, 0, 20), gen_tcp:shutdown(C, write), gen_tcp:recv(C, 0), gen_tcp:close(C)])
    end || Packet <- [raw, 4]].
back(A) -> case gen_tcp:recv(A, 0) of {ok, D} -> ok = gen_tcp:send(A, D), back(A); _ -> gen_tcp:close(A) end.

%% `ignorefd` and the state of a socket for datagrams that was opened from a file are asked about in compat/otp/sockets.erl.
datagram() ->
    [S, R] = [begin {ok, X} = gen_udp:open(0, [binary, {ip, {127, 0, 0, 1}}, {active, false}]), X end || _ <- [1, 2]],
    {ok, N} = inet:port(R),
    say([gen_udp:send(S, {127, 0, 0, 1}, N, "one"), element(3, element(2, gen_udp:recv(R, 0, 1000))), inet:setopts(R, [{active, once}]), gen_udp:send(S, {127, 0, 0, 1}, N, <<"two">>), receive {udp, R, _, _, D} -> D after 1000 -> late end, inet:getopts(R, [active])]).

%% What is put back comes first.
unread() ->
    {C, A} = pair([binary]),
    say([gen_tcp:unrecv(C, "before "), gen_tcp:send(A, "after"), gen_tcp:recv(C, 7, 1000), gen_tcp:recv(C, 5, 1000)]).

%% The module `socket` and what stands on it. All else about it is asked in compat/otp/bare_sockets.erl.
two(Domain, Address) ->
    {ok, L} = socket:open(Domain, stream), ok = socket:bind(L, Address), ok = socket:listen(L), {ok, N} = socket:sockname(L),
    {ok, C} = socket:open(Domain, stream), ok = socket:connect(C, N), {ok, A} = socket:accept(L), ok = socket:close(L), {C, A}.
here() -> #{family => inet, addr => loopback, port => 0}.
bare_socket() ->
    [begin
        {C, A} = two(Domain, Address),
        {select, {select_info, _, R}} = socket:recv(A, 0, [], nowait),
        ok = socket:send(C, <<"hello">>),
        say([receive {'$socket', A, select, R} -> told after 5000 -> late end, socket:recv(A, 0, [], nowait), socket:recv(A, 0, [], 20)]),
        {_, M} = spawn_monitor(fun() -> Big = binary:copy(<<"0123456789">>, 300000), ok = socket:send(C, Big), ok = socket:sendmsg(C, #{iov => [<<"a">>, <<"bc">>]}), ok = socket:close(C) end),
        {ok, Got} = socket:recv(A, 3000003),
        say([erlang:phash2(Got), receive {'DOWN', M, _, _, Why} -> Why end, socket:recv(A, 0), socket:close(A), socket:recv(A, 0), maps:get(rstates, socket:info(A))])
    end || {Domain, Address} <- [{inet, here()}, {local, #{family => local, path => name()}}]].
name() -> F = "socket" ++ os:getpid(), file:delete(F), F.
%% Whoever has got a part keeps its turn, and the others wait behind.
socket_that_reads_on() ->
    {C, A} = two(inet, here()), Me = self(),
    ok = socket:setopt(A, {otp, rcvbuf}, {3, 4}), {'$socket', S} = A,
    ok = socket:send(C, <<"abcdefghijklmno">>), timer:sleep(20),
    say([prim_socket:recv(S, 0, [], make_ref()), maps:get(num_readers, socket:info(A))]),
    spawn(fun() -> Me ! prim_socket:recv(S, 0, [], make_ref()), receive {'$socket', _, What, _} -> Me ! What after 5000 -> Me ! late end end),
    say(receive X -> X end),
    say([prim_socket:recv(S, 0, [], make_ref()), prim_socket:recv(S, 0, [], make_ref()), receive Y -> Y end]),
    say(try prim_socket:finalize_close(S) catch Kind:Why -> {Kind, Why} end).
%% It is closed with its owner, and those who wait for it hear that. The other end has another owner: if both died together, whoever waits could
%% hear of the end of the connection first.
socket_of_the_dead() ->
    Me = self(), P = spawn(fun() -> {C, A} = two(inet, here()), ok = socket:setopt(C, {otp, controlling_process}, Me), Me ! {C, A}, receive stop -> ok end end),
    {C, A} = receive {_, _} = CA -> CA end,
    {select, {select_info, _, R}} = socket:recv(A, 0, [], nowait), P ! stop,
    say([receive {'$socket', A, abort, {R, Why}} -> Why after 5000 -> late end, socket:recv(A, 0), socket:send(C, <<"a">>), socket:monitor(A) =:= A]).
socket_backend() ->
    O = [{inet_backend, socket}, binary, {active, false}],
    {ok, L} = gen_tcp:listen(0, O ++ [{packet, 2}]), {ok, N} = inet:port(L), {ok, C} = gen_tcp:connect("localhost", N, O ++ [inet, {packet, 2}]), {ok, A} = gen_tcp:accept(L),
    say([gen_tcp:send(C, "one"), gen_tcp:send(C, binary:copy(<<"x">>, 60000)), gen_tcp:recv(A, 0), erlang:phash2(gen_tcp:recv(A, 0)), inet:setopts(A, [{active, once}]), gen_tcp:send(C, "two"),
        receive {tcp, A, D} -> D after 5000 -> late end, gen_tcp:close(C), gen_tcp:recv(A, 0), inet:getopts(L, [packet, mode, active])]).
file_over_socket() ->
    F = name(), ok = file:write_file(F, binary:copy(<<"0123456789">>, 100000)), {ok, H} = file:open(F, [read, raw, binary]), {C, A} = two(inet, here()),
    Me = self(), spawn_link(fun() -> Me ! [erlang:phash2(socket:recv(A, 1000000)), socket:recv(A, 7), socket:recv(A, 1, 20)] end),
    say([socket:sendfile(C, H, 0, 0), socket:sendfile(C, H, 5, 7), receive X -> X end, file:close(H), socket:sendfile(C, H, 0, 5), file:delete(F)]).
%% Whoever asks its port something goes on when the port has answered, and does not wait for a turn of all others each time.
asks_its_port() ->
    erlang:system_flag(schedulers_online, 1), erlang:yield(), {ok, S} = gen_udp:open(0), C = counters:new(1, []),
    [spawn_link(fun() -> counts_turns(C) end) || _ <- lists:seq(1, 10)], timer:sleep(10),
    Before = counters:get(C, 1), [inet:getopts(S, [active]) || _ <- lists:seq(1, 300)], After = counters:get(C, 1),
    say([{turns_of_others, After - Before < 100}, {ran_at_all, Before > 0}]).
counts_turns(C) -> counters:add(C, 1, 1), erlang:yield(), counts_turns(C).
names_of_hosts() ->
    say([net:getnameinfo(#{family => inet, addr => loopback, port => 80}, [numerichost]), net:getservbyname("https", tcp), net:getservbyport(443), net:getservbyname([300], tcp), net:getaddrinfo("127.0.0.1", "http"),
        net:if_name2index("lo0"), net:if_name2index("nosuch"), net:gethostname() =:= inet:gethostname()]).

%% ---- what goes differently by choice. run.py has both answers.

%% OTP sends them all the same, with the head of a shorter one, and whoever reads takes the rest for the next packets.
too_long_for_its_head() ->
    [begin
        {C, A} = pair([binary, {packet, Packet}]),
        say([gen_tcp:send(C, binary:copy(<<1>>, N)), gen_tcp:send(C, "next"), case gen_tcp:recv(A, 0, 1000) of {ok, X} -> byte_size(X); E -> E end])
    end || {Packet, N} <- [{1, 256}, {2, 65536}]].

%% OTP makes its buffer as long as what is put back, which is then too short for anything.
put_nothing_back() -> {C, A} = pair([binary]), say([gen_tcp:unrecv(C, ""), gen_tcp:send(A, "abc"), gen_tcp:recv(C, 0, 1000)]).

%% I4, I10. A copy and a received binary cannot be extended in place. An
%% earlier view of an append still sees its writer's reservation, but its
%% own bytes must stay unchanged.
append_holders() ->
    %% Keep the collection schedule out of this measurement of reservations.
    {Pid, Ref} = spawn_opt(fun holders/0, [monitor, {min_heap_size, 1000000}, {min_bin_vheap_size, 1000000}]),
    receive {'DOWN', Ref, process, Pid, Reason} -> say(Reason) end.

holders() ->
    B = binary:copy(<<"x">>, 256),
    {C, A} = pair([binary]),
    ok = gen_tcp:send(C, B),
    {ok, FromPort} = gen_tcp:recv(A, 256, 5000),
    ok = gen_tcp:close(A), ok = gen_tcp:close(C),
    W = grow_bytes(256, <<>>),
    <<_:8, Rest/binary>> = W,
    PartOf = grow_bytes(256, <<>>),
    Piece = binary:part(PartOf, 0, 256),
    First = grow_bytes(256, <<>>),
    Last = grow_bytes(1, First),
    Sent = grow_bytes(256, <<>>),
    Parent = self(),
    spawn_link(fun() -> receive {value, X} -> Parent ! {received, X, appended(X)} end end) ! {value, Sent},
    receive {received, Sent, R} -> say({received, R}) end,
    Local = grow_bytes(256, <<>>), self() ! {local, Local},
    receive {local, LocalCopy} -> say({local, appended(LocalCopy), binary:referenced_byte_size(Local)}) end,
    [say({Kind, appended(X)}) || {Kind, X} <-
        [{copy, B}, {again, binary:copy(B)}, {literal, <<0:2048>>},
         {list, list_to_binary(binary_to_list(B))}, {iolist, iolist_to_binary([B, B])},
         {singleton, list_to_binary([grow_bytes(256, <<>>)])},
         {bif, term_to_binary(B)}, {driver, FromPort}, {matched, W}, {rest, Rest},
         {part, Piece}, {source, PartOf}, {earlier, First}, {latest, Last},
         {sent, Sent}, {loop, grow_bytes(1000, <<>>)}]], ok.

grow_bytes(0, B) -> B;
grow_bytes(N, B) -> grow_bytes(N - 1, <<B/binary, $x>>).

appended(B) ->
    Before = binary:referenced_byte_size(B),
    Copy = binary:copy(B),
    Tail = binary:copy(<<"y">>, 100000),
    Bigger = <<B/binary, Tail/binary>>,
    Copy = B,
    Bigger = iolist_to_binary([Copy, Tail]),
    {Before, binary:referenced_byte_size(B), binary:referenced_byte_size(Bigger)}.

%% I6, I7, I10. The accepting process exits immediately. Only the new
%% owner should see the data and the end of the stream, in that order.
handover() ->
    handover(true),
    handover(once).

handover(Active) ->
    {ok, L} = gen_tcp:listen(0, [binary, {ip, {127, 0, 0, 1}}, {active, Active}]),
    {ok, N} = inet:port(L),
    Parent = self(),
    {Owner, Ref} = spawn_monitor(fun() ->
        {ok, S} = gen_tcp:accept(L),
        Parent ! {accepted, self()},
        %% In once mode the data and FIN can both be pending. The first
        %% delivery switches the port to passive until its new owner rearms it.
        case Active of once -> receive sent -> ok end; true -> ok end,
        ok = gen_tcp:controlling_process(S, Parent),
        Parent ! {socket, S}
    end),
    {ok, C} = gen_tcp:connect({127, 0, 0, 1}, N, [{active, false}]),
    receive {accepted, Owner} -> ok end,
    ok = gen_tcp:send(C, <<"hello">>), ok = gen_tcp:close(C), Owner ! sent,
    receive
        {socket, S} ->
            receive {'DOWN', Ref, process, Owner, normal} -> ok end,
            Data = next_tcp(S),
            case Active of once -> ok = inet:setopts(S, [{active, once}]); true -> ok end,
            say({Active, Data, next_tcp(S)});
        {'DOWN', Ref, process, Owner, _} -> say(owner_failed)
    after 5000 -> say(late) end,
    ok = gen_tcp:close(L).

next_tcp(S) ->
    receive
        {tcp, S, Data} -> Data;
        {tcp_closed, S} -> closed
    after 5000 -> late end.

%% I4, I6, I7, I10. Readers reconstruct each round independently. Keep
%% their views live across growth, collection, migration and writer exit.
shared_views() ->
    %% Several views can refer to one young, inline chunk.
    [begin
         Bin = binary:copy(<<I>>,I),
         <<_:3,Body:9/bits,_/bits>> = Bin,
         Tail = binary:part(Bin,1,I-1),
         Views = {Body,Tail,Bin,Body},
         erlang:garbage_collect(),
         {Body,Tail,Bin,Body} = Views,
         <<I,Tail/binary>> = Bin,
         <<_:3,Body:9/bits,_/bits>> = binary:copy(<<I>>,I)
     end || I <- [2,31,65,128,255]],
    Count = min(8, erlang:system_info(schedulers_online)),
    Readers = [spawn_opt(fun() -> read_views(S, []) end,
                         [link, {scheduler, S}]) || S <- lists:seq(1, Count)],
    {Writer, Ref} = spawn_opt(fun() ->
        local_writer(Count),
        write_views(Readers, Count, 48, <<>>)
    end, [monitor, {scheduler, 1}]),
    receive {'DOWN', Ref, process, Writer, Why} -> normal = Why end,
    [R ! {check, self()} || R <- Readers],
    [receive {checked, R, 48} -> ok end || R <- Readers],
    say(unchanged).

local_writer(Count) ->
    B = grow_bytes(300, <<>>),
    self() ! {only_here, B},
    _ = process_flag(scheduler, Count),
    erlang:garbage_collect(),
    receive {only_here, Copy} ->
        More = binary:copy(<<$y>>, 100000),
        Longer = <<Copy/binary, More/binary>>,
        true = binary:referenced_byte_size(B) >= byte_size(Longer),
        B = binary:copy(<<$x>>, 300),
        Longer = iolist_to_binary([B, More])
    end.

write_views(_, _, 0, _) -> ok;
write_views(Rs, Count, N, Last) ->
    First = grow_bytes(300 + N, <<Last/binary, N>>),
    self() ! {copy, First},
    Bigger = grow_bytes(31, First),
    View = case N rem 3 of
        0 -> binary:part(Bigger, 1, byte_size(First) - 2);
        1 -> First;
        2 -> Bigger
    end,
    [R ! {keep, self(), View, N} || R <- Rs],
    Next = grow_bytes(257, Bigger),
    _ = process_flag(scheduler, 1 + N rem Count),
    erlang:garbage_collect(),
    receive {copy, Old} -> Old = expected_first(N) end,
    <<48, Tail/binary>> = Next,
    Next = iolist_to_binary([expected_first(N), binary:copy(<<$x>>, 288)]),
    Tail = binary:part(Next, 1, byte_size(Next) - 1),
    [receive {kept, R} -> ok end || R <- Rs],
    write_views(Rs, Count, N - 1, Next).

expected_first(N) ->
    Earlier = [[I, binary:copy(<<$x>>, 588 + I)] || I <- lists:seq(48, N + 1, -1)],
    iolist_to_binary([Earlier, N, binary:copy(<<$x>>, 300 + N)]).

read_views(S, Kept) ->
    S = erlang:system_info(scheduler_id),
    receive
        {keep, Writer, B, N} ->
            First = expected_first(N),
            Expected = case N rem 3 of
                0 -> binary:part(First, 1, byte_size(First) - 2);
                1 -> First;
                2 -> iolist_to_binary([First, binary:copy(<<$x>>, 31)])
            end,
            B = Expected,
            Writer ! {kept, self()},
            erlang:garbage_collect(),
            [true = (X =:= Y) || {X, Y} <- Kept],
            read_views(S, [{B, Expected} | Kept]);
        {check, Parent} ->
            erlang:garbage_collect(),
            [true = (X =:= Y) || {X, Y} <- Kept],
            Parent ! {checked, self(), length(Kept)}
    end.

%% I4, I7. Keep asking the port a synchronous question while the peer
%% sends. Replacing one reply with another must not starve readiness.
input_while_polling() ->
    {ok, L} = gen_tcp:listen(0, [binary, {active, true}]),
    {ok, N} = inet:port(L),
    Parent = self(),
    Client = spawn_link(fun() ->
        {ok, C} = gen_tcp:connect({127, 0, 0, 1}, N, [binary, {active, false}]),
        receive {send, Parent} -> ok end,
        ok = gen_tcp:send(C, <<"data">>),
        ok = gen_tcp:close(C)
    end),
    {ok, S} = gen_tcp:accept(L),
    [erlang:port_info(S, connected) || _ <- lists:seq(1, 10)],
    Client ! {send, Parent},
    say(poll_input(S, 100000)),
    gen_tcp:close(S),
    gen_tcp:close(L).

poll_input(S, Left) ->
    receive
        {tcp, S, <<"data">>} -> received;
        {tcp_closed, S} -> closed_first
    after 0 ->
        case Left of
            0 -> starved;
            _ -> erlang:port_info(S, connected), poll_input(S, Left - 1)
        end
    end.

%% A third process can hand the port on while its old owner is computing.
%% An outstanding port_info reply belongs to that owner alone.
busy_handover() ->
    process_flag(scheduler, 1),
    Parent = self(),
    {C, S} = pair([binary]),
    Owner = spawn_opt(fun() ->
        receive start -> ok end,
        Work = binary:copy(<<0>>, 67108864),
        ok = inet:setopts(S, [{active, true}]),
        Parent ! ready,
        receive after 40 -> ok end,
        {connected, _} = erlang:port_info(S, connected),
        Parent ! {done, erlang:md5(Work)},
        receive stop -> ok end
    end, [link, {scheduler, min(2, erlang:system_info(schedulers_online))}]),
    ok = gen_tcp:controlling_process(S, Owner),
    Owner ! start,
    receive ready -> ok end,
    receive after 90 -> ok end,
    spawn_link(fun() -> true = erlang:port_connect(S, Parent), Parent ! switched end),
    receive switched -> ok end,
    ok = gen_tcp:send(C, <<"test">>),
    receive {tcp, S, <<"test">>} -> ok after 250 -> error(late_input) end,
    receive {done, <<_:128>>} -> ok end,
    Owner ! stop,
    gen_tcp:close(C), gen_tcp:close(S),
    say(ok).

%% A peer may finish before the transfer. Count transfers that deliver the
%% data first and the close second. A few can lose the race even on stock.
closed_at_transfer() -> check_transfer(direct).
polled_at_transfer() -> check_transfer(poll).

check_transfer(Mode) ->
    case erlang:system_info(schedulers_online) of
        1 ->
            Wins = length([ok || _ <- lists:seq(1, 100), transfer_after_close(Mode)]),
            true = Wins >= 75;
        _ -> ok
    end,
    say(ok).

transfer_after_close(Mode) ->
    Parent = self(),
    IP = {127, 0, 0, 1},
    {ok, L} = gen_tcp:listen(0, [binary, {ip, IP}, {active, true}]),
    {ok, N} = inet:port(L),
    Server = spawn_link(fun() ->
        {ok, S} = gen_tcp:accept(L),
        receive go -> ok end,
        case Mode of poll -> erlang:port_info(S, connected); direct -> ok end,
        Parent ! {result, S, gen_tcp:controlling_process(S, Parent)}
    end),
    {ok, C} = gen_tcp:connect(IP, N, [{active, false}]),
    ok = gen_tcp:send(C, <<"hello">>),
    ok = gen_tcp:close(C),
    Server ! go,
    Result = receive
        {result, S, ok} ->
            next_input(S, 100000) =:= <<"hello">> andalso next_input(S, 100000) =:= closed;
        {result, _, _} -> false
    after 3000 -> error(timeout)
    end,
    gen_tcp:close(L),
    Result.

next_input(_, 0) -> starved;
next_input(S, N) ->
    receive
        {tcp, S, B} -> B;
        {tcp_closed, S} -> closed
    after 0 ->
        erlang:port_info(S, connected),
        next_input(S, N - 1)
    end.

%% A whole piece has its own right to append. An unsuccessful search,
%% in contrast, returns the argument. Keep collection out of this check.
full_views() ->
    [begin
         <<_:3,One:1/binary,_/bits>> = <<0:3,I,0:5>>,
         <<I,I,I>> = iolist_to_binary([One,[<<I>>]|One])
     end || I <- lists:seq(0,255)],
    {Pid, Ref} = spawn_opt(fun() ->
        [append_piece(K) || K <- [part, bif, left, right, short, raw, no_match]],
        ok
    end, [monitor, {min_heap_size, 1000000}, {min_bin_vheap_size, 1000000}]),
    receive {'DOWN', Ref, process, Pid, Reason} -> normal = Reason end,
    say(ok).

append_piece(Kind) ->
    B = grow_bytes(300, <<>>),
    V = case Kind of
        part -> binary:part(B, 0, 300);
        bif -> erlang:binary_part(B, 0, 300);
        left -> element(1, split_binary(B, 300));
        right -> element(2, split_binary(B, 0));
        short -> element(1, split_binary(B, 10));
        raw -> element(2, erlang:decode_packet(raw, B, []));
        no_match -> hd(binary:split(B, <<"!">>))
    end,
    Before = binary:referenced_byte_size(B),
    Tail = binary:copy(<<42>>, 2000),
    New = <<V/binary, Tail/binary>>,
    New = iolist_to_binary([V, Tail]),
    After = binary:referenced_byte_size(B),
    case Kind of
        short -> 10 = binary:referenced_byte_size(V), Before = After;
        no_match -> true = After > Before;
        _ -> Before = After
    end.

%% A whole-table delete must make progress while batches keep arriving.
delete_while_writing() ->
    [begin
        T = ets:new(t,[Kind,public,{write_concurrency,true}]),
        Parent = self(),
        Writers = [spawn_monitor(fun() ->
            Rows = [{X,X} || X <- lists:seq(300*I,300*I+299)],
            true = ets:insert(T,Rows),
            Parent ! ready,
            receive go -> ok end,
            write_batches(T,Rows,Op)
        end) || I <- lists:seq(1,8)],
        [receive ready -> ok after 5000 -> error(start) end || _ <- Writers],
        [P ! go || {P,_} <- Writers],
        timer:sleep(20),
        true = ets:delete(T),
        [receive {'DOWN',M,process,P,normal} -> ok after 5000 -> error(stop) end || {P,M} <- Writers],
        undefined = ets:info(T)
     end || Kind <- [ordered_set,set], Op <- [insert,insert_new]],
    erlang:display(ok).

write_batches(T,Rows,Op) ->
    try apply(ets,Op,[T,Rows]) of _ -> write_batches(T,Rows,Op)
    catch error:badarg -> ok end.

%% Routing a row also has to make progress while other processes write batches.
ordered_under_load() ->
    T = ets:new(t,[ordered_set,public,{write_concurrency,true}]),
    Parent = self(),
    Writers = [spawn_monitor(fun() ->
        Rows = [{K,K} || K <- lists:seq(I*100,I*100+99)],
        Parent ! ready,
        receive go -> ok end,
        write_batches(T,Rows,insert)
    end) || I <- lists:seq(1,5)],
    [receive ready -> ok after 5000 -> error(start) end || _ <- Writers],
    [P ! go || {P,_} <- Writers],
    timer:sleep(20),
    true = ets:delete(T,123),
    true = ets:insert(T,{1,1}),
    [{1,1}] = ets:lookup(T,1),
    true = ets:delete(T),
    [receive {'DOWN',M,process,P,normal} -> ok after 5000 -> error(stop) end || {P,M} <- Writers],
    erlang:display(ok).

%% OTP keeps the first occurrence of each exact object, even within one insertion.
bag_chain() ->
    T = ets:new(t,[bag,{keypos,2}]),
    B = binary:copy(<<3,4>>,128),
    <<_:3,S:509/bits,_/bits>> = B,
    <<_:5,L:1507/bits,_/bits>> = B,
    M = maps:from_list([{I,#{I => [S,B]}} || I <- lists:seq(1,40)]),
    Values = [-0.0,0.0,1,1.0,1 bsl 120,-(1 bsl 120),B,S,L,<<3:2>>,<<2:2>>,
              #{a => [1|tail]},#{a => [1.0|tail]},M,fun lists:reverse/1,make_ref(),self()],
    Prefix = lists:seq(1,1024),
    Tails = [{Prefix ++ Tail,tail} || Tail <- [[],[1],[1.0],atom,{B,make_ref()}]],
    true = ets:insert(T,Tails),
    true = ets:insert(T,binary_to_term(term_to_binary(Tails))),
    Tails = ets:lookup(T,tail),
    Rows = [{X,key} || X <- Values],
    Copies = binary_to_term(term_to_binary(Rows)),
    true = ets:insert_new(T,Rows ++ Copies),
    false = ets:insert_new(T,[{x,new},{y,key}]),
    [] = ets:lookup(T,new),
    [true = ets:insert(T,R) || R <- Copies],
    Rows = ets:lookup(T,key),
    Values = ets:lookup_element(T,key,1),
    [begin
         D = ets:new(rows,[Type]),
         true = ets:insert(D,[{k,1,S},{k,2,B},{k,3}]),
         [1,2,3] = ets:lookup_element(D,k,2),
         none = ets:lookup_element(D,absent,2,none),
         try ets:lookup_element(D,k,3,none) of
             _ -> error(expected_badarg)
         catch error:badarg -> ok end,
         true = ets:delete(D)
     end || Type <- [bag,duplicate_bag]],
    true = ets:safe_fixtable(T,true),
    true = ets:delete_object(T,{1,key}),
    true = ets:insert(T,{1,key}),
    true = ets:safe_fixtable(T,false),
    Reordered = lists:delete({1,key},Rows) ++ [{1,key}],
    Reordered = ets:lookup(T,key),
    Many = [{I,k} || I <- lists:seq(1,4096)],
    erlang:garbage_collect(),
    true = ets:insert(T,Many),
    Many = ets:lookup(T,k),
    erlang:display(ok).

%% Both entry points consume the first matching occurrences in order.
subtract_counts() ->
    F = fun(A,B,Expected) ->
        Expected = A -- B,
        Expected = lists:subtract(A,B)
    end,
    F([1,1.0,0.0,-0.0,1,1.0],[1.0,1.0,0.0,1],[-0.0,1]),
    B = binary:copy(<<1,2>>,256),
    K = #{k => [B,1 bsl 130]},
    F([K,a,K,K,b],[binary_to_term(term_to_binary(K)),K],[a,K,b]),
    L = lists:seq(1,4096),
    F(L ++ L,lists:reverse(L),L),
    [try F(A,R,[]) of _ -> error(accepted) catch error:badarg -> ok end
     || {A,R} <- [{[],[x|bad]},{[a|bad],[]},{[x|bad],[x]},{[x],[x|bad]}]],
    Many = lists:duplicate(100000,x),
    F([a|Many] ++ [x,b],Many,[a,x,b]),
    erlang:display(ok).

%% OTP queues spawn_opt children at their declared priority before their first turn.
first_priority() ->
    case erlang:system_info(schedulers) of
        1 -> ok;
        _ -> first_on_crew()
    end,
    erlang:display(ok).

first_on_crew() ->
    Parent = self(),
    spawn_opt(fun() ->
        Old = erlang:system_flag(schedulers_online,1),
        P = self(),
        [spawn_opt(fun() -> P ! {first,K} end,[{priority,K}]) || K <- [low,normal,high,max]],
        Order = [receive {first,K} -> K end || _ <- lists:seq(1,4)],
        erlang:system_flag(schedulers_online,Old),
        Parent ! {order,Order}
    end,[{scheduler,1},{priority,max}]),
    receive {order,Result} -> [max,high,normal,low] = Result end.

%% A change while running must affect the next wake. OTP gives normal 64 of the first 72 turns.
local_priority() ->
    Parent = self(),
    spawn_opt(fun() ->
        Old = erlang:system_flag(schedulers_online,1),
        P = self(),
        Jobs = [spawn(fun() ->
            normal = process_flag(priority,K),
            P ! ready, receive go -> ok end,
            [begin P ! {pulse,K}, erlang:yield() end || _ <- lists:seq(1,128)]
        end) || K <- [low,normal]],
        [receive ready -> ok end || _ <- Jobs],
        [J ! go || J <- Jobs],
        Turns = [receive {pulse,K} -> K end || _ <- lists:seq(1,256)],
        erlang:system_flag(schedulers_online,Old),
        Parent ! {normal_turns,length([ok || normal <- lists:sublist(Turns,72)])}
    end,[{scheduler,1},{priority,max}]),
    receive {normal_turns,N} -> 64 = N end,
    erlang:display(ok).

%% OTP places bound and open work in the same priority order.
bound_priority() ->
    Parent = self(),
    spawn_opt(fun() ->
        Old = erlang:system_flag(schedulers_online,1),
        P = self(),
        Orders = [begin
            Jobs = [spawn_opt(fun() -> P ! ready, receive go -> P ! {ran,K} end end,
                [{priority,K}|Binding]) || {K,Binding} <- [{low,B},{normal,B},{high,H},{max,H}]],
            [receive ready -> ok end || _ <- Jobs],
            [J ! go || J <- Jobs],
            [receive {ran,K} -> K end || _ <- Jobs]
        end || {B,H} <- [{[{scheduler,1}],[{scheduler,1}]},{[{scheduler,1}],[]},{[],[{scheduler,1}]}]],
        erlang:system_flag(schedulers_online,Old),
        Parent ! {orders,lists:usort(Orders)}
    end,[{scheduler,1},{priority,max}]),
    receive {orders,Result} -> [[max,high,normal,low]] = Result end,
    erlang:display(ok).

%% I1, I7, I9. A request can run between signals while a high process
%% spins. It cannot take ordinary work along at the caller's priority.
priority_progress() ->
    S = erlang:system_info(schedulers),
    P = self(),
    Q = spawn_opt(fun() -> P ! ready, receive release -> receive work -> P ! ran end end end,
                  [{priority,low},{scheduler,S}]),
    receive ready -> ok end,
    Old = process_flag(priority,max),
    H = spawn_opt(fun() -> P ! spinning, priority_spin() end,
                  [{priority,high},{scheduler,S}]),
    receive spinning -> ok end,
    Q ! work,
    spawn_opt(fun() ->
        A = process_info(Q,priority),
        B = erlang:garbage_collect(Q),
        C = erlang:suspend_process(Q),
        D = erlang:resume_process(Q),
        P ! {answered,A,B,C,D}
    end,[{priority,max},{scheduler,S}]),
    Got = receive {answered,{priority,low},true,true,true} -> ok after 1000 -> blocked end,
    Q ! release,
    Early = receive ran -> early after 0 -> waiting end,
    exit(H,kill),
    process_flag(priority,Old),
    ok = Got, waiting = Early,
    receive ran -> ok after 1000 -> error(stuck) end,
    erlang:display(ok).

priority_spin() -> priority_spin().

%% I9. An active port still gets a turn while its client keeps yielding.
priority_port() ->
    Port = open_port({spawn_executable,os:find_executable("cat")},[binary,use_stdio]),
    true = port_command(Port,<<"a">>),
    receive {Port,{data,<<"a">>}} -> ok after 2000 -> error(start) end,
    Old = process_flag(priority,max),
    true = port_command(Port,<<"b">>),
    Answer = priority_poll(Port,erlang:monotonic_time(millisecond)+1000),
    process_flag(priority,Old),
    port_close(Port),
    erlang:display(Answer).

priority_poll(Port,Limit) ->
    receive {Port,{data,<<"b">>}} -> ok after 0 ->
        case erlang:monotonic_time(millisecond) >= Limit of
            true -> late;
            false -> erlang:yield(), priority_poll(Port,Limit)
        end
    end.

%% I13. Checking identity or the first field must not expand a shared tree.
%% The last removal also leaves a tail that must still be a proper list.
subtract_shared() ->
    %% The start, middle and end coincide. Force the ordered fallback,
    %% including repeated terms, signed zero and an improper suffix.
    Cs = [<<0:64,I:64,0:384>> || I <- lists:seq(1,180)],
    Rs = lists:reverse(tl(Cs)),
    [Head|_] = Cs,
    [Head] = Cs -- Rs,
    Ns = [1,1.0,0.0,-0.0,1 bsl 100,[],one,<<0:3>>],
    All = Ns ++ Cs ++ Ns ++ Cs,
    Gone = Rs ++ [-0.0,1,1.0] ++ Rs,
    Kept = lists:foldl(fun lists:delete/2,All,Gone),
    Kept = All -- Gone,
    Kept = lists:subtract(All,Gone),
    [try U -- V of _ -> error(improper) catch error:badarg -> ok end
     || {U,V} <- [{Cs ++ bad,Rs},{Cs,Rs ++ bad}]],
    Ms = [#{a => I, b => <<I:64>>, c => [I]} || I <- lists:seq(1,2000)],
    [First|_] = Ms,
    [First] = Ms -- lists:reverse(tl(Ms)),
    Tree = lists:foldl(fun(_,T) -> {T,T} end,make_ref(),lists:seq(1,30)),
    L = [{a,Tree},{b,Tree},{c,Tree}],
    [{a,Tree}] = L -- [{b,Tree},{c,Tree}],
    L = [first,second|L] -- [second,first],
    [try A -- B of _ -> error(improper) catch error:badarg -> ok end
     || {A,B} <- [{[a,b|bad],[b,a]},{[a],[a|bad]},{[a|bad],[a]}]],
    Ref = make_ref(), F = fun erlang:length/1,
    Keys = [Ref,F,fun() -> Ref end,1,1.0,0.0,-0.0,1 bsl 120,#{a => 1},
            <<1:3>>,<<1:64,2:3>>,<<1:64,3:3>>,{a,Ref},{a,F},[a|Ref],[a|F]],
    [begin
        Left = [X,Y|Keys] ++ Keys,
        Right = [Y,X,Y,Y],
        Expected = lists:foldl(fun lists:delete/2,Left,Right),
        Expected = Left -- Right,
        Expected = lists:subtract(Left,Right)
    end || X <- Keys, Y <- Keys],
    erlang:display(ok).

%% I7. A receive that raises timeout_value must forget its selective scan.
invalid_wait() ->
    [begin
        self() ! {earlier,T},
        self() ! later,
        try invalid_wait(T) of _ -> error(accepted) catch error:timeout_value -> ok end,
        receive {earlier,T} -> ok after 0 -> error(skipped) end,
        receive later -> ok after 0 -> error(lost) end
    end || T <- [invalid,-1,1 bsl 32,1.5]],
    erlang:display(ok).
invalid_wait(T) -> receive never -> unexpected after T -> timeout end.
%% A product may need one, two or three limbs. Use the result as a
%% live operand across a collection and again after a failing guard.
bounded_products() ->
    Ns = [0, 1, -1, 1 bsl 58, -(1 bsl 59), 1 bsl 59, (1 bsl 64)-1,
          -(1 bsl 127), (1 bsl 128)-1, 1 bsl 129],
    [begin
        X = A * B, X = B * A,
        true = erlang:garbage_collect(),
        true = B =:= 0 orelse X div B =:= A,
        true = checked_product(A, B, X),
        false = checked_product(A, bad, X)
    end || A <- Ns, B <- Ns],
    ok.

checked_product(A, B, X) when A * B =:= X -> true;
checked_product(_, _, _) -> false.

bounded_sequences() ->
    [begin
        L = [{I, self(), make_ref(), <<I>>} || I <- lists:seq(1, N)],
        T = list_to_tuple(L),
        true = erlang:garbage_collect(),
        L = tuple_to_list(T),
        try list_to_tuple([T | wrong]) of _ -> error(accepted_tail) catch error:badarg -> ok end,
        try tuple_to_list(L) of _ -> error(accepted_list) catch error:badarg -> ok end
    end || N <- [0, 1, 11, 12, 13, 23]],
    ok.

%% Colliding hints, deletion, reuse, a non-leading key and a counter
%% crossing the small-integer boundary in both directions.
bounded_rows() ->
    T = ets:new(rows, [set, private, {keypos, 2}]),
    V = (1 bsl 59) - 2,
    true = ets:insert(T, [{first, 1, V}, {other, 129, 7}]),
    [begin
        true = ets:member(T, 1),
        [{other, 129, 7}] = ets:lookup(T, 129),
        first = ets:lookup_element(T, 1, 1),
        A = ets:update_counter(T, 1, 1),
        B = ets:update_counter(T, 1, 1),
        true = A + 1 =:= B,
        V = ets:update_counter(T, 1, -2),
        true = ets:delete(T, 129),
        false = ets:member(T, 129),
        true = ets:insert(T, {other, 129, 7})
    end || _ <- lists:seq(1, 50)],
    [begin try F() of _ -> error(accepted_badarg) catch error:badarg -> ok end end ||
        F <- [fun() -> ets:lookup_element(T, 129, 4) end,
              fun() -> ets:update_counter(T, 1, wrong) end]],
    true = ets:delete(T),
    try ets:member(T, 1) of _ -> error(stale_table) catch error:badarg -> ok end.

%% A fast table call must validate its address again, including after
%% renaming and reuse. A stored reference can be a literal.
bounded_addresses() ->
    [begin
        A = ets:new(first_set, [named_table, set, Access, {write_concurrency, W}, {read_concurrency, R}]),
        true = ets:insert(A, {7, 12, 17}),
        Id = ets:whereis(A),
        ok = persistent_term:put(saved_table, Id),
        try
            Id = persistent_term:get(saved_table),
            [begin
                true = ets:member(Ref, 7),
                [{7, 12, 17}] = ets:lookup(Ref, 7),
                17 = ets:lookup_element(Ref, 7, 3),
                13 = ets:update_counter(Ref, 7, 1),
                12 = ets:update_counter(Ref, 7, -1)
            end || Ref <- [A, persistent_term:get(saved_table)]],
            second_set = ets:rename(A, second_set),
            try ets:member(A, 7) of _ -> error(old_name) catch error:badarg -> ok end,
            A = ets:new(first_set, [set, named_table, Access, {write_concurrency, W}]),
            true = ets:insert(A, {7, 80, 81}),
            81 = ets:lookup_element(A, 7, 3),
            82 = ets:update_counter(A, 7, 2),
            12 = ets:lookup_element(second_set, 7, 2),
            12 = ets:lookup_element(persistent_term:get(saved_table), 7, 2),
            true = ets:delete(second_set),
            try ets:update_counter(persistent_term:get(saved_table), 7, 9) of
                _ -> error(stale_reference)
            catch error:badarg -> ok end,
            82 = ets:lookup_element(A, 7, 2),
            true = ets:delete(A)
        after persistent_term:erase(saved_table) end
    end || W <- [false, true], R <- [false, true], Access <- [public, protected]],
    ok.

%% I1, I4, I10. Ask the owner both ways and again after it has ended.
%% Compare identity without printing an address. Keep the view live past the collection.
binary_holders() ->
    Parent = self(),
    {Pid, Ref} = spawn_monitor(fun() ->
        B = binary:copy(<<42>>, 1024), V = binary:part(B, 2, 900),
        put(view, V),
        erlang:garbage_collect(),
        {binary, [{Id, 1024, 1}]} = process_info(self(), binary),
        Parent ! {self(), Id},
        receive done -> Parent ! {binary:last(B), byte_size(get(view))} end
    end),
    receive {Pid, Id} when is_integer(Id) ->
        One = {binary, [{Id, 1024, 1}]},
        One = process_info(Pid, binary),
        [One, {message_queue_len, 0}, One] = process_info(Pid, [binary, message_queue_len, binary])
    end,
    Pid ! done,
    receive {42, 900} -> ok end,
    receive {'DOWN', Ref, process, Pid, normal} -> undefined = process_info(Pid, binary) end,
    %% No allocation after the explicit collection, even for the acknowledgement.
    Q = spawn_link(fun() ->
        _ = binary:copy(<<1>>, 1024),
        erlang:garbage_collect(),
        Parent ! collected,
        receive done -> ok end
    end),
    receive collected -> {binary, []} = process_info(Q, binary) end,
    Q ! done,
    %% A remote major collection must also finish before acknowledging.
    R = spawn_link(fun() ->
        First = binary:copy(<<2>>, 1024),
        Second = binary:copy(<<4>>, 300),
        put(held, {Second, First}),
        _ = binary:copy(<<3>>, 777),
        Parent ! ready,
        receive done -> {X,Y} = get(held), Parent ! {byte_size(X),byte_size(Y)} end
    end),
    receive ready -> ok end,
    true = erlang:garbage_collect(R),
    {binary, Live} = process_info(R, binary),
    [{300,1},{1024,1}] = lists:sort([{Size,Count} || {_,Size,Count} <- Live]),
    R ! done,
    receive {300,1024} -> ok end,
    say(ok).
