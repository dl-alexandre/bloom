%% What once went differently in a system that has booted. run.py starts one for each of these functions, on OTP and on an installation
%% of OTP made by scripts/otp.sh that runs on this project's VM, and compares what it prints and the status it ends with.
-module(booted).
-export([invalid_wait/0, subtract_shared/0, priority_progress/0, priority_port/0, bound_priority/0, local_priority/0, first_priority/0, traced_resume/0, idle_gc/0, owner_link/0, session_reset/0, monitor_busy/0, counter_reset/0, socket_events/0, dead_profiler/0, trace_prefix/0, collected_session/0, native_accounts/0, sequence_private/0, link_before_disable/0, sequence_rule/0, sequence_port/0, sequence_spawn/0, sequence_mail/0, sequence_print/0, applied_return/0, failed_initializer/0, watch_options/0, allocated_initial/0, allocated_words/0, requested_gc/0, traced_error/0, changed_by_controller/0, builtin_return/0, dead_meta_tracer/0, traced_self_exit/0, trace_private/0, dead_default_tracer/0, private_events/0, traced_caller/0, traced_port_events/0, test_control_word/0, individual_tracers/0, traced_depth/0, traced_destinations/0, nested_spec/0, stopped_with_processes/0, stopped_with_stubborn_ones/0, stopped_with_sockets/0, first_killed/0, supervisor_killed/0, halted_with_words/0, echo/0, datagram/0, unread/0, too_long_for_its_head/0, put_nothing_back/0, memory_for_what/0, waits_for_whole_milliseconds/0, constant_funs/0, profilers/0, traced_files/0, traced_ends/0, traced_sessions/0, traced_flags_go_along/0, traced_rules/0, traced_versions/0, versions_come_back/0, rooms_are_used_again/0, allocators/0, later_is_greater/0, limited_bags/0, signals/0, asked_to_end/0, deep_traces/0, first_port/0, covered/0, widths/0, release/0, unique_integers/0, bare_socket/0, socket_that_reads_on/0, socket_of_the_dead/0, socket_backend/0, file_over_socket/0, names_of_hosts/0, asks_its_port/0, linux_socket_options/0, append_holders/0, handover/0, shared_views/0, input_while_polling/0, busy_handover/0, closed_at_transfer/0, polled_at_transfer/0, full_views/0, child_signal/0, blocking/0, rebind/0, cpu_refresh/0, info_signal/0, pause_receive/0, waiting_collection/0, active_queues/0, remember_calls/0, hidden_info/0, long_key/0, socket_meta_owner/0, normalize_path/0, wall_time_owners/0, integer_guard/0, line_limit/0, large_segment/0, encoded_expression/0, topology/0, dirty_online/0, tuple_limit/0, early_posix/0, local_fun_refc/0, busy_limits/0, old_port/0, no_capability/0, nested_funs/0, missing_key/0, retired_heap/0, heap_stop/0, heap_flags/0, spawned_code/0, refused_code/0, vacant_code/0, request_limit/0, ordered_under_load/0, delete_while_writing/0, hibernate_limit/0, replacement_guard/0, end_key/0, update_default/0, subtract_counts/0, bag_chain/0]).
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
    [trace:process(X, new, true, [procs]) || {_, X} <- S], do(P, fun() ->
        %% The exit belongs to this batch even when the child runs on another scheduler.
        {Child,Ref} = spawn_monitor(fun() -> ok end),
        receive {'DOWN',Ref,process,Child,normal} -> ok end
    end), say([X || [_, spawned | _] = X <- heard(T, [{P, p}])]),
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

%% A traced wrapper can run out of reductions between loading a
%% constant and calling the next function. Repeat across many turns.
-compile({no_inline,[trace_next/0,trace_next/1]}).
trace_next() -> trace_next(1000).
trace_next(T) -> receive M -> M after T -> error(missing_message) end.

traced_resume() ->
    Target = {?MODULE,trace_next,0},
    1 = erlang:trace_pattern(Target, [{'_',[],[{message,false}]}], [meta]),
    try
        {P,R} = spawn_monitor(fun() ->
            [begin self() ! I, I = trace_next() end || I <- lists:seq(1,32768)]
        end),
        receive {'DOWN',R,process,P,normal} -> erlang:display(ok);
                {'DOWN',R,process,P,Reason} -> error(Reason)
        end
    after erlang:trace_pattern(Target, false, [meta]) end.

%% An ordinary guard runs. Excessive nesting must leave the VM alive.
nested_spec() ->
    Guard = fun F(0, A) -> A; F(N, A) -> F(N-1, {'or',true,A}) end,
    For = fun(N) -> [{'_', [Guard(N,true)], []}] end,
    {ok,true,[],[]} = erlang:match_spec_test([], For(100), trace),
    {ok,true,[],[]} = erlang:match_spec_test([], For(2000), trace),
    {ok,true,[],[]} = erlang:match_spec_test([], For(4256), trace),
    {error,[_|_]} = erlang:match_spec_test([], For(4257), trace),
    Mixed = lists:foldl(fun(I,A) -> {'or',{'=:=',I,'$1'},A} end, false, lists:seq(1,4255)),
    {ok,true,[],[]} = erlang:match_spec_test([1], [{['$1'],[Mixed],[]}], trace),
    {ok,false,[],[]} = erlang:match_spec_test([0], [{['$1'],[Mixed],[]}], trace),
    Deep = For(100000),
    {error,[_|_]} = erlang:match_spec_test([], Deep, trace),
    try erlang:trace_pattern({?MODULE,nested_spec,0}, Deep, []) of
        _ -> error(expected_system_limit)
    catch error:system_limit -> erlang:display(system_limit) end.

%% The send rule must not run for rejected pairs or unreachable remote names.
traced_destinations() ->
    Me = self(),
    P = spawn(fun() ->
        receive go -> ok end,
        Remote = binary_to_term(<<131,88,100,0,5,"other",1:32,0:32,1:32>>),
        Sent = [try erlang:send(D, M, O) catch error:badarg -> badarg end ||
                {D,M,O} <- [{{missing,node()},local,[]},{{missing,other},remote,[]},
                            {{missing,other},nc,[noconnect]},{Remote,pid,[]},
                            {{42,node()},malformed,[]},{missing,unregistered,[]}]],
        {missing,other} ! away,
        {missing,node()} ! here,
        Me ! {done,Sent}
    end),
    1 = erlang:trace(P,true,[send]),
    P ! go,
    receive {done,Results} -> say(Results) end,
    Ref = erlang:trace_delivered(P),
    receive {trace_delivered,P,Ref} -> ok end,
    {messages,Msgs} = process_info(self(),messages),
    say([M || {trace,From,send,M,_} <- Msgs, From =:= P, is_atom(M)]).

