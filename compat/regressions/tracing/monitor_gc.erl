-module(monitor_gc).
-export([run/0]).
run() ->
    Me = self(),
    P = spawn(fun() ->
        L = lists:seq(1,1000000),
        Me ! built,
        receive gc -> ok end,
        T = erlang:monotonic_time(microsecond),
        true = erlang:garbage_collect(),
        Elapsed = erlang:monotonic_time(microsecond) - T,
        Me ! {elapsed,Elapsed,length(L)},
        receive stop -> ok end
    end),
    receive built -> ok end,
    erlang:system_monitor(self(),[{long_gc,1}]),
    P ! gc,
    receive {elapsed,Us,1000000} ->
        Seen = receive {monitor,P,long_gc,_} -> true after 500 -> false end,
        erlang:display({long_gc,Us,Seen})
    end,
    erlang:system_monitor(undefined), P ! stop.
