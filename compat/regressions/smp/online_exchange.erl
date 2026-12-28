%% I9. The two exchanges and the reset must form one chain.
-module(online_exchange).
-export([run/1]).

run(N) ->
    S = erlang:system_info(schedulers_online),
    true = S >= 3,
    Parent = self(),
    A = spawn_opt(fun() -> change(Parent,1) end, [link,{scheduler,1}]),
    B = spawn_opt(fun() -> change(Parent,2) end, [link,{scheduler,2}]),
    lists:foreach(fun(_) ->
        A ! go, B ! go,
        First = receive {A,X} -> X end,
        Second = receive {B,Y} -> Y end,
        Last = erlang:system_flag(schedulers_online,S),
        case {First,Second,Last} of
            {S,1,2} -> ok;
            {2,S,1} -> ok;
            Bad -> error({not_serial,Bad})
        end
    end, lists:seq(1,N)),
    A ! stop, B ! stop,
    erlang:display({exchanges_ok,N}).

change(Parent,N) ->
    receive
        go ->
            Parent ! {self(),erlang:system_flag(schedulers_online,N)},
            change(Parent,N);
        stop -> ok
    end.
