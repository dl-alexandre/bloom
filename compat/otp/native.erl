%% Random calls of the functions of `erl_nif`, through the library native.c. compare.py runs this on OTP and on the VM.
%% steps.erl says how. Round 0 has what is not random: loading and its errors, threads, monitors, files.
-module(native).
-export([wake_receiver/0, early_end/0, again/0, one_round/1, native/0, loaded/0]).
-export([run/2, pause_native/0, pause_native/1, release_native/0, run_apart/2, count/0, watch/1, unwatch/1, make_pipe/0, choose/3, fill/2, drain/1, grab/4, aside/3, tell_port/3, threads/1, later/1, about/0, used/0, add/2, unknown/0]).
-nifs([pause_native/0, pause_native/1, release_native/0, run/2, run_apart/2, count/0, watch/1, unwatch/1, make_pipe/0, choose/3, fill/2, drain/1, grab/4, aside/3, tell_port/3, threads/1, later/1, about/0, used/0, add/2]).
-import(steps, [attempt/1, pick/2, random/2]).

native() -> steps:print(?MODULE, 1000), say_cases().
again() -> steps:again(?MODULE).

run(_, _) -> erlang:nif_error(not_loaded).
run_apart(_, _) -> erlang:nif_error(not_loaded).
count() -> erlang:nif_error(not_loaded).
watch(_) -> erlang:nif_error(not_loaded).
unwatch(_) -> erlang:nif_error(not_loaded).
make_pipe() -> erlang:nif_error(not_loaded).
choose(_, _, _) -> erlang:nif_error(not_loaded).
fill(_, _) -> erlang:nif_error(not_loaded).
drain(_) -> erlang:nif_error(not_loaded).
grab(_, _, _, _) -> erlang:nif_error(not_loaded).
aside(_, _, _) -> erlang:nif_error(not_loaded).
tell_port(_, _, _) -> erlang:nif_error(not_loaded).
threads(_) -> erlang:nif_error(not_loaded).
later(_) -> erlang:nif_error(not_loaded).
about() -> erlang:nif_error(not_loaded).
used() -> erlang:nif_error(not_loaded).
add(_, _) -> erlang:nif_error(not_loaded).
unknown() -> ok.
pause_native(_) -> erlang:nif_error(not_loaded).
pause_native() -> erlang:nif_error(not_loaded).
release_native() -> erlang:nif_error(not_loaded).

%% The receiver must run while the dirty call is still waiting. Its
%% acknowledgement releases the sender without a timing comparison.
wake_receiver() ->
    ok = loaded(),
    Parent = self(),
    P = spawn_link(fun() ->
        receive go -> ok end,
        finished = pause_native(Parent),
        Parent ! done
    end),
    1 = erlang:trace(P, true, [send, running, exiting]),
    P ! go,
    receive entered -> ok end,
    entered = release_native(),
    waiting = release_native(),
    receive done -> ok end.

early_end() ->
    ok = loaded(),
    {P,R} = spawn_monitor(fun pause_native/0),
    wait_until_entered(P),
    Extra = monitor(process,P),
    exit(P,kill),
    receive {'DOWN',R,process,P,killed} -> ok after 3000 -> error(late_exit) end,
    receive {'DOWN',Extra,process,P,killed} -> ok after 3000 -> error(late_monitor) end,
    false = is_process_alive(P),
    waiting = release_native(),
    ok.

wait_until_entered(P) ->
    case release_native() of
        starting -> erlang:yield(), wait_until_entered(P);
        entered -> ok
    end.

library() -> os:getenv("NATIVE").
loaded() ->
    whereis(steps) =:= undefined andalso register(steps, spawn(fun() -> receive stop -> ok end end)),
    try count() of _ -> ok catch error:not_loaded -> ok = erlang:load_nif(library(), []) end.

