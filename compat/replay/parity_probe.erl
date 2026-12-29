%% I6 I7 I9 I11 I13. Each entry runs in a fresh VM. Hung receives are
%% bounded by the runner, including a scheduler stuck between turns.
-module(parity_probe).
-export([publish/0, retry/0, drain/0, shutdown/0]).
-include("parity_replacement.hrl").

counts(Tag) ->
    {Tag,erlang:system_info(schedulers),erlang:system_info(schedulers_online)}.

pinned(K, F) ->
    Parent = self(),
    spawn_opt(fun() ->
        K = erlang:system_info(scheduler_id),
        Parent ! {calling,self()},
        Value = F(),
        K = erlang:system_info(scheduler_id),
        Parent ! {answer,self(),Value}
    end, [monitor,{scheduler,K}]).

started({P,_}) ->
    receive {calling,P} -> ok end.

answer({P,R}, Expected) ->
    receive
        {answer,P,Value} -> Expected = Value;
        {'DOWN',R,process,P,_} -> error(missing_answer)
    end,
    receive {'DOWN',R,process,P,Reason} -> normal = Reason end.

unique() ->
    receive
        {answer,_,_} -> error(duplicate_answer);
        {initializing,_} -> error(duplicate_initializer);
        {'DOWN',_,process,_,_} -> error(duplicate_down)
    after 0 -> ok
    end.

initializer() ->
    receive {initializing,Pid} -> Pid end.

read() ->
    F = parity_target:read(),
    F().

publish() ->
    true = register(parity_gate,self()),
    Last = erlang:system_info(schedulers_online),
    Ensure = fun() -> code:ensure_loaded(parity_target) end,
    Loader = pinned(Last,Ensure),
    started(Loader),
    Init = initializer(),
    %% An implicit call and a numbered request arrive during on_load.
    Caller = pinned(1,fun read/0),
    Waiter = pinned(Last,Ensure),
    started(Caller),
    started(Waiter),
    %% In closed replay the clock cannot advance until the callers block.
    receive
        {answer,_,_} -> error(early_answer);
        {initializing,_} -> error(second_initializer);
        {'DOWN',_,process,_,_} -> error(early_exit)
    after 1 -> ok
    end,
    false = erlang:function_exported(parity_target,read,0),
    Init ! {decide,ok},
    answer(Loader,{module,parity_target}),
    answer(Waiter,{module,parity_target}),
    answer(Caller,published),
    %% This time a worker supplies the bytes. The current export must
    %% survive refusal and remain callable while its replacement waits.
    {parity_target,Bin,Path} = code:get_object_code(parity_target),
    Replacement = ?REPLACEMENT_BEAM,
    true = Bin =/= Replacement,
    Load = fun() -> code:load_binary(parity_target,Path,Replacement) end,
    reload(Last,Load,refused,{error,on_load_failure},{published,false}),
    reload(Last,Load,ok,{module,parity_target},{replaced,true}),
    unique(),
    counts(published).

reload(Last,Load,Decision,Expected,After) ->
    Writer = pinned(Last,Load),
    started(Writer),
    Init = initializer(),
    answer_started(pinned(1,fun read/0),published),
    Init ! {decide,Decision},
    answer(Writer,Expected),
    %% Also exercise change_world at end_turn. A different queue must
    %% see both the code and the value the writer just published.
    answer_started(pinned(Last,fun() -> persistent_term:put(?MODULE,read()) end),ok),
    answer_started(pinned(1,fun() ->
        V = persistent_term:get(?MODULE),
        V = read(),
        {V,erlang:check_old_code(parity_target)}
    end),After).

answer_started(Job,Expected) ->
    started(Job),
    answer(Job,Expected).

retry() ->
    true = register(parity_gate,self()),
    {error,nofile} = code:ensure_loaded(parity_no_such_module),
    Ensure = fun() -> code:ensure_loaded(parity_target) end,
    First = pinned(1,Ensure),
    started(First),
    initializer() ! {decide,refused},
    answer(First,{error,on_load_failure}),
    false = code:is_loaded(parity_target),
    false = erlang:function_exported(parity_target,read,0),
    Next = pinned(erlang:system_info(schedulers_online),Ensure),
    started(Next),
    initializer() ! {decide,ok},
    answer(Next,{module,parity_target}),
    published = read(),
    unique(),
    exit(counts(recovered)).

drain() ->
    {drained,N,Online} = counts(drained),
    Online = erlang:system_flag(schedulers_online,N),
    Parent = self(),
    {P,R} = spawn_opt(fun() ->
        N = erlang:system_info(scheduler_id),
        T = erlang:start_timer(2,self(),tick),
        N = process_flag(scheduler,0),
        Parent ! {armed,self()},
        receive resume -> ok end,
        receive {timeout,T,tick} -> ok end,
        erlang:yield(),
        1 = erlang:system_info(scheduler_id),
        Parent ! {first,self()},
        Parent ! {second,self()},
        exit(drained)
    end, [monitor,{scheduler,N}]),
    receive {armed,P} -> ok end,
    N = erlang:system_flag(schedulers_online,1),
    P ! resume,
    %% Match every item from this worker before inspecting its value.
    %% Selective receive on the expected tag would conceal reordering.
    receive {A,P} -> first = A; {'DOWN',R,process,P,_} -> error(early_down) end,
    receive {B,P} -> second = B; {'DOWN',R,process,P,_} -> error(early_down) end,
    receive {'DOWN',R,process,P,Why} -> drained = Why end,
    receive {_,P} -> error(duplicate_message) after 0 -> ok end,
    unique(),
    1 = erlang:system_flag(schedulers_online,Online),
    {drained,N,Online} = counts(drained).

shutdown() ->
    {stopping,4,2} = counts(stopping),
    spawn_opt(fun() ->
        2 = erlang:system_info(scheduler_id),
        receive after 1 -> erlang:halt(23) end
    end, [link,{scheduler,2}]),
    receive unexpected -> error(unexpected) end.
