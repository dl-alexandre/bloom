%% I9. First turn and unbound work left behind when a queue goes offline.
-module(online_turns).
-export([run/1, first/0]).

first() ->
    Parent = self(),
    N = erlang:system_info(schedulers),
    [begin
         P = spawn_opt(fun() -> Parent ! {self(),erlang:system_info(scheduler_id)} end,
                       [link,{scheduler,I}]),
         receive {P,Actual} -> I = Actual end
     end || I <- [N,1,N,1]],
    erlang:display(bound_ok).

run(N) ->
    S = erlang:system_info(schedulers_online),
    true = S > 1,
    Parent = self(),
    lists:foreach(fun(I) ->
        spawn_opt(fun() ->
            erlang:yield(),
            spawn_link(fun() -> Parent ! {child,I} end),
            S = erlang:system_flag(schedulers_online,1),
            Parent ! {lowered,I}
        end,[link,{scheduler,S}]),
        receive {lowered,I} -> ok end,
        receive {child,I} -> ok end,
        1 = erlang:system_flag(schedulers_online,S)
    end, lists:seq(1,N)),
    erlang:display({online_ok,N}).
