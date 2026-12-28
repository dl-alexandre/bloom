%% I13. Dynamic calls keep the arguments, captures, error stack and charge.
-module(exits).
-export([start/0]).
-compile({no_inline,[via0/1, via1/2, via2/3, via9/1, lookup/2, make/1, read/1]}).

via0(F) -> F().
via1(F,X) -> {ok,F(X)}.
via2(F,X,Y) -> F(X,Y).
via9(F) -> F(a,b,c,d,e,f,g,h,i).
lookup(B,I) -> binary:at(B,I).
make({A,B,C,D,E,F,G,H,I,J,K,L}) ->
    {fun() -> {A,B,C,D,E,F,G} end,
     fun(X) -> {A,B,C,D,E,F,G,H,X} end,
     fun(X,Y) -> {A,B,C,D,E,F,G,H,I,J,K,L,X,Y} end,
     fun(M,N,O,P,Q,R,S,T,U) -> {M,N,O,P,Q,R,S,T,U,A,B,C,D,E,F,G,H,I,J,K,L} end,
     fun(X) -> erlang:error({X,A,B,C,D,E,F,G,H,I}) end}.

report(F) -> erlang:display(try F() catch C:R:S -> {C,R,S} end).
read(<<Offset:16,_/binary>>=Bin) -> binary:at(Bin,Offset).
walk(Bins) -> erlang:display(erlang:phash2([read(B) || B <- Bins])).
phase(N) ->
    Bins = [<<2:16,I:8,N:8,0:2048>> || I <- lists:seq(1,200)],
    erlang:garbage_collect(),
    walk(Bins), walk(lists:reverse(Bins)),
    erlang:garbage_collect(),
    walk(Bins),
    W = grow(10,<<>>),
    Part = binary:part(W,0,300),
    walk([Part|Bins]),
    W1 = grow(33,W),
    walk([Part,W1|Bins]).

grow(0,B) -> B;
grow(N,B) -> grow(N-1,<<B/binary,2:16,N:8,0:2048>>).
start() ->
    {A,B,C,D,E} = make({1,2,3,4,5,6,7,8,9,10,11,12}),
    erlang:garbage_collect(),
    [report(G) || G <- [fun() -> via0(A) end,fun() -> via1(B,13) end,
        fun() -> via2(C,13,14) end,fun() -> via9(D) end,fun() -> via1(E,13) end,
        fun() -> via2(fun binary:at/2,<<77>>,0) end,
        fun() -> via1(not_a_fun,1) end]],
    try via0(B) catch error:{badarity,{B,[]}} -> erlang:display(badarity) end,
    Long = binary:copy(<<78,79,80>>,120),
    <<_:3,Odd:300/binary,_/bitstring>> = Long,
    [report(fun() -> lookup(Bin,I) end)
     || Bin <- [<<>>,<<42>>,<<5:3>>,bad,Odd,Long,binary:part(Long,4,320)],
        I <- [-1,0,1,299,300,319,359,360,1 bsl 86,1.5,bad]],
    [phase(N) || N <- lists:seq(1,3)],
    0.
