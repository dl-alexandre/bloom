%% I6 I7 I8 I9 I13. Runs as ordinary beam code with the test host.
-module(clock_probe).
-export([clocks/0, timers/0, timer_floor/0, script/0, contenders/0, stuck/0, failure/0,
         selective/0, suspended/0, names/0, large/0]).
-compile({nowarn_deprecated_function,[{erlang,now,0}]}).

clocks() ->
    M = erlang:monotonic_time(),
    1000000 = M,
    S = erlang:system_time(),
    946684800000000000 = S,
    S = os:system_time(),
    M = os:perf_counter(),
    S = M + erlang:time_offset(),
    946684800000 = os:system_time(millisecond),
    1 = erlang:monotonic_time(millisecond),
    {946,684800,0} = erlang:timestamp(),
    {946,684800,0} = os:timestamp(),
    {{2000,1,1},{0,0,0}} = erlang:universaltime(),
    {{2000,1,1},{0,0,0}} = erlang:localtime(),
    {2000,1,1} = date(),
    {0,0,0} = time(),
    X = erlang:now(),
    true = X < erlang:now(),
    {0,_} = statistics(wall_clock),
    {0,_} = statistics(runtime),
    receive after 999 -> ok end,
    {1000,_} = statistics(wall_clock),
    {0,_} = statistics(runtime),
    {0,0,1} = time(),
    1001 = erlang:monotonic_time(millisecond),
    946684801 = erlang:system_time(second),
    ok.

timers() ->
    Me = self(),
    Now = erlang:monotonic_time(millisecond),
    A = erlang:send_after(9, Me, first),
    B = erlang:start_timer(Now+10, Me, second, [{abs,true}]),
    C = erlang:start_timer(5, Me, gone),
    5 = erlang:read_timer(C),
    5 = erlang:cancel_timer(C),
    false = erlang:cancel_timer(C),
    false = erlang:read_timer(C),
    D = erlang:send_after(3, Me, gone),
    ok = erlang:cancel_timer(D,[{async,true}]),
    receive {cancel_timer,D,3} -> ok after 0 -> error(missing_cancel) end,
    ok = erlang:read_timer(A,[{async,true}]),
    receive {read_timer,A,9} -> ok after 0 -> error(missing_read) end,
    receive after 2 -> ok end,
    6 = erlang:read_timer(A),
    receive first -> ok; Bad -> error({first,Bad}) after 20 -> error(missing) end,
    receive {timeout,B,second} -> ok after 0 -> error(order) end,
    false = erlang:cancel_timer(A),
    false = erlang:read_timer(B),
    11 = erlang:monotonic_time(millisecond),
    receive Any -> error({extra,Any}) after 1 -> ok end.

%% Run on stock as well as on the manual clock. The two clocks have
%% different origins, but the lower bound on the argument is the same.
timer_floor() ->
    Floor = -576460752000,
    [begin
         try erlang:send_after(T, self(), rejected, [{abs,true}]) of
             _ -> error({accepted,send_after,T})
         catch error:badarg -> ok end,
         try erlang:start_timer(T, self(), rejected, [{abs,true}]) of
             _ -> error({accepted,start_timer,T})
         catch error:badarg -> ok end
     end || T <- [-9223372036854775808, -9223372036856, -9223372036855,
                  -9223372036854, -9223372036853, -9223372036852, Floor-1]],
    A = erlang:send_after(Floor, self(), first, [{abs,true}]),
    true = is_reference(A),
    receive first -> ok after 1000 -> error(missing_first) end,
    B = erlang:start_timer(Floor, self(), second, [{abs,true}]),
    receive {timeout,B,second} -> ok after 1000 -> error(missing_second) end.

script() ->
    erlang:send_after(4, self(), step),
    receive step -> ok after 8 -> error(late) end,
    8 = erlang:monotonic_time(millisecond),
    ok.

selective() ->
    %% Nonmatching input wakes the process without restarting its timeout.
    Me = self(),
    erlang:send_after(1, Me, saved),
    erlang:send_after(4, Me, also_saved),
    receive wanted -> error(impossible) after 6 -> ok end,
    8 = erlang:monotonic_time(millisecond),
    receive saved -> ok after 0 -> error(lost) end,
    receive also_saved -> ok after 0 -> error(lost) end,
    %% Matching early removes the old alarm even when the next wait
    %% starts in the same turn.
    erlang:send_after(1, Me, early),
    receive early -> ok after 5 -> error(late) end,
    receive after 10 -> ok end,
    21 = erlang:monotonic_time(millisecond),
    ok.

suspended() ->
    %% Only an idle node advances, so the first step proves that the child
    %% has blocked. Its original alarm expires while suspended.
    Parent = self(),
    P = spawn(fun() ->
        Parent ! ready,
        receive go -> ok after 10 -> error(early) end
    end),
    R = monitor(process, P),
    receive ready -> ok end,
    receive after 1 -> ok end,
    true = erlang:suspend_process(P),
    receive after 20 -> ok end,
    true = erlang:resume_process(P),
    receive after 1 -> ok end,
    P ! go,
    receive
        {'DOWN',R,process,P,normal} -> ok;
        {'DOWN',R,process,P,Why} -> error({child,Why})
    after 30 -> error(no_down)
    end.

names() ->
    %% Resolve the destination on expiry. A cancellation must not move
    %% time forward to a dead entry at the top of the heap.
    A = erlang:send_after(1, self(), gone),
    erlang:send_after(5, clock_destination, found),
    true = register(clock_destination, self()),
    ok = erlang:cancel_timer(A, [{info,false}]),
    false = erlang:read_timer(A),
    receive found -> ok; Other -> error({extra,Other}) after 10 -> error(missing) end,
    7 = erlang:monotonic_time(millisecond),
    ok.

large() ->
    receive after 4294967295 -> ok end,
    4294967297 = erlang:monotonic_time(millisecond),
    ok.

contenders() ->
    Me = self(),
    spawn(fun() -> burn(150), Me ! left end),
    spawn(fun() -> burn(150), Me ! right end),
    A = receive X -> X end,
    B = receive Y -> Y end,
    {A,B}.

burn(0) -> ok;
burn(N) -> burn(N-1).

stuck() -> receive never -> ok end.
failure() -> burn(150), error(replay_probe).
