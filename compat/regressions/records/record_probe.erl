%% OTP 29 only. The same code exercises local and qualified operands.
-module(record_probe).
-export([run/0, sample/2, new/1, read/1, match/1, guard/1, change/1, any/1]).
-compile([{nowarn_deprecated_function,[{erlang,phash,2}]}]).
-export_record([pair]).
-record #pair{true, false = {default, [1,2]}}.
-record #hidden{true = 7}.
-record #empty{}.

new(X) -> #pair{true=X}.
read(R) -> R#pair.true.
match(#pair{false=B,true=A}) -> {A,B};
match(#_{true=A}) -> {any,A};
match(_) -> no.
guard(R) when is_record(R), is_record(R,?MODULE,pair), R#pair.true > 0 -> yes;
guard(_) -> no.
change(R) -> R#_{true=99}.
any(R) -> R#_.true.

attempt(F) ->
    try F() catch error:Why -> {error,Why} end.

run() ->
    P = new(3),
    H = #hidden{},
    E = #empty{},
    O = #{is_exported=>true},
    F = records:create(other,pair,[{true,5}],#{is_exported=>false}),
    Short = records:create(?MODULE,pair,[{false,2}],O),
    L = [P,H,E,F,Short,{pair,3},[],wrong],
    B = term_to_binary(P),
    <<131,67,N:32,1,Rest/binary>> = B,
    Self = self(),
    spawn(fun() -> Self ! {copy,[P,H,E]} end),
    receive {copy,[P,H,E]} -> ok after 5000 -> error(timeout) end,
    T = ets:new(records,[set]),
    true = ets:insert(T,{P,H}),
    erlang:garbage_collect(),
    [{P,H}] = ets:lookup(T,P),
    true = ets:delete(T),
    [{match(R),guard(R),attempt(fun() -> read(R) end),
      attempt(fun() -> any(R) end),attempt(fun() -> change(R) end),
      is_record(R),is_record(R,pair),is_record(R,?MODULE,pair),
      apply(erlang,is_record,[R,pair]),apply(erlang,is_record,[R,?MODULE,pair]),
      attempt(fun() -> R#?MODULE:pair.true end),
      attempt(fun() -> R#pair{false=4} end),
      [attempt(fun() -> apply(records,K,[R]) end)
       || K <- [get_module,get_name,get_field_names,is_exported]]} || R <- L] ++
    [attempt(X) || X <- [
        fun() -> #?MODULE:pair{true=3} end,
        fun() -> #?MODULE:pair{} end,
        fun() -> #absent:absent{} end,
        fun() -> #?MODULE:hidden{} end,
        fun() -> #?MODULE:pair{unlisted=1} end,
        fun() -> H#?MODULE:hidden.true end,
        fun() -> H#?MODULE:hidden{true=4} end,
        fun() -> P#?MODULE:pair{unlisted=3} end,
        fun() -> [try #?MODULE:pair{unlisted=2} catch _:_ -> caught end] end,
        fun() -> records:get(true,P) end,
        fun() -> records:get(missing,P) end,
        fun() -> records:get(true,wrong) end,
        fun() -> records:get_definition(?MODULE,pair) end,
        fun() -> records:get_definition(?MODULE,missing) end,
        fun() -> records:get_definition(1,pair) end,
        fun() -> records:create(1,pair,[],O) end,
        fun() -> records:create(m,1,[],O) end,
        fun() -> records:create(m,pair,[bad],O) end,
        fun() -> records:create(m,pair,[{a,1},{a,2}],O) end,
        fun() -> records:create(m,pair,[{1,2}],O) end,
        fun() -> records:create(m,pair,[],no) end,
        fun() -> records:create(m,pair,[],#{}) end,
        fun() -> records:create(m,pair,[],O#{is_exported=>0}) end,
        fun() -> records:create(m,pair,[],O#{extra=>true}) end,
        fun() -> records:update(P,?MODULE,pair,#{false=>H}) end,
        fun() -> records:update(P,other,pair,#{}) end,
        fun() -> records:update(wrong,?MODULE,pair,#{}) end,
        fun() -> records:update(P,?MODULE,pair,no) end,
        fun() -> records:update(P,?MODULE,pair,#{bad=>3}) end,
        fun() -> binary_to_term(<<131,67,N:32,2,Rest/binary>>) end,
        fun() -> binary_to_term(<<131,67,2:32,0,119,1,97,119,1,98,119,1,99,119,1,99,97,0,97,1>>) end,
        fun() -> binary_to_term(B,[safe]) end,
        fun() -> size(P) end,
        fun() -> {erlang:external_size(P),erts_debug:flat_size(P),erts_debug:size(E)} end,
        fun() -> [erts_debug:size_shared(T) || T <- [P,{P,P},F,{F,F},{F,change(F)},binary_to_term(B)]] end,
        fun() -> [ets:test_ms(P,[{'_',[],[Test]}]) ||
                    Test <- [{is_record,'$_'}, {is_record,'$_',pair}, {is_record,'$_',?MODULE,pair}]] end,
        fun() -> order() end,
        fun() -> ets:test_ms(P,[{P,[],[{const,H}]}]) end,
        fun() -> erlang:match_spec_test([P],[{['$1'],[],[{message,'$1'}]}],trace) end,
        fun() -> lists:sort([[],[1],#{},P,{},H,E,1.0,a,<<>>]) end
    ]].

%% Vary the shape independently of the values, including numeric ties.
order() ->
    Rs = [records:create(m,n,lists:zip(Keys,lists:sublist(Vs,length(Keys))),
                         #{is_exported=>E}) ||
          E <- [true,false], Keys <- [[],[true],[false],[false,true],[true,false]],
          Vs <- [[1,2],[2,1],[1.0,2],[1,3]]],
    [{X<Y,X==Y,X=:=Y,erts_internal:cmp_term(X,Y)} || X <- Rs, Y <- Rs].

%% Keep every answer, including bytes and text, so one differing term can
%% be replayed. The PRNG and batch boundaries are independent of scheduling.
next(S) -> (1664525*S+1013904223) band 16#ffffffff.
term(S) ->
    A = S rem 257,
    B = (S bsr 12) rem 101,
    V = element(1+((S bsr 8) rem 7),{A, -B, A*1.0, <<B:7>>, [A|B], {A,B}, #{A=>B}}),
    P = #pair{true=V,false=B},
    R = #pair{true=P,false=[V]},
    case S rem 8 of
        0 -> [P,A];
        1 -> {P,V};
        2 -> #{P=>R};
        3 -> #hidden{true=R};
        4 -> R;
        5 -> #{A=>[P]};
        6 -> {R,#empty{}};
        7 -> P
    end.

answer(S) ->
    X = term(S),
    Y = term(next(S)),
    B = term_to_binary(X),
    X = binary_to_term(B),
    {X<Y,X>Y,X==Y,X=:=Y,erts_internal:cmp_term(X,Y),
     erlang:phash2(X),erlang:phash2(X,1 bsl 32),erlang:phash(X,1 bsl 32),
     B,term_to_binary(X,[deterministic]),iolist_to_binary(io_lib:format("~p ~w",[X,X]))}.

sample(Path,N) ->
    {ok,File}=file:open(Path,[raw,binary,write]),
    samples(File,N,1701),
    ok=file:close(File).
samples(_,0,_) -> ok;
samples(File,N,S) ->
    Count=min(N,100),
    {Results,Seed}=lists:mapfoldl(fun(_,I) -> {answer(I),next(I)} end,S,lists:seq(1,Count)),
    ok=file:write(File,term_to_binary(Results)),
    samples(File,N-Count,Seed).