traced_depth() ->
    [begin
        Spec = [{'_',[],[{message,{current_stacktrace,D}}]}],
        say(try erlang:trace_pattern({?MODULE,fib,1},Spec) catch error:R -> R end),
        say(erlang:match_spec_test([],Spec,trace))
    end || D <- [a,-1,0]].

%% The Erlang session test helper uses undefined to select per-tracee tracers.
individual_tracers() ->
    P = worker(), Q = worker(), T = spawn(?MODULE,told,[[]]),
    S = trace:session_create(individual,undefined,[]),
    Fixed = trace:session_create(fixed,self(),[]),
    1 = trace:process(S,P,true,[send,{tracer,T}]),
    1 = trace:process(S,Q,true,[send]),
    1 = trace:process(Fixed,P,true,[call]),
    {tracer,T} = trace:info(S,P,tracer),
    {tracer,Me} = trace:info(S,Q,tracer),
    Me = self(),
    {tracer,Me} = trace:info(Fixed,P,tracer),
    say(try trace:process(Fixed,Q,true,[send,{tracer,T}]) catch error:R -> R end),
    1 = trace:function(S,{?MODULE,fib,1},true,[{meta,T}]),
    {meta,T} = trace:info(S,{?MODULE,fib,1},meta),
    ok = do(P,fun() -> ok end),
    say(heard(T,[{P,p},{self(),parent}])),
    true = trace:session_destroy(S),
    say(trace:info(Fixed,P,flags)),
    true = trace:session_destroy(Fixed).

test_control_word() ->
    Old = erlang:system_flag(trace_control_word,19),
    try
        [say(erlang:match_spec_test([],[{'_',[],[{message,Action}]}],trace))
         || Action <- [{set_tcw,7},{set_tcw,-1},{set_tcw,1 bsl 32},{get_tcw}]],
        say(erlang:system_info(trace_control_word))
    after erlang:system_flag(trace_control_word,Old) end.

traced_port_events() ->
    T = spawn(?MODULE,told,[[]]),
    0 = erlang:trace(new_ports,true,[ports,'receive',{tracer,T}]),
    P = open_port({spawn,"cat"},[binary]),
    true = register(port_probe,P),
    true = unregister(port_probe),
    true = port_command(P,<<"test">>),
    receive {P,{data,<<"test">>}} -> ok end,
    true = port_close(P),
    say([E || [Port|E] <- heard(T,[{self(),owner}]), Port =:= P]).

traced_caller() ->
    T = spawn(?MODULE,told,[[]]),
    1 = erlang:trace(self(),true,[call,{tracer,T}]),
    1 = erlang:trace_pattern({erlang,process_info,2},[{'_',[],[{return_trace}]}],[local]),
    Here = process_info(self(),current_function),
    1 = erlang:trace(self(),false,[call]),
    say({Here,heard(T,[{self(),caller}])}).

private_events() ->
    T = spawn(?MODULE,told,[[]]),
    1 = erlang:trace(self(),true,[send,call,{tracer,T}]),
    1 = erlang:trace_pattern({?MODULE,fib,1},true,[local]),
    false = process_flag(sensitive,true),
    self() ! hidden,
    1 = ?MODULE:fib(1),
    true = process_flag(sensitive,false),
    self() ! visible,
    0 = ?MODULE:fib(0),
    1 = erlang:trace(self(),false,[send,call]),
    say(heard(T,[{self(),caller}])).

dead_default_tracer() ->
    {T,R} = spawn_monitor(fun() -> receive stop -> ok end end),
    0 = erlang:trace(new,true,[send,{tracer,T}]),
    T ! stop,
    receive {'DOWN',R,process,T,normal} -> ok end,
    say([erlang:trace_info(Who,Item) || Who <- [new_processes,new_ports], Item <- [flags,tracer]]).

trace_private() ->
    T = spawn(?MODULE,told,[[]]),
    MFA = {?MODULE,trace_bits,1},
    1 = erlang:trace(self(),true,[call,{tracer,T}]),
    1 = erlang:trace_pattern(MFA,true,[local]),
    ok = trace_bits(<<1:4,2:4,3:4>>),
    0 = erlang:trace_pattern(MFA,true,[]),
    say(erlang:trace_info(MFA,all)),
    ok = trace_bits(<<4:4>>),
    say(heard(T,[{self(),caller}])).
trace_bits(<<_:4,Rest/bits>>) -> trace_bits(Rest);
trace_bits(<<>>) -> ok.

traced_self_exit() ->
    process_flag(trap_exit,true),
    T = spawn(?MODULE,told,[[]]),
    1 = erlang:trace(self(),true,['receive',{tracer,T}]),
    true = exit(self(),signal),
    receive {'EXIT',_,signal} -> ok end,
    1 = erlang:trace(self(),false,['receive']),
    say(heard(T,[{self(),caller}])).

dead_meta_tracer() ->
    {T,R} = spawn_monitor(fun() -> receive stop -> ok end end),
    M = {?MODULE,fib,1},
    1 = erlang:trace_pattern(M,true,[{meta,T}]),
    T ! stop,
    receive {'DOWN',R,process,T,normal} -> ok end,
    {meta,T} = erlang:trace_info(M,meta),
    1 = ?MODULE:fib(1),
    say(erlang:trace_info(M,meta)).

builtin_tail(X) -> erlang:put(trace_value, X).
builtin_return() ->
    T = spawn(?MODULE,told,[[]]),
    1 = erlang:trace(self(),true,[call,return_to,{tracer,T}]),
    MS = [{'_',[],[{message,{caller}}]}],
    1 = erlang:trace_pattern({?MODULE,builtin_tail,1},MS,[local]),
    1 = erlang:trace_pattern({erlang,put,2},MS,[local]),
    undefined = builtin_tail(value),
    1 = erlang:trace(self(),false,[all]),
    say(heard(T,[{self(),caller}])).

