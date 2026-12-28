-module(busy_links).
-export([run/0]).
run() ->
    process_flag(trap_exit,true),
    ok = erl_ddll:load_driver(os:getenv("BUSY_DRIVER", "."),"busy_drv"),
    Master = open_port({spawn,"busy_drv master"},[]),
    Slave = open_port({spawn,"busy_drv slave"},[]),
    Parent = self(),
    Writer = spawn_link(fun() ->
        Parent ! writer_ready,
        receive connect -> Slave ! {Parent,{connect,self()}} end,
        send_all(Slave)
    end),
    Generator = spawn_link(fun() ->
        [Writer ! {data,lists:duplicate(N,42)} || N <- lists:seq(128,227)],
        Writer ! stop,
        erlang:garbage_collect(),
        receive after 100 -> ok end,
        [{status,suspended},_] = process_info(Writer,[status,current_function]),
        Parent ! unlock
    end),
    wait(Writer,Generator,Master).
send_all(S) ->
    receive
        {data,D} -> S ! {self(),{command,D}}, send_all(S);
        stop -> erlang:garbage_collect()
    end.
wait(done,done,_) -> erlang:display(done),halt();
wait(W,G,M) ->
    receive
        writer_ready -> W ! connect,wait(W,G,M);
        unlock -> true = port_command(M,"u"),wait(W,G,M);
        {'EXIT',W,normal} -> wait(done,G,M);
        {'EXIT',G,normal} -> wait(W,done,M);
        {'EXIT',_,_} -> erlang:display(abnormal),halt()
    after 6000 ->
        erlang:display({timeout,state(W),state(G)}),halt()
    end.
state(done) -> done;
state(P) -> process_info(P,[status,current_function,message_queue_len]).
