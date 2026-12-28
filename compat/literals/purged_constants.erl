%% One version of a module with constants of its own. run.py compiles it with V=1 to V=6.
-module(purged_constants).
-export([make/0, fill/0]).

-define(N, (?V * 1000000)).

make() ->
    {?N,
     [?N + 1, ?N + 2, ?N + 3, ?N + 4, ?N + 5, ?N + 6, ?N + 7, ?N + 8, ?N + 9, ?N + 10, ?N + 11, ?N + 12],
     #{a => ?N, {k, ?N} => <<?N:32, 0:256>>},
     <<?N:32, "a binary that is longer than sixty four bytes, so that it is not copied into the term itself">>,
     <<?N:32, "short">>,
     ?N * 1.5,
     fun lists:reverse/1,
     {deep, {deeper, [?N, {deepest, ?N}]}}}.

-define(TEN(X), X, X, X, X, X, X, X, X, X, X).

%% A constant that is large: a tuple of 4,000 elements.
fill() -> {?TEN(?TEN(?TEN({?N}))), ?TEN(?TEN(?TEN(1))), ?TEN(?TEN(?TEN(2))), ?TEN(?TEN(?TEN(3)))}.
