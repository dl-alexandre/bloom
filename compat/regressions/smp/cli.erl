%% I7, I9. A direct call exercises the emulator argument parser without erl.
-module(cli).
-export([start/0, counts/0, alarms/0, echo/1]).

start() ->
    erlang:send_after(60000, self(), later),
    erlang:system_info(schedulers).

counts() ->
    {erlang:system_info(schedulers),erlang:system_info(schedulers_online),
     erlang:system_info(dirty_cpu_schedulers),erlang:system_info(dirty_cpu_schedulers_online),
     erlang:system_info(cpu_quota)}.

%% I8, I10. Each receive succeeds before its alarm. Only the independent timer is still needed.
alarms() ->
    T = erlang:start_timer(60000, self(), keep),
    P = spawn(?MODULE, echo, [self()]),
    exchange(P, 512),
    is_integer(erlang:read_timer(T)).

exchange(P, 0) -> P ! stop;
exchange(P, I) ->
    P ! ping,
    receive pong -> exchange(P, I-1) after 3600000+I*1000 -> error(timeout) end.

echo(Parent) ->
    receive ping -> Parent ! pong, echo(Parent); stop -> ok end.
