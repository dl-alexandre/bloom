%% I1, I3, I7, I9. The worker has to wake the process which releases it.
-module(handoff).
-on_load(load/0).
-export([start/0, cpu/2, io/2, release/0, noop/1, cost/1, stop/0, kill/0, release_fun/0, holding/1]).
load() -> erlang:load_nif("./handoff", 0).
cpu(_, _) -> erlang:nif_error(not_loaded).
io(_, _) -> erlang:nif_error(not_loaded).
release() -> erlang:nif_error(not_loaded).
release_fun() -> fun release/0.
holding(Parent) -> {3,1,foo} = io(Parent,foo), ok.
noop(_) -> erlang:nif_error(not_loaded).

counts() ->
    N = erlang:system_info(schedulers),
    N = erlang:system_info(dirty_cpu_schedulers),
    10 = erlang:system_info(dirty_io_schedulers),
    ok.

start() ->
    counts(),
    T = ets:new(sample,[set]),
    Bin = binary:copy(<<42>>,4096),
    ets:insert(T,{key,Bin}),
    {Dead,Ref} = spawn_monitor(fun() -> ok end),
    receive {'DOWN', Ref, process, Dead, normal} -> ok end,
    run(cpu,2,Bin),
    false = is_process_alive(Dead),
    [{key,Bin}] = ets:lookup(T,key),
    run(io,3,Bin),
    counts(),
    io:format("handoff ok~n").

run(F,Type,Bin) ->
    Parent = self(),
    T = erlang:send_after(10,self(),tick),
    {P,M} = spawn_monitor(fun() ->
        process_flag(trap_exit,true),
        {Type,1,{Bin,Parent}} = ?MODULE:F(Parent,{Bin,Parent}),
        receive msg -> ok end,
        receive {'EXIT',Parent,reason} -> ok end
    end),
    receive entered -> ok after 4000 -> error(no_entry) end,
    receive tick -> ok after 1000 -> error(no_timer) end,
    false = erlang:read_timer(T),
    {status,running} = process_info(P,status),
    [{current_function,{?MODULE,F,2}},{status,running}] = process_info(P,[current_function,status]),
    P ! msg,
    exit(P,reason),
    1 = release(),
    receive {'DOWN',M,process,P,normal} -> ok after 3000 -> error(no_return) end.

kill() ->
    Parent = self(),
    {P,M} = spawn_monitor(fun() -> cpu(Parent,kill) end),
    receive entered -> ok after 4000 -> error(no_entry) end,
    exit(P,kill),
    receive {'DOWN',M,process,P,killed} -> ok after 1000 -> error(late_exit) end,
    false = is_process_alive(P),
    1 = release(),
    io:format("kill ok~n").

stop() ->
    Parent = self(),
    spawn(fun() -> io(Parent,halt) end),
    receive entered -> halt(17) after 4000 -> halt(18) end.

cost(0) -> ok;
cost(N) -> N = noop(N), cost(N-1).
