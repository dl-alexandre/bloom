%% I6 I7 I9 I11 I13. Each entry runs in its own VM with +S 4:4.
-module(edge_probe).
-export([blocked/0, parked/0, pending_halt/0, binary_retry/0]).

root() ->
    4 = erlang:system_info(schedulers_online),
    process_flag(scheduler,1),
    erlang:yield(),
    1 = erlang:system_info(scheduler_id).

blocked() ->
    root(),
    %% Isolate the two births and the block between advances. With a
    %% large grant neither worker should have run before the block.
    receive after 1 -> ok end,
    A = erlang:spawn_opt(?MODULE,parked,[],[monitor,{scheduler,4}]),
    B = erlang:spawn_opt(?MODULE,parked,[],[monitor,{scheduler,4}]),
    blocked_normal = erlang:system_flag(multi_scheduling,block_normal),
    1 = erlang:system_info(schedulers_active),
    %% No child signals the parent during this wait. Live schedulers
    %% need not agree on when the workers first entered receive.
    receive after 1 -> ok end,
    enabled = erlang:system_flag(multi_scheduling,unblock_normal),
    4 = erlang:system_info(schedulers_online),
    resume(A),
    resume(B),
    clean(),
    restored.

parked() ->
    receive {resume,Parent} ->
        erlang:yield(),
        4 = erlang:system_info(scheduler_id),
        Parent ! {back,self()}
    end.

resume({P,R}) ->
    P ! {resume,self()},
    receive
        {back,P} -> ok;
        {'DOWN',R,process,P,_} -> error(early_down)
    end,
    down(P,R).

down(P,R) ->
    receive {'DOWN',R,process,P,Reason} -> normal = Reason end.

clean() ->
    receive
        {initializing,_} -> error(extra_init);
        {back,_} -> error(extra_reply);
        {'DOWN',_,process,_,_} -> error(extra_down)
    after 0 -> ok
    end.

pending_halt() ->
    root(),
    true = register(edge_gate,self()),
    Parent = self(),
    spawn_opt(fun() ->
        2 = erlang:system_info(scheduler_id),
        Parent ! {unexpected,code:ensure_loaded(edge_target)}
    end,[link,{scheduler,2}]),
    receive {initializing,_} -> ok end,
    false = erlang:function_exported(edge_target,value,0),
    %% Leave the initializer, its caller and a future deadline pending.
    %% The exit byte of 285 is 29. No guest result or advance is due.
    erlang:send_after(60000,self(),late),
    spawn_opt(fun() ->
        4 = erlang:system_info(scheduler_id),
        erlang:halt(285,[{flush,false}])
    end,[link,{scheduler,4}]),
    receive Any -> error({unexpected,Any}) end.

binary_retry() ->
    root(),
    true = register(edge_gate,self()),
    {edge_target,Bin,File} = code:get_object_code(edge_target),
    {P,R} = spawn_opt(fun() ->
        2 = erlang:system_info(scheduler_id),
        {error,badfile} = code:load_binary(edge_target,File,<<>>),
        {error,on_load_failure} = code:load_binary(edge_target,File,Bin),
        false = code:is_loaded(edge_target),
        false = erlang:function_exported(edge_target,value,0),
        %% The same caller retries the same binary after changing queues.
        2 = process_flag(scheduler,4),
        erlang:yield(),
        4 = erlang:system_info(scheduler_id),
        {module,edge_target} = code:load_binary(edge_target,File,Bin)
    end,[monitor,{scheduler,2}]),
    First = initializer(P,R),
    First ! fail,
    Next = initializer(P,R),
    true = First =/= Next,
    false = erlang:function_exported(edge_target,value,0),
    Next ! commit,
    down(P,R),
    installed = edge_target:value(),
    false = erlang:check_old_code(edge_target),
    clean(),
    retried.

initializer(P,R) ->
    receive
        {initializing,Init} -> Init;
        {'DOWN',R,process,P,Why} -> error({early_down,Why})
    end.
