%% I7/I13. Two independent writers, bounded generations and pinned readers.
-module(reload_load).
-export([build/0, run/2]).

build() ->
    [begin
         Opts = [{d,'TARGET',M},{d,'REV',V}] ++
             case V of refused -> [{d,'INIT',refused}]; b -> [{d,'INIT',ok}]; a -> [] end,
         {ok,M,Bin} = compile:file("target.erl",[binary,deterministic,report|Opts]),
         ok = file:write_file(file(M,V),Bin)
     end || M <- [load_left,load_right], V <- [a,b,refused]],
    ok.

file(M,V) -> atom_to_list(M) ++ "-" ++ atom_to_list(V) ++ ".bin".
load(M,V,Bins) -> code:load_binary(M,file(M,V),maps:get(V,Bins)).
bins(M) ->
    maps:from_list([{V,begin {ok,B} = file:read_file(file(M,V)), B end}
                    || V <- [a,b,refused]]).

rss() ->
    {ok,Text} = file:read_file("/proc/self/statm"),
    [_,Pages|_] = binary:split(Text,<<" ">>,[global]),
    binary_to_integer(Pages) * 4096.

run(N,S) when N > 0 ->
    S = erlang:system_info(schedulers_online),
    Parent = self(),
    K = max(12,S),
    Writers = [spawn_monitor(fun() ->
        B = bins(M),
        {module,M} = load(M,a,B),
        Ids = [1 + (I rem S) || I <- lists:seq(Start,K-1,2)],
        Workers = [spawn_opt(fun() -> worker(M,Id) end,[monitor,{scheduler,Id}]) || Id <- Ids],
        Parent ! {ready,self()},
        receive go -> ok after 30000 -> error(go) end,
        A = atomics:new(1,[]),
        Result = rounds(N,M,a,B,Workers,A,{0,0,0,0,0}),
        [P ! stop || {P,_} <- Workers],
        [down(W,normal) || W <- Workers],
        unique(),
        Parent ! {result,self(),M,Result}
    end) || {M,Start} <- [{load_left,0},{load_right,1}]],
    [receive {ready,P} -> ok after 30000 -> error(ready) end || {P,_} <- Writers],
    Before = rss(),
    erlang:display({start,N,S,K,Before}),
    [P ! go || {P,_} <- Writers],
    Stats = [receive
                 {result,P,M,{V,Counts}} ->
                     down(W,normal), check(M,V), false = erlang:check_old_code(M),
                     {M,V,Counts};
                 {'DOWN',R,process,P,Why} -> error({writer,Why})
             after 240000 -> error(writer_timeout) end || {P,R}=W <- Writers],
    unique(),
    erlang:display({passed,N*2,S,K,Before,rss(),Stats}).

down({P,R},Why) ->
    receive
        {'DOWN',R,process,P,Why} -> ok;
        {'DOWN',R,process,P,Other} -> error({ended,P,Other})
    after 30000 -> error({missing_down,P}) end.
unique() ->
    receive {'DOWN',R,process,P,W} -> error({duplicate,P,R,W}) after 0 -> ok end.
check(M,V) ->
    {M,V} = M:public(), F = M:save(), {M,V} = F(), F.
gone(F) ->
    try F() of X -> error({survived,X}) catch error:{badfun,F} -> ok end.

rounds(0,_,V,_,_,_,Counts) -> {V,Counts};
rounds(N,M,Old,B,Ws,A,{Calls,Hits,Bad,Aborts,Deletes}) ->
    New = case Old of a -> b; b -> a end,
    F = check(M,Old),
    Pin = case N rem 20 of
        0 ->
            {Q,_}=Mon = spawn_monitor(M,pin,[self()]),
            receive {pinned,Q} -> Mon after 30000 -> error(pin) end;
        _ -> none
    end,
    atomics:put(A,1,-1),
    [P ! {begin_load,self(),Old,New,F,A} || {P,_} <- Ws],
    case N rem 10 of
        0 -> {error,on_load_failure} = load(M,refused,B), check(M,Old);
        _ -> ok
    end,
    atomics:put(A,1,0),
    {module,M} = load(M,New,B),
    atomics:put(A,1,1),
    check(M,New),
    true = erlang:check_old_code(M),
    [P ! purge || {P,_} <- Ws],
    atomics:put(A,1,2),
    Soft = code:soft_purge(M),
    atomics:put(A,1,case Soft of true -> 3; false -> 4 end),
    {C,H,D} = lists:foldl(fun({P,R},{C0,H0,D0}) ->
        receive
            {done,P,C1,H1,D1} -> {C0+C1,H0+H1,D0+D1};
            {'DOWN',R,process,P,Reason} -> error({caller,N,Reason})
        after 30000 -> error({hung,N,P}) end
    end,{0,0,0},Ws),
    case Soft of
        true -> none = Pin, false = erlang:check_old_code(M);
        false ->
            0 = D, true = erlang:check_old_code(M), {M,Old} = F(),
            case Pin of
                none -> false = code:purge(M);
                _ -> true = code:purge(M), down(Pin,killed)
            end
    end,
    false = erlang:check_old_code(M),
    gone(F),
    Latest = check(M,New),
    Del = case N rem 25 of
        0 ->
            true = code:delete(M), true = erlang:check_old_code(M),
            false = erlang:function_exported(M,public,0),
            false = code:purge(M), false = erlang:check_old_code(M),
            {module,M} = load(M,New,B), check(M,New), 1;
        _ -> {M,New} = Latest(), 0
    end,
    rounds(N-1,M,New,B,Ws,A,{Calls+C,Hits+H,Bad+D,Aborts+bool(not Soft),Deletes+Del}).

bool(true) -> 1;
bool(false) -> 0.
worker(M,Id) ->
    erlang:yield(), Id = erlang:system_info(scheduler_id),
    receive
        {begin_load,Owner,Old,New,F,A} ->
            X = calls(M,Old,New,F,A,3,{0,0,0}),
            receive purge -> ok after 30000 -> error(no_purge) end,
            {C,H,D} = calls(M,Old,New,F,A,12,X),
            Owner ! {done,self(),C,H,D}, worker(M,Id);
        stop -> ok
    end.

calls(_,_,_,_,_,0,Stats) -> Stats;
calls(M,Old,New,F,A,N,{C,H,D}) ->
    Before = atomics:get(A,1),
    {M,V} = M:public(),
    Mid = atomics:get(A,1),
    true = ((V =:= Old andalso Before =< 0) orelse (V =:= New andalso Mid >= 0)),
    Lost = try F() of {M,Old} when Mid =/= 3 -> 0 catch error:{badfun,F} -> 1 end,
    After = atomics:get(A,1),
    true = (Lost =:= 0 orelse (After >= 2 andalso After =/= 4)),
    Hit = bool(Mid =:= 2 andalso After =:= 2),
    Next = {C+1,H+Hit,D+Lost},
    case After >= 3 of
        true -> Next;
        false -> erlang:yield(), calls(M,Old,New,F,A,N-1,Next)
    end.
