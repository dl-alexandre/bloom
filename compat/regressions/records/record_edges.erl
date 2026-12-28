%% The local wrapper contains a per-runtime value. Compare what it reads
%% back, and compare bytes directly for the portable encodings.
-module(record_edges).
-export([run/0]).
-record #row{key, value}.

run() ->
    R = #row{key=1,value=lists:duplicate(200,repeat)},
    {[codec(R,Options) || Options <- [[],[local],[compressed],[local,compressed],
                                       [{minor_version,0}],[{minor_version,1}],
                                       [{minor_version,2}]]],
     [safe(I) || I <- [1,2,3]],
     [table(Kind,R) || Kind <- [set,ordered_set]],
     conversions()}.

codec(R,Options) ->
    B = term_to_binary(R,Options),
    R = binary_to_term(B,[safe]),
    Size = byte_size(B),
    {R,Size} = binary_to_term(<<B/binary,1,2,3>>,[safe,used]),
    case lists:member(local,Options) of
        true -> local;
        false -> B
    end.

%% No atom literal for the unknown name is compiled into the module.
safe(I) ->
    Suffix = integer_to_binary(I),
    Unknown = <<"fresh_native_record_position_",Suffix/binary>>,
    Parts = [case J =:= I of true -> Unknown; false -> <<"true">> end || J <- [1,2,3]],
    Fields = iolist_to_binary([<<119,(byte_size(A)),A/binary>> || A <- Parts]),
    B = <<131,67,1:32,1,Fields/binary,97,1>>,
    badarg = reason(fun() -> binary_to_term(B,[safe,used]) end),
    badarg = reason(fun() -> binary_to_existing_atom(Unknown,utf8) end),
    R = binary_to_term(B),
    {R,N} = binary_to_term(B,[used,safe]),
    {is_record(R),N =:= byte_size(B)}.

reason(F) -> try F() catch error:E -> E end.

table(Kind,R) ->
    T = ets:new(edge,[Kind]),
    K = binary_to_term(term_to_binary(R)),
    true = ets:insert(T,{R,first}),
    [{K,first}] = ets:lookup(T,K),
    Literal = [{{K,'$1'},[],['$1']}],
    Guard = [{{'$1','$2'},[{is_record,'$1',?MODULE,row}],['$2']}],
    [first] = ets:select(T,Literal),
    [first] = ets:select(T,Guard),
    true = ets:insert(T,{R#row{key=1.0},second}),
    Result = {ets:info(T,size),lists:sort(ets:select(T,Literal)),
              lists:sort(ets:select(T,Guard)),ets:select_delete(T,[{{K,'_'},[],[true]}])},
    true = ets:delete(T),
    Result.

conversions() ->
    <<131,99,Padded:31/binary>> = term_to_binary(3.14,[{minor_version,0}]),
    3.14 = binary_to_float(Padded),
    Nested = lists:foldl(fun(_,Acc) -> [Acc,Acc] end,[0],lists:seq(1,16)),
    {iolist_size(Nested),iolist_size([1,2|<<3>>]),
     reason(fun() -> iolist_size([Nested,bad]) end),
     reason(fun() -> iolist_size([1|2]) end)}.