%% The cases have the numbers of round 0, so `again` finds them.
one_round(0) -> cases();
one_round(S) ->
    loaded(),
    Me = self(),
    {_, M} = spawn_monitor(fun() -> Me ! {lines, lines(S)} end),
    Lines = receive {lines, L} -> receive {'DOWN', M, _, _, normal} -> L end; {'DOWN', M, _, _, Why} -> [{"native:ended", steps:number(S, 0), Why}] end,
    %% With the process everything goes that its terms led to.
    Lines ++ [{"native:left", steps:number(S, 99), left(200)}].
left(0) -> count();
left(N) -> case count() of 0 -> 0; _ -> receive after 5 -> left(N - 1) end end.

lines(S) ->
    {Terms, S1} = lists:mapfoldl(fun(_, SI) -> {D, S2} = random(3, SI), start(D, S2) end, S * 7919 + 1, lists:seq(1, 16)),
    {Lines, _} = lists:mapfoldl(fun(I, {All, SI}) ->
        {Steps, S2} = group(All, SI),
        {Call, S3} = pick([run, run, run, run_apart], S2),
        Said = attempt(fun() -> ?MODULE:Call(Steps, All) end),
        New = case Said of {Notes, T} when is_tuple(T), is_list(Notes) -> small(T); _ -> All end,
        {{["native:", integer_to_list(element(1, hd(Steps)))], steps:number(S, I), {Steps, plain(Said), plain(inbox())}}, {New, S3}}
    end, {list_to_tuple(Terms), S1}, lists:seq(1, 60)),
    Lines.
inbox() -> receive X -> [X | inbox()] after 0 -> [] end.

%% Some steps. Those whose answer depends on what differs from run to run only see terms without that.
group(All, S) ->
    {N, S1} = random(4, S),
    {First, S2} = step(All, S1),
    {More, S3} = lists:mapfoldl(fun(_, SI) -> step(none, SI) end, S2, lists:seq(1, N)),
    {tame([First | More], case room() of 3000 -> 0; _ -> 1 end), S3}.
%% Many copies of many copies would take a minute.
tame([{38, A, _, C} | T], N) when N > 0 -> [{38, A, 1, C} | tame(T, N + 1)];
tame([H | T], N) -> [H | tame(T, if element(1, H) =:= 38 -> N + 1; true -> N end)];
tame([], _) -> [].
step(All, S) ->
    {What, S1} = random(case erlang:system_info(otp_release) of "28" -> 41; _ -> 42 end, S), {A, S2} = random(16, S1), {B, S3} = random(256, S2), {C, S4} = random(16, S3),
    Told = lists:member(What, [22, 23, 24, 34, 35, 41]),
    Same = Told andalso All =/= none andalso is_plain(element(A + 1, All)) andalso is_plain(element(B band 15 + 1, All)) andalso (What =/= 41 orelse not has_bits(element(A + 1, All))),
    {if Told, not Same -> {0, A, B, C}; true -> {What, A, B, C} end, S4}.

is_plain(T) -> plain(T) =:= T andalso not has_atom_keys(T).
%% In which order a map has its atoms depends on when they were first used.
has_atom_keys([H | T]) -> has_atom_keys(H) orelse has_atom_keys(T);
has_atom_keys(T) when is_tuple(T) -> has_atom_keys(tuple_to_list(T));
has_atom_keys(M) when is_map(M) -> length([K || K <- maps:keys(M), is_atom(K)]) > 1 orelse has_atom_keys(maps:to_list(M));
has_atom_keys(_) -> false.
%% How much room these take depends on how they were made.
has_bits([H | T]) -> has_bits(H) orelse has_bits(T);
has_bits(T) when is_tuple(T) -> has_bits(tuple_to_list(T));
has_bits(M) when is_map(M) -> has_bits(maps:to_list(M));
has_bits(T) -> is_bitstring(T).
plain([H | T]) -> [plain(H) | plain(T)];
plain(T) when is_tuple(T) -> list_to_tuple([plain(E) || E <- tuple_to_list(T)]);
plain(M) when map_size(M) > 32 -> {map, [{plain(K), plain(V)} || {K, V} <- maps:to_list(maps:iterator(M, ordered))]};
plain(M) when is_map(M) -> maps:from_list([{plain(K), plain(V)} || K := V <- M]);
%% A binary in the memory of a resource would keep that.
plain(B) when is_binary(B) -> binary:copy(B);
plain(X) when is_pid(X); is_reference(X); is_port(X); is_function(X) -> opaque;
plain(X) -> X.

