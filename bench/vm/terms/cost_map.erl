%% I6. Fixed work for user-mode instruction and cycle measurements.
-module(cost_map).
-export([update/0,insert/0,remove/0,compare/0]).
initial() -> maps:from_list([{I*3,I} || I <- lists:seq(1,30)]).
update() -> updates_int(300000,initial()).
insert() -> grows(10000,0).
remove() -> shrinks(10000,initial(),0).
compare() -> compare(3000000,alpha,omega,0).
compare(0,_,_,S) -> S;
compare(N,A,B,S) when A < B -> compare(N-1,B,A,S+1);
compare(N,A,B,S) -> compare(N-1,B,A,S).
updates_int(0, M) -> maps:fold(fun(_, V, A) -> A + V end, 0, M);
updates_int(N, M) -> updates_int(N - 1, M#{(1 + N rem 30) * 3 := N}).
grows(0, S) -> S;
grows(N, S) -> grows(N - 1, S + maps:size(grow(30, #{}))).
grow(0, M) -> M;
grow(I, M) -> grow(I - 1, M#{(I * 7) rem 31 => I}).
shrinks(0, _, S) -> S;
shrinks(N, M, S) -> shrinks(N - 1, M, S + maps:size(shrink(30, M))).
shrink(0, M) -> M;
shrink(I, M) -> shrink(I - 1, maps:remove(((I * 7) rem 31) * 3, M)).
