-module(sustained).
-export([run/0]).
run() ->
    [test(Size,Interval) || {Size,Interval} <- [{20000,5000},{0,5000},{20000,100}]],ok.
test(Size,Interval) ->
    {P,M} = spawn_opt(fun() -> loop(Interval,1) end,
        [monitor,{max_heap_size,#{size=>Size,error_logger=>false}}]),
    receive {'DOWN',M,process,P,R} -> erlang:display({sequence_loop,Size,Interval,R}) end.
loop(_,20001) -> ok;
loop(Interval,I) ->
    seq_trace:set_token(label,{I,binary:copy(<<1>>,256)}),
    self() ! {msg,I},
    receive {msg,I} -> {label,{I,_}} = seq_trace:get_token(label) end,
    seq_trace:set_token([]),
    I rem Interval =:= 0 andalso garbage_collect(),
    case I rem 5000 of
        0 -> {memory,B} = process_info(self(),memory),
             erlang:display({live,I,B});
        _ -> ok
    end,
    loop(Interval,I+1).