-compile({no_inline,[change_flags/3]}).
change_flags(_,_,_) -> ok.
changed_by_controller() ->
    T = spawn(?MODULE,told,[[]]),
    P = worker(),
    MS = [{['$1','$2','$3'],[],[{trace,'$1','$2','$3'}]}],
    1 = erlang:trace_pattern({?MODULE,change_flags,3},MS,[{meta,T}]),
    change_flags(P,[all],[call,send,{tracer,T}]),
    say(erlang:trace_info(P,flags)),
    change_flags(P,[call],[]),
    say(erlang:trace_info(P,flags)).

traced_error() ->
    T = spawn(?MODULE,told,[[]]),
    1 = erlang:trace(self(),true,[call,return_to,{tracer,T}]),
    1 = erlang:trace_pattern({erlang,error,2},[{'_',[],[{exception_trace}]}],[local]),
    E = binary_to_term(term_to_binary(erlang)),
    try E:error(test,[args]), ok
    catch error:test:S -> say([{F,A} || {?MODULE,F,A,_} <- S]) end.

requested_gc() ->
    P = worker(),
    true = erlang:garbage_collect(P),
    1 = erlang:trace(P,true,[garbage_collection]),
    [begin
         case How of
             local -> true = do(P,fun() -> erlang:garbage_collect(self(),[{type,Type}]) end);
             remote -> true = erlang:garbage_collect(P,[{type,Type}])
         end,
         do(P,fun() -> ok end),
         say([receive {trace,P,Event,_} -> Event after 3000 -> missing end || _ <- [1,2]])
     end || How <- [local,remote], Type <- [minor,major]].

-compile({no_inline,[make_pair/0,await_list/0]}).
make_pair() -> {self(),self()}.
await_list() -> receive M when is_list(M) -> M end.
allocated_words() ->
    Pair = {?MODULE,make_pair,0}, Recv = {?MODULE,await_list,0},
    1 = erlang:trace_pattern(Pair,true,[call_memory]),
    1 = erlang:trace_pattern(Recv,true,[call_memory]),
    1 = erlang:trace(self(),true,[call,set_on_spawn]),
    make_pair(), erlang:garbage_collect(), make_pair(),
    Me = self(),
    P = spawn(fun() -> receive start -> ok end, await_list(), Me ! done end),
    P ! lists:seq(1,5), P ! start,
    receive done -> ok end,
    [begin {call_memory,[{_,Calls,Words}]} = erlang:trace_info(MFA,call_memory),
           say({Calls,Words}) end || MFA <- [Pair,Recv]].

allocated_initial() ->
    M = {erlang,apply,2},
    1 = erlang:trace_pattern(M,true,[call_memory]),
    1 = erlang:trace(self(),true,[call,set_on_spawn]),
    X = lists:seq(1,16),
    {P,R} = spawn_monitor(fun() -> lists:last(X) end),
    receive {'DOWN',R,_,P,normal} -> ok end,
    {call_memory,Ms} = erlang:trace_info(M,call_memory),
    say([{C,W} || {Pid,C,W} <- Ms, Pid =:= P]).

watch_options() ->
    undefined = erlang:system_monitor(self(),[busy_port,{large_heap,0},{long_gc,0}]),
    {_,Opts} = erlang:system_monitor(),
    say(Opts),
    S = trace:session_create(queues,self(),[]),
    ok = trace:system(S,long_message_queue,{1,3}),
    say(trace:info(S,system,all)),
    {_,Opts} = erlang:system_monitor(undefined),
    P = spawn(fun() -> receive drain -> ok end, receive x -> ok end, receive x -> ok end, receive stop -> ok end end),
    P ! x, P ! x, P ! x,
    receive {monitor,P,long_message_queue,true} -> say(high) after 3000 -> say(missed_high) end,
    P ! drain,
    receive {monitor,P,long_message_queue,false} -> say(low) after 3000 -> say(missed_low) end,
    P ! stop, trace:session_destroy(S).

failed_initializer() ->
    M = replace_target,
    Load = fun(Result) ->
        {ok,M,Code} = compile:forms([{attribute,1,module,M},{attribute,1,on_load,{init,0}},
                         {attribute,1,export,[{f,0}]},
                         {function,1,init,0,[{clause,1,[],[],[{atom,1,Result}]}]},
                         {function,1,f,0,[{clause,1,[],[],[{atom,1,ok}]}]}]),
        code:load_binary(M,[],Code)
    end,
    {module,M} = Load(ok),
    1 = erlang:trace_pattern({M,f,0},true,[local,call_count]),
    {error,on_load_failure} = Load(failed),
    say({M:f(),erlang:trace_info({M,f,0},traced),erlang:trace_info({M,f,0},call_count)}).

-compile({no_inline,[tail_apply/3]}).
tail_apply(M,F,A) -> apply(M,F,A).
applied_return() ->
    T = spawn(?MODULE,told,[[]]),
    1 = erlang:trace(self(),true,[call,return_to,{tracer,T}]),
    MS = [{'_',[],[{return_trace}]}],
    1 = erlang:trace_pattern({?MODULE,tail_apply,3},MS,[local]),
    1 = erlang:trace_pattern({erlang,put,2},MS,[local]),
    undefined = tail_apply(erlang,put,[key,value]),
    1 = erlang:trace(self(),false,[all]),
    say(heard(T,[{self(),caller}])).

sequence_print() ->
    T = spawn(?MODULE,told,[[]]),
    false = seq_trace:set_system_tracer(T),
    0 = seq_trace:set_token(label,{test,self()}),
    false = seq_trace:set_token(print,true),
    erlang:garbage_collect(),
    seq_trace:print(42,skip),
    seq_trace:print(printed),
    say(seq_trace:get_token(serial)),
    seq_trace:reset_trace(),
    T = seq_trace:set_system_tracer(false),
    say(heard(T,[{self(),caller}])).

sequence_mail() ->
    T = spawn(?MODULE,told,[[]]),
    P = spawn(fun() -> receive {From,go} -> From ! reply end end),
    P ! skipped,
    false = seq_trace:set_system_tracer(T),
    0 = seq_trace:set_token(label,flow),
    false = seq_trace:set_token(send,true),
    false = seq_trace:set_token('receive',true),
    P ! {self(),go},
    receive reply -> ok end,
    seq_trace:set_token([]),
    T = seq_trace:set_system_tracer(false),
    say(heard(T,[{self(),caller},{P,worker}])).

