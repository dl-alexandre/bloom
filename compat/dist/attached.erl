%% I6. The parent closes the launch port before this peer boots. Shell
%% output has no reader, but calls still use the separate TCP channel.
-module(attached).
-export([main/0]).

main() ->
    {ok, P, _} = peer:start(#{connection => {{127,0,0,1}, 0}, detached => false}),
    42 = peer:call(P, erlang, '+', [19, 23]),
    ok = peer:stop(P),
    io:put_chars("RESULT ok\n"),
    halt().
