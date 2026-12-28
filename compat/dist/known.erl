%% I3, I6, I10. No connection is open. Only live terms can keep a name.
%% Run stock with +zdntgc 0 so that the release check need not wait a minute.
-module(known).
-export([main/0, race/0, cost/0, gc_one/0, gc_eight/0, specs/0]).

pid(Name) ->
    B = atom_to_binary(Name),
    binary_to_term(<<131,88,119,(byte_size(B)),B/binary,42:32,0:32,9:32>>).

known(Name) -> lists:member(Name,nodes(known)).

finished(F) ->
    {P,M} = spawn_monitor(F),
    receive {'DOWN',M,process,P,normal} -> ok; {'DOWN',M,process,P,Why} -> exit(Why) end.

main() ->
    finished(fun() ->
        persistent_term:put(key,{pid('value@local')}),
        persistent_term:put(pid('key@local'),value)
    end),
    Parent = self(),
    Q = spawn(fun() -> receive read -> Parent ! {leader,node(group_leader())} end end),
    finished(fun() -> true = group_leader(pid('leader@local'),Q) end),
    finished(fun() ->
        true = group_leader(pid('inherited@local'),self()),
        Parent ! {child,spawn(fun() -> receive stop -> ok end end)}
    end),
    Child = receive {child,C} -> C end,
    finished(fun() ->
        K = {dictionary,pid('question@local')},
        [ {K,undefined} = process_info(Q,K) || _ <- lists:seq(1,32) ]
    end),
    true = erlang:garbage_collect(Q),
    T = ets:new(rows,[public,ordered_set,{write_concurrency,true}]),
    finished(fun() -> ets:insert(T,{pid('row@local'),ok}) end),
    timer:sleep(200),
    Kept = [known(N) || N <- ['value@local','key@local','leader@local',
                              'inherited@local','question@local','row@local']],
    {V} = persistent_term:get(key),
    value = persistent_term:get(pid('key@local')),
    Q ! read,
    L = receive {leader,Name} -> Name end,
    Child ! stop,
    io:format("RESULT ~w ~w ~w ~w~n",[Kept,node(V),L,snapshot()]),
    halt().

%% Space out the two atom indices. Hand over to the new PID before
%% collecting the old one. A snapshot must always see at least one.
race() ->
    io:format("RESULT ~w~n",[snapshot()]),
    halt().

snapshot() ->
    process_flag(scheduler,1),
    erlang:yield(),
    S = min(2,erlang:system_info(schedulers_online)),
    A = list_to_atom("first" ++ atom_to_list(node())),
    _ = [list_to_atom("gap" ++ integer_to_list(I)) || I <- lists:seq(1,24000)],
    B = list_to_atom("second" ++ atom_to_list(node())),
    Parent = self(),
    P = spawn(fun() ->
        process_flag(scheduler,S),
        erlang:yield(),
        S = erlang:system_info(scheduler_id),
        First = pid(B),
        Parent ! ready,
        handover(First,A,B)
    end),
    receive ready -> ok end,
    Result = observe(2000,A,B),
    P ! stop,
    Result.

handover(Old,A,B) ->
    true = erlang:garbage_collect(),
    receive stop -> ok
    after 0 ->
        New = pid(A),
        B = node(Old),
        handover(New,B,A)
    end.

observe(0,_,_) -> consistent;
observe(I,A,B) ->
    Nodes = nodes(known),
    case lists:member(A,Nodes) orelse lists:member(B,Nodes) of
        true -> observe(I-1,A,B);
        false -> missing_both
    end.

%% A bounded queue. Each message consists of exactly one foreign PID.
cost() ->
    P = pid('cost@local'),
    Me = self(),
    Q = spawn(fun() -> echo(Me) end),
    send(Q,P,10000),
    T = erlang:monotonic_time(nanosecond),
    send(Q,P,500000),
    Elapsed = erlang:monotonic_time(nanosecond) - T,
    io:format("RESULT ~B~n",[Elapsed]),
    halt().

send(_,_,0) -> ok;
send(Q,P,N) ->
    Q ! P,
    receive ack -> send(Q,P,N-1) end.

echo(Me) ->
    receive P when is_pid(P) -> Me ! ack, echo(Me) end.

%% I6, I10. Only the outer resource survives collection of the creator's
%% temporary terms. Reading both specifications must keep the PID usable.
specs() ->
    Name = 'spec@local',
    finished(fun() ->
        Outer = nested(Name),
        true = erlang:garbage_collect(),
        true = known(Name),
        [Inner] = ets:match_spec_run([{item}], Outer),
        [P] = ets:match_spec_run([{item}], Inner),
        Name = node(P)
    end),
    timer:sleep(300),
    io:format("RESULT ~w~n",[known(Name)]),
    halt().

nested(Name) ->
    Inner = ets:match_spec_compile([{'_',[],[{const,pid(Name)}]}]),
    ets:match_spec_compile([{'_',[],[{const,Inner}]}]).

%% I6, I10. Each worker owns 10,000 distinct foreign PIDs for the whole
%% measurement. Wait for the last worker before asking any to collect.
gc_one() -> collections(1).
gc_eight() -> collections(8).

collections(N) ->
    Me = self(),
    Workers = [spawn(fun() ->
        Pids = [binary_to_term(<<131,88,119,10,"cost@local",I:32,0:32,9:32>>)
                || I <- lists:seq(1,10000)],
        true = erlang:garbage_collect(),
        Me ! {ready,self()},
        receive go -> collect(30,Pids) end,
        Me ! {done,self()}
    end) || _ <- lists:seq(1,N)],
    [receive {ready,W} -> ok end || W <- Workers],
    T = erlang:monotonic_time(nanosecond),
    [W ! go || W <- Workers],
    [receive {done,W} -> ok end || W <- Workers],
    Elapsed = erlang:monotonic_time(nanosecond) - T,
    io:format("RESULT ~B~n",[Elapsed]),
    halt().

collect(0,Pids) ->
    10000 = length(Pids),
    'cost@local' = node(lists:last(Pids));
collect(N,Pids) ->
    true = erlang:garbage_collect(),
    collect(N-1,Pids).
