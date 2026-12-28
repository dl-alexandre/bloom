-module(session_cleanup).
-export([run/0]).
run() ->
    {D,R} = spawn_monitor(fun() -> receive stop -> ok end end),
    S = trace:session_create(retired_watch,D,[]),
    ok = trace:system(S,busy_dist_port,true),
    ok = trace:system(S,long_message_queue,{1,3}),
    D ! stop, receive {'DOWN',R,_,_,normal} -> ok end,
    L = trace:session_create(active_watch,self(),[]),
    ok = trace:system(L,long_message_queue,{1,3}),
    P = spawn(fun() -> receive finish -> ok end end),
    [P ! packet || _ <- lists:seq(1,8)],
    receive {monitor,P,long_message_queue,true} -> ok after 2000 -> error(no_event) end,
    timer:sleep(100),
    erlang:display({session_cleanup,trace:info(S,system,all)}),
    P ! finish, trace:session_destroy(S), trace:session_destroy(L).