%% Terms grow as they are put into each other. Large ones are replaced. Where every step collects, ROOM makes them smaller.
room() -> list_to_integer(os:getenv("ROOM", "3000")).
small(T) -> list_to_tuple([case weight(E, room()) of N when N > 0 -> E; _ -> large end || E <- tuple_to_list(T)]).
weight(_, N) when N =< 0 -> 0;
weight([H | T], N) -> weight(T, weight(H, N - 1));
weight(T, N) when is_tuple(T) -> weight(tuple_to_list(T), N);
weight(M, N) when is_map(M) -> weight(maps:to_list(M), N);
weight(B, N) when is_bitstring(B) -> N - 1 - bit_size(B) div 256;
weight(_, N) -> N - 1.

start(0, S) ->
    {Text, S1} = pick(["", "abc", "native", "small", "grüße", [8364, 8364], "日本", [256], [0, 1, 255], [55296], [1114112], [1114111], [-1], ["ab", <<"cd">>, [[$e] | <<"f">>]], [<<1:3>>], [$a | b],
        lists:duplicate(min(255, room()), $x), lists:duplicate(min(256, room()), $x), lists:duplicate(min(300, room()), 233)], S),
    pick([Text, try unicode:characters_to_binary(Text) of B when is_binary(B) -> B; _ -> <<255, 254>> catch _:_ -> <<200>> end, try list_to_atom(Text) catch _:_ -> Text end], S1);
start(1, S) ->
    {N, S1} = random(room() * 3 div 10, S), {K, S2} = random(9, S1),
    Long = binary:copy(<<S:32, "some bytes">>, N div 14 + 1),
    <<_:K/bits, Odd/bits>> = Long, <<_:K/binary, Part:(N div 3)/binary, _/binary>> = binary:copy(Long, 2),
    pick([Long, Odd, Part, [Long, $a, [Part | Part]], [Part, Long, <<>>, Part], [Part, Odd], binary_to_list(Part), term_to_binary({Part, [N, a]}), term_to_binary(lists:seq(1, N), [compressed]),
        maps:from_list([{I, Part} || I <- lists:seq(1, N div 12)]), maps:from_list([{{K, I}, I} || I <- lists:seq(1, N div 3)]), self(), native, steps, fun start/2, fun() -> S end, make_ref(), <<K:3>>], S2);
start(2, S) -> calls:term(2, S).

%% ---- what is not random

