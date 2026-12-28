%% I7, I9. A direct call exercises the emulator argument parser without erl.
-module(cli).
-export([start/0, counts/0]).

start() ->
    erlang:send_after(60000, self(), later),
    erlang:system_info(schedulers).

counts() ->
    {erlang:system_info(schedulers),erlang:system_info(schedulers_online),
     erlang:system_info(dirty_cpu_schedulers),erlang:system_info(dirty_cpu_schedulers_online),
     erlang:system_info(cpu_quota)}.