sequence_spawn() ->
    T = spawn(?MODULE,told,[[]]),
    false = seq_trace:set_system_tracer(T),
    0 = seq_trace:set_token(label,spawned),
    false = seq_trace:set_token(send,true),
    false = seq_trace:set_token('receive',true),
    Me = self(),
    P = spawn(fun() -> Me ! spawned end),
    receive spawned -> ok end,
    seq_trace:set_token([]),
    T = seq_trace:set_system_tracer(false),
    say([{Event,Serial,From,To} || [spawned,{Event,Serial,From,To,_}] <-
        heard(T,[{Me,parent},{P,child}])]).

sequence_port() ->
    process_flag(trap_exit,false),
    0 = seq_trace:set_token(label, port_reply),
    "done" = os:cmd("printf done"),
    say(seq_trace:get_token(label)),
    seq_trace:reset_trace().

sequence_rule() ->
    T = spawn(?MODULE,told,[[]]),
    1 = erlang:trace(self(),true,[call,{tracer,T}]),
    M = {?MODULE,sum,2},
    Test = fun(Op) -> erlang:match_spec_test([],[{'_',[],[{message,Op}]}],trace) end,
    0 = seq_trace:set_token(label,initial),
    R = Test({set_seq_token,label,other}),
    1 = erlang:trace_pattern(M,[{'_',[{is_seq_trace}],[{message,{set_seq_token,label,changed}}]}],[local]),
    3 = ?MODULE:sum(1,2),
    true = erlang:garbage_collect(),
    A = Test({get_seq_token}),
    seq_trace:reset_trace(),
    say(without({R,A,heard(T,[{self(),self}])},[{self(),self}])).

link_before_disable() ->
    T = spawn(?MODULE,told,[[]]),
    S = trace:session_create(linked,T,[]),
    P = worker(),
    1 = trace:process(S,self(),true,[procs,set_on_link]),
    true = link(P),
    1 = trace:process(S,P,false,[procs,set_on_link]),
    say(lists:sort(heard(T,[{self(),owner},{P,child}]))),
    true = unlink(P),
    1 = trace:process(S,self(),false,[procs,set_on_link]),
    true = trace:session_destroy(S).

sequence_private() ->
    T = spawn(?MODULE,told,[[]]),
    false = seq_trace:set_system_tracer(T),
    process_flag(sensitive,true),
    Me = self(),
    {P,M} = spawn_opt(fun() ->
        seq_trace:set_token(label,private),
        seq_trace:set_token(send,true),
        Me ! finished
    end,[monitor,link]),
    receive finished -> ok end,
    receive {'DOWN',M,_,P,normal} -> ok end,
    process_flag(sensitive,false),
    T = seq_trace:set_system_tracer(false),
    say(heard(T,[{Me,parent},{P,child}])).

native_accounts() ->
    M = erts_internal,
    say(lists:usort([erlang:trace_info(F,call_time) ||
        {Mod,_,_}=F <- erlang:system_info(snifs), Mod =:= M])).

collected_session() ->
    MFA = {?MODULE,sum,2},
    put(handle,trace:session_create(temporary,self(),[])),
    1 = trace:function(get(handle),MFA,true,[local]),
    [_] = trace:session_info(MFA),
    erase(handle),
    true = erlang:garbage_collect(),
    await_collection(MFA,100).
await_collection(MFA,N) ->
    case trace:session_info(MFA) of
        [] -> say(collected);
        _ when N > 0 -> timer:sleep(1),await_collection(MFA,N-1)
    end.

trace_prefix() ->
    Test = fun(Args,Body) ->
        erlang:match_spec_test(Args,[{['$1','$2'|'_'],[],[{message,Body}]}],trace)
    end,
    say([Test([a], '$_'), Test([a,b,c], '$_'), Test([a,b,c], '$$')]).

dead_profiler() ->
    MFA = {?MODULE,sum,2},
    {T,M} = spawn_monitor(fun() -> receive stop -> ok end end),
    1 = erlang:trace(self(),true,[call,{tracer,T}]),
    1 = erlang:trace_pattern(MFA,true,[call_time]),
    3 = ?MODULE:sum(1,2),
    T ! stop,
    receive {'DOWN',M,_,T,normal} -> ok end,
    5 = ?MODULE:sum(2,3),
    {call_time,Info} = erlang:trace_info(MFA,call_time),
    say([N || {_,N,_,_} <- Info]),
    1 = erlang:trace_pattern(MFA,restart,[call_time]),
    7 = ?MODULE:sum(3,4),
    say(erlang:trace_info(MFA,call_time)).

socket_events() ->
    [socket_once(Mode) || Mode <- [owner,port,both,all]],
    ok.
socket_once(Mode) ->
    Path = name(),
    Addr = {local,Path},
    Opts = [local,binary,{active,false}],
    {ok,L} = gen_tcp:listen(0,[{ifaddr,Addr}|Opts]),
    {ok,C} = gen_tcp:connect(Addr,0,Opts),
    {ok,S} = gen_tcp:accept(L),
    T = spawn(?MODULE,told,[[]]),
    Ps = case Mode of owner -> []; all -> [C,S]; _ -> [S] end,
    Proc = case Mode of port -> []; owner -> [send,'receive']; _ -> ['receive'] end,
    [1 = erlang:trace(P,true,[send,{tracer,T}]) || P <- Ps],
    1 = erlang:trace(self(),true,[{tracer,T}|Proc]),
    ok = gen_tcp:send(C,<<"ping">>),
    {ok,<<"ping">>} = gen_tcp:recv(S,4,2000),
    ok = gen_tcp:send(S,<<"pong">>),
    {ok,<<"pong">>} = gen_tcp:recv(C,4,2000),
    1 = erlang:trace(self(),false,[all]),
    R = erlang:trace_delivered(all),
    receive {trace_delivered,all,R}->ok end,
    [erlang:trace(P,false,[all]) || P <- Ps],
    T ! {get,self()},
    receive {told,Ms} -> say({Mode,[socket_shape(X,S,C) || X <- Ms]}) end,
    [gen_tcp:close(P)||P<-[S,C,L]],file:delete(Path).

