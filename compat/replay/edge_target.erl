%% I9 I13. Leave one load undecided or make it end by exception.
-module(edge_target).
-on_load(init/0).
-export([value/0]).

init() ->
    edge_gate ! {initializing,self()},
    receive
        fail -> exit(refused);
        commit -> ok
    end.

value() -> installed.
