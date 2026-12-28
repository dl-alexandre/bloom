%% Standalone large case. Requires room for one shared 512 MiB binary.
%% Two levels suffice to stay in the inline loop until it must exit.
-module(large_iodata).
-export([start/0]).
-compile({no_inline, [size_of/1]}).

size_of(X) -> iolist_size(X).

start() ->
    [2 = size_of([[<<1>>, 2]]) || _ <- lists:seq(1, 256)],
    B = binary:copy(binary:copy(<<0>>, 1024), 524288),
    Row = lists:duplicate(32768, B),
    Data = lists:duplicate(32768, Row),
    Expected = 1 bsl 59,
    Expected = size_of(Data),
    erlang:display(Expected).
