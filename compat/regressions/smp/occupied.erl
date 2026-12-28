%% I10. Check that live payloads and rows change the allocator reports.
-module(occupied).
-export([start/0]).

start() ->
    Keys = [binary,ets,code],
    _ = erlang:memory(Keys),
    T = ets:new(t,[public,{write_concurrency,true}]),
    [{binary,B0},{ets,E0},{code,C0}] = erlang:memory(Keys),
    B = binary:copy(<<17>>,4000000),
    [true = ets:insert(T,{I,I,I,I}) || I <- lists:seq(1,20000)],
    [{binary,B1},{ets,E1},{code,C1}] = erlang:memory(Keys),
    true = B0 < 512*1024*1024 andalso C0 < 512*1024*1024,
    true = B1-B0 > 3900000 andalso E1-E0 > 900000,
    true = C1 < 512*1024*1024,
    true = ets:delete(T),
    true = E1-erlang:memory(ets) > 900000,
    erlang:display({occupied,byte_size(B),binary:last(B)}).