socket_shape({trace,P,send,M,To},S,C) -> {socket_id(P,S,C),send,socket_kind(M,S,C),socket_id(To,S,C)};
socket_shape({trace,P,'receive',M},S,C) -> {socket_id(P,S,C),recv,socket_kind(M,S,C)};
socket_shape(_,_,_) -> other.
socket_id(P,P,_) -> server;
socket_id(P,_,P) -> client;
socket_id(P,_,_) when P==self() -> owner;
socket_id(_,_,_) -> other.
socket_kind({P,{control,_}},S,C) -> {control,socket_id(P,S,C)};
socket_kind({A,P,_,_},S,C) when is_atom(A) -> {A,socket_id(P,S,C)};
socket_kind({A,P,_},S,C) when is_atom(A) -> {A,socket_id(P,S,C)};
socket_kind({R,_},_,_) when is_reference(R) -> ref_reply;
socket_kind(_,_,_) -> other.

counter_reset() ->
    MFA = {?MODULE,sum,2},
    Workers = [worker(),worker()],
    [1 = erlang:trace(P,true,[call]) || P <- Workers],
    Run = fun() -> [3 = do(P,fun() -> ?MODULE:sum(1,2) end) || P <- Workers] end,
    Read = fun() ->
        {call_time,Times} = erlang:trace_info(MFA,call_time),
        lists:sort([Count || {_,Count,_,_} <- Times])
    end,
    1 = erlang:trace_pattern(MFA,true,[call_time]),
    Run(), Run(), say(Read()),
    1 = erlang:trace_pattern(MFA,restart,[call_time]),
    say(Read()), Run(), say(Read()).

monitor_busy() ->
    undefined = erlang:system_monitor(self(),[busy_port]),
    Parent = self(),
    P = spawn(fun() ->
        process_flag(trap_exit,true),
        Port = open_port({spawn,"sleep 1"},[binary,out,{busy_limits_port,{1,2}}]),
        Parent ! {port,self(),Port},
        B = binary:copy(<<1>>,1048576),
        true = port_command(Port,B),
        false = port_command(Port,B,[nosuspend]),
        catch port_command(Port,B),
        Parent ! done
    end),
    receive {port,P,Port} -> ok end,
    receive {monitor,P,busy_port,Port} -> say(busy); done -> say(missing) after 5000 -> say(timeout) end,
    erlang:system_monitor(undefined).

session_reset() ->
    S = trace:session_create(reset,self(),[]),
    MFA = {?MODULE,sum,2},
    P = worker(),
    1 = trace:process(S,P,true,[call]),
    Run = fun() -> 3 = do(P,fun() -> ?MODULE:sum(1,2) end) end,
    1 = trace:function(S,MFA,true,[call_memory]),
    Run(),
    1 = trace:function(S,MFA,restart,[call_memory]),
    say(trace:info(S,MFA,call_memory)),
    Run(),
    1 = trace:function(S,MFA,false,[call_memory]),
    say(is_process_alive(P)),
    say(trace:info(S,MFA,call_memory)).

owner_link() ->
    Port = open_port({spawn,"cat"},[binary]),
    P = worker(),
    1 = erlang:trace(P,true,[procs]),
    true = erlang:port_connect(Port,P),
    R = erlang:trace_delivered(all),
    receive {trace_delivered,all,R} -> ok end,
    receive {trace,P,getting_linked,Port} -> say(linked) after 0 -> say(missing) end,
    true = port_close(Port).

idle_gc() ->
    P = worker(),
    ready = do(P,fun() -> ready end),
    1 = erlang:trace(P,true,[garbage_collection]),
    true = erlang:garbage_collect(P,[{type,major}]),
    R = erlang:trace_delivered(P),
    receive {trace_delivered,P,R} -> ok end,
    say([receive {trace,P,Tag,_} -> Tag after 0 -> missing end || _ <- [1,2]]).

%% The code purger restores the limit and checks the old setting.
request_limit() ->
    K = outstanding_system_requests_limit,
    Old = erlang:system_info(K),
    New = case Old of 5 -> 1; _ -> 5 end,
    Old = erlang:system_flag(K, New),
    New = erlang:system_info(K),
    New = erlang:system_flag(K, Old),
    erlang:display(ok).

%% A known module slot survives deletion and purge.
vacant_code() ->
    M = vacant_example,
    false = code:delete(M),
    {ok,M,B} = compile:forms([{attribute,1,module,M}]),
    {module,M} = code:load_binary(M, "", B),
    true = code:delete(M),
    true = code:soft_purge(M),
    true = code:delete(M),
    false = erlang:check_old_code(M),
    erlang:display(ok).

%% The rejected initializer leaves a child executing local code.
refused_code() ->
    logger:set_primary_config(level, none),
    M = refused_example,
    register(M,self()),
    Parse = fun(S) ->
        {ok,Tokens,_} = erl_scan:string(S),
        {ok,Form} = erl_parse:parse_form(Tokens),
        Form
    end,
    {ok,M,B} = compile:forms([Parse(S) || S <- [
        "-module(refused_example).", "-on_load(init/0).",
        "init() -> refused_example ! {self(),spawn(fun loop/0)}, receive reject -> failed end.",
        "loop() -> loop()."]]),
    Parent = self(),
    spawn(fun() -> Parent ! {result,code:load_binary(M,"",B)} end),
    receive {Init,Child} when is_pid(Init) ->
        Mon = monitor(process,Child),
        Init ! reject,
        receive {'DOWN',Mon,process,Child,killed} -> ok after 5000 -> error(child_survived) end
    end,
    receive {result,{error,on_load_failure}} -> erlang:display(ok) end.

%% I13. Deleting a module immediately after spawn must not lose its user.
spawned_code() ->
    process_flag(scheduler,1),
    process_flag(priority,high),
    M = spawned_example,
    Parse = fun(S) ->
        {ok,Tokens,_} = erl_scan:string(S),
        {ok,Form} = erl_parse:parse_form(Tokens),
        Form
    end,
    {ok,M,B} = compile:forms([Parse(S) || S <- [
        "-module(spawned_example).", "-export([wait/1]).",
        "wait({a,1}) -> receive stop -> ok end."]]),
    {module,M} = code:load_binary(M,"",B),
    {P,R} = spawn_opt(M,wait,[{a,1}],[monitor,{scheduler,1}]),
    true = erlang:delete_module(M),
    true = erlang:check_process_code(P,M),
    false = code:soft_purge(M),
    true = code:purge(M),
    receive {'DOWN',R,process,P,killed} -> erlang:display(ok) end.

