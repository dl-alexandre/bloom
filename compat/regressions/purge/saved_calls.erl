%% I7/I13. Run start/0 with both target files in the working directory.
-module(saved_calls).
-export([start/0]).

load(File) ->
    {ok, Bin} = file:read_file(File),
    {module, saved_target} = code:load_binary(saved_target, File, Bin).

start() ->
    load("old.beam"),
    F = saved_target:save(),
    Parent = self(),
    {Pin, Ref} = spawn_monitor(saved_target, pin, [Parent]),
    receive {pinned, Pin} -> ok after 5000 -> error(pin) end,
    N = min(4, erlang:system_info(schedulers_online)),
    Workers = [spawn_opt(fun() -> worker(Parent, I, F) end, [{scheduler, I}])
               || I <- lists:seq(1, N)],
    [receive {ready, P} -> ok after 5000 -> error(ready) end || P <- Workers],
    load("new.beam"),
    false = code:soft_purge(saved_target),
    [P ! probe || P <- Workers],
    [receive {resumed, P} -> ok after 5000 -> error(abort) end || P <- Workers],
    Pin ! release,
    receive {'DOWN', Ref, process, Pin, normal} -> ok after 5000 -> error(pin_exit) end,
    purge(100),
    [receive {gone, P} -> ok after 5000 -> error(complete) end || P <- Workers],
    New = saved_target:save(),
    2 = New(),
    erlang:display(saved_calls_ok).

purge(0) -> error(still_running);
purge(N) ->
    case code:soft_purge(saved_target) of
        true -> ok;
        false -> erlang:yield(), purge(N - 1)
    end.

worker(Parent, I, F) ->
    erlang:yield(),
    I = erlang:system_info(scheduler_id),
    1 = F(),
    Parent ! {ready, self()},
    calls(Parent, F, false).

calls(Parent, F, Probed) ->
    receive
        probe ->
            1 = F(),
            Parent ! {resumed, self()},
            calls(Parent, F, true)
    after 0 ->
        try F() of
            1 -> erlang:yield(), calls(Parent, F, Probed)
        catch
            error:{badfun, F} when Probed -> Parent ! {gone, self()}
        end
    end.
