-module(isolate_probe).
-export([send_pair/0, send_identity/0, pair/0, local/0]).

send_pair() ->
    outbox ! {first, #{key => [42 | tail]}},
    outbox ! second,
    sent.

send_identity() ->
    outbox ! #{nested => [self()]},
    sent.

pair() ->
    receive {first, #{key := [42 | tail]}} -> receive second -> received end end.

local() ->
    true = register(outbox, self()),
    sent = send_pair(),
    pair().
