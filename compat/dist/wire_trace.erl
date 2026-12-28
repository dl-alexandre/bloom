%% Run on two isolated nodes. The runner reports stage numbers only.
-module(wire_trace).
-export([server/0,client/1,child/1,remote/1]).

start(Label,N) ->
    seq_trace:set_token([]),
    seq_trace:set_token(label,Label),
    [seq_trace:set_token(K,true) || K <- [send,'receive',print]],
    seq_trace:set_token(serial,{N-1,N}),
    ok.

check(Label,N) ->
    flags(Label),
    {serial,{Previous,Current}} = seq_trace:get_token(serial),
    true = Previous == N-1 andalso Current == N+1,
    ok.

flags(Label) ->
    {label,Label} = seq_trace:get_token(label),
    [{K,true} = seq_trace:get_token(K) || K <- [send,'receive',print]],
    ok.

clear() -> [] = seq_trace:get_token(), ok.
stage(N) -> put(stage,N), ok.
run(F) ->
    try F()
    catch _:_ -> io:format("FAIL ~B~n",[get(stage)]), receive after infinity -> ok end
    end.

server() ->
    stage(1),
    run(fun() ->
        %% Loading a module for the first time can itself send messages.
        _ = seq_trace:get_token(label),
        register(trace_sink,self()), process_flag(trap_exit,true),
        Alias = alias(),
        io:put_chars("READY\n"),
        receive {warm,W} -> W ! warm end,
        receive {begin_trace,P,Mode} ->
            stage(2), check({request,1},10),
            seq_trace:set_token([]), P ! {plain,self(),Alias},
            start(reply,20), P ! traced, check(reply,20),
            stage(3), receive {payload,B} when byte_size(B) == 33554432 ->
                check(large,30), 1 = binary:first(B), 2 = binary:last(B)
            end,
            stage(4), receive second -> check(second,50) end,
            stage(5), receive first -> check(first,40) end,
            stage(6), receive {'EXIT',P,explicit} ->
                case Mode of
                    plain_exit -> clear();
                    traced_exit -> check(exit_signal,60)
                end
            end,
            stage(7), receive {plain,P} -> clear() end,
            P ! done,
            stage(8), Q = receive {linked,Pid} -> link(Pid), Pid ! linked, Pid end,
            stage(9), receive {'EXIT',Q,linked_exit} -> check(linked_exit,70) end,
            stage(10), seq_trace:set_token([]), P ! passed,
            stage(11), receive via_alias -> check(alias_message,80) end,
            stage(12), receive {watch,Pid2} ->
                Ref2 = monitor(process,Pid2), seq_trace:set_token([]), Pid2 ! watched,
                receive {'DOWN',Ref2,process,Pid2,watched_exit} -> clear() end,
                P ! down
            end,
            receive after infinity -> ok end
        end
    end).

child(Dest) ->
    Dest ! {linked,self()},
    receive linked -> start(linked_exit,70), exit(linked_exit) end.

remote(P) ->
    stage(31),
    run(fun() ->
        flags(remote_spawn),
        seq_trace:set_token([]),
        P ! spawned
    end).

client([Peer,Mode]) ->
    stage(13),
    run(fun() ->
        true = net_kernel:connect_node(Peer),
        monitor_node(Peer,true),
        {trace_sink,Peer} ! {warm,self()}, receive warm -> ok end,
        start({request,1},10), {trace_sink,Peer} ! {begin_trace,self(),Mode},
        stage(14), check({request,1},10),
        stage(15), receive {plain,S,Alias} -> clear() end,
        stage(16), receive traced -> check(reply,20) end,
        stage(17), B = <<1,0:268435440,2>>,
        start(large,30), S ! {payload,B}, check(large,30),
        start(first,40), S ! first, check(first,40),
        start(second,50), S ! second, check(second,50),
        start(exit_signal,60), exit(S,explicit),
        case Mode of traced_exit -> check(exit_signal,60); plain_exit -> ok end,
        seq_trace:set_token([]), S ! {plain,self()},
        stage(18), receive done -> clear() end,
        stage(19), {Q,Ref} = spawn_monitor(?MODULE,child,[S]),
        receive {'DOWN',Ref,process,Q,linked_exit} -> ok end,
        stage(20), receive passed -> clear() end,
        stage(21), start(alias_message,80), Alias ! via_alias, check(alias_message,80),
        seq_trace:set_token([]),
        spawn(fun() -> S ! {watch,self()}, receive watched -> start(watched,90), exit(watched_exit) end end),
        stage(22), receive down -> clear() end,
        stage(23), start(remote_spawn,100), spawn(Peer,?MODULE,remote,[self()]),
        receive spawned -> clear() end,
        true = lists:member(Peer,nodes()),
        receive {nodedown,Peer} -> error(closed) after 0 -> ok end,
        io:put_chars("PASS\n"), receive after infinity -> ok end
    end).
