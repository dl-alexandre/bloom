%% I13. A traced export must remain observable at a previously compiled call.
-module(watch_at).
-export([start/0]).
-compile({no_inline,[look/2]}).
-compile({nowarn_deprecated_function, []}).
look(B,I) -> binary:at(B,I).
start() ->
    M = {binary,at,2},
    B = <<12,34,56>>,
    34 = look(B,1),
    erlang:display(erlang:trace_pattern(M,true,[call_count])),
    12 = look(B,0),
    56 = look(B,2),
    erlang:display(erlang:trace_info(M,call_count)),
    erlang:display(erlang:trace_pattern(M,false,[call_count])),
    erlang:display(look(B,1)),
    0.
