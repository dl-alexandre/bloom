%% I6, I10, I11. See drivers:watching/0. Keep real identities through the last receive.
-module(port_identity).
-export([start/0]).

start() ->
    ok = erl_ddll:load(".", "driver"),
    [begin
        {Pid, Ref} = spawn_monitor(fun() -> watch(Mode) end),
        receive
            {'DOWN', Ref, process, Pid, normal} -> ok;
            {'DOWN', Ref, process, Pid, Why} -> error(Why)
        after 10000 -> error(watch_timeout)
        end
    end || Mode <- [ordinary, extra]],
    ok.

watch(Mode) ->
    process_flag(trap_exit, true),
    P = open_port({spawn_driver, "driver"}, []),
    %% The preceding trial leaves exactly its main stop in the shared log.
    H0 = poll(case Mode of ordinary -> empty; extra -> stop end, [], 0),
    H1 = child(P, 1, Mode, H0),
    H2 = child(P, 0, ordinary, H1),
    Helpers = child(P, 1, ordinary, H2),
    Me = self(),
    M1 = erlang:monitor(port, P),
    M2 = erlang:monitor(port, P),
    true = erlang:demonitor(M2),
    {monitored_by, [Me]} = erlang:port_info(P, monitored_by),
    {monitors, []} = erlang:port_info(P, monitors),
    true = port_close(P),
    down(M1, P, normal),
    down(erlang:monitor(port, P), P, noproc),
    Ports = [P | Helpers],
    true = length(lists:usort(Ports)) =:= length(Ports),
    Expected = lists:sort([{'EXIT', Q, normal} || Q <- Ports]),
    Expected = lists:sort([receive Msg -> Msg after 3000 -> error(missing_exit) end || _ <- Ports]),
    receive _ -> error(stray_message) after 3 -> ok end,
    0 = erl_ddll:info(driver, port_count),
    erlang:display({Mode, erlang:system_info(schedulers), length(Helpers)}).

down(M, P, Why) ->
    receive {'DOWN', M, port, P, Why} -> ok after 3000 -> error({missing_down, Why}) end.

child(P, Keep, Mode, Helpers) ->
    Parent = self(),
    {Pid, Ref} = spawn_monitor(fun() ->
        Reply = port_control(P, 0, [24, Keep, 0]),
        case Keep of
            1 -> "/24 0 1 0 |0" = Reply;
            0 -> "/24 0 1 0 0 1 1 |0" = Reply
        end,
        case Mode of
            ordinary -> ok;
            extra -> Parent ! {ready, self()}, receive go -> ok after 3000 -> error(no_go) end
        end
    end),
    More = case Mode of
        ordinary -> Helpers;
        extra ->
            %% Hold the monitored child alive for exactly one guaranteed empty read.
            receive {ready, Pid} -> ok after 3000 -> error(no_child) end,
            H = poll(empty, Helpers, 0),
            Pid ! go,
            H
    end,
    receive
        {'DOWN', Ref, process, Pid, normal} -> ok;
        {'DOWN', Ref, process, Pid, Reason} -> error({child_failed, Reason})
    after 3000 -> error(child_timeout)
    end,
    poll(case Keep of 1 -> x; 0 -> empty end, More, 400).

poll(Want, Helpers, Left) ->
    Q = open_port({spawn_driver, "driver of notes"}, []),
    Reply = port_control(Q, 0, [40, 0, 0]),
    true = port_close(Q),
    case {Want, Reply} of
        {empty, "/40  |0"} -> [Q | Helpers];
        {stop, "/40 s |0"} -> [Q | Helpers];
        {x, "/40 x |0"} -> [Q | Helpers];
        {x, "/40  |0"} when Left > 0 ->
            receive after 2 -> poll(x, [Q | Helpers], Left - 1) end;
        _ -> error({bad_poll, Want, Reply})
    end.
