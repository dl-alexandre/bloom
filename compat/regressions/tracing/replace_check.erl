-module(replace_check).
-export([run/0]).
run() ->
    M = retired_test,
    {module,M} = code:load_abs(filename:absname(atom_to_list(M))),
    F = M:make(),
    process_flag(scheduler,1), process_flag(priority,max),
    P = spawn_opt(F,[{scheduler,1},{priority,low}]),
    true = erlang:suspend_process(P), R = monitor(process,P),
    process_flag(priority,normal),
    {ok,B} = file:read_file("replacement.data"),
    {module,M} = code:load_binary(M,"",B),
    erlang:display({replaced,erlang:check_process_code(P,M),code:soft_purge(M)}),
    erlang:resume_process(P),
    receive {'DOWN',R,process,P,Why} ->
        erlang:display({resumed,case Why of {{badfun,_},_} -> badfun; {undef,_} -> undef; executed -> old; replaced -> new; _ -> other end})
    end.
