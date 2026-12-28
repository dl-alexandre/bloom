-module(heaps).
-export([run/0]).
run() ->
    [one(Size,Kind) || Size <- [500,1000,5000,15000], Kind <- [plain,seq]],
    seq_trace:set_token([]), ok.
one(Size,Kind) ->
    seq_trace:set_token([]),
    Kind =:= seq andalso seq_trace:set_token(label,lists:seq(1,2000)),
    {P,M} = spawn_opt(fun() ->
        erlang:garbage_collect(),
        case seq_trace:get_token(label) of {label,L} when length(L) =:= 2000 -> exit(present); [] -> exit(empty); _ -> exit(other) end
    end,[monitor,{max_heap_size,#{size => Size,error_logger => false}}]),
    receive {'DOWN',M,process,P,R} -> erlang:display({Size,Kind,R}) end.