heap_flags() ->
    Bad = fun(V) -> try process_flag(max_heap_size,V), error(accepted)
                    catch error:badarg -> ok end end,
    Bad(#{}), Bad(#{kill => true}),
    K = max_heap_size,
    Old = erlang:system_info(K),
    New = #{size => 65536, kill => false, error_logger => false, include_shared_binaries => true},
    Old = erlang:system_flag(K,New),
    try
        Me = self(),
        P = spawn_opt(fun() -> Me ! process_info(self(),K) end, [{max_heap_size,4096}]),
        true = is_pid(P),
        receive {K,Value} -> true = Value =:= New#{size := 4096} end
    after New = erlang:system_flag(K,Old) end,
    erlang:display(ok).

%% Killing at collection cannot be caught or changed to a normal exit.
heap_stop() ->
    [begin
        {P,R} = spawn_opt(fun() -> catch allocate(10000, []), exit(survived) end,
                          [monitor,{max_heap_size,#{size => 233,kill => Kill,error_logger => false}}]),
        receive {'DOWN',R,process,P,Reason} -> erlang:display({Kill,Reason}) end
     end || Kill <- [true,false]],
    {Q,S} = spawn_opt(fun() ->
                              L = binary_to_list(<<0:80000>>),
                              receive after 0 -> L end
                      end, [monitor,{max_heap_size,#{size => 233,error_logger => false}}]),
    receive {'DOWN',S,process,Q,killed} -> ok end,
    {M,T} = spawn_opt(fun() -> receive stop -> ok end end,
                     [monitor,{max_heap_size,#{size => 1024,error_logger => false}}]),
    M ! lists:seq(1,5000),
    true = erlang:garbage_collect(M),
    receive {'DOWN',T,process,M,killed} -> ok end.
allocate(0, Acc) -> length(Acc);
allocate(N, Acc) -> allocate(N-1, [N|Acc]).

retired_heap() ->
    M = retired_example,
    Forms = [{attribute,1,module,M},{attribute,2,export,[{value,0}]},
             {function,3,value,0,[{clause,3,[],[],[erl_parse:abstract(lists:seq(1,5000))]}]}],
    {ok,M,B} = compile:forms(Forms),
    {module,M} = code:load_binary(M,"",B),
    {P,R} = spawn_opt(fun() ->
        V = M:value(),
        true = code:delete(M),
        code:purge(M),
        receive send -> exit(V) end
    end, [monitor,{max_heap_size,#{size => 1024,error_logger => false}}]),
    receive {'DOWN',R,process,P,killed} -> erlang:display(ok)
    after 5000 -> error(missed_limit) end.

missing_key() ->
    Missing = fun(F) -> try F() of _ -> error(accepted)
                       catch error:{badkey,K} -> K end end,
    [begin
         42 = Missing(fun() -> M#{42.0 := a,42 := b} end),
         80 = Missing(fun() -> M#{1.0 := a,80 := b} end),
         42.0 = Missing(fun() -> M#{42 => a,42.0 := b,42 := c} end),
         X = float(42 + erlang:phash2(M,1)),
         42.0 = Missing(fun() -> M#{X := a,42 := b} end)
     end || M <- [#{},maps:from_keys(lists:seq(100,200),a)]],
    erlang:display(ok).

nested_funs() ->
    F = lists:foldl(fun(_,X) -> fun() -> X end end, ok, lists:seq(1,30000)),
    Get = fun(X) -> fun() -> X end end,
    Bin = binary:copy(<<123>>,1024),
    T = {Get(1),[Get(Bin),Get(2)],F},
    B = term_to_binary(T),
    B = iolist_to_binary(term_to_iovec(T)),
    {One,[Data,Two],Decoded} = binary_to_term(B),
    {1,Bin,2} = {One(),Data(),Two()},
    erlang:display(invoke_nested(Decoded)).
invoke_nested(ok) -> ok;
invoke_nested(F) -> invoke_nested(F()).

no_capability() ->
    try prim_tty:tigetstr("missing_capability") of
        _ -> error(unexpected_capability)
    catch error:badarg -> erlang:display(ok) end.

old_port() ->
    <<131,Node/binary>> = term_to_binary(node()),
    Old = erlang:system_info(creation) bxor 1,
    Port = binary_to_term(<<131,120,Node/binary,4711:64,Old:32>>),
    Tag = make_ref(),
    Ref = monitor(port,Port,[{tag,Tag},{alias,demonitor}]),
    receive {Tag,Ref,port,Port,noproc} -> false = unalias(Ref), erlang:display(ok)
    after 2000 -> error(missing_down) end.

busy_limits() ->
    Max = (1 bsl (8 * erlang:system_info(wordsize))) - 2,
    [begin
        P = open_port({spawn,"cat"},[{Key,{Max,Max}}]),
        true = port_close(P),
        try open_port({spawn,"cat"},[{Key,{1,Max+1}}]) of
            _ -> error(accepted)
        catch error:badarg -> ok end
     end || Key <- [busy_limits_msgq,busy_limits_port]],
    erlang:display(ok).

local_fun_refc() ->
    F = fun(X) -> X end,
    {refc,1} = erlang:fun_info(F,refc),
    {refc,undefined} = erlang:fun_info(fun lists:reverse/1,refc),
    erlang:display(ok).

early_posix() ->
    -11671807552 = erlang:universaltime_to_posixtime({{1600,2,19},{15,14,8}}),
    try erlang:universaltime_to_posixtime({{1599,12,31},{23,59,59}}) of
        _ -> error(accepted)
    catch error:badarg -> erlang:display(ok) end.

tuple_limit() ->
    Max = (1 bsl 24) - 1,
    T = erlang:make_tuple(Max,a),
    try erlang:append_element(T,b) of _ -> error(accepted) catch error:badarg -> ok end,
    {a,b} = list_to_tuple([a,b]),
    erlang:display(ok).

dirty_online() ->
    Key = dirty_cpu_schedulers_online,
    Before = erlang:system_info(Key),
    Before = erlang:system_flag(Key,1),
    try
        try erlang:system_flag(Key,0) of _ -> error(accepted)
        catch error:badarg -> ok end,
        1 = erlang:system_flag(Key,1)
    after 1 = erlang:system_flag(Key,Before) end,
    erlang:display(ok).

topology() ->
    Key = cpu_topology,
    Defined = erlang:system_info({Key,defined}),
    Current = erlang:system_info(Key),
    T = [{processor,{logical,0}}],
    Current = erlang:system_flag(Key,T),
    try
        T = erlang:system_info({Key,defined}),
        T = erlang:system_info(Key),
        try erlang:system_flag(Key,[{processor,{logical,65536}}]) of _ -> error(accepted)
        catch error:badarg -> ok end
    after T = erlang:system_flag(Key,Defined) end,
    erlang:display(ok).

encoded_expression() ->
    {ok,E} = re:compile(<<"word">>,[export]),
    Modified = setelement(3,E,<<"different">>),
    match = re:run("word",re:import(Modified),[{capture,none}]),
    <<Prefix:12/binary,V,U>> = element(2,E),
    Other = setelement(2,Modified,<<Prefix/binary,(V+1),U>>),
    match = re:run("different",re:import(Other),[{capture,none}]),
    Fallback = setelement(2,Modified,<<"re-PCRE2",0:32,0,U>>),
    match = re:run("different",re:import(setelement(5,Fallback,opaque)),[{capture,none}]),
    try re:import(setelement(5,E,invalid)) of _ -> error(accepted)
    catch error:badarg:Stack ->
        [{re,import,_,Info}|_] = Stack,
        #{module := erl_stdlib_errors} = proplists:get_value(error_info,Info),
        erlang:display(ok)
    end.

large_segment() ->
    Size = 1 bsl 58,
    try <<42:Size/unit:255>> of _ -> error(accepted)
    catch error:system_limit:Stack ->
        [{_,_,_,Info}|_] = Stack,
        #{cause := {1,integer,size,Size},function := format_bs_fail} =
            proplists:get_value(error_info,Info),
        erlang:display(ok)
    end.

line_limit() ->
    M = line_example,
    [begin
        Forms = [{attribute,1,module,M},{attribute,1,export,[{f,0}]},
                 {function,N,f,0,[{clause,N,[],[],[{call,N,{atom,N,error},[{atom,N,crash}]}]}]}],
        {ok,M,B} = compile:forms(Forms),
        {module,M} = code:load_binary(M,"",B),
        try M:f() catch error:crash:S ->
            [{M,f,0,Info}|_] = S,
            erlang:display(proplists:get_value(line,Info))
        end,
        true = code:delete(M), code:purge(M)
    end || N <- [16777214,16777215]],
    ok.

integer_guard() ->
    C = ets:match_spec_compile([{'$1',[{is_integer,'$1',-1,3}],['$_']}]),
    [-1,0,3] = ets:match_spec_run([-2,-1,0,3,4,1.0,x],C),
    erlang:display(ok).

wall_time_owners() ->
    K = scheduler_wall_time,
    [false,true,true,true,false] =
        [erlang:system_flag(K,B) || B <- [true,true,false,false,false]],
    undefined = erlang:statistics(K),
    erlang:display(ok).

normalize_path() ->
    [229,98] = prim_file:internal_normalize_utf8(<<97,204,138,98>>),
    erlang:display(ok).

socket_meta_owner() ->
    {ok,S} = socket:open(inet,stream,tcp),
    ok = socket:setopt(S,{otp,meta},owner),
    Parent = self(),
    P = spawn(fun() -> Parent ! {self(),socket:setopt(S,{otp,meta},other)} end),
    receive {P,{error,{invalid,not_owner}}} -> ok after 2000 -> error(owner) end,
    {ok,owner} = socket:getopt(S,{otp,meta}),
    ok = socket:close(S),
    erlang:display(ok).

long_key() ->
    T = ets:new(t,[set]),
    L = lists:duplicate(150000,1),
    true = ets:insert(T,{L,0}),
    try ets:select_replace(T,[{{L,'_'},[],[{{L,1}}]}]) of _ -> error(accepted)
    catch error:system_limit -> ok end,
    [{L,0}] = ets:lookup(T,L),
    erlang:display(ok).

hidden_info() ->
    put(key,value), self() ! message,
    false = process_flag(sensitive,true),
    {dictionary,[]} = process_info(self(),dictionary),
    {{dictionary,key},undefined} = process_info(self(),{dictionary,key}),
    {messages,[]} = process_info(self(),messages),
    true = process_flag(sensitive,false),
    value = get(key), receive message -> erlang:display(ok) end.

remember_calls() ->
    0 = process_flag(save_calls,10),
    self() ! hi,
    receive hi -> ok end,
    receive after 0 -> ok end,
    {last_calls,L} = process_info(self(),last_calls),
    [send,'receive',timeout] = [X || X <- L,is_atom(X)],
    10 = process_flag(self(),save_calls,10),
    {last_calls,L2} = process_info(self(),last_calls),
    [] = [X || X <- L2,is_atom(X)],
    10 = process_flag(save_calls,0),
    {last_calls,false} = process_info(self(),last_calls),
    erlang:display(ok).

active_queues() ->
    N = erlang:system_info(schedulers),
    true = length(statistics(run_queue_lengths)) =:= N+1,
    true = length(statistics(active_tasks_all)) =:= N+2,
    true = lists:sum(statistics(active_tasks)) >= 1,
    erlang:display(ok).

waiting_collection() ->
    Parent = self(),
    P = spawn(fun() ->
        B = term_to_binary(ets:match_spec_compile([{'_',[],[true]}])),
        Parent ! {self(),B}, receive stop -> ok end
    end),
    receive {P,B} ->
        true = garbage_collect(P),
        false = ets:is_compiled_ms(binary_to_term(B))
    end,
    P ! stop, erlang:display(ok).

pause_receive() ->
    Parent = self(),
    {P,R} = spawn_monitor(fun() ->
        Parent ! ready, receive go -> ok after 500 -> error(early) end
    end),
    receive ready -> ok end,
    Wait = fun F() ->
        case process_info(P,status) of {status,waiting} -> ok; _ -> erlang:yield(), F() end
    end,
    Wait(),
    true = erlang:suspend_process(P),
    receive after 650 -> ok end,
    true = erlang:resume_process(P),
    receive after 50 -> ok end,
    P ! go,
    receive {'DOWN',R,process,P,normal} -> erlang:display(ok) end.

info_signal() ->
    case os:type() of
        {unix,linux} ->
            try os:set_signal(siginfo,default) of _ -> error(accepted)
            catch error:badarg -> ok end;
        _ -> ok
    end, erlang:display(ok).

cpu_refresh() ->
    N = erlang:system_info(logical_processors_available),
    unchanged = erlang:system_info(update_cpu_info),
    N = erlang:system_info(logical_processors_available),
    erlang:display(ok).

rebind() ->
    case erlang:system_info(schedulers) of
        1 -> try process_flag(scheduler,2) of _ -> error(accepted)
             catch error:badarg -> erlang:display(ok) end;
        _ -> rebind_two()
    end.

rebind_two() ->
    Parent = self(),
    P = spawn_opt(fun() ->
        1 = erlang:system_info(scheduler_id),
        1 = process_flag(scheduler,2),
        2 = erlang:system_info(scheduler_id),
        2 = process_flag(scheduler,1),
        1 = erlang:system_info(scheduler_id),
        Parent ! done
    end,[link,{scheduler,1}]),
    true = is_pid(P),
    receive done -> erlang:display(ok) end.

blocking() ->
    Self = self(),
    N = erlang:system_info(schedulers_online),
    blocked_normal = erlang:system_flag(multi_scheduling,block_normal),
    Owners = case N of 1 -> []; _ -> [Self] end,
    Owners = erlang:system_info(normal_multi_scheduling_blockers),
    blocked = erlang:system_flag(multi_scheduling,block),
    blocked = erlang:system_flag(multi_scheduling,block),
    blocked = erlang:system_flag(multi_scheduling,unblock),
    1 = erlang:system_info(schedulers_active),
    N = erlang:system_info(schedulers_online),
    blocked_normal = erlang:system_flag(multi_scheduling,unblock),
    enabled = erlang:system_flag(multi_scheduling,unblock_normal),
    {P,R} = spawn_monitor(fun() -> blocked = erlang:system_flag(multi_scheduling,block) end),
    receive {'DOWN',R,process,P,normal} -> ok end,
    enabled = erlang:system_info(multi_scheduling),
    erlang:display(ok).

child_signal() ->
    Server = whereis(erl_signal_server),
    true = unregister(erl_signal_server),
    true = register(erl_signal_server,self()),
    try
        ok = os:set_signal(sigchld,handle),
        P = open_port({spawn,"true"},[exit_status]),
        receive {P,{exit_status,0}} -> ok end,
        receive {notify,sigchld} -> error(port_status) after 200 -> ok end
    after
        os:set_signal(sigchld,default),
        unregister(erl_signal_server),
        register(erl_signal_server,Server)
    end, erlang:display(ok).

%% OTP keeps the first occurrence of each exact object, even within one insertion.
bag_chain() ->
    T = ets:new(t,[bag,{keypos,2}]),
    B = binary:copy(<<3,4>>,128),
    <<_:3,S:509/bits,_/bits>> = B,
    <<_:5,L:1507/bits,_/bits>> = B,
    M = maps:from_list([{I,#{I => [S,B]}} || I <- lists:seq(1,40)]),
    Values = [-0.0,0.0,1,1.0,1 bsl 120,-(1 bsl 120),B,S,L,<<3:2>>,<<2:2>>,
              #{a => [1|tail]},#{a => [1.0|tail]},M,fun lists:reverse/1,make_ref(),self()],
    Rows = [{X,key} || X <- Values],
    Copies = binary_to_term(term_to_binary(Rows)),
    true = ets:insert_new(T,Rows ++ Copies),
    false = ets:insert_new(T,[{x,new},{y,key}]),
    [] = ets:lookup(T,new),
    [true = ets:insert(T,R) || R <- Copies],
    Rows = ets:lookup(T,key),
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

%% A default must have room for the key even when the row already exists.
update_default() ->
    [begin
        T = ets:new(t,[Kind,{keypos,3}]),
        true = ets:insert(T,{a,1,k}),
        [begin
            try F() of _ -> error(accepted) catch error:badarg -> ok end,
            [{a,1,k}] = ets:lookup(T,k),
            [] = ets:lookup(T,missing)
         end || D <- [bad,{}, {a,0}], K <- [k,missing],
                F <- [fun() -> ets:update_element(T,K,{1,b},D) end,
                      fun() -> ets:update_counter(T,K,{2,1},D) end,
                      fun() -> ets:update_counter(T,K,[{2,1}],D) end]],
        true = ets:update_element(T,k,{1,b},{a,0,other}),
        2 = ets:update_counter(T,k,{2,1},{a,none,other}),
        1 = ets:update_counter(T,new,{2,1},{c,0,other}),
        [{c,1,new}] = ets:lookup(T,new),
        [{b,2,k}] = ets:lookup(T,k)
     end || Kind <- [set,ordered_set]],
    erlang:display(ok).

%% OTP rejects the reserved traversal marker even if that key has a row.
end_key() ->
    M = '$end_of_table',
    [begin
        T = ets:new(t,[ordered_set|Opts]),
        [begin
            true = ets:insert(T,Rows),
            [try apply(ets,F,[T,M]) of _ -> error(accepted) catch error:badarg -> ok end
             || F <- [next,prev,next_lookup,prev_lookup]]
         end || Rows <- [[],[{1,x},{z,x}],[{M,x}]]],
        [{M,x}] = ets:lookup(T,M),
        z = ets:next(T,a)
     end || Opts <- [[],[{write_concurrency,true}]]],
    erlang:display(ok).

replacement_guard() ->
    T = ets:new(t,[ordered_set]),
    true = ets:insert(T,{k,old}),
    Guard = lists:foldl(fun(I,R) -> {'orelse',{'==',I,'$1'},R} end,true,lists:seq(1,5000)),
    Spec = [{{'$1','$2'},[Guard],[{{'$1',new}}]}],
    try ets:select_replace(T,Spec) of _ -> error(accepted) catch error:system_limit -> ok end,
    try ets:select_replace(T,[{{'$1','$2'},[{not_a_guard,'$1'}],['$_']}]) of _ -> error(accepted)
    catch error:badarg -> ok end,
    [{k,old}] = ets:lookup(T,k),
    erlang:display(ok).

%% OTP admits 256 arguments to hibernate/3 and refuses the next one before sleeping.
hibernate_limit() ->
    [begin
        {P,M} = spawn_monitor(fun() ->
            try erlang:hibernate(?MODULE,hibernate_limit,lists:duplicate(N,a))
            catch error:system_limit -> exit(refused) end
        end),
        receive
            {'DOWN',M,process,P,refused} -> ok;
            {'DOWN',M,process,P,_} -> error(wrong_reason)
        after 1000 -> exit(P,kill), error(asleep)
        end
     end || N <- [257,5122]],
    try erlang:hibernate(?MODULE,hibernate_limit,[a|b]) of _ -> error(accepted)
    catch error:badarg -> ok end,
    erlang:display(ok).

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