say_cases() -> [erlang:display_string(stdout, lists:flatten([F, $\s, integer_to_list(N), $\s, integer_to_list(erlang:phash2(Said, 1 bsl 32)), $\n])) || {F, N, Said} <- cases()], ok.
cases() ->
    loaded(),
    All = [
        {errors, fun() -> [erlang:load_nif(P, I) || {P, I} <- [{library(), []}, {"/no/such/library", 0}]] end},
        {bad_arguments, fun() -> [attempt(fun() -> erlang:load_nif(P, 0) end) || P <- [a, 1, {}, [a], [300]]] end},
        {about, fun() ->
            T = about(),
            Now = erlang:monotonic_time(nanosecond), Offset = erlang:time_offset(nanosecond),
            {Version, Release} = {erlang:system_info(version), erlang:system_info(otp_release)},
            {element(1, T) =:= Version, element(2, T) =:= Release, [element(I, T) || I <- lists:seq(3, 16)], abs(element(17, T) - Now) < 1000000000, abs(element(18, T) - Offset) < 1000000000, element(19, T)}
        end},
        {variables, fun() ->
            Old = os:getenv("NATIVE_VARIABLE"), true = os:putenv("NATIVE_VARIABLE", "grüße"), New = element(12, about()),
            true = os:unsetenv("NATIVE_VARIABLE"), None = element(11, about()), true = os:putenv("NATIVE_VARIABLE", Old), {New, None}
        end},
        {used, fun() -> used() end},
        {threads, fun() -> {threads({some, <<0:3000>>, "term"}), inbox()} end},
        {threads_again, fun() -> [begin X = threads(N), {X, length(inbox())} end || N <- lists:seq(1, 20)] end},
        {later, fun() -> 0 = later([x]), receive X -> X after 2000 -> none end end},
        {later_while_busy, fun() -> 0 = later(<<1:9999>>), spin(3000000), receive X -> X after 2000 -> none end end},
        {watch, fun() ->
            P = spawn(fun() -> receive stop -> ok end end),
            {0, R} = watch(P), P ! stop,
            Told = receive {down, N, W, Same, _} -> {N, W =:= P, Same} after 2000 -> none end,
            {Told, unwatch(R), element(1, watch(P)), element(1, watch(a)), count() > 0}
        end},
        {unwatch, fun() ->
            P = spawn(fun() -> receive stop -> ok end end),
            {0, R} = watch(P), 0 = unwatch(R), 1 = unwatch(R), P ! stop,
            receive X -> X after 50 -> none end
        end},
        {watch_dropped, fun() ->
            P = spawn(fun() -> receive stop -> ok end end),
            in_another(fun() -> {0, _} = watch(P), ok end), left(100), P ! stop,
            {count(), receive X -> X after 50 -> none end}
        end},
        {pipe, fun() ->
            {R, W} = make_pipe(),
            A = [choose(R, 1, make_ref()), drain(R), fill(W, <<"abc">>), got(), drain(R), drain(R)],
            B = [fill(W, <<"d">>), choose(R, 1, again), got(), drain(R), choose(W, 2, writable), got()],
            C = [choose(R, 1, never), choose(R, 1 bor 8, never), fill(W, <<"e">>), got(), drain(R), choose(R, 1 bor 16, {my, <<0:999>>}), fill(W, <<"f">>), got()],
            D = [drain(R), choose(R, 1 bor 8, none), choose(R, 1, stopped), choose(R, 4, none) band 3 =/= 0],
            %% The end to write to is the last, for without it there is something to read at the other: that nothing more will come.
            {A, B, C, D, choose(W, 4, none) band 3 =/= 0, got()}
        end},
        {pipe_taken_over, fun() ->
            {R, W} = make_pipe(),
            A = [choose(R, 1, mine), grab(W, R, 1, yours), fill(W, <<"a">>), got(), quiet(), drain(R)],
            B = [grab(W, R, 1, theirs), choose(R, 1, back), fill(W, <<"b">>), got(), quiet(), drain(R)],
            C = [choose(R, 1, mine), grab(W, R, 4, none) band 3 =/= 0, choose(R, 4, none) band 3 =/= 0, choose(W, 4, none) band 3 =/= 0],
            {A, B, C, quiet()}
        end},
        {pipe_both_ways, fun() ->
            {R, W} = make_pipe(),
            A = [choose(W, 3, both), got(), choose(W, 2 bor 8, both), choose(W, 1 bor 8, both), choose(R, 8 bor 3, none)],
            B = [choose(R, 1, one), choose(R, 1, two), fill(W, <<"c">>), got(), quiet(), drain(R)],
            C = [choose(R, 1, one), in_another(fun() -> choose(R, 1, two) end), fill(W, <<"d">>), got(), quiet(), drain(R)],
            {A, B, C, choose(R, 4, none) band 3 =/= 0, choose(R, 4, none) band 3 =/= 0, choose(W, 4, none) band 3 =/= 0, quiet()}
        end},
        {pipe_of_the_dead, fun() ->
            {R, W} = make_pipe(),
            A = in_another(fun() -> choose(R, 1, mine) end),
            {A, fill(W, <<"e">>), quiet(), choose(R, 1, again), got(), drain(R), choose(R, 4, none) band 3 =/= 0, choose(W, 4, none) band 3 =/= 0}
        end},
        %% Once for each pipe: OTP crashes when a thread of a library waits for input from a file for the second time.
        {pipe_of_a_thread, fun() ->
            {R, W} = make_pipe(),
            A = [aside(R, 1, make_ref()), fill(W, <<"f">>), got(), drain(R), aside(W, 2, again), got(), aside(W, 2, again), got()],
            {A, aside(R, 4, none) band 3 =/= 0, aside(W, 4, none) band 3 =/= 0, quiet()}
        end},
        {many_pipes, fun() ->
            All = [{I, make_pipe()} || I <- lists:seq(1, 60)],
            A = [choose(R, 1, I) || {I, {R, _}} <- All], [fill(W, <<I>>) || {I, {_, W}} <- All, I rem 3 =/= 0],
            Got = [receive {select, _, I, ready_input} -> drain(R) end || {I, {R, _}} <- All, I rem 3 =/= 0],
            {lists:usort(A), Got, quiet(), lists:usort([choose(X, 4, none) band 3 =/= 0 || {_, {R, W}} <- All, X <- [R, W]]), length([1 || {select, _, _, _} <- left_over()])}
        end},
        {port_command, fun() ->
            process_flag(trap_exit, true),
            P = open_port({spawn, "/bin/cat"}, [{packet, 1}, binary]),
            A = [tell_port(P, T, Own) || Own <- [0, 1], T <- ["abc", <<"de">>, [], [<<"f">>, [$g | <<"h">>]]]],
            B = [receive {P, X} -> X after 2000 -> none end || _ <- A], port_close(P), receive {'EXIT', P, _} -> ok end,
            C = [attempt(fun() -> tell_port(Q, "x", 1) end) || Q <- [P, self(), a]],
            Q = open_port({spawn, "/bin/cat"}, [{packet, 1}]),
            {A, B, C, tell_port(Q, [300], 0), receive {'EXIT', Q, Why} -> Why; X -> X after 2000 -> none end}
        end},
        {small, fun() -> [attempt(fun() -> add(A, B) end) || {A, B} <- [{1, 2}, {1 bsl 59, 1 bsl 59}, {1 bsl 62, 1}, {a, 1}, {1 bsl 64, 1}, {1.0, 1}]] end},
        {errors_in_calls, fun() -> [attempt(fun() -> run(A, B) end) || {A, B} <- [{[], {}}, {[{32, 0, 1, 0}], list_to_tuple(lists:seq(1, 16))}, {[{33, 0, 1, 0}, {32, 0, 1, 0}], list_to_tuple(lists:seq(1, 16))}, {[a], b}]] end},
        {many_calls, fun() -> many_calls(100000, 0) end},
        {many_processes, fun() ->
            Me = self(),
            [spawn(fun() -> Me ! many_calls(500 + I, 0) end) || I <- lists:seq(1, 50)],
            lists:sum([receive X when is_integer(X) -> X end || _ <- lists:seq(1, 50)])
        end},
        {in_messages, fun() ->
            {_, T} = run([{31, 1, 7, 0}, {31, 1, 6, 2}], list_to_tuple(lists:duplicate(16, a))),
            P = spawn(fun() -> receive {F, X} -> F ! {self(), X} end end), P ! {self(), T},
            receive {P, Y} -> {Y =:= T, plain(Y)} after 2000 -> none end
        end},
        {in_tables, fun() ->
            {_, T} = run([{31, 1, 7, 0}], list_to_tuple(lists:duplicate(16, a))),
            E = ets:new(t, []), ets:insert(E, {1, T}), [{1, U}] = ets:lookup(E, 1), U =:= T
        end}],
    [{["native:", atom_to_list(Name)], N, plain(in_another(Do))} || {N, {Name, Do}} <- lists:enumerate(All)] ++ [{"native:left", 99, left(200)}].
in_another(Do) -> steps:in_another(Do).
quiet() -> receive X -> X after 60 -> none end.
left_over() -> receive X -> [X | left_over()] after 100 -> [] end.
got() -> receive {select, _, R, W} -> {select, plain(R), W}; X -> X after 1000 -> none end.
many_calls(0, S) -> S;
many_calls(N, S) -> many_calls(N - 1, add(S, N rem 7)).
spin(0) -> ok;
spin(N) -> spin(N - 1).
