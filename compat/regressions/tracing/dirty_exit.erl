-module(dirty_exit).
-export([run/0]).
run() ->
    process_flag(trap_exit,true),
    ok = native:loaded(),
    Cases = case erlang:system_info(schedulers) of 1 -> [plain]; _ -> [plain,linked,link_exit,registered,race] end,
    [one(C) || C <- Cases], ok.
one(Kind) ->
    Parent = self(),
    Opts = case Kind of linked -> [link,monitor]; _ -> [monitor] end,
    {P,R} = spawn_opt(fun() ->
        Kind =:= registered andalso register(under_test,self()),
        native:pause_native(Parent)
    end,Opts),
    receive entered -> ok end,
    Stage = native:release_native(),
    Extra = monitor(process,P),
    case Kind of
        C when C =:= link_exit; C =:= race ->
            K = spawn(fun() -> link(P), Parent ! ready, receive die -> exit(link_reason) end end),
            receive ready -> K ! die end,
            Kind =:= race andalso exit(P,kill);
        _ -> exit(P,kill),exit(P,kill)
    end,
    Early = gather(P,R,Extra,[],200),
    Kind =:= registered andalso erlang:system_info(schedulers) > 1 andalso (undefined = whereis(under_test)),
    Release = native:release_native(),
    Late = gather(P,R,Extra,[],250),
    erlang:display({Kind,Stage,Early,Release,Late}).
gather(P,R,M,A,T) ->
    receive
        {'DOWN',R,process,P,Why} -> gather(P,R,M,[{first,Why}|A],T);
        {'DOWN',M,process,P,Why} -> gather(P,R,M,[{extra,Why}|A],T);
        {'EXIT',P,Why} -> gather(P,R,M,[{link,Why}|A],T)
    after T -> lists:sort(A) end.
