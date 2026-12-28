%% I13. Exercise the same comparison both in guards and as an expression.
-module(map_order).
-export([start/0]).
-compile({no_inline, [test/2, guard/2, lo/2, hi/2, pair/3, row/2]}).

start() -> loop(100000, 731).

next(N) -> (N * 1103515245 + 12345) band 16#7fffffff.

loop(0, _) -> 0;
loop(N, S) ->
    X = next(S),
    Y = next(X),
    {A, B} = pair((X bsr 11) rem 32, X, Y),
    erlang:display(test(A, B)),
    case N rem 16 of 0 -> erlang:garbage_collect(); _ -> ok end,
    loop(N - 1, Y).

guard(A, B) when A < B -> lt;
guard(A, B) when B < A -> gt;
guard(_, _) -> eq.

lo(A, B) -> min(A, B).
hi(A, B) -> max(A, B).

test(A, B) ->
    {guard(A,B), A < B, A >= B, A > B, A =< B, A == B, A =:= B,
     lo(A,B) =:= A, hi(A,B) =:= B}.

row(X, Y) ->
    #{z => -X, a => X, id => Y, amount => #{sign => 1, coef => X, exp => -2},
      date => #{year => 2024, month => 4, day => Y rem 28 + 1}, name => <<X:32>>}.

keys(0, _, M) -> M;
keys(N, X, M) ->
    K = element(N, {z,b,alpha,c,d,k,r,h,x,m,o,w,f,q,a,p}),
    keys(N-1, next(X), M#{K => X}).

tree(0, M) -> M;
tree(N, M) -> tree(N-1, M#{N => -N}).

part(X) ->
    B = binary:copy(<<X:32>>, 64),
    binary:part(B, X rem 5, 120).

term(X) ->
    element(1 + (X bsr 7) rem 14,
            {[], X, -X, X bsl 75, float(X), [X|foo], <<X:5>>, {a, X}, #{}, self(),
             fun erlang:abs/1, make_ref(), z, foo}).

pair(0, X, Y) -> {row(X,Y), row(Y,X)};
pair(1, X, Y) when Y band 16 =:= 0 -> A = row(X,Y), {A, A};
pair(1, X, Y) -> {row(X,Y), row(X,Y)};
pair(2, X, Y) -> {#{a => #{q => X}, z => Y}, #{a => #{q => X}, z => X}};
pair(3, X, Y) -> {#{a => X, z => Y}, #{a => float(X), z => X}};
pair(4, X, Y) -> {#{X => Y}, #{float(X) => X}};
pair(5, X, Y) -> {#{-0.0 => X, 0.0 => Y}, #{0.0 => X, -0.0 => Y}};
pair(6, X, _) -> {#{a => -0.0, z => X}, #{a => 0.0, z => X}};
pair(7, X, Y) -> {#{a => part(X)}, #{a => part(Y)}};
pair(8, X, Y) -> {#{a => <<X:11>>, c => Y}, #{a => <<Y:11>>, c => X}};
pair(9, X, Y) -> {tree(35, #{a => X}), tree(35, #{a => Y})};
pair(10, X, Y) -> {tree(32, #{}), tree(32, #{X => Y})};
pair(11, X, Y) -> {#{#{a => X} => 0}, #{#{a => float(X)} => Y}};
pair(12, X, Y) -> {#{a => term(X)}, #{a => term(Y)}};
pair(13, X, Y) -> {term(X), term(Y)};
pair(14, X, _) -> {#{a => X bsl 54}, #{a => float(X bsl 54)}};
pair(15, X, Y) -> {#{z => X, a => #{b => X, c => Y}}, #{z => Y, a => #{b => Y, c => X}}};
pair(16, X, Y) -> {#{a => X, b => Y}, #{a => X, c => Y}};
pair(17, X, Y) -> {#{a => X, c => Y}, #{a => Y, c => X}};
pair(18, X, Y) -> {#{a => {}, b => Y}, #{a => {}, b => X}};
pair(19, X, Y) -> {#{a => X, b => Y}, #{a => Y, b => X}};
%% Distinct words can compare equal. A later field must then decide.
pair(20, X, Y) -> {#{a => part(X), z => X}, #{a => part(X), z => Y}};
pair(21, X, Y) -> {#{a => {X, [Y]}, z => X}, #{a => {X, [float(Y)]}, z => Y}};
pair(22, X, Y) -> {#{a => #{b => [X]}, z => Y}, #{a => #{b => [X]}, z => X}};
pair(23, X, Y) -> {#{a => #{b => X, z => Y}}, #{a => #{a => Y, c => X}}};
pair(24, X, Y) -> {#{a => z, z => X}, #{a => a, z => Y}};
pair(25, X, Y) -> {#{a => <<X:32>>, z => Y}, #{a => <<Y:32>>, z => X}};
pair(26, X, Y) -> {#{a => X bsl 64, z => Y}, #{a => Y bsl 64, z => X}};
pair(27, X, Y) -> {#{a => X, b => Y, z => X}, #{a => Y, e => X, y => Y}};
pair(_, X, Y) ->
    N = 1 + ((X bsr 9) rem 16),
    {keys(N, X, #{}), keys(N, Y, #{})}.
