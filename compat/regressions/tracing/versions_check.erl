-module(versions_check).
-export([run/0]).
run() ->
    process_flag(scheduler,1),
    process_flag(priority,max),
    M = retired_test,
    {module,M} = code:load_abs(filename:absname(atom_to_list(M))),
    F = M:make(),
    P = spawn_opt(F,[{scheduler,1},{priority,low}]),
    true = erlang:suspend_process(P),
    R = monitor(process,P),
    process_flag(priority,normal),
    true = code:delete(M),
    erlang:display({old,erlang:check_process_code(P,M)}),
    Soft = code:soft_purge(M),
    erlang:display({soft,Soft}),
    Hard = code:purge(M),
    erlang:display({hard,Hard}),
    catch erlang:resume_process(P),
    receive {'DOWN',R,process,P,Why} -> erlang:display({ended,reason(Why)}) after 1000 -> erlang:display(no_exit) end,
    {Q,A} = spawn_monitor(F),
    receive {'DOWN',A,process,Q,Why2} -> erlang:display({stale,reason(Why2)}) end.
reason({{badfun,_},_}) -> badfun;
reason({undef,_}) -> undef;
reason(X) when is_atom(X) -> X;
reason(_) -> other.
