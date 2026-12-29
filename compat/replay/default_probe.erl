%% I9 I13. Observe the guest's scheduler counts independently of the replay header.
-module(default_probe).
-export([start/0, report/1]).

start() ->
    Total = erlang:system_info(schedulers),
    Online = erlang:system_info(schedulers_online),
    case Online of
        1 -> 1 = erlang:system_info(scheduler_id);
        _ -> visit(Online)
    end,
    {Total, Online}.

visit(0) -> ok;
visit(K) ->
    Pid = erlang:spawn_opt(?MODULE, report, [self()], [{scheduler,K}]),
    receive {Pid, Id} -> K = Id end,
    visit(K-1).

report(Parent) ->
    Parent ! {self(), erlang:system_info(scheduler_id)}.
