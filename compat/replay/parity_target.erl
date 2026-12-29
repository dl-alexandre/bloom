%% I9 I13. The test decides when this placement becomes callable.
-module(parity_target).
-on_load(init/0).
-export([read/0]).

init() ->
    parity_gate ! {initializing,self()},
    receive {decide,Answer} -> Answer end.

-ifdef(REPLACEMENT).
read() -> fun() -> replaced end.
-else.
read() -> fun() -> published end.
-endif.
